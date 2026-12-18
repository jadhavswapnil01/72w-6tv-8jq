# Backend/server/routers/authority_alerts.py
"""
Authority-created alerts and news management
Separate from automatic geofencing system
"""

import logging
import time
from typing import Optional, List
from datetime import datetime, timedelta
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field
from sqlalchemy import text
from sqlalchemy.orm import Session

from ..dependencies import get_token_from_header, verify_access_token
from ..geofencing.database import Geofence as PgGeofence, get_geofence_db

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/authority-alerts", tags=["Authority Alerts"])
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession
from ..redis_client import redis_pubsub, redis_cache, RedisPubSub
# ==========================================
# PYDANTIC MODELS
# ==========================================

class NewsAlertRequest(BaseModel):
    news_text: str = Field(..., min_length=10, max_length=1000, description="News headline or description")
    city: str = Field(..., min_length=1, max_length=100)
    category: Optional[str] = Field("news_alert", description="Alert category")
    source_url: Optional[str] = Field(None, max_length=500)

class ManualAlertRequest(BaseModel):
    title: str = Field(..., min_length=1, max_length=500)
    description: Optional[str] = Field(None, max_length=2000)
    city: str = Field(..., min_length=1, max_length=100)
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)
    radius: int = Field(100, ge=50, le=10000, description="Alert radius in meters")
    severity: str = Field("MEDIUM", pattern="^(LOW|MEDIUM|HIGH|CRITICAL)$")
    alert_type: str = Field("MANUAL", pattern="^(MANUAL|INCIDENT|WARNING|ADVISORY)$")
    expires_hours: int = Field(24, ge=1, le=720, description="Hours until expiry")
    affected_areas: Optional[List[str]] = Field(default_factory=list)

class AlertResponse(BaseModel):
    success: bool
    alert_id: int
    title: str
    severity: str
    city: str
    created_by: str
    expires_at: Optional[str]
    message: str
    
    
def normalize_city_name(city: str) -> str:
    """
    Normalize city name to lowercase and remove extra whitespace
    """
    if not city:
        return ""
    return city.strip().lower()

# ==========================================
# VERIFY AUTHORITY HELPER
# ==========================================

def verify_authority_access(token: str = Depends(get_token_from_header)):
    """Verify that user is an authority"""
    payload = verify_access_token(token)
    if payload.get("type") != "authority":
        raise HTTPException(
            status_code=status.HTTP_403_FORBIDDEN,
            detail="Authority access required"
        )
    return payload

# ==========================================
# API 1: SUBMIT NEWS FOR ANALYSIS
# ==========================================

@router.post("/submit-news", response_model=AlertResponse)
async def submit_news_alert(
    request: NewsAlertRequest,
    auth_payload: dict = Depends(verify_authority_access),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Submit a news item for AI analysis and automatic geofence creation
    
    - Rates severity and radius (rules, refined by the LLM router)
    - Creates geofence automatically
    - Stores as authority-verified alert
    """
    try:
        from ..geofencing.analyzer import geofence_analyzer
        
        current_time = int(datetime.now().timestamp() * 1000)
        authority_address = auth_payload.get("sub")
        authority_name = auth_payload.get("name", "Authority")
        
        # ✅ NORMALIZE CITY NAME
        city_normalized = normalize_city_name(request.city)
        
        # Analyze news using existing geofence analyzer
        severity_score, radius, reasoning = await geofence_analyzer.analyze(
            request.news_text,
            request.category,
            city_normalized
        )
        
        # Determine severity level
        if severity_score >= 0.8:
            severity = "CRITICAL"
        elif severity_score >= 0.6:
            severity = "HIGH"
        elif severity_score >= 0.4:
            severity = "MEDIUM"
        else:
            severity = "LOW"
        
        # Store in authority_alerts table
        query = text("""
            INSERT INTO authority_alerts 
            (title, description, city, alert_type, severity, severity_score,
             radius, lat, lng, created_by_address, created_by_name,
             source_url, ai_reasoning, created_at, expires_at)
            VALUES (:title, :description, :city, :alert_type, :severity, :severity_score,
                    :radius, :lat, :lng, :created_by_address, :created_by_name,
                    :source_url, :ai_reasoning, :created_at, :expires_at)
        """)
        
        expires_at = current_time + (48 * 3600 * 1000)  # 48 hours default
        
        # Use placeholder coordinates (will be geocoded or provided by frontend)
        lat = None
        lng = None
        
        result = await db.execute(query, {
            'title': f"News Alert: {request.news_text[:100]}",
            'description': reasoning,
            'city': city_normalized,  # ✅ NORMALIZED
            'alert_type': 'NEWS',
            'severity': severity,
            'severity_score': severity_score,
            'radius': radius,
            'lat': lat,
            'lng': lng,
            'created_by_address': authority_address,
            'created_by_name': authority_name,
            'source_url': request.source_url,
            'ai_reasoning': reasoning,
            'created_at': current_time,
            'expires_at': expires_at
        })
        
        await db.commit()
        alert_id = result.lastrowid
        
        # ✅ IMPROVED POSTGRESQL SYNC
        try:
            # Use placeholder coordinates (ideally geocode city name)
            geo_lat = 18.5204  # Default to Pune center
            geo_lng = 73.8567
            
            with get_geofence_db() as pg_db:
                new_geofence = PgGeofence(
                    title=f"Authority Alert: {request.news_text[:50]}...",
                    description=reasoning,
                    lat=geo_lat, 
                    lng=geo_lng, 
                    radius=radius,
                    severity_score=severity_score,
                    risk_level=severity,
                    category="authority_news",
                    source="authority_dashboard",
                    city=city_normalized,  # ✅ NORMALIZED
                    reasoning=reasoning,
                    geometry=f"POINT({geo_lng} {geo_lat})",
                    created_at=datetime.utcnow(),
                    expires_at=datetime.utcnow() + timedelta(hours=48)
                )
                pg_db.add(new_geofence)
                pg_db.commit()
                logger.info(f"✅ Synced Authority Alert {alert_id} to Geofence DB (city: {city_normalized})")
        except Exception as e:
            logger.error(f"Failed to sync to Geofence DB: {e}")
            # Don't fail the request, just log error
        
        logger.info(f"✅ News alert created by {authority_name}: {request.news_text[:50]} (city: {city_normalized})")
        try:
            await redis_cache.invalidate_geofences(city_normalized)
            await redis_cache.invalidate_active_geofences()
            
            await redis_pubsub.publish(
                RedisPubSub.CHANNEL_DASHBOARD,
                {
                    "event": "authority_alert_created",
                    "data": {
                        "alert_id": alert_id,
                        "title": f"News Alert: {request.news_text[:100]}",
                        "city": city_normalized,
                        "severity": severity,
                        "alert_type": "NEWS",
                        "created_by": authority_name,
                        "created_at": current_time
                    }
                }
            )
            logger.info(f"📡 Published authority news alert to SSE")
        except Exception as e:
            logger.error(f"Failed to publish alert: {e}")
        return AlertResponse(
            success=True,
            alert_id=alert_id,
            title=f"News Alert: {request.news_text[:100]}",
            severity=severity,
            city=city_normalized,  # ✅ NORMALIZED
            created_by=authority_name,
            expires_at=datetime.fromtimestamp(expires_at / 1000).isoformat(),
            message=f"News alert created with {severity} severity (AI score: {severity_score:.2f})"
        )
        
    except Exception as e:
        await db.rollback()
        logger.error(f"News alert creation failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to create news alert: {str(e)}"
        )

# ==========================================
# API 2: CREATE MANUAL ALERT
# ==========================================

@router.post("/create-manual", response_model=AlertResponse)
async def create_manual_alert(
    request: ManualAlertRequest,
    auth_payload: dict = Depends(verify_authority_access),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Create a manual alert with full details
    
    - No AI analysis
    - Direct input of location, severity, radius
    - Useful for verified incidents
    """
    try:
        current_time = int(datetime.now().timestamp() * 1000)
        authority_address = auth_payload.get("sub")
        authority_name = auth_payload.get("name", "Authority")
        
        # ✅ NORMALIZE CITY NAME
        city_normalized = normalize_city_name(request.city)
        
        expires_at = current_time + (request.expires_hours * 3600 * 1000)
        
        query = text("""
            INSERT INTO authority_alerts 
            (title, description, city, alert_type, severity, radius,
             lat, lng, created_by_address, created_by_name,
             affected_areas, created_at, expires_at)
            VALUES (:title, :description, :city, :alert_type, :severity, :radius,
                    :lat, :lng, :created_by_address, :created_by_name,
                    :affected_areas, :created_at, :expires_at)
        """)
        
        result = await db.execute(query, {
            'title': request.title,
            'description': request.description,
            'city': city_normalized,  # ✅ NORMALIZED
            'alert_type': request.alert_type,
            'severity': request.severity,
            'radius': request.radius,
            'lat': request.lat,
            'lng': request.lng,
            'created_by_address': authority_address,
            'created_by_name': authority_name,
            'affected_areas': ','.join(request.affected_areas) if request.affected_areas else None,
            'created_at': current_time,
            'expires_at': expires_at
        })
        
        await db.commit()
        alert_id = result.lastrowid
        
        # ✅ IMPROVED POSTGRESQL SYNC WITH LOCATION
        try:
            with get_geofence_db() as pg_db:
                # Convert severity to score
                severity_score_map = {'CRITICAL': 0.9, 'HIGH': 0.7, 'MEDIUM': 0.5, 'LOW': 0.2}
                severity_score = severity_score_map.get(request.severity, 0.5)
                
                new_geofence = PgGeofence(
                    title=request.title,
                    description=request.description,
                    lat=request.lat,
                    lng=request.lng,
                    radius=request.radius,
                    severity_score=severity_score,
                    risk_level=request.severity,
                    category="authority_manual",
                    source="authority_dashboard",
                    city=city_normalized,  # ✅ NORMALIZED
                    reasoning="Manually created by authority",
                    geometry=f"POINT({request.lng} {request.lat})",
                    created_at=datetime.utcnow(),
                    expires_at=datetime.utcnow() + timedelta(hours=request.expires_hours)
                )
                pg_db.add(new_geofence)
                pg_db.commit()
                logger.info(f"✅ Synced Manual Alert {alert_id} to Geofence DB (city: {city_normalized})")
        except Exception as e:
            logger.error(f"Failed to sync to Geofence DB: {e}")
        
        logger.info(f"✅ Manual alert created by {authority_name}: {request.title} (city: {city_normalized})")
        try:
            await redis_cache.invalidate_geofences(city_normalized)
            await redis_cache.invalidate_active_geofences()
            
            await redis_pubsub.publish(
                RedisPubSub.CHANNEL_DASHBOARD,
                {
                    "event": "authority_alert_created",
                    "data": {
                        "alert_id": alert_id,
                        "title": request.title,
                        "city": city_normalized,
                        "severity": request.severity,
                        "alert_type": request.alert_type,
                        "lat": request.lat,
                        "lng": request.lng,
                        "radius": request.radius,
                        "created_by": authority_name,
                        "created_at": current_time
                    }
                }
            )
            logger.info(f"📡 Published authority manual alert to SSE")
        except Exception as e:
            logger.error(f"Failed to publish alert: {e}")
        return AlertResponse(
            success=True,
            alert_id=alert_id,
            title=request.title,
            severity=request.severity,
            city=city_normalized,  # ✅ NORMALIZED
            created_by=authority_name,
            expires_at=datetime.fromtimestamp(expires_at / 1000).isoformat(),
            message="Manual alert created successfully"
        )
        
    except Exception as e:
        await db.rollback()
        logger.error(f"Manual alert creation failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to create manual alert: {str(e)}"
        )

# ==========================================
# API 3: GET ALERTS BY CITY
# ==========================================

@router.get("/by-city/{city}")
async def get_alerts_by_city(
    city: str,
    include_expired: bool = False,
    limit: int = 50,
    auth_payload: dict = Depends(verify_authority_access),
    db: AsyncSession = Depends(get_async_db)
):
    """Get all authority alerts for a specific city"""
    try:
        # ✅ NORMALIZE CITY NAME
        city_normalized = normalize_city_name(city)
        
        current_time = int(datetime.now().timestamp() * 1000)
        
        if include_expired:
            query = text("""
                SELECT * FROM authority_alerts 
                WHERE LOWER(city) = :city
                ORDER BY created_at DESC
                LIMIT :limit
            """)
        else:
            query = text("""
                SELECT * FROM authority_alerts 
                WHERE LOWER(city) = :city
                  AND (expires_at IS NULL OR expires_at > :current_time)
                ORDER BY created_at DESC
                LIMIT :limit
            """)
        
        result = (await db.execute(query, {
            'city': city_normalized,  # ✅ NORMALIZED
            'current_time': current_time,
            'limit': limit
        })).fetchall()
        
        alerts = []
        for row in result:
            alerts.append({
                'alert_id': row[0],
                'title': row[1],
                'description': row[2],
                'city': row[3],
                'alert_type': row[4],
                'severity': row[5],
                'severity_score': row[6],
                'radius': row[7],
                'lat': float(row[8]) if row[8] else None,
                'lng': float(row[9]) if row[9] else None,
                'created_by': row[11],
                'created_at': row[14],
                'expires_at': row[15]
            })
        
        return {
            'success': True,
            'city': city_normalized,  # ✅ NORMALIZED
            'total': len(alerts),
            'alerts': alerts
        }
        
    except Exception as e:
        logger.error(f"Failed to fetch alerts for {city}: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

# ==========================================
# API 4: GET ALL ACTIVE ALERTS
# ==========================================

@router.get("/active")
async def get_active_alerts(
    cities: Optional[str] = None,  # Comma-separated
    severity: Optional[str] = None,
    limit: int = 100,
    auth_payload: dict = Depends(verify_authority_access),
    db: AsyncSession = Depends(get_async_db)
):
    """Get all active authority alerts with filtering"""
    try:
        current_time = int(datetime.now().timestamp() * 1000)
        
        base_query = """
            SELECT * FROM authority_alerts 
            WHERE (expires_at IS NULL OR expires_at > :current_time)
        """
        
        params = {'current_time': current_time}
        
        if cities:
            city_list = [c.strip().lower() for c in cities.split(',')]
            placeholders = ','.join([f':city{i}' for i in range(len(city_list))])
            base_query += f" AND LOWER(city) IN ({placeholders})"
            for i, city in enumerate(city_list):
                params[f'city{i}'] = city
        
        if severity:
            base_query += " AND severity = :severity"
            params['severity'] = severity.upper()
        
        base_query += " ORDER BY created_at DESC LIMIT :limit"
        params['limit'] = limit
        
        result = (await db.execute(text(base_query), params)).fetchall()
        
        alerts = []
        for row in result:
            alerts.append({
                'alert_id': row[0],
                'title': row[1],
                'description': row[2],
                'city': row[3],
                'alert_type': row[4],
                'severity': row[5],
                'severity_score': row[6],
                'radius': row[7],
                'lat': float(row[8]) if row[8] else None,
                'lng': float(row[9]) if row[9] else None,
                'created_by': row[11],
                'created_at': row[14],
                'expires_at': row[15],
                'ai_reasoning': row[13]
            })
        
        return {
            'success': True,
            'total': len(alerts),
            'alerts': alerts
        }
        
    except Exception as e:
        logger.error(f"Failed to fetch active alerts: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

# ==========================================
# API 5: DELETE ALERT
# ==========================================

@router.delete("/{alert_id}")
async def delete_alert(
    alert_id: int,
    auth_payload: dict = Depends(verify_authority_access),
    db: AsyncSession = Depends(get_async_db)
):
    """Delete an authority alert"""
    try:
        query = text("DELETE FROM authority_alerts WHERE id = :alert_id")
        result = await db.execute(query, {'alert_id': alert_id})
        await db.commit()
        
        if result.rowcount == 0:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Alert not found"
            )
        try:
            await redis_cache.invalidate_active_geofences()
            
            await redis_pubsub.publish(
                RedisPubSub.CHANNEL_DASHBOARD,
                {
                    "event": "authority_alert_deleted",
                    "data": {
                        "alert_id": alert_id,
                        "deleted_at": int(time.time() * 1000)
                    }
                }
            )
            logger.info(f"📡 Published alert deletion to SSE")
        except Exception as e:
            logger.error(f"Failed to publish deletion: {e}")
        return {'success': True, 'message': 'Alert deleted successfully'}
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to delete alert {alert_id}: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )