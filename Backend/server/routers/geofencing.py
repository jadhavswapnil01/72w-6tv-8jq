# server/routers/geofencing.py
"""
Geofencing API endpoints
"""

import logging
from typing import List, Optional
from datetime import datetime, timedelta
from fastapi import APIRouter, Depends, HTTPException, status, BackgroundTasks
from pydantic import BaseModel, Field
from sqlalchemy import text, or_

from server.db import Tourist
from server.routers.auth import get_current_user
from server.geofencing.database import Geofence, ScraperConfig
from server.async_db import get_async_geofence_db
from sqlalchemy import select, or_
from sqlalchemy.ext.asyncio import AsyncSession
from server.geofencing.analyzer import geofence_analyzer
from server.geofencing.scraper import news_scraper
from ..dependencies import get_token_from_header
from ..redis_client import RedisPubSub, redis_pubsub, redis_cache
logger = logging.getLogger(__name__)
router = APIRouter(prefix="/geofencing", tags=["Geofencing"])

# ==========================================
# PYDANTIC MODELS
# ==========================================

class AnalyzeNewsRequest(BaseModel):
    news_text: str = Field(..., min_length=10, max_length=1000)
    city: Optional[str] = Field(None, description="City where incident occurred")
    category: Optional[str] = Field("news_alert", description="Category of incident")
    lat: Optional[float] = Field(None, ge=-90, le=90, description="Optional manual latitude override")
    lng: Optional[float] = Field(None, ge=-180, le=180, description="Optional manual longitude override")

class ManualGeofenceRequest(BaseModel):
    title: str = Field(..., min_length=1, max_length=500)
    description: Optional[str] = None
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)
    radius: Optional[int] = Field(None, ge=50, le=10000, description="Optional radius - if not provided, AI will auto-generate")
    severity_score: Optional[float] = Field(None, ge=0.0, le=1.0)
    risk_level: Optional[str] = Field(None, pattern="^(LOW|MEDIUM|HIGH|CRITICAL)$")
    city: Optional[str] = None
    category: Optional[str] = "manual"
    expires_hours: Optional[int] = Field(24, ge=1, le=720)
    reasoning: Optional[str] = None

class EnableCitiesRequest(BaseModel):
    cities: List[str] = Field(..., min_items=1, max_items=50)
    enabled: bool = True

class GeofenceResponse(BaseModel):
    id: int
    title: str
    description: Optional[str]
    lat: float
    lng: float
    radius: int
    severity_score: float
    risk_level: str
    city: Optional[str]
    category: str
    source: str
    reasoning: Optional[str]
    created_at: str
    expires_at: Optional[str]
    

# ==========================================
# HELPERS
# ==========================================

async def _v2_as_v1(points) -> list:
    """Zones v2 (news, official alerts, authorities) as v1 circles, so current app versions see them too."""
    try:
        from server.intel.signals.zones import legacy_nearby
        return await legacy_nearby(points)
    except Exception as exc:  # noqa: BLE001 - v1 answers must never fail because of v2
        logger.warning("zones v2 for v1 nearby failed: %s", exc)
        return []


def normalize_city_name(city: Optional[str]) -> str:
    """Normalize city name to lowercase and remove whitespace"""
    if not city:
        return ""
    return city.strip().lower()

# ==========================================
# API 1: ANALYZE NEWS & CREATE GEOFENCE
# ==========================================

@router.post("/analyze-news", response_model=GeofenceResponse)
async def analyze_news_and_create_geofence(
    request: AnalyzeNewsRequest,
    token: str = Depends(get_token_from_header),
    db: AsyncSession = Depends(get_async_geofence_db)
):
    """
    Analyze a news string and automatically create a geofence
    
    - Rates severity and radius (rules, refined by the LLM router)
    - Creates geofence in database
    - Returns geofence details with reasoning
    - Supports both tourist and authority authentication
    """
    try:
        # Verify token is valid (works for both tourist and authority)
        from ..dependencies import verify_access_token
        payload = verify_access_token(token)
        
        # ✅ NORMALIZE CITY NAME
        city_normalized = normalize_city_name(request.city)
        
        # Analyze news text (severity/radius)
        severity, radius, reasoning = await geofence_analyzer.analyze(
            request.news_text, 
            request.category,
            city_normalized or "Unknown"
        )
        
        # Determine risk level
        risk_level = "LOW"
        if severity >= 0.8:
            risk_level = "CRITICAL"
        elif severity >= 0.5:
            risk_level = "MEDIUM"
        
        # ✅ FIXED: Use provided coordinates if available, otherwise fallback
        if request.lat is not None and request.lng is not None:
            lat = request.lat
            lng = request.lng
        else:
            # Never guess a place: a zone at a city centre (or a default city) misleads every traveller nearby.
            # Text without coordinates goes to the signal pipeline (POST /v2/signals), which resolves the exact
            # road, area or point before any zone exists.
            raise HTTPException(status_code=422, detail="lat and lng are required; send text without a place to /v2/signals")
        
        # Create geofence
        new_geofence = Geofence(
            title=f"Analyzed: {request.news_text[:100]}",
            description=reasoning,
            lat=lat,
            lng=lng,
            radius=radius,
            severity_score=severity,
            risk_level=risk_level,
            category=request.category,
            source="api_analyzed",
            city=city_normalized,
            reasoning=reasoning,
            geometry=f"POINT({lng} {lat})",
            created_at=datetime.utcnow(),
            expires_at=datetime.utcnow() + timedelta(hours=48)
        )
            
        db.add(new_geofence)
        await db.commit()
        await db.refresh(new_geofence)
            
        logger.info(f"✅ Created geofence from news analysis: {new_geofence.id} (city: {city_normalized})")
        try:
            # Invalidate city-specific cache
            await redis_cache.invalidate_geofences(city_normalized)
            
            # Invalidate global active geofences cache
            await redis_cache.invalidate_active_geofences()
            
            # Publish new geofence event to SSE
            await redis_pubsub.publish(
                RedisPubSub.CHANNEL_DASHBOARD,
                {
                    "event": "new_geofence",
                    "data": {
                        "id": new_geofence.id,
                        "title": new_geofence.title,
                        "city": city_normalized,
                        "severity_score": new_geofence.severity_score,
                        "risk_level": new_geofence.risk_level,
                        "lat": new_geofence.lat,
                        "lng": new_geofence.lng,
                        "radius": new_geofence.radius,
                        "created_at": new_geofence.created_at.isoformat()
                    }
                }
            )
            logger.info(f"📡 Published new geofence to SSE stream")
        except Exception as e:
            logger.error(f"Failed to publish geofence to Redis: {e}")
        return GeofenceResponse(
            id=new_geofence.id,
            title=new_geofence.title,
            description=new_geofence.description,
            lat=new_geofence.lat,
            lng=new_geofence.lng,
            radius=new_geofence.radius,
            severity_score=new_geofence.severity_score,
            risk_level=new_geofence.risk_level,
            city=new_geofence.city,
            category=new_geofence.category,
            source=new_geofence.source,
            reasoning=new_geofence.reasoning,
            created_at=new_geofence.created_at.isoformat(),
            expires_at=new_geofence.expires_at.isoformat() if new_geofence.expires_at else None
        )
            
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"News analysis failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to analyze news: {str(e)}"
        )


# ==========================================
# API 2: MANAGE AUTO-SCRAPING CITIES
# ==========================================

@router.post("/enable-cities")
async def enable_cities_for_scraping(
    request: EnableCitiesRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_geofence_db)
):
    """
    Enable/disable automatic news scraping for cities
    
    - Adds cities to scraper config
    - Deduplicates city list
    - Cities will be scraped every hour
    """
    try:
            updated_cities = []
            
            for city in request.cities:
                city_clean = city.strip().lower()
                
                # Check if city already exists
                result = await db.execute(
                    select(ScraperConfig).where(ScraperConfig.city == city_clean)
                )
                existing = result.scalars().first()

                
                if existing:
                    # Update enabled status
                    existing.enabled = 1 if request.enabled else 0
                    updated_cities.append(city_clean)
                else:
                    # Create new config
                    new_config = ScraperConfig(
                        city=city_clean,
                        enabled=1 if request.enabled else 0,
                        created_at=datetime.utcnow()
                    )
                    db.add(new_config)
                    updated_cities.append(city_clean)
            
            await db.commit()

            
            logger.info(f"✅ {'Enabled' if request.enabled else 'Disabled'} scraping for {len(updated_cities)} cities")
            
            return {
                "success": True,
                "message": f"{'Enabled' if request.enabled else 'Disabled'} scraping for {len(updated_cities)} cities",
                "cities": updated_cities
            }
            
    except Exception as e:
        logger.error(f"City config failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to configure cities: {str(e)}"
        )

@router.post("/trigger-scrape")
async def trigger_news_scrape(
    background_tasks: BackgroundTasks,
    current_user: Tourist = Depends(get_current_user)
):
    """
    Manually trigger news scraping for all active cities
    
    - Runs in background
    - Scrapes configured cities
    - Creates geofences automatically
    """
    try:
        background_tasks.add_task(news_scraper.scrape_all_active_cities)
        
        logger.info("🔄 News scraping triggered manually")
        
        return {
            "success": True,
            "message": "News scraping started in background",
            "note": "Geofences will be created automatically for relevant news"
        }
        
    except Exception as e:
        logger.error(f"Scrape trigger failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

@router.get("/scraper-status")
async def get_scraper_status(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_geofence_db)
):
    """Get status of news scraper for all configured cities"""
    try:
            configs = (
                await db.execute(select(ScraperConfig))
            ).scalars().all()

            
            status_list = []
            for config in configs:
                status_list.append({
                    "city": config.city,
                    "enabled": bool(config.enabled),
                    "last_scraped": config.last_scraped.isoformat() if config.last_scraped else None,
                    "scrape_count": config.scrape_count
                })
            
            return {
                "success": True,
                "total_cities": len(configs),
                "active_cities": sum(1 for c in configs if c.enabled),
                "cities": status_list
            }
            
    except Exception as e:
        logger.error(f"Status check failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )

# ==========================================
# API 3: MANUAL GEOFENCE CREATION
# ==========================================

@router.post("/create-manual", response_model=GeofenceResponse)
async def create_manual_geofence(
    request: ManualGeofenceRequest,
    # FIXED: Accept both tourist and authority authentication
    token: str = Depends(get_token_from_header),
    db: AsyncSession = Depends(get_async_geofence_db)
    
):
    """
    Manually create a geofence with all parameters OR auto-generate radius
    """
    try:
        # Verify token is valid
        from ..dependencies import verify_access_token
        payload = verify_access_token(token)
        
        # Rest of the function remains the same...
        city_normalized = normalize_city_name(request.city)
        
        if request.radius is None:
            logger.info("Auto-generating radius from title and description...")
            
            analysis_text = request.title
            if request.description:
                analysis_text += f": {request.description}"
            
            severity_score, auto_radius, reasoning = await geofence_analyzer.analyze(
                analysis_text,
                request.category or "manual",
                city_normalized or "Unknown"
            )
            
            final_radius = auto_radius
            final_severity = severity_score
            final_reasoning = reasoning
            
            if severity_score >= 0.8:
                final_risk_level = "CRITICAL"
            elif severity_score >= 0.6:
                final_risk_level = "HIGH"
            elif severity_score >= 0.4:
                final_risk_level = "MEDIUM"
            else:
                final_risk_level = "LOW"
            
            logger.info(f"AI Analysis: severity={severity_score:.2f}, radius={auto_radius}m, risk={final_risk_level}")
            
        else:
            final_radius = request.radius
            final_severity = request.severity_score or 0.5
            final_risk_level = request.risk_level or "MEDIUM"
            final_reasoning = request.reasoning or "Manually created geofence"
        
            new_geofence = Geofence(
                title=request.title,
                description=request.description,
                lat=request.lat,
                lng=request.lng,
                radius=final_radius,
                severity_score=final_severity,
                risk_level=final_risk_level,
                category=request.category or "manual",
                source="manual_api",
                city=city_normalized,
                reasoning=final_reasoning,
                geometry=f"POINT({request.lng} {request.lat})",
                created_at=datetime.utcnow(),
                expires_at=datetime.utcnow() + timedelta(hours=request.expires_hours or 24)
            )
            
            db.add(new_geofence)
            await db.commit()
            await db.refresh(new_geofence)
            
            logger.info(f"✅ Manual geofence created: {new_geofence.id} (city: {city_normalized}, auto-radius: {request.radius is None})")
            try:
                await redis_cache.invalidate_geofences(city_normalized)
                await redis_cache.invalidate_active_geofences()
                
                await redis_pubsub.publish(
                    RedisPubSub.CHANNEL_DASHBOARD,
                    {
                        "event": "new_geofence",
                        "data": {
                            "id": new_geofence.id,
                            "title": new_geofence.title,
                            "city": city_normalized,
                            "severity_score": new_geofence.severity_score,
                            "risk_level": new_geofence.risk_level,
                            "source": "manual_api",
                            "created_at": new_geofence.created_at.isoformat()
                        }
                    }
                )
                logger.info(f"📡 Published manual geofence to SSE stream")
            except Exception as e:
                logger.error(f"Failed to publish geofence: {e}")
            return GeofenceResponse(
                id=new_geofence.id,
                title=new_geofence.title,
                description=new_geofence.description,
                lat=new_geofence.lat,
                lng=new_geofence.lng,
                radius=new_geofence.radius,
                severity_score=new_geofence.severity_score,
                risk_level=new_geofence.risk_level,
                city=new_geofence.city,
                category=new_geofence.category,
                source=new_geofence.source,
                reasoning=new_geofence.reasoning,
                created_at=new_geofence.created_at.isoformat(),
                expires_at=new_geofence.expires_at.isoformat() if new_geofence.expires_at else None
            )
            
    except Exception as e:
        logger.error(f"Manual geofence creation failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to create geofence: {str(e)}"
        )


# ==========================================
# API 4: GET GEOFENCES BY CITY
# ==========================================

@router.get("/by-cities", response_model=List[GeofenceResponse])
async def get_geofences_by_cities(
    cities: str,
    include_expired: bool = False,
    db: AsyncSession = Depends(get_async_geofence_db)
):
    """
    Get active geofences for specified cities.
    Fetches from Redis per-city to ensure proper invalidation.
    """
    try:
        # Normalize requested cities
        city_list = list(set([normalize_city_name(c) for c in cities.split(',') if c.strip()]))
        
        results = []
        missing_cities = []

        # 1. Try to fetch each city individually from Redis
        if not include_expired:
            for city in city_list:
                cache_key = f"geofences:{city}"
                cached_data = await redis_cache.get(cache_key)
                if cached_data:
                    # logger.info(f"✅ Cache HIT for city: {city}")
                    results.extend([GeofenceResponse(**gf) for gf in cached_data])
                else:
                    # logger.info(f"⚠️ Cache MISS for city: {city}")
                    missing_cities.append(city)
        else:
            # If asking for expired, skip cache to be safe or implement separate cache keys
            missing_cities = city_list

        # 2. If we have missing cities, fetch them from DB
        if missing_cities:
            stmt = select(Geofence).where(Geofence.city.in_(missing_cities))

            if not include_expired:
                stmt = stmt.where(
                    or_(
                        Geofence.expires_at == None,
                        Geofence.expires_at > datetime.utcnow()
                    )
                )

            stmt = stmt.order_by(Geofence.created_at.desc())
            db_geofences = (await db.execute(stmt)).scalars().all()

            # Group by city for caching
            from collections import defaultdict
            city_groups = defaultdict(list)
            
            for gf in db_geofences:
                gf_response = GeofenceResponse(
                    id=gf.id,
                    title=gf.title,
                    description=gf.description,
                    lat=gf.lat,
                    lng=gf.lng,
                    radius=gf.radius,
                    severity_score=gf.severity_score,
                    risk_level=gf.risk_level,
                    city=gf.city,
                    category=gf.category,
                    source=gf.source,
                    reasoning=gf.reasoning,
                    created_at=gf.created_at.isoformat(),
                    expires_at=gf.expires_at.isoformat() if gf.expires_at else None
                )
                results.append(gf_response)
                # Store normalized city key for caching
                city_key = normalize_city_name(gf.city)
                city_groups[city_key].append(gf_response.dict())

            # 3. Cache the fetched data per city
            if not include_expired:
                for city in missing_cities:
                    # Even if empty list, cache it to prevent DB hammering for empty cities
                    data_to_cache = city_groups.get(city, [])
                    await redis_cache.set(f"geofences:{city}", data_to_cache, ttl=300)
                    # logger.info(f"📦 Cached {len(data_to_cache)} geofences for {city}")

        logger.info(f"✅ Retrieved {len(results)} geofences for {len(city_list)} cities")
        return results
        
    except Exception as e:
        logger.error(f"Geofence retrieval failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to retrieve geofences: {str(e)}"
        )

@router.get("/nearby")
async def get_nearby_geofences(
    lat: float,
    lon: Optional[float] = None,
    lng: Optional[float] = None,
    radius_km: Optional[float] = None,
    radius_m: Optional[float] = None,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_geofence_db)
):
    """
    Get geofences near a location using Haversine distance
    """
    longitude = lon if lon is not None else lng
    if longitude is None:
        raise HTTPException(
            status_code=status.HTTP_422_UNPROCESSABLE_ENTITY,
            detail="lon or lng query parameter is required",
        )
    if radius_m is not None:
        effective_radius_km = max(0.1, min(100.0, radius_m / 1000.0))
    elif radius_km is not None:
        effective_radius_km = max(0.1, min(100.0, radius_km))
    else:
        effective_radius_km = 25.0
    try:
            # Get all active geofences
            current_time = datetime.utcnow()
            geofences = (
                await db.execute(
                    select(Geofence).where(
                        or_(
                            Geofence.expires_at == None,
                            Geofence.expires_at > current_time
                        )
                    )
                )
            ).scalars().all()

            
            # Filter by distance
            import math
            
            def haversine_distance(lat1, lon1, lat2, lon2):
                R = 6371  # Earth radius in km
                dlat = math.radians(lat2 - lat1)
                dlon = math.radians(lon2 - lon1)
                a = (math.sin(dlat/2)**2 + 
                     math.cos(math.radians(lat1)) * math.cos(math.radians(lat2)) * 
                     math.sin(dlon/2)**2)
                c = 2 * math.asin(math.sqrt(a))
                return R * c
            
            nearby = []
            for gf in geofences:
                distance_km = haversine_distance(lat, longitude, gf.lat, gf.lng)
                
                if distance_km <= effective_radius_km:
                    nearby.append({
                        **gf.to_dict(),
                        'distance_km': round(distance_km, 2)
                    })
            
            nearby.extend(await _v2_as_v1([(lat, longitude, effective_radius_km)]))
            # Sort by distance
            nearby.sort(key=lambda x: x['distance_km'])
            
            logger.info(f"✅ Found {len(nearby)} geofences within {effective_radius_km}km")
            
            return {
                "success": True,
                "query_location": {"lat": lat, "lon": longitude},
                "search_radius_km": effective_radius_km,
                "count": len(nearby),
                "geofences": nearby
            }
            
    except Exception as e:
        logger.error(f"Nearby search failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )


class NearbyPoint(BaseModel):
    lat: float = Field(..., ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    lon: Optional[float] = Field(None, ge=-180, le=180)
    radius_km: float = Field(25.0, ge=0.1, le=100.0)


class NearbyGeofencesRequest(BaseModel):
    points: List[NearbyPoint] = Field(default_factory=list, max_length=25)


@router.post("/nearby")
async def post_nearby_geofences(
    body: NearbyGeofencesRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_geofence_db),
):
    """Get active geofences within radius_km of any of the given query points."""
    if not body.points:
        return {"success": True, "count": 0, "geofences": []}

    import math

    def haversine_km(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
        r = 6371.0
        dlat = math.radians(lat2 - lat1)
        dlon = math.radians(lon2 - lon1)
        a = (
            math.sin(dlat / 2) ** 2
            + math.cos(math.radians(lat1))
            * math.cos(math.radians(lat2))
            * math.sin(dlon / 2) ** 2
        )
        return r * 2 * math.asin(math.sqrt(min(1.0, a)))

    try:
        current_time = datetime.utcnow()
        geofences = (
            await db.execute(
                select(Geofence).where(
                    or_(
                        Geofence.expires_at == None,
                        Geofence.expires_at > current_time,
                    )
                )
            )
        ).scalars().all()

        matched = []
        seen_ids = set()
        for gf in geofences:
            if gf.id in seen_ids or gf.lat is None or gf.lng is None:
                continue
            zone_radius_km = (gf.radius or 0) / 1000.0
            for pt in body.points:
                pt_lon = pt.lon if pt.lon is not None else pt.lng
                if pt_lon is None:
                    continue
                dist_km = haversine_km(pt.lat, pt_lon, gf.lat, gf.lng)
                if dist_km - zone_radius_km <= pt.radius_km:
                    seen_ids.add(gf.id)
                    matched.append({**gf.to_dict(), "distance_km": round(dist_km, 2)})
                    break

        matched.extend(await _v2_as_v1([(pt.lat, pt.lon if pt.lon is not None else pt.lng, pt.radius_km)
                                        for pt in body.points if (pt.lon if pt.lon is not None else pt.lng) is not None]))
        return {"success": True, "count": len(matched), "geofences": matched}
    except Exception as e:
        logger.error(f"Batch nearby search failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e),
        )