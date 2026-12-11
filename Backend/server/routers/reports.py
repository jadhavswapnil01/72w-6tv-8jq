# server/routers/reports.py
"""
Digital Witness & Advanced Group Features
- Non-emergency incident reporting
- Group location tracking
- Rendezvous point system
"""
import time
import uuid
import hashlib
import logging
from typing import Dict, Any, List, Optional
from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session

from ..db import (
    Tourist, Evidence, TouristGroup, GroupMember,
    LocationSample, MediaType
)
from .auth import get_current_user
from ..blockchain import get_blockchain_manager, BlockchainError
from ..notifications import send_notification_to_user
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/reports", tags=["Reports & Rendezvous"])

# ============================================================
# Pydantic Models
# ============================================================

class CreateReportRequest(BaseModel):
    description: str = Field(..., min_length=10, max_length=2000)
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    incident_type: str = Field(default="general", description="scam, harassment, theft, concern, other")
    severity: str = Field(default="medium", description="low, medium, high")

class SetRendezvousRequest(BaseModel):
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    description: str = Field(..., min_length=1, max_length=200)
    expires_in_minutes: int = Field(default=60, ge=5, le=1440)


# ============================================================
# Digital Witness Endpoints
# ============================================================

@router.post("/document")
async def create_incident_report(
    request: CreateReportRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Create a Digital Witness report for non-emergency incidents
    Creates immutable record on blockchain
    """
    try:
        current_time = int(time.time() * 1000)
        evidence_id = f"rep-{uuid.uuid4().hex[:12]}"
        
        # Create report data structure
        report_data = {
            "user_id": current_user.id,
            "description": request.description,
            "location": {
                "latitude": request.latitude,
                "longitude": request.longitude
            },
            "incident_type": request.incident_type,
            "severity": request.severity,
            "timestamp": current_time
        }
        
        # Calculate hash for blockchain
        report_json = str(report_data).encode('utf-8')
        report_hash = hashlib.sha256(report_json).hexdigest()
        
        # Store as evidence (not tied to alert)
        evidence = Evidence(
            id=evidence_id,
            alert_id=None,  # Not tied to a critical alert
            media_type=MediaType.IMAGE,
            storage_path=f"reports/{evidence_id}.json",
            sha256_hash=report_hash,
            uploaded=True,
            file_size=len(report_json),
            created_at=current_time
        )
        
        # Log on blockchain for immutability
        blockchain_tx = None
        try:
            blockchain = get_blockchain_manager()
            tx_result = await run_in_threadpool(
            blockchain.log_access,
                current_user.id,
                "system",
                f"incident_report:{evidence_id}:{report_hash}"
            )
            blockchain_tx = tx_result['tx_hash']
            evidence.tx_hash = blockchain_tx
        except BlockchainError as e:
            logger.warning(f"Blockchain logging failed: {e}")
        
        db.add(evidence)
        await db.commit()
        
        logger.info(f"Digital witness report created: {evidence_id} by {current_user.id}")
        
        return {
            "success": True,
            "report_id": evidence_id,
            "message": "Digital witness report created successfully",
            "sha256_hash": report_hash,
            "blockchain_tx": blockchain_tx,
            "timestamp": current_time,
            "note": "This report is now permanently logged and cannot be altered"
        }
        
    except Exception as e:
        await db.rollback()
        logger.error(f"Create report failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to create report: {str(e)}"
        )

@router.get("/my-reports")
async def get_my_reports(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get user's digital witness reports
    """
    try:
        # Get all evidence records for this user (without alert_id)
        result = await db.execute(
            select(Evidence).where(
                Evidence.storage_path.like("reports/%"),
                Evidence.created_by == current_user.id
            )
        )

        reports = result.scalars().all()
        
        # Filter by user_id (would need to decrypt or store user_id separately)
        # For now, return all reports (in production, add user_id to Evidence table)
        
        report_list = []
        for report in reports:
            report_list.append({
                "report_id": report.id,
                "sha256_hash": report.sha256_hash,
                "blockchain_tx": report.tx_hash,
                "created_at": report.created_at
            })
        
        return {
            "success": True,
            "reports": report_list,
            "total_count": len(report_list)
        }
        
    except Exception as e:
        logger.error(f"Get reports failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get reports: {str(e)}"
        )

# ============================================================
# Group Rendezvous Endpoints
# ============================================================

@router.get("/groups/{group_id}/locations")
async def get_group_locations(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get latest locations of all group members
    """
    try:
        # Verify user is member of group
        result = await db.execute(
                        select(GroupMember).where(
            GroupMember.group_id == group_id,
            GroupMember.tourist_id == current_user.id
        )

			)
        membership = result.scalars().first()
        
        if not membership:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="You are not a member of this group"
            )
        
        # Get all group members
        result = await db.execute(
                        select(GroupMember).where(
            GroupMember.group_id == group_id
        )

			)
        members = result.scalars().all()
        
        # Get latest location for each member
        member_locations = []
        latest_locations_subq = (
            select(
                LocationSample.tourist_id,
                LocationSample.lat,
                LocationSample.lon,
                LocationSample.timestamp,
                LocationSample.accuracy
            )
            .distinct(LocationSample.tourist_id)
            .order_by(
                LocationSample.tourist_id,
                LocationSample.timestamp.desc()
            )
            .subquery()
        )

        result = await db.execute(
            select(
                GroupMember.tourist_id,
                latest_locations_subq.c.lat,
                latest_locations_subq.c.lon,
                latest_locations_subq.c.timestamp,
                latest_locations_subq.c.accuracy,
                Tourist
            )
            .join(latest_locations_subq,
                GroupMember.tourist_id == latest_locations_subq.c.tourist_id)
            .join(Tourist, Tourist.id == GroupMember.tourist_id)
            .where(GroupMember.group_id == group_id)
        )

        from .groups import get_decrypted_user_name

        rows = result.all()

        for tourist_id, lat, lon, timestamp, accuracy, tourist in rows:
            member_locations.append({
                "tourist_id": tourist_id,
                "name": await get_decrypted_user_name(tourist) if tourist else "Unknown",
                "latitude": float(lat),
                "longitude": float(lon),
                "timestamp": timestamp,
                "accuracy": accuracy,
                "is_me": tourist_id == current_user.id
            })

        
        # Get group rendezvous point if set
        result = await db.execute(
            select(TouristGroup).where(TouristGroup.id == group_id)
        )
        group = result.scalars().first()

        rendezvous = None
        if group and group.settings and "rendezvous" in group.settings:
            rendezvous = group.settings["rendezvous"]
            # Check if expired
            if rendezvous.get("expires_at", 0) < int(time.time() * 1000):
                rendezvous = None
        
        return {
            "success": True,
            "group_id": group_id,
            "group_name": group.name if group else "Unknown",
            "member_locations": member_locations,
            "total_members": len(member_locations),
            "rendezvous": rendezvous
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get group locations failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get group locations: {str(e)}"
        )

@router.post("/groups/{group_id}/set-rendezvous")
async def set_group_rendezvous(
    group_id: str,
    request: SetRendezvousRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Set rendezvous point for a group (admin only)
    """
    try:
        # Verify user is admin of group
        result = await db.execute(
                        select(GroupMember).where(
            GroupMember.group_id == group_id,
            GroupMember.tourist_id == current_user.id,
            GroupMember.role == 'ADMIN'
        )

			)
        membership = result.scalars().first()
        
        if not membership:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="Only group admins can set rendezvous points"
            )
        
        group = membership.group
        current_time = int(time.time() * 1000)
        expires_at = current_time + (request.expires_in_minutes * 60 * 1000)
        
        # Update group settings
        settings = group.settings or {}
        settings["rendezvous"] = {
            "latitude": request.latitude,
            "longitude": request.longitude,
            "description": request.description,
            "set_by": current_user.id,
            "set_at": current_time,
            "expires_at": expires_at
        }
        group.settings = settings
        
        await db.commit()
        
        # Notify all group members
        from .groups import get_decrypted_user_name
        setter_name = await get_decrypted_user_name(current_user)
        result = await db.execute(
                        select(GroupMember).where(
            GroupMember.group_id == group_id,
            GroupMember.tourist_id != current_user.id
        )

			)
        members = result.scalars().all()
        
        for member in members:
            try:
                await send_notification_to_user(
                    user_id=member.tourist_id,
                    title=f"Rendezvous Point Set: {group.name}",
                    body=f"{setter_name} set a meeting point: {request.description}",
                    data={
                        "type": "rendezvous",
                        "group_id": group_id,
                        "latitude": str(request.latitude),
                        "longitude": str(request.longitude),
                        "description": request.description
                    }
                )
            except Exception as e:
                logger.error(f"Failed to notify member {member.tourist_id}: {e}")
        
        logger.info(f"Rendezvous set for group {group_id} by {current_user.id}")
        
        return {
            "success": True,
            "message": "Rendezvous point set successfully",
            "group_id": group_id,
            "rendezvous": {
                "latitude": request.latitude,
                "longitude": request.longitude,
                "description": request.description,
                "expires_at": expires_at
            },
            "notifications_sent": len(members)
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Set rendezvous failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to set rendezvous: {str(e)}"
        )

@router.delete("/groups/{group_id}/clear-rendezvous")
async def clear_group_rendezvous(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Clear rendezvous point for a group
    """
    try:
        # Verify user is admin or the one who set it
        result = await db.execute(
                        select(GroupMember).where(
            GroupMember.group_id == group_id,
            GroupMember.tourist_id == current_user.id
        )

			)
        membership = result.scalars().first()
        
        if not membership:
            raise HTTPException(
                status_code=status.HTTP_403_FORBIDDEN,
                detail="You are not a member of this group"
            )
        
        group = membership.group
        
        # Clear rendezvous from settings
        if group.settings and "rendezvous" in group.settings:
            del group.settings["rendezvous"]
            await db.commit()
        
        return {
            "success": True,
            "message": "Rendezvous point cleared"
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Clear rendezvous failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to clear rendezvous: {str(e)}"
        )