# server/routers/dashboard.py
"""
Dashboard-specific endpoints for Authority Command Center
Add this to your existing backend
"""
from fastapi import APIRouter, Depends, HTTPException, status, Query
from sqlalchemy.orm import Session
from sqlalchemy import func, and_, or_
from typing import Dict, Any, List, Optional
import time
import logging

from ..db import (
    Tourist, Alert, LocationSample, Entity, 
    HeatmapAggregate, AlertStatus, AlertType, AlertSeverity
)
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession
from ..routers.auth import verify_access_token
from ..dependencies import get_token_from_header

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/dashboard", tags=["Dashboard"])

def verify_authority(token: str = Depends(get_token_from_header)):
    """Verify that the user is an authority"""
    payload = verify_access_token(token)
    if payload.get("type") != "authority":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Authority access required"
        )
    return payload

@router.get("/overview")
async def get_dashboard_overview(
    auth: dict = Depends(verify_authority),
    db: AsyncSession = Depends(get_async_db)
):
    """Get high-level overview stats for dashboard"""
    try:
        current_time = int(time.time() * 1000)
        
        # Total tourists
        total_tourists = (
            await db.execute(select(func.count(Tourist.id)))
        ).scalar_one()

        
        # Active alerts by severity
        result = await db.execute(
                        select(
            Alert.severity, func.count(Alert.id)
        ).where(
            Alert.status == AlertStatus.ACTIVE
        ).group_by(Alert.severity)

			)
        active_alerts = result.all()
        
        alerts_by_severity = {
            "CRITICAL": 0,
            "HIGH": 0,
            "MEDIUM": 0,
            "LOW": 0
        }
        for severity, count in active_alerts:
            alerts_by_severity[severity.value] = count
        
        # SOS count
        sos_count = (
            await db.execute(
                select(func.count(Alert.id)).where(
                    Alert.alert_type == AlertType.SOS,
                    Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.ACKNOWLEDGED])
                )
            )
        ).scalar_one()

        
        # Recent activity (last hour)
        one_hour_ago = current_time - (3600 * 1000)
        recent_alerts = (
            await db.execute(
                select(func.count(Alert.id)).where(Alert.created_at >= one_hour_ago)
            )
        ).scalar_one()

        
        # Verified entities
        verified_entities = (
            await db.execute(
                select(func.count(Entity.id)).where(
                    Entity.verification_status == 'VERIFIED'
                )
            )
        ).scalar_one()

        
        
        return {
            "success": True,
            "overview": {
                "total_tourists": total_tourists,
                "active_sos": sos_count,
                "alerts_by_severity": alerts_by_severity,
                "recent_alerts_1h": recent_alerts,
                "verified_entities": verified_entities
            },
            "timestamp": current_time
        }
        
    except Exception as e:
        logger.error(f"Dashboard overview failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/desk")
async def desk_view(auth: dict = Depends(verify_authority), limit: int = Query(60, ge=1, le=300)):
    """The desk on autopilot: what Saarthi handled today, what needs a person, and its recent decisions."""
    from .. import desk
    return {"today": await desk.today(), "needs": await desk.needs_list(), "log": await desk.recent(limit)}


@router.get("/active-alerts")
async def get_active_alerts(
    auth: dict = Depends(verify_authority),
    severity: Optional[str] = None,
    alert_type: Optional[str] = None,
    limit: int = Query(50, ge=1, le=200),
    db: AsyncSession = Depends(get_async_db)
):
    """Get active alerts for dashboard"""
    try:
        stmt = select(Alert).where(
            Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.ACKNOWLEDGED])
        )

        if severity:
            stmt = stmt.where(Alert.severity == severity)
        if alert_type:
            stmt = stmt.where(Alert.alert_type == alert_type)

        stmt = stmt.order_by(
            Alert.severity.desc(),
            Alert.created_at.desc()
        ).limit(limit)

        alerts = (await db.execute(stmt)).scalars().all()

        
        result = []
        for alert in alerts:
            result.append({
                "alert_id": alert.id,
                "tourist_id": alert.tourist_id,
                "type": alert.alert_type.value,
                "severity": alert.severity.value,
                "status": alert.status.value,
                "title": alert.title,
                "description": alert.description,
                "location_lat": float(alert.location_lat) if alert.location_lat else None,
                "location_lon": float(alert.location_lon) if alert.location_lon else None,
                "created_at": alert.created_at,
                "live_session_id": alert.live_session_id,
                "assigned_unit": alert.assigned_unit
            })
        
        return {
            "success": True,
            "alerts": result,
            "total": len(result)
        }
        
    except Exception as e:
        logger.error(f"Get active alerts failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.post("/alerts/{alert_id}/dispatch")
async def dispatch_unit_to_alert(
    alert_id: int,
    unit_info: Dict[str, Any],
    auth: dict = Depends(verify_authority),
    db: AsyncSession = Depends(get_async_db)
):
    """Dispatch a unit to an alert"""
    try:
        result = await db.execute(
                        select(Alert).where(Alert.id == alert_id)

			)
        alert = result.scalars().first()
        if not alert:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Alert not found"
            )
        
        current_time = int(time.time() * 1000)
        
        alert.assigned_unit = unit_info.get("unit_name")
        alert.assigned_at = current_time
        alert.status = AlertStatus.ACKNOWLEDGED
        
        await db.commit()
        
        logger.info(f"Unit {unit_info.get('unit_name')} dispatched to alert {alert_id}")
        
        return {
            "success": True,
            "message": "Unit dispatched successfully",
            "alert_id": alert_id,
            "assigned_unit": alert.assigned_unit
        }
        
    except Exception as e:
        await db.rollback()
        logger.error(f"Dispatch failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )
@router.get("/alerts/{alert_id}")
async def get_alert_details(
    alert_id: int,
    auth: dict = Depends(verify_authority),
    db: AsyncSession = Depends(get_async_db)
):
    """Get detailed information about a specific alert"""
    try:
        result = await db.execute(
                        select(Alert).where(Alert.id == alert_id)

			)
        alert = result.scalars().first()
        
        if not alert:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Alert not found"
            )
        
        # Get tourist info (minimal)
        result = await db.execute(
                        select(Tourist).where(Tourist.id == alert.tourist_id)

			)
        tourist = result.scalars().first()
        
        # Get evidence count
        from ..db import Evidence
        evidence_count = (
            await db.execute(
                select(func.count(Evidence.id))
                .where(Evidence.alert_id == alert_id)
            )
        ).scalar_one()

        
        # Get live session info if exists
        live_session = None
        if alert.live_session_id:
            from ..db import LiveShareSession
            result = await db.execute(
                        select(LiveShareSession).where(
                LiveShareSession.id == alert.live_session_id
            )

			)
            session = result.scalars().first()
            if session:
                live_session = {
                    "session_id": session.id,
                    "status": session.status.value,
                    "start_ts": session.start_ts,
                    "end_ts": session.end_ts,
                    "shared_with": session.shared_with
                }
        
        return {
            "success": True,
            "alert": {
                "alert_id": alert.id,
                "tourist_id": alert.tourist_id,
                "type": alert.alert_type.value,
                "severity": alert.severity.value,
                "status": alert.status.value,
                "title": alert.title,
                "description": alert.description,
                "location_lat": float(alert.location_lat) if alert.location_lat else None,
                "location_lon": float(alert.location_lon) if alert.location_lon else None,
                "created_at": alert.created_at,
                "acknowledged_at": alert.acknowledged_at,
                "resolved_at": alert.resolved_at,
                "assigned_unit": alert.assigned_unit,
                "assigned_at": alert.assigned_at,
                "evidence_count": evidence_count,
                "live_session": live_session,
                "extra_data": alert.extra_data
            },
            "tourist_info": {
                "token_id": tourist.id if tourist else None,
                "status": tourist.status.value if tourist else None
            }
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get alert details failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )
@router.get("/heatmap-data")
async def get_heatmap_data(
    auth: dict = Depends(verify_authority),
    db: AsyncSession = Depends(get_async_db)
):
    """Get tourist density heatmap data"""
    try:
        # Get recent location samples (last hour)
        one_hour_ago = int((time.time() - 3600) * 1000)
        result = await db.execute(
                        select(
            LocationSample.lat,
            LocationSample.lon,
            func.count(LocationSample.id).label('count')
        ).where(
            LocationSample.timestamp >= one_hour_ago
        ).group_by(
            LocationSample.lat,
            LocationSample.lon
        )

			)
        locations = result.all()
        
        heatmap_points = [
            {
                "lat": float(loc.lat),
                "lng": float(loc.lon),
                "weight": loc.count
            }
            for loc in locations
        ]
        
        return {
            "success": True,
            "heatmap": heatmap_points,
            "total_points": len(heatmap_points)
        }
        
    except Exception as e:
        logger.error(f"Heatmap data failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

# Add to main.py:
