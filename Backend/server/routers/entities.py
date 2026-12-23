# server/routers/entities.py
"""
Verified Entity Ecosystem
Hotels, taxis, guides rated and verified by DTID
"""
import time
import uuid
import logging
from typing import Dict, Any, List, Optional
from fastapi import APIRouter, Depends, HTTPException, status
from pydantic import BaseModel, Field, validator
from sqlalchemy.orm import Session
from sqlalchemy import func

from ..db import (
    Authority, Tourist, Entity, EntityRating,
    EntityType, VerificationStatus, VerificationTier
)
from .auth import get_current_authority, get_current_user, signed_in
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/entities", tags=["Verified Entities"])

# ============================================================
# Pydantic Models
# ============================================================

class EntityRegistrationRequest(BaseModel):
    type: str = Field(..., description="HOTEL, TAXI_OPERATOR, GUIDE, RESTAURANT, SHOP")
    name: str = Field(..., min_length=1, max_length=255)
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    contact_info: Optional[Dict[str, Any]] = Field(default_factory=dict)
    
    @validator('type')
    def validate_type(cls, v):
        valid_types = [e.value for e in EntityType]
        if v not in valid_types:
            raise ValueError(f"Invalid type. Must be one of: {valid_types}")
        return v

class RateEntityRequest(BaseModel):
    rating: int = Field(..., ge=1, le=5, description="1-5 stars")
    comment: Optional[str] = Field(None, max_length=500)

class EntityResponse(BaseModel):
    entity_id: str
    type: str
    name: str
    latitude: float
    longitude: float
    verification_status: str
    verification_tier: str
    average_rating: float
    total_ratings: int
    distance_km: Optional[float] = None
    contact_info: Optional[Dict[str, Any]] = None

# ============================================================
# Helper Functions
# ============================================================

def calculate_distance(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    """Calculate distance in km using Haversine formula"""
    import math
    
    lat1, lon1, lat2, lon2 = map(math.radians, [lat1, lon1, lat2, lon2])
    dlat = lat2 - lat1
    dlon = lon2 - lon1
    a = math.sin(dlat/2)**2 + math.cos(lat1) * math.cos(lat2) * math.sin(dlon/2)**2
    c = 2 * math.asin(math.sqrt(a))
    r = 6371  # Earth radius in km
    return c * r

# ============================================================
# API Endpoints
# ============================================================

@router.post("/register")
async def register_entity(
    request: EntityRegistrationRequest,
    _: Authority = Depends(get_current_authority),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Register a new entity for verification
    """
    try:
        entity_id = f"ent-{uuid.uuid4().hex[:12]}"
        current_time = int(time.time() * 1000)
        
        entity = Entity(
            id=entity_id,
            type=EntityType(request.type),
            name=request.name,
            lat=request.latitude,
            lon=request.longitude,
            contact_info=request.contact_info,
            verification_status=VerificationStatus.PENDING,
            verification_tier=VerificationTier.BRONZE,
            created_at=current_time
        )
        
        db.add(entity)
        await db.commit()
        
        logger.info(f"New entity registered: {entity_id} - {request.name}")
        
        return {
            "success": True,
            "entity_id": entity_id,
            "message": "Entity registered and pending verification",
            "verification_status": "PENDING"
        }
        
    except Exception as e:
        await db.rollback()
        logger.error(f"Entity registration failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to register entity: {str(e)}"
        )

@router.get("/nearby")
async def get_nearby_entities(
    lat: float,
    lon: float,
    type: Optional[str] = None,
    radius: int = 5000,
    verified_only: bool = True,
    limit: int = 20,
    _: dict = Depends(signed_in),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get verified entities near a location
    """
    try:
        result = await db.execute(
                        select(Entity)

			)
        query = result.scalars()
        
        # Filter by verification status
        stmt = select(Entity)

        if verified_only:
            stmt = stmt.where(Entity.verification_status == VerificationStatus.VERIFIED)

        if type:
            entity_type = EntityType(type.upper())
            stmt = stmt.where(Entity.type == entity_type)

        entities = (await db.execute(stmt)).scalars().all()
        
        # Calculate distances and filter by radius
        nearby_entities = []
        for entity in entities:
            distance = calculate_distance(lat, lon, float(entity.lat), float(entity.lon))
            if distance <= radius / 1000:  # Convert meters to km
                # Get average rating
                result = await db.execute(
                        select(EntityRating).where(EntityRating.entity_id == entity.id)

			)
                ratings = result.scalars().all()
                avg_rating = sum(r.rating for r in ratings) / len(ratings) if ratings else 0.0
                
                nearby_entities.append({
                    "entity_id": entity.id,
                    "type": entity.type.value,
                    "name": entity.name,
                    "latitude": float(entity.lat),
                    "longitude": float(entity.lon),
                    "verification_status": entity.verification_status.value,
                    "verification_tier": entity.verification_tier.value,
                    "average_rating": round(avg_rating, 1),
                    "total_ratings": len(ratings),
                    "distance_km": round(distance, 2),
                    "contact_info": entity.contact_info
                })
        
        # Sort by distance
        nearby_entities.sort(key=lambda x: x["distance_km"])
        
        # Limit results
        nearby_entities = nearby_entities[:limit]
        
        return {
            "success": True,
            "location": {"latitude": lat, "longitude": lon},
            "radius_meters": radius,
            "entities": nearby_entities,
            "total_found": len(nearby_entities)
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get nearby entities failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get entities: {str(e)}"
        )

@router.post("/{entity_id}/rate")
async def rate_entity(
    entity_id: str,
    request: RateEntityRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Rate a verified entity
    """
    try:
        # Verify entity exists
        result = await db.execute(
                        select(Entity).where(Entity.id == entity_id)

			)
        entity = result.scalars().first()
        if not entity:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Entity not found"
            )
        
        # Check if user already rated this entity
        result = await db.execute(
                        select(EntityRating).where(
                            and_(EntityRating.entity_id == entity_id,
            EntityRating.tourist_id == current_user.id)
            
        )

			)
        existing_rating = result.scalars().first()
        
        current_time = int(time.time() * 1000)
        
        if existing_rating:
            # Update existing rating
            existing_rating.rating = request.rating
            existing_rating.comment = request.comment
            existing_rating.created_at = current_time
            message = "Rating updated successfully"
        else:
            # Create new rating
            rating = EntityRating(
                entity_id=entity_id,
                tourist_id=current_user.id,
                rating=request.rating,
                comment=request.comment,
                created_at=current_time
            )
            db.add(rating)
            message = "Rating submitted successfully"
        
        await db.commit()
        
        # Calculate new average rating
        result = await db.execute(
                        select(EntityRating).where(EntityRating.entity_id == entity_id)

			)
        all_ratings = result.scalars().all()
        avg_rating = sum(r.rating for r in all_ratings) / len(all_ratings)
        
        logger.info(f"Entity {entity_id} rated {request.rating} stars by user {current_user.id}")
        
        return {
            "success": True,
            "message": message,
            "entity_id": entity_id,
            "your_rating": request.rating,
            "average_rating": round(avg_rating, 1),
            "total_ratings": len(all_ratings)
        }
        
    except HTTPException:
        raise
    except Exception as e:
        await db.rollback()
        logger.error(f"Rate entity failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to rate entity: {str(e)}"
        )

@router.get("/{entity_id}")
async def get_entity_details(
    entity_id: str,
    _: dict = Depends(signed_in),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Get detailed information about an entity
    """
    try:
        result = await db.execute(
                        select(Entity).where(Entity.id == entity_id)

			)
        entity = result.scalars().first()
        if not entity:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Entity not found"
            )
        
        # Get ratings
        result = await db.execute(
                        select(EntityRating).where(EntityRating.entity_id == entity_id)

			)
        ratings = result.scalars().all()
        avg_rating = sum(r.rating for r in ratings) / len(ratings) if ratings else 0.0
        
        # Format rating distribution
        rating_distribution = {str(i): 0 for i in range(1, 6)}
        for rating in ratings:
            rating_distribution[str(rating.rating)] += 1
        
        # Get recent reviews
        recent_reviews = []
        for rating in ratings[-5:]:  # Last 5 reviews
            from .groups import get_decrypted_user_name
            result = await db.execute(
                        select(Tourist).where(Tourist.id == rating.tourist_id)

			)
            tourist = result.scalars().first()
            reviewer_name = await get_decrypted_user_name(tourist) if tourist else "Anonymous"
            
            recent_reviews.append({
                "reviewer_name": reviewer_name,
                "rating": rating.rating,
                "comment": rating.comment,
                "created_at": rating.created_at
            })
        
        return {
            "success": True,
            "entity_id": entity.id,
            "type": entity.type.value,
            "name": entity.name,
            "latitude": float(entity.lat),
            "longitude": float(entity.lon),
            "verification_status": entity.verification_status.value,
            "verification_tier": entity.verification_tier.value,
            "verified_at": entity.last_verified_at,
            "contact_info": entity.contact_info,
            "average_rating": round(avg_rating, 1),
            "total_ratings": len(ratings),
            "rating_distribution": rating_distribution,
            "recent_reviews": recent_reviews
        }
        
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Get entity details failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to get entity details: {str(e)}"
        )

@router.get("")
async def list_entities(
    type: Optional[str] = None,
    verification_status: Optional[str] = None,
    verification_tier: Optional[str] = None,
    limit: int = 50,
    offset: int = 0,
    _: dict = Depends(signed_in),
    db: AsyncSession = Depends(get_async_db)
):
    """
    List all entities with filters
    """
    try:
        stmt = select(Entity)

        if type:
            stmt = stmt.where(Entity.type == EntityType(type.upper()))

        if verification_status:
            stmt = stmt.where(Entity.verification_status == VerificationStatus(verification_status.upper()))

        if verification_tier:
            stmt = stmt.where(Entity.verification_tier == VerificationTier(verification_tier.upper()))

        
        total_count = (
            await db.execute(
                select(func.count()).select_from(stmt.subquery())
            )
        ).scalar_one()

        stmt = stmt.offset(offset).limit(limit)
        entities = (await db.execute(stmt)).scalars().all()

        
        # Format entities
        entity_list = []
        for entity in entities:
            result = await db.execute(
                        select(EntityRating).where(EntityRating.entity_id == entity.id)

			)
            ratings = result.scalars().all()
            avg_rating = sum(r.rating for r in ratings) / len(ratings) if ratings else 0.0
            
            entity_list.append({
                "entity_id": entity.id,
                "type": entity.type.value,
                "name": entity.name,
                "verification_status": entity.verification_status.value,
                "verification_tier": entity.verification_tier.value,
                "average_rating": round(avg_rating, 1),
                "total_ratings": len(ratings)
            })
        
        return {
            "success": True,
            "total_count": total_count,
            "returned_count": len(entity_list),
            "entities": entity_list
        }
        
    except Exception as e:
        logger.error(f"List entities failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=f"Failed to list entities: {str(e)}"
        )