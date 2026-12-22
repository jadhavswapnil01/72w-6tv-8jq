# server/routers/alerts.py
import os
import time
import uuid
import hashlib
from typing import List, Dict, Any, Optional
from fastapi import APIRouter, Depends, HTTPException, status, UploadFile, File, Form
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field, validator
from sqlalchemy.orm import Session

from ..db import (
    Tourist, Alert, Evidence, LiveShareSession, AnomalyEvent,
    AlertType, AlertSeverity, AlertStatus, SessionStatus, MediaType, AnomalyType
)
from ..async_db import get_async_db
from sqlalchemy import func, select, and_, text
from sqlalchemy.ext.asyncio import AsyncSession
from ..db import GroupMember, TouristGroup
from ..notifications import send_notification_to_user
from .auth import get_current_user, signed_in
from ..blockchain import get_blockchain_manager, BlockchainError
from ..notifications import send_notification_to_user
import logging
from fastapi.responses import JSONResponse
from sqlalchemy.orm import selectinload
# ADD THESE IMPORTS
from ..mesh import service as mesh_service
from ..redis_client import redis_pubsub, RedisPubSub  # NEW - For SSE notifications

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/alerts", tags=["Alerts & Safety"])

# Pydantic models
class SOSRequest(BaseModel):
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    battery_level: Optional[int] = Field(None, ge=0, le=100)
    network_type: Optional[str] = Field(None, max_length=32)
    additional_info: Optional[str] = Field(None, max_length=500)
    mesh_sid: Optional[str] = Field(None, pattern=r"^[0-9a-fA-F]{8}$",
                                    description="hex session id of the same SOS on the Saarthi mesh")
    group_ids: List[str] = Field(default_factory=list, max_length=20,
                                 description="groups to alert whatever their auto-share setting (an SOS sent "
                                             "from a group's page); groups the sender is not in are ignored")

class StartLiveSessionRequest(BaseModel):
    sampling_rate_seconds: int = Field(5, ge=1, le=60)
    shared_with: Dict[str, List[str]] = Field(default_factory=lambda: {
        "authorities": ["POLICE", "RESCUE"],
        "groups": []
    })
    # When the sharer's phone stops on its own (epoch ms); members see "until 6:30 PM".
    ends_at: Optional[int] = None

class AlertResponse(BaseModel):
    success: bool
    alert_id: int
    live_session_id: Optional[str]
    message: str
    tourist_info: Optional[Dict[str, Any]] = None  # ADD THIS LINE

class EvidenceResponse(BaseModel):
    success: bool
    evidence_id: str
    sha256_hash: str
    onchain_tx_hash: Optional[str]
    message: str

class AcknowledgeAlertRequest(BaseModel):
    status: str = Field(..., description="ACKNOWLEDGED, RESOLVED, or FALSE_POSITIVE")
    user_feedback: Optional[str] = Field(None, max_length=1000)
    
    @validator('status')
    def validate_status(cls, v):
        valid_statuses = ['ACKNOWLEDGED', 'RESOLVED', 'FALSE_POSITIVE']
        if v not in valid_statuses:
            raise ValueError(f"Status must be one of: {valid_statuses}")
        return v

def generate_session_id() -> str:
    """Generate unique live session ID"""
    return f"lsess-{uuid.uuid4().hex[:12]}"

def generate_evidence_id() -> str:
    """Generate unique evidence ID"""
    return f"evd-{uuid.uuid4().hex[:12]}"

def calculate_file_hash(file_content: bytes) -> str:
    """Calculate SHA-256 hash of file content"""
    return hashlib.sha256(file_content).hexdigest()

def save_evidence_file(file_content: bytes, evidence_id: str, file_extension: str) -> str:
    """
    Save evidence file securely
    In production, this should upload to encrypted S3 bucket
    """
    try:
        # Create evidence directory if it doesn't exist
        evidence_dir = os.path.join("storage", "evidence")
        os.makedirs(evidence_dir, exist_ok=True)
        
        # Generate secure filename
        filename = f"{evidence_id}{file_extension}"
        file_path = os.path.join(evidence_dir, filename)
        
        # Save file
        with open(file_path, "wb") as f:
            f.write(file_content)
        
        return file_path
        
    except Exception as e:
        logger.error(f"Failed to save evidence file: {e}")
        raise
    
    
async def get_tourist_info(tourist: Tourist) -> dict:
    """Get basic tourist info for alert display"""
    try:
        from .groups import get_decrypted_user_name
        name = await get_decrypted_user_name(tourist)
    except:
        name = "Tourist"
    
    return {
        "dtid": tourist.id,
        "name": name,
        "ble_hash": tourist.ble_hash
    }

@router.post("/sos", response_model=AlertResponse)
async def trigger_sos_alert(
    request: SOSRequest,
    force_new: bool = False,  # NEW: Allow forcing new SOS
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Trigger SOS/Panic button alert with automatic live location sharing
    Set force_new=true to revoke existing SOS and create new one
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Check if user already has an active SOS alert
        result = await db.execute(
            select(Alert).where(
                and_(
                    Alert.tourist_id == current_user.id,
                    Alert.alert_type == AlertType.SOS,
                    Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE])
                )
            )
        )
        existing_sos = result.scalars().first()
        
        if existing_sos:
            if not force_new:
                # Return conflict with existing alert details
                return AlertResponse(
                    success=False,
                    alert_id=existing_sos.id,
                    live_session_id=existing_sos.live_session_id,
                    message="You already have an active SOS alert. Set force_new=true to revoke and create new."
                )
            else:
                # Revoke existing SOS first
                existing_sos.status = AlertStatus.RESOLVED
                existing_sos.resolved_at = current_time
                await mesh_service.close_sessions_for_alert(db, existing_sos.id, "RESOLVED")
                
                # End existing live session
                if existing_sos.live_session_id:
                    result = await db.execute(
                        select(LiveShareSession).where(
                            and_(
                            LiveShareSession.id == existing_sos.live_session_id,
                            LiveShareSession.status == SessionStatus.ACTIVE
                            )
                        )
                )
                    live_session = result.scalars().first()
                    
                    if live_session:
                        live_session.status = SessionStatus.ENDED
                        live_session.end_ts = current_time
                
                await db.commit()
                logger.info(f"Auto-revoked existing SOS {existing_sos.id} for new SOS")
        
        # Create live location sharing session
        live_session_id = generate_session_id()
        
        # Default sharing: authorities and emergency contacts
        shared_with = {
            "authorities": ["POLICE", "RESCUE", "MEDICAL"],
            "groups": [],
            "emergency_contacts": True
        }
        
        live_session = LiveShareSession(
            id=live_session_id,
            tourist_id=current_user.id,
            sampling_rate_seconds=5,  # High frequency for SOS
            shared_with=shared_with,
            status=SessionStatus.ACTIVE,
            start_ts=current_time
        )
        
        db.add(live_session)
        
        # Create SOS alert
        alert = Alert(
            tourist_id=current_user.id,
            alert_type=AlertType.SOS,
            severity=AlertSeverity.CRITICAL,
            title="Emergency SOS Alert",
            description=f"Emergency alert triggered by user. Additional info: {request.additional_info or 'None'}",
            status=AlertStatus.ACTIVE,
            location_lat=request.latitude,
            location_lon=request.longitude,
            live_session_id=live_session_id,
            created_at=current_time,
            extra_data={
                "battery_level": request.battery_level,
                "network_type": request.network_type,
                "trigger_method": "panic_button",
                "force_new": force_new
            }
        )
        
        db.add(alert)
        await db.commit()
        if request.mesh_sid:
            await mesh_service.link_online_sos(db, current_user.id, request.mesh_sid, alert.id,
                                               request.latitude, request.longitude)
            await db.commit()
        
        # Get user name for notifications
        from .groups import get_decrypted_user_name
        user_name = await get_decrypted_user_name(current_user)

        # Find all groups the user is in
        result = await db.execute(
            select(GroupMember)
            .options(selectinload(GroupMember.group))
            .where(GroupMember.tourist_id == current_user.id)
        )
        memberships = result.scalars().all()
        
        notified_users = set()
        group_ids_to_share = []

        for membership in memberships:
            group = membership.group  # ✅ already loaded
            if not group:
                continue
                
            # Groups that share every SOS, and any the sender named (an SOS from that group's page)
            if (group.settings and group.settings.get("auto_share_sos", False)) or group.id in request.group_ids:
                group_ids_to_share.append(group.id)
                
                # Get all other members of that group
                result = await db.execute(
                    select(GroupMember)
                    .options(selectinload(GroupMember.group))
                    .where(
                        and_(
                            GroupMember.group_id == group.id,
                            GroupMember.tourist_id != current_user.id
                        )
                    )
                )
                other_members = result.scalars().all()


                for member in other_members:
                    if member.tourist_id not in notified_users:
                        try:
                            await send_notification_to_user(
                                user_id=member.tourist_id,
                                title=f"SOS Alert: {group.name}",
                                body=f"Emergency SOS triggered by {user_name}. Tap to view live location.",
                                data={
                                    "type": "group_sos",
                                    "alert_id": str(alert.id), 
                                    "live_session_id": live_session_id,
                                    "group_id": group.id,
                                    "latitude": str(request.latitude),
                                    "longitude": str(request.longitude)
                                }
                            )
                            notified_users.add(member.tourist_id)
                        except Exception as e:
                            logger.error(f"Failed to notify user {member.tourist_id}: {e}")
        
        # Update live session to include group sharing
        if group_ids_to_share:
            # A new dict: changing the JSON column in place is not seen by the session, so not saved.
            live_session.shared_with = {**(live_session.shared_with or {}), "groups": group_ids_to_share}
            await db.commit()

        # Notify emergency contacts via SMS
        try:
            from ..db import EmergencyContact
            result = await db.execute(
                        select(EmergencyContact).where(
                EmergencyContact.tourist_id == current_user.id
            )
            )
            contacts = result.scalars().all()
            
            for contact in contacts:
                logger.info(f"SMS_PLACEHOLDER: Sending SOS to {contact.phone_number}")
                # TODO: Integrate with actual SMS service
        except Exception as e:
            logger.error(f"Failed to notify emergency contacts: {e}")
        
        logger.critical(f"SOS ALERT: User {current_user.id} ({user_name}) at {request.latitude},{request.longitude}")
        
        # ADD THIS BEFORE THE RETURN STATEMENT:
        
        # ✅ NEW: Publish SOS to Redis for SSE streaming
        try:
            await redis_pubsub.publish_sos(
                tourist_id=current_user.id,
                location={
                    "latitude": request.latitude,
                    "longitude": request.longitude,
                    "battery": request.battery_level,
                    "network": request.network_type
                },
                alert_id=alert.id
            )
            logger.info(f"📡 Published SOS to SSE stream")
        except Exception as e:
            logger.error(f"Failed to publish SOS to Redis: {e}")
            # Don't fail the request if Redis is down
        
        # ADD THIS BEFORE THE RETURN STATEMENT:
        tourist_info = await get_tourist_info(current_user)
        
        return AlertResponse(
            success=True,
            alert_id=alert.id,
            live_session_id=live_session_id,
            message="SOS sent. Your live location is shared. Call 112 if you are in danger now.",
            tourist_info=tourist_info
        )
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to trigger SOS alert: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to trigger SOS alert: {str(e)}"
        )


# ADD new endpoint to resolve SOS
@router.post("/{alert_id}/resolve-sos")
async def resolve_sos(
    alert_id: int,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Resolve an active SOS alert and stop live tracking
    """
    try:
        current_time = int(time.time() * 1000)
        result = await db.execute(select(Alert).where(
            and_(Alert.id == alert_id,
            Alert.tourist_id == current_user.id,
            Alert.alert_type == AlertType.SOS)
            
        )
        )
                        
        # Find the alert
        alert = result.scalars().first()
        
        if not alert:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="SOS alert not found"
            )
        
        if alert.status not in [AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Alert is not active"
            )
        
        # Update alert status
        alert.status = AlertStatus.RESOLVED
        alert.resolved_at = current_time
        await mesh_service.close_sessions_for_alert(db, alert.id, "RESOLVED")
        
        # End live session
        if alert.live_session_id:
            result = await db.execute(
                        select(LiveShareSession).where(
                            and_(LiveShareSession.id == alert.live_session_id,
                LiveShareSession.status == SessionStatus.ACTIVE)
                
            )
            )
            live_session = result.scalars().first()
            
            if live_session:
                live_session.status = SessionStatus.ENDED
                live_session.end_ts = current_time
        
        await db.commit()
        
        # Notify group members that SOS is resolved
        from .groups import get_decrypted_user_name
        user_name = await get_decrypted_user_name(current_user)
        result = await db.execute(
            select(GroupMember)
            .options(selectinload(GroupMember.group))
            .where(GroupMember.tourist_id == current_user.id)
        )
        memberships = result.scalars().all()
        
        for membership in memberships:
            group = membership.group
            if not group:
                continue
            result = await db.execute(
                select(GroupMember)
                .options(selectinload(GroupMember.group))
                .where(
                    and_(
                        GroupMember.group_id == group.id,
                        GroupMember.tourist_id != current_user.id
                    )
                )
            )
            other_members = result.scalars().all()


            for member in other_members:
                try:
                    await send_notification_to_user(
                        user_id=member.tourist_id,
                        title=f"SOS Resolved: {group.name}",
                        body=f"{user_name} has resolved their emergency.",
                        data={
                            "type": "sos_resolved",
                            "alert_id": str(alert.id),
                            "group_id": group.id
                        }
                    )
                except Exception as e:
                    logger.error(f"Failed to notify user {member.tourist_id}: {e}")
        
        logger.info(f"SOS alert {alert_id} resolved by user {current_user.id}")
        try:
            await redis_pubsub.publish_alert_update(
                alert_id=alert_id,
                status="RESOLVED"
            )
            logger.info(f"📡 Published SOS resolution to SSE stream")
        except Exception as e:
            logger.error(f"Failed to publish resolution to Redis: {e}")
        return JSONResponse(
            status_code=200,
            content={
                "success": True,
                "message": "SOS alert resolved successfully",
                "alert_id": alert_id
            }
        )
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to resolve SOS: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to resolve SOS: {str(e)}"
        )


@router.post("/{alert_id}/revoke-sos")
async def revoke_sos(
    alert_id: int,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Revoke an active SOS alert and stop live tracking
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Find the alert
        result = await db.execute(
                        select(Alert).where(
                            and_(Alert.id == alert_id,
            Alert.tourist_id == current_user.id,
            Alert.alert_type == AlertType.SOS)
            
        )
        )
        alert = result.scalars().first()
        
        if not alert:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="SOS alert not found"
            )
        
        if alert.status not in [AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Alert is not active"
            )
        
        # Update alert status
        alert.status = AlertStatus.RESOLVED
        alert.resolved_at = current_time
        await mesh_service.close_sessions_for_alert(db, alert.id, "CANCELLED")
        
        # End live session
        if alert.live_session_id:
            result = await db.execute(
                        select(LiveShareSession).where(
                            and_(LiveShareSession.id == alert.live_session_id,
                LiveShareSession.status == SessionStatus.ACTIVE)
                
            )
            )
            live_session = result.scalars().first()
            
            if live_session:
                live_session.status = SessionStatus.ENDED
                live_session.end_ts = current_time
        
        await db.commit()
        
        # Notify group members that SOS is resolved
        from .groups import get_decrypted_user_name
        user_name = await get_decrypted_user_name(current_user)
        result = await db.execute(
            select(GroupMember)
            .options(selectinload(GroupMember.group))
            .where(GroupMember.tourist_id == current_user.id)
        )
        memberships = result.scalars().all()
        
        for membership in memberships:
            group = membership.group
            if not group:
                continue
            result = await db.execute(
                select(GroupMember)
                .options(selectinload(GroupMember.group))
                .where(
                    and_(
                        GroupMember.group_id == group.id,
                        GroupMember.tourist_id != current_user.id
                    )
                )
            )
            other_members = result.scalars().all()


            for member in other_members:
                try:
                    await send_notification_to_user(
                        user_id=member.tourist_id,
                        title=f"SOS Resolved: {group.name}",
                        body=f"{user_name} has resolved their emergency.",
                        data={
                            "type": "sos_resolved",
                            "alert_id": str(alert.id),
                            "group_id": group.id
                        }
                    )
                except Exception as e:
                    logger.error(f"Failed to notify user {member.tourist_id}: {e}")
        
        logger.info(f"SOS alert {alert_id} revoked by user {current_user.id}")
        
        return {
            "success": True,
            "message": "SOS alert revoked successfully",
            "alert_id": alert_id
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to revoke SOS: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to revoke SOS: {str(e)}"
        )

@router.get("/active-sos/{tourist_id}")
async def check_active_sos(
    tourist_id: str,
    who: Dict[str, Any] = Depends(signed_in),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Check if a tourist has an active SOS alert: for the desk, for themselves and for people in a group with them
    """
    if who.get("type") != "authority" and who.get("sub") != tourist_id:
        mine = select(GroupMember.group_id).where(GroupMember.tourist_id == who.get("sub"))
        shared = await db.execute(select(GroupMember.group_id).where(
            GroupMember.tourist_id == tourist_id, GroupMember.group_id.in_(mine)).limit(1))
        if shared.first() is None:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="Not found")
    try:
        result = await db.execute(
                        select(Alert).where(
                            and_(Alert.tourist_id == tourist_id,
            Alert.alert_type == AlertType.SOS,
            Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]))
            
        )

		)
        active_sos = result.scalars().first()
        
        return {
            "has_active_sos": active_sos is not None,
            "alert_id": active_sos.id if active_sos else None,
            "created_at": active_sos.created_at if active_sos else None,
        }
        
    except Exception as e:
        logger.error(f"Failed to check active SOS: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to check active SOS: {str(e)}"
        )



@router.get("/active-sos")
async def check_my_active_sos(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Check if current user has an active SOS alert
    Returns alert details if active, null if not
    """
    try:
        result = await db.execute(
                        select(Alert).where(
                            and_(Alert.tourist_id == current_user.id,
            Alert.alert_type == AlertType.SOS,
            Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]))
            
        )

		)
        active_sos = result.scalars().first()
        
        if not active_sos:
            return {
                "has_active_sos": False,
                "alert": None
            }
        
        # Get live session info if exists
        live_session = None
        if active_sos.live_session_id:
            result = await db.execute(
                        select(LiveShareSession).where(
                            and_(LiveShareSession.id == active_sos.live_session_id,
                LiveShareSession.status == SessionStatus.ACTIVE)
                
            )

		    )
            session = result.scalars().first()
            
            if session:
                live_session = {
                    "session_id": session.id,
                    "sampling_rate": session.sampling_rate_seconds,
                    "shared_with": session.shared_with,
                    "start_ts": session.start_ts
                }
        
        return {
            "has_active_sos": True,
            "alert": {
                "alert_id": active_sos.id,
                "alert_type": active_sos.alert_type.value,
                "severity": active_sos.severity.value,
                "status": active_sos.status.value,
                "location_lat": float(active_sos.location_lat) if active_sos.location_lat else None,
                "location_lon": float(active_sos.location_lon) if active_sos.location_lon else None,
                "created_at": active_sos.created_at,
                "live_session": live_session
            }
        }
        
    except Exception as e:
        logger.error(f"Failed to check active SOS: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to check SOS status: {str(e)}"
        )


# 2. ADD THIS NEW ENDPOINT FOR RELAYING BLE EMERGENCIES
# In Backend\server\routers\alerts.py

# REPLACE the entire relay_ble_emergency function with this updated version:

# In Backend\server\routers\alerts.py

# REPLACE the entire relay_ble_emergency function with this updated version:

@router.post("/relay-ble-emergency")
async def relay_ble_emergency(
    request: dict,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Relay a BLE emergency from an offline tourist to authorities.
    Finds the tourist by their BLE hash and creates a full SOS alert.
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Extract data
        message_type = request.get('message_type', 'SOS')
        offline_user_hash_raw = request.get('user_id', '').strip()
        group_id = request.get('group_id')
        latitude = request.get('latitude', 0.0)
        longitude = request.get('longitude', 0.0)
        original_timestamp = request.get('timestamp', current_time)
        rssi = request.get('rssi')
        relay_user_id = current_user.id
        
        if not offline_user_hash_raw:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Missing offline user hash"
            )
        
        # ✅ FIX: Normalize the hash
        # Remove any "DTID-" prefix and take last 6 characters, uppercase
        offline_user_hash = offline_user_hash_raw.replace("DTID-", "").replace("-", "")[-6:].upper()
        
        logger.info(f"[BLE RELAY] Normalized hash: {offline_user_hash_raw} → {offline_user_hash}. Relayed by {relay_user_id}.")
        
        # ✅ FIX: Query by normalized ble_hash
        result = await db.execute(
                        select(Tourist).where(
            Tourist.ble_hash == offline_user_hash
        )

			)
        offline_tourist = result.scalars().first()
        
        if not offline_tourist:
            logger.error(f"[BLE RELAY] FAILED: No tourist found with ble_hash={offline_user_hash}. Relay user: {relay_user_id}")
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail=f"Tourist with BLE hash {offline_user_hash} not found."
            )
        
        offline_user_id = offline_tourist.id
        from .groups import get_decrypted_user_name
        tourist_name = await get_decrypted_user_name(offline_tourist)
        
        logger.info(f"[BLE RELAY] Found tourist: {offline_user_id} ({tourist_name})")

        # Check for existing active SOS
        result = await db.execute(
                        select(Alert).where(
                            and_(Alert.tourist_id == offline_user_id,
            Alert.alert_type == AlertType.SOS,
            Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]))
            
        )

			)
        existing_sos = result.scalars().first()

        extra_data_update = {
            "relay_source": "BLE_MESH",
            "relay_user_id": relay_user_id,
            "relay_timestamp": current_time,
            "relay_ble_hash": offline_user_hash,
            "relay_original_timestamp": original_timestamp,
            "relay_rssi": rssi,
            "relay_message_type": message_type,
            "relay_group_id": group_id,
            "is_relayed_emergency": True
        }
        
        if existing_sos:
            # Update existing SOS location
            logger.info(f"[BLE RELAY] Updating existing SOS {existing_sos.id} for {offline_user_id}")
            existing_sos.location_lat = latitude
            existing_sos.location_lon = longitude
            
            current_extra = existing_sos.extra_data or {}
            current_extra["last_relay_update"] = extra_data_update
            existing_sos.extra_data = current_extra
            
            await db.commit()
            
            return {
                "success": True,
                "message": "Relayed location for existing emergency",
                "alert_id": existing_sos.id,
                "live_session_id": existing_sos.live_session_id,
                "already_active": True
            }

        # Create new SOS alert
        logger.info(f"[BLE RELAY] Creating new SOS for {offline_user_id}")
        
        live_session_id = generate_session_id()
        
        shared_with = {
            "authorities": ["POLICE", "RESCUE", "MEDICAL"],
            "groups": [],
            "emergency_contacts": True
        }
        
        live_session = LiveShareSession(
            id=live_session_id,
            tourist_id=offline_user_id,
            sampling_rate_seconds=5,
            shared_with=shared_with,
            status=SessionStatus.ACTIVE,
            start_ts=current_time
        )
        db.add(live_session)

        alert = Alert(
            tourist_id=offline_user_id,
            alert_type=AlertType.SOS,
            severity=AlertSeverity.CRITICAL,
            title=f"Relayed Emergency - {tourist_name}",
            description=f"Emergency relayed via BLE mesh from hash {offline_user_hash}. Relayed by {relay_user_id}.",
            status=AlertStatus.ACTIVE,
            location_lat=latitude,
            location_lon=longitude,
            live_session_id=live_session_id,
            created_at=current_time,
            extra_data=extra_data_update
        )
        db.add(alert)
        await db.flush()  # assigns alert.id before it is used in notifications
        
        # Notify groups
        result = await db.execute(
            select(GroupMember)
            .options(selectinload(GroupMember.group))
            .where(GroupMember.tourist_id == offline_user_id)
        )
        memberships = result.scalars().all()
        
        notified_users = set()
        group_ids_to_share = []

        for membership in memberships:
            group = membership.group
            if not group:
                continue
                
            if group.settings and group.settings.get("auto_share_sos", False):
                group_ids_to_share.append(group.id)
                result = await db.execute(
                    select(GroupMember)
                    .options(selectinload(GroupMember.group))
                    .where(
                        and_(
                            GroupMember.group_id == group.id,
                            GroupMember.tourist_id != offline_user_id
                        )
                    )
                )
                other_members = result.scalars().all()


                for member in other_members:
                    if member.tourist_id not in notified_users:
                        try:
                            await send_notification_to_user(
                                user_id=member.tourist_id,
                                title=f"SOS Alert: {group.name}",
                                body=f"Emergency SOS from {tourist_name} (relayed via mesh).",
                                data={
                                    "type": "group_sos",
                                    "alert_id": str(alert.id),
                                    "live_session_id": live_session_id,
                                    "group_id": group.id,
                                    "latitude": str(latitude),
                                    "longitude": str(longitude)
                                }
                            )
                            notified_users.add(member.tourist_id)
                        except Exception as e:
                            logger.error(f"Failed to notify user {member.tourist_id}: {e}")
        
        if group_ids_to_share:
            live_session.shared_with["groups"] = group_ids_to_share
        
        await db.commit()
        await db.refresh(alert)
        
        logger.critical(f"[BLE RELAY] SUCCESS: Created alert {alert.id} for {offline_user_id} ({tourist_name})")
        try:
            await redis_pubsub.publish_sos(
                tourist_id=offline_user_id,
                location={
                    "latitude": latitude,
                    "longitude": longitude,
                    "relay_info": {
                        "relayed_by": relay_user_id,
                        "ble_hash": offline_user_hash,
                        "rssi": rssi
                    }
                },
                alert_id=alert.id
            )
            logger.info(f"📡 Published BLE-relayed SOS to SSE stream")
        except Exception as e:
            logger.error(f"Failed to publish BLE SOS to Redis: {e}")
        return {
            "success": True,
            "message": "Emergency relayed and new alert created",
            "alert_id": alert.id,
            "live_session_id": live_session_id,
            "offline_user_id": offline_user_id,
            "relay_timestamp": current_time,
            "already_active": False
        }
        
    except HTTPException:
        await db.rollback()
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"[BLE RELAY] Unexpected error: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to relay emergency: {str(e)}"
        )




async def _announce_live_share(db, user, session_id, groups, ends_at, started):
    """Tells each group a member started (or stopped) sharing: a stream event for members with the
    group map open, and on start a push so the others hear about it."""
    from .groups import get_decrypted_user_name
    full = await get_decrypted_user_name(user)
    if full in ("User", "Unknown User"):
        full = None
    name = (full or "A group member").split(" ")[0]
    for group in groups:
        event = {
            "event": "live_share_started" if started else "live_share_ended",
            "data": {
                "group_id": group.id,
                "tourist_id": user.id,
                "name": full,
                "session_id": session_id,
                "ends_at": ends_at,
            },
        }
        try:
            await redis_pubsub.publish(f"group:{group.id}", event)
        except Exception as e:
            logger.warning(f"live share event not published to group:{group.id}: {e}")
        if not started:
            continue
        members = (
            await db.execute(
                select(GroupMember.tourist_id).where(
                    GroupMember.group_id == group.id, GroupMember.tourist_id != user.id
                )
            )
        ).scalars().all()
        for member_id in members:
            try:
                await send_notification_to_user(
                    user_id=member_id,
                    title=f"{name} is sharing their live location",
                    body=f"Follow them on the {group.name} map.",
                    data={
                        "type": "live_share",
                        "group_id": group.id,
                        "live_session_id": session_id,
                        "tourist_id": user.id,
                    },
                    tag=f"live-{session_id}",
                )
            except Exception as e:
                logger.error(f"live share push to {member_id} failed: {e}")


@router.post("/live-session/start")
async def start_live_session(
    request: StartLiveSessionRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Start a live location sharing session (non-emergency)
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Only groups this user belongs to: a session cannot be pushed into a stranger's group.
        asked = [g for g in (request.shared_with or {}).get("groups") or [] if isinstance(g, str)]
        groups = []
        if asked:
            rows = await db.execute(
                select(TouristGroup)
                .join(GroupMember, GroupMember.group_id == TouristGroup.id)
                .where(GroupMember.tourist_id == current_user.id, TouristGroup.id.in_(asked))
            )
            groups = rows.scalars().all()

        # A session this user already has open: closed if its time ran out (the phone may never have said stop),
        # otherwise the new request joins it (more groups, the new end time). Never a refusal: the phone may have
        # lost track of the old session, and the person only wants to share now.
        open_sessions = (await db.execute(
            select(LiveShareSession).where(
                and_(LiveShareSession.tourist_id == current_user.id,
                     LiveShareSession.status == SessionStatus.ACTIVE)
            )
        )).scalars().all()
        live = None
        for old in open_sessions:
            old_ends = (old.shared_with or {}).get("ends_at")
            if live is None and not (old_ends and int(old_ends) <= current_time):
                live = old
                continue
            old.status = SessionStatus.ENDED
            old.end_ts = current_time
            old_gids = (old.shared_with or {}).get("groups") or []
            old_groups = (await db.execute(select(TouristGroup).where(TouristGroup.id.in_(old_gids)))).scalars().all() if old_gids else []
            await db.commit()
            await _announce_live_share(db, current_user, old.id, old_groups, None, started=False)
        if live is not None:
            had = set((live.shared_with or {}).get("groups") or [])
            added = [g for g in groups if g.id not in had]
            merged = {**(live.shared_with or {}), **(request.shared_with or {}),
                      "groups": sorted(had | {g.id for g in groups})}
            if request.ends_at:
                merged["ends_at"] = int(request.ends_at)
            live.shared_with = merged
            live.sampling_rate_seconds = request.sampling_rate_seconds
            await db.commit()
            logger.info(f"Live session {live.id} of {current_user.id} now shared with {len(merged['groups'])} group(s)")
            if added:
                await _announce_live_share(db, current_user, live.id, added, request.ends_at, started=True)
            return {
                "success": True,
                "live_session_id": live.id,
                "message": "Live location sharing started",
                "sampling_rate": request.sampling_rate_seconds,
            }

        live_session_id = generate_session_id()

        shared_with = {**(request.shared_with or {}), "groups": [g.id for g in groups]}
        if request.ends_at:
            shared_with["ends_at"] = int(request.ends_at)

        live_session = LiveShareSession(
            id=live_session_id,
            tourist_id=current_user.id,
            sampling_rate_seconds=request.sampling_rate_seconds,
            shared_with=shared_with,
            status=SessionStatus.ACTIVE,
            start_ts=current_time
        )

        db.add(live_session)
        await db.commit()

        logger.info(f"Live session started for {current_user.id}: {live_session_id}")
        await _announce_live_share(db, current_user, live_session_id, groups, request.ends_at, started=True)
        
        return {
            "success": True,
            "live_session_id": live_session_id,
            "message": "Live location sharing started",
            "sampling_rate": request.sampling_rate_seconds
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to start live session: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to start live session: {str(e)}"
        )

@router.post("/live-session/{session_id}/stop")
async def stop_live_session(
    session_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Stop a live location sharing session
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Find the session
        result = await db.execute(
                        select(LiveShareSession).where(
                            and_( LiveShareSession.id == session_id,
            LiveShareSession.tourist_id == current_user.id,
            LiveShareSession.status == SessionStatus.ACTIVE
       )
            )

			)
        session = result.scalars().first()
        
        if not session:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Active live session not found"
            )
        
        # End the session
        session.status = SessionStatus.ENDED
        session.end_ts = current_time

        await db.commit()
        ended_groups = []
        gids = (session.shared_with or {}).get("groups") or []
        if gids:
            ended_groups = (await db.execute(select(TouristGroup).where(TouristGroup.id.in_(gids)))).scalars().all()
        await _announce_live_share(db, current_user, session_id, ended_groups, None, started=False)
        
        logger.info(f"Live session ended for {current_user.id}: {session_id}")
        
        return {
            "success": True,
            "message": "Live location sharing stopped",
            "duration_ms": current_time - session.start_ts
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to stop live session: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to stop live session: {str(e)}"
        )

@router.post("/{alert_id}/evidence", response_model=EvidenceResponse)
async def upload_evidence(
    alert_id: int,
    file: UploadFile = File(...),
    media_type: str = Form(...),
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Upload evidence (audio/video/image) for an alert
    """
    try:
        # Validate media type
        if media_type not in ['AUDIO', 'VIDEO', 'IMAGE']:
            raise HTTPException(
                status_code=status.HTTP_400_BAD_REQUEST,
                detail="Media type must be AUDIO, VIDEO, or IMAGE"
            )
        
        # Find the alert
        result = await db.execute(
                        select(Alert).where(
                            and_(Alert.id == alert_id,
            Alert.tourist_id == current_user.id
       )
             )

			)
        alert = result.scalars().first()
        
        if not alert:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Alert not found or you don't have permission"
            )
        
        # Validate file size (max 50MB)
        max_size = 50 * 1024 * 1024  # 50MB
        file_content = await file.read()
        
        if len(file_content) > max_size:
            raise HTTPException(
                status_code=status.HTTP_413_REQUEST_ENTITY_TOO_LARGE,
                detail="File too large. Maximum size is 50MB"
            )
        
        # Generate evidence ID and calculate hash
        evidence_id = generate_evidence_id()
        file_hash = calculate_file_hash(file_content)
        
        # Get file extension
        file_extension = os.path.splitext(file.filename)[1] if file.filename else ""
        
        # Save file securely
        try:
            storage_path = save_evidence_file(file_content, evidence_id, file_extension)
        except Exception as e:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail=f"Failed to save evidence file: {str(e)}"
            )
        
        # Create evidence record
        evidence = Evidence(
            id=evidence_id,
            alert_id=alert_id,
            media_type=MediaType(media_type),
            storage_path=storage_path,
            sha256_hash=file_hash,
            uploaded=True,
            file_size=len(file_content),
            created_at=int(time.time() * 1000)
        )
        
        # Log evidence hash on blockchain for immutability
        blockchain_tx = None
        try:
            blockchain = get_blockchain_manager()
            # Use a custom function or log as access event
            tx_result = await run_in_threadpool(
        blockchain.log_access,
                current_user.id,
                "system",
                f"evidence:{evidence_id}:{file_hash}"
            )
            blockchain_tx = tx_result['tx_hash']
            evidence.tx_hash = blockchain_tx
            
        except BlockchainError as e:
            logger.warning(f"Failed to log evidence on blockchain: {e}")
            # Continue without blockchain logging
        
        db.add(evidence)
        await db.commit()
        
        logger.info(f"Evidence uploaded for alert {alert_id}: {evidence_id}")
        
        return EvidenceResponse(
            success=True,
            evidence_id=evidence_id,
            sha256_hash=file_hash,
            onchain_tx_hash=blockchain_tx,
            message="Evidence uploaded and secured successfully"
        )
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Evidence upload failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to upload evidence: {str(e)}"
        )

@router.post("/{alert_id}/acknowledge")
async def acknowledge_alert(
    alert_id: int,
    request: AcknowledgeAlertRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Acknowledge or respond to an alert
    """
    try:
        current_time = int(time.time() * 1000)
        
        # Find the alert
        result = await db.execute(
                        select(Alert).where(
                            and_(Alert.id == alert_id,
            Alert.tourist_id == current_user.id
        )
            )

			)
        alert = result.scalars().first()
        
        if not alert:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Alert not found or you don't have permission"
            )
        
        # Update alert status
        old_status = alert.status.value
        alert.status = AlertStatus(request.status)
        
        if request.status == "ACKNOWLEDGED":
            alert.acknowledged_at = current_time
        elif request.status in ["RESOLVED", "FALSE_POSITIVE"]:
            alert.resolved_at = current_time
            
            # End live session if it exists
            if alert.live_session_id:
                result = await db.execute(
                        select(LiveShareSession).where(
                            and_(LiveShareSession.id == alert.live_session_id,
                    LiveShareSession.status == SessionStatus.ACTIVE
                )
                    )

			)
                live_session = result.scalars().first()
                
                if live_session:
                    live_session.status = SessionStatus.ENDED
                    live_session.end_ts = current_time
        
        # Add user feedback to extra data
        if request.user_feedback:
            extra_data = alert.extra_data or {}
            extra_data["user_feedback"] = request.user_feedback
            extra_data["feedback_timestamp"] = current_time
            alert.extra_data = extra_data
        
        await db.commit()
        
        logger.info(f"Alert {alert_id} status changed from {old_status} to {request.status}")
        
        return {
            "success": True,
            "message": f"Alert {request.status.lower()} successfully",
            "old_status": old_status,
            "new_status": request.status,
            "timestamp": current_time
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to acknowledge alert: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to acknowledge alert: {str(e)}"
        )

@router.get("/my-alerts")
async def get_my_alerts(
    limit: int = 50,
    offset: int = 0,
    status_filter: Optional[str] = None,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get current user's alerts
    """
    try:
        stmt = select(Alert).where(Alert.tourist_id == current_user.id)

        if status_filter:
            try:
                status_enum = AlertStatus(status_filter.upper())
                stmt = stmt.where(Alert.status == status_enum)
            except ValueError:
                raise HTTPException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    detail=f"Invalid status filter. Valid options: {[s.value for s in AlertStatus]}"
                )

        stmt = stmt.order_by(Alert.created_at.desc())

        
        count_stmt = select(func.count()).select_from(stmt.subquery())
        total_count = (await db.execute(count_stmt)).scalar_one()
        stmt = stmt.offset(offset).limit(limit)
        alerts = (await db.execute(stmt)).scalars().all()


        
        # Format response
        alert_list = []
        for alert in alerts:
            evidence_count = (
                await db.execute(
                    select(func.count(Evidence.id))
                    .where(Evidence.alert_id == alert.id)
                )
            ).scalar_one()

            live_session_active = (
                await db.execute(
                    select(1).where(
                        LiveShareSession.id == alert.live_session_id,
                        LiveShareSession.status == SessionStatus.ACTIVE
                    )
                )
            ).first() is not None

            alert_data = {
                "alert_id": alert.id,
                "type": alert.alert_type.value,
                "severity": alert.severity.value,
                "title": alert.title,
                "description": alert.description,
                "status": alert.status.value,
                "location": {
                    "latitude": float(alert.location_lat) if alert.location_lat else None,
                    "longitude": float(alert.location_lon) if alert.location_lon else None
                },
                "evidence_count": evidence_count,
                "live_session_active": live_session_active,
                "created_at": alert.created_at,
                "acknowledged_at": alert.acknowledged_at,
                "resolved_at": alert.resolved_at,
                "extra_data": alert.extra_data
            }
            
            alert_list.append(alert_data)
        
        return {
            "success": True,
            "total_count": total_count,
            "returned_count": len(alert_list),
            "alerts": alert_list
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to get user alerts: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get alerts: {str(e)}"
        )

@router.get("/authority/active")
async def get_active_authority_alerts_for_tourist(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Active authority alerts in force right now, used by tourist clients to reconcile cached danger zones."""
    current_time = int(time.time() * 1000)
    rows = (await db.execute(
        text(
            "SELECT id, title, city, severity, expires_at FROM authority_alerts "
            "WHERE (expires_at IS NULL OR expires_at > :current_time) "
            "ORDER BY created_at DESC LIMIT 200"
        ),
        {"current_time": current_time},
    )).fetchall()
    return {
        "success": True,
        "alerts": [
            {
                "alert_id": r[0],
                "title": r[1],
                "city": r[2],
                "severity": r[3],
                "expires_at": r[4],
            }
            for r in rows
        ],
    }


@router.get("/{alert_id}/evidence")
async def get_alert_evidence(
    alert_id: int,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get evidence files for an alert
    """
    try:
        # Verify alert belongs to user
        result = await db.execute(
        select(Alert).where(and_(Alert.id == alert_id, Alert.tourist_id == current_user.id))
        )
        alert = result.scalars().first()

        if not alert:
            raise HTTPException(status_code=status.HTTP_404_NOT_FOUND,
                                detail="Alert not found or you don't have permission")
        
        # Get evidence
        result = await db.execute(select(Evidence).where(Evidence.alert_id == alert_id))
        evidence_list = result.scalars().all()
        
        evidence_data = []
        for evidence in evidence_list:
            evidence_data.append({
                "evidence_id": evidence.id,
                "media_type": evidence.media_type.value,
                "file_size": evidence.file_size,
                "duration_seconds": evidence.duration_seconds,
                "sha256_hash": evidence.sha256_hash,
                "blockchain_tx": evidence.tx_hash,
                "created_at": evidence.created_at,
                "download_url": f"/api/evidence/{evidence.id}/download"
            })
        
        return {
            "success": True,
            "alert_id": alert_id,
            "evidence_count": len(evidence_data),
            "evidence": evidence_data
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to get alert evidence: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get evidence: {str(e)}"
        )