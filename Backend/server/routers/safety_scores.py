# Backend/server/routers/safety_scores.py
# UPDATED VERSION - Now calculates Health Score + Geofence-based Safety Score

import asyncio
import logging
import math
from typing import Optional
from fastapi import APIRouter, Depends, HTTPException, status, Query
from pydantic import BaseModel, Field
from sqlalchemy.orm import Session
from sqlalchemy import or_
from datetime import datetime

from ..db import get_db, Tourist
from .auth import get_current_user
from ..utils.safety_calculator import safety_calculator
from ..medical.health_profile_extractor import health_profile_extractor
from ..geofencing.database import Geofence, get_geofence_db
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession
from ..async_db import get_async_geofence_db
from server.redis_client import redis_cache
from ..intel import score as score_v2


logger = logging.getLogger(__name__)
router = APIRouter(prefix="/safety-scores", tags=["Safety Scores"])

# Pydantic Models

def _zone_reason(gf: dict) -> str:
    """A reason people read: "Medium risk zone: land slide (20 m away)". The analyzer's own notes
    (model fallbacks, reasoning) stay out of it."""
    import re
    level = str(gf.get("risk_level") or "").strip().capitalize() or "Reported"
    title = re.sub(r"^\s*analy[sz]ed\s*:\s*", "", str(gf.get("title") or ""), flags=re.I)
    title = re.sub(r"\s+", " ", title).strip() or "reported incident"
    if len(title) > 60:
        title = title[:57].rstrip() + "…"
    try:
        d = float(gf.get("distance_m"))
        away = f" ({max(10, round(d / 10) * 10)} m away)" if d < 1000 else f" ({d / 1000:.1f} km away)"
    except (TypeError, ValueError):
        away = ""
    return f"{level} risk zone: {title}{away}"

class SafetyScoreRequest(BaseModel):
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)

class HealthScoreResponse(BaseModel):
    success: bool
    location: dict
    health_score: int  # Renamed from safety_score
    category: str
    emoji: str
    environmental_data: dict
    health_factors: dict
    recommendations: list
    has_health_profile: bool
    reasons: list  # NEW: Why health score is this value

class CombinedSafetyScoreResponse(BaseModel):
    success: bool
    location: dict
    
    # Health Component
    health_score: int
    health_reasons: list
    
    # Geofence Component
    in_geofence: bool
    geofence_severity: float
    affected_geofences: list
    geofence_reasons: list
    
    # Combined Safety Score
    safety_score: int
    safety_category: str
    safety_emoji: str
    calculation_breakdown: dict
    overall_recommendations: list

    # v2: weather now, the next six hours, and the zones (v2) around the point
    weather_reasons: list = []
    later: Optional[str] = None
    outlook: list = []
    zones: list = []
    watch_later: list = []
    environment: dict = {}

# ==========================================
# HELPER FUNCTIONS
# ==========================================

def haversine_distance(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate distance in km using Haversine formula"""
    R = 6371  # Earth radius in km
    dlat = math.radians(lat2 - lat1)
    dlon = math.radians(lon2 - lon1)
    a = (math.sin(dlat/2)**2 + 
         math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * 
         math.sin(dlon/2)**2)
    c = 2 * math.asin(math.sqrt(a))
    return R * c

async def check_geofence_location(
    lat: float,
    lon: float,
    geofence_db: AsyncSession
):
    """
    Check active geofences (Redis cached) and return
    (max_severity, affected_list).
    """
    try:
        # 1️⃣ Try Redis first (GLOBAL active geofences)
        geofences = await redis_cache.get("geofences:active")

        if not geofences:
            result = await geofence_db.execute(
                select(Geofence).where(
                    or_(
                        Geofence.expires_at.is_(None),
                        Geofence.expires_at > datetime.utcnow()
                    )
                )
            )

            geofences = [g.to_dict() for g in result.scalars().all()]

            # Cache for 5 minutes
            await redis_cache.set(
                "geofences:active",
                geofences,
                ttl=300
            )

        affected = []
        max_severity = 0.0

        for gf in geofences:
            distance_km = haversine_distance(
                lat, lon,
                gf["lat"], gf["lng"]
            )
            distance_m = distance_km * 1000

            if distance_m <= gf["radius"]:
                affected.append({
                    "id": gf["id"],
                    "title": gf["title"],
                    "severity": gf["severity_score"],
                    "risk_level": gf["risk_level"],
                    "distance_m": round(distance_m, 1),
                    "radius": gf["radius"],
                    "reasoning": gf.get("reasoning"),
                    "city": gf.get("city")
                })

                max_severity = max(max_severity, gf["severity_score"])

        return max_severity, affected

    except Exception:
        logger.exception("Geofence check failed")
        raise


async def _environment(lat: float, lon: float) -> dict:
    """Weather, air and altitude at a point, from the 30-minute cache or the providers."""
    lat_r = round(lat, 3)
    lon_r = round(lon, 3)
    cached_env = await redis_cache.get_weather(lat_r, lon_r)
    if cached_env and "weather" in cached_env:
        return cached_env
    weather, air_quality, (altitude, o2) = await asyncio.gather(
        safety_calculator.get_weather_data(lat, lon),
        safety_calculator.get_air_quality(lat, lon),
        safety_calculator.get_altitude_o2(lat, lon),
    )
    env_data = {"weather": weather, "air_quality": air_quality, "altitude": altitude, "O2": o2}
    await redis_cache.cache_weather(lat_r, lon_r, env_data, ttl=1800)
    return env_data


async def calculate_health_score_with_reasons(lat: float, lon: float, health_profile: dict):
    env_data = await _environment(lat, lon)

    location_data = {
        **env_data["weather"],
        **env_data["air_quality"],
        "altitude": env_data["altitude"],
        "O2": env_data["O2"],
        **health_profile
    }

    health_score = safety_calculator._calculate_health_score_revised(location_data)

    # Plain lines, no symbols. Weather (heat, cold, storms) is the v2 weather part, not health.
    reasons = []

    aqi = location_data.get('AQI', 50)             # EPA scale, what the formula used
    local = location_data.get("aqi_local")         # what people know (India: CPCB)
    shown = f"AQI {round(local)}" if local is not None else f"AQI {round(aqi)}"
    category = location_data.get("aqi_category")
    if aqi > 100:
        if category:
            reasons.append(f"{category[:1].upper()}{category[1:]} ({shown})")
        elif aqi > 150:
            reasons.append(f"Poor air quality ({shown}) lowers the score")
        else:
            reasons.append(f"Moderate air quality ({shown})")

    respiratory = health_profile.get('asthma_severity', 0) + health_profile.get('copd', 0)
    if respiratory >= 2:
        reasons.append("Respiratory conditions: air matters more for you")

    cardiovascular = health_profile.get('heart_disease', 0) + health_profile.get('hypertension', 0)
    if cardiovascular >= 2:
        reasons.append("Heart conditions: take climbs and heat slowly")

    altitude = location_data.get('altitude', 0)
    if altitude > 2000:
        reasons.append(f"High altitude ({altitude:.0f} m): less oxygen, take it slow")

    smoking = health_profile.get('smoking_status', 0)
    if smoking > 1 and aqi > 100:
        reasons.append("Smoking with polluted air adds to the health risk")

    fitness = health_profile.get('fitness_level', 3)
    if fitness >= 4 and len(reasons) == 0:
        reasons.append("Good fitness level keeps the health score up")

    if not reasons:
        reasons.append("Good air and health conditions here")

    return health_score, reasons

def calculate_combined_safety_score(health_score: int, geofence_severity: float) -> tuple:
    """
    Calculate combined safety score using weighted formula:
    Safety Score = 100 - [0.4 × (100 - Health)] - [0.6 × Severity%]
    
    Returns:
        tuple: (safety_score, breakdown_dict)
    """
    health_deficit = 100 - health_score
    severity_percent = (
    geofence_severity * 100
    if geofence_severity <= 1
    else geofence_severity
)

    
    health_deduction = 0.4 * health_deficit
    geofence_deduction = 0.6 * severity_percent
    
    safety_score = 100 - health_deduction - geofence_deduction
    safety_score = int(max(0, min(100, safety_score)))
    
    breakdown = {
        "formula": "100 - [0.4 × (100 - Health)] - [0.6 × Severity%]",
        "health_score": health_score,
        "health_deficit": round(health_deficit, 1),
        "health_weight": "40%",
        "health_deduction": round(health_deduction, 1),
        "geofence_severity_percent": round(severity_percent, 1),
        "geofence_weight": "60%",
        "geofence_deduction": round(geofence_deduction, 1),
        "final_safety_score": safety_score
    }
    
    return safety_score, breakdown

def get_safety_category(score: int) -> tuple:
    """Return safety category and emoji"""
    if score >= 95:
        return "Excellent", ""
    elif score >= 85:
        return "Good", ""
    elif score >= 70:
        return "Moderate", ""
    elif score >= 50:
        return "Poor", ""
    else:
        return "Critical", ""

# ==========================================
# API ENDPOINTS
# ==========================================

@router.post("/health-score", response_model=HealthScoreResponse)
async def calculate_health_score_only(
    request: SafetyScoreRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Calculate HEALTH SCORE ONLY (environmental + personal health factors)
    
    - Based on air quality, weather, altitude, personal health profile
    - Does NOT include geofence severity
    - Returns score 0-100
    """
    try:
        # Get health profile
        health_profile = await health_profile_extractor.get_health_profile_async(
            current_user.id, db
        )

        has_profile = bool(health_profile)
        
        if not has_profile:
            logger.info(f"No health profile for {current_user.id}, using default")
            health_profile = health_profile or health_profile_extractor._get_default_profile()
        
        # Calculate health score with reasons
        health_score, reasons = await calculate_health_score_with_reasons(
            request.latitude,
            request.longitude,
            health_profile
        )
        
        # Get environmental data for response
        result = await safety_calculator.calculate_safety_score(
            lat=request.latitude,
            lon=request.longitude,
            health_profile=health_profile
        )
        
        category, emoji = get_safety_category(health_score)
        
        recommendations = _generate_recommendations(
            health_score,
            result["environmental_data"],
            health_profile,
            has_profile
        )
        
        return HealthScoreResponse(
            success=True,
            location={
                "latitude": request.latitude,
                "longitude": request.longitude
            },
            health_score=health_score,
            category=category,
            emoji=emoji,
            environmental_data=result["environmental_data"],
            health_factors=result["health_factors"],
            recommendations=recommendations,
            has_health_profile=has_profile,
            reasons=reasons
        )
        
    except Exception as e:
        logger.error(f"Health score calculation failed: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to calculate health score: {str(e)}"
        )

@router.post("/calculate", response_model=CombinedSafetyScoreResponse)
async def calculate_combined_safety_score_endpoint(
    request: SafetyScoreRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
    geofence_db: AsyncSession = Depends(get_async_geofence_db)   # NEW - geofence Postgres session
):
    """
    Calculate COMBINED SAFETY SCORE (Health + Geofence)
    
    Formula: Safety = 100 - [0.4 × (100 - Health)] - [0.6 × Severity%]
    
    - 40% weight on health factors
    - 60% weight on geofence severity
    - Checks if user is inside any dangerous zones
    - Returns comprehensive breakdown with reasons
    """
    try:
        # Step 1: Calculate health score
        health_profile = await health_profile_extractor.get_health_profile_async(
            current_user.id, db
        )

        if not health_profile:
            health_profile = health_profile_extractor._get_default_profile()
        
        health_score, health_reasons = await calculate_health_score_with_reasons(
            request.latitude,
            request.longitude,
            health_profile
        )
        
        # Step 2: zones. The older circles (authority and legacy zones) and the v2 zones with their level now.
        geofence_severity, affected_geofences = await check_geofence_location(
            request.latitude,
            request.longitude,
            geofence_db
        )
        env = await _environment(request.latitude, request.longitude)
        weather = env.get("weather") or {}
        v2 = await score_v2.assess(request.latitude, request.longitude, health_score, weather,
                                   legacy_severity=geofence_severity)

        in_geofence = bool(affected_geofences) or any(z["inside"] for z in v2["zones"])
        geofence_reasons = list(v2["zone_lines"])
        for gf in affected_geofences:
            if len(geofence_reasons) >= 3:
                break
            geofence_reasons.append(_zone_reason(gf))
        if not geofence_reasons:
            geofence_reasons.append("No active danger zones near you")

        # Step 3: the score (weather now included)
        safety_score = v2["score"]
        _, breakdown = calculate_combined_safety_score(health_score, v2["severity"])
        breakdown.update({
            "formula": "100 - [0.4 x (100 - Health)] - [0.6 x Severity%] - Weather",
            "weather_deduction": v2["weather_points"],
            "final_safety_score": safety_score,
        })
        safety_category, safety_emoji = get_safety_category(safety_score)

        # Step 4: what to do, short
        overall_recommendations = list(v2["advice"])
        if affected_geofences:
            highest_risk = max(affected_geofences, key=lambda x: x['severity'])
            if highest_risk['risk_level'] == 'CRITICAL':
                overall_recommendations.append("Leave this area now")
            elif highest_risk['risk_level'] in ('HIGH', 'MEDIUM'):
                overall_recommendations.append("Stay alert here and keep to busy roads")
        aq = env.get("air_quality") or {}
        sensitive = (health_profile.get('asthma_severity', 0) + health_profile.get('copd', 0)
                     + health_profile.get('bronchitis', 0)) > 0
        if aq.get("AQI", 0) > 100:
            tip = (aq.get("aqi_sensitive_advice") if sensitive else aq.get("aqi_advice")) or ""
            tip = score_v2._first_sentence(tip) if tip else ("Wear a mask outdoors" if aq.get("AQI", 0) > 150 else None)
            if tip:
                overall_recommendations.append(tip)
        if health_score < 70 and in_geofence:
            overall_recommendations.append("Your health makes this place riskier for you: keep your medicines close")
        if not overall_recommendations:
            overall_recommendations.append("This place looks safe for you right now")

        environment = {
            "temp_c": round(weather["temperature"] - 273.15, 1) if weather.get("temperature") else None,
            "feels_c": weather.get("feels_c"), "conditions": weather.get("text"), "icon": weather.get("icon"),
            "rain_pct": weather.get("rain_pct"), "aqi": aq.get("aqi_local"), "aqi_index": aq.get("aqi_index"),
            "aqi_category": aq.get("aqi_category"), "altitude_m": env.get("altitude"),
            "source": {"weather": weather.get("source"), "air": aq.get("source")},
        }

        logger.info(f"Combined safety score: {safety_score} (Health: {health_score}, zones: {v2['severity']*100:.0f}%, "
                    f"weather -{v2['weather_points']})")

        return CombinedSafetyScoreResponse(
            success=True,
            location={
                "latitude": request.latitude,
                "longitude": request.longitude
            },
            health_score=health_score,
            health_reasons=health_reasons,
            in_geofence=in_geofence,
            geofence_severity=v2["severity"],
            affected_geofences=affected_geofences,
            geofence_reasons=geofence_reasons,
            safety_score=safety_score,
            safety_category=safety_category,
            safety_emoji=safety_emoji,
            calculation_breakdown=breakdown,
            overall_recommendations=overall_recommendations[:4],
            weather_reasons=v2["weather_lines"],
            later=v2["later"],
            outlook=v2["outlook"],
            zones=v2["zones"],
            watch_later=v2["watch_later"],
            environment=environment,
        )

    except Exception as e:
        logger.error(f"Combined safety score calculation failed: {e}", exc_info=True)
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to calculate safety score: {str(e)}"
        )

# Keep existing endpoints (get_my_health_profile, batch, etc.) unchanged
@router.get("/my-health-profile")
async def get_my_health_profile(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Get current user's health profile used for calculations"""
    try:
        profile = await health_profile_extractor.get_health_profile_async(
            current_user.id, db
        )

        
        if not profile:
            return {
                "success": False,
                "has_profile": False,
                "message": "No health profile found. Upload a medical document to create one.",
                "default_profile_used": True
            }
        
        return {
            "success": True,
            "has_profile": True,
            "health_profile": profile,
            "note": "This profile is used for health score calculation"
        }
        
    except Exception as e:
        logger.error(f"Get health profile failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

# Helper function (keep existing)
def _generate_recommendations(
    score: int,
    env_data: dict,
    health_profile: dict,
    has_profile: bool
) -> list:
    """Generate personalized safety recommendations"""
    recommendations = []
    
    if not has_profile:
        recommendations.append({
            "priority": "high",
            "category": "health_profile",
            "message": "Upload medical documents to get personalized health scores"
        })
    
    aqi = env_data.get("AQI", 50)
    if aqi > 150:
        recommendations.append({
            "priority": "critical",
            "category": "air_quality",
            "message": "Air quality is unhealthy. Wear a mask outdoors."
        })
    elif aqi > 100:
        recommendations.append({
            "priority": "medium",
            "category": "air_quality",
            "message": "Air quality is moderate. Limit outdoor activities if you have respiratory conditions."
        })
    
    if health_profile.get('asthma_severity', 0) >= 2 or health_profile.get('copd', 0) >= 1:
        if aqi > 100:
            recommendations.append({
                "priority": "high",
                "category": "respiratory_health",
                "message": "Carry your inhaler. Air quality may trigger symptoms."
            })
    
    altitude = env_data.get("altitude_m", 0)
    if altitude > 2000:
        recommendations.append({
            "priority": "medium",
            "category": "altitude",
            "message": f"High altitude ({int(altitude)}m). Take it slow and stay hydrated."
        })
    
    temp_c = env_data.get("temperature_celsius", 25)
    if temp_c > 35:
        recommendations.append({
            "priority": "medium",
            "category": "temperature",
            "message": "High temperature. Stay hydrated and avoid prolonged sun exposure."
        })
    elif temp_c < 10:
        recommendations.append({
            "priority": "low",
            "category": "temperature",
            "message": "Cold weather. Dress warmly, especially if you have respiratory conditions."
        })
    
    if score < 70:
        recommendations.append({
            "priority": "high",
            "category": "overall_health",
            "message": "Consider alternative locations or take extra precautions."
        })
    elif score >= 90:
        recommendations.append({
            "priority": "low",
            "category": "overall_health",
            "message": "Excellent conditions for your health profile!"
        })
    
    return recommendations