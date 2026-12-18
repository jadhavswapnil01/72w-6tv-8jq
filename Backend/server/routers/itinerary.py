# server/routers/itinerary.py
from fastapi import APIRouter, Depends, HTTPException, status
from fastapi.concurrency import run_in_threadpool
from pydantic import BaseModel, Field, validator
from typing import List, Optional, Dict, Any
from sqlalchemy.orm import Session
import time
import logging

from ..db import Tourist, GroupMember
from .auth import get_current_user
from ..crypto_utils import unwrap_dek, decrypt_json, encrypt_json, sha256_hex
from ..utils.safety_calculator import safety_calculator
from ..medical.health_profile_extractor import health_profile_extractor
import json
import binascii
import os
from ..async_db import get_async_db
from sqlalchemy import select, and_
from sqlalchemy.ext.asyncio import AsyncSession
import httpx


logger = logging.getLogger(__name__)
router = APIRouter(prefix="/itinerary", tags=["Itinerary Management"])

# Pydantic Models
class DestinationUpdate(BaseModel):
    id: str
    name: Optional[str] = None
    latitude: Optional[float] = Field(None, ge=-90, le=90)
    longitude: Optional[float] = Field(None, ge=-180, le=180)
    date_range_start: Optional[str] = None
    date_range_end: Optional[str] = None
    city: Optional[str] = None
    place_id: Optional[str] = None
    order_index: Optional[int] = None

class DestinationCreate(BaseModel):
    name: str = Field(..., min_length=1, max_length=255)
    latitude: float = Field(..., ge=-90, le=90)
    longitude: float = Field(..., ge=-180, le=180)
    date_range_start: Optional[str] = None
    date_range_end: Optional[str] = None
    city: Optional[str] = None
    place_id: Optional[str] = None
    is_ai_suggestion: bool = False

class BulkItineraryUpdate(BaseModel):
    destinations: List[Dict[str, Any]]

    @validator('destinations')
    def validate_destinations(cls, v):
        if not v:
            raise ValueError("At least one destination is required")
        for dest in v:
            if 'id' not in dest or 'name' not in dest:
                raise ValueError("Each destination must have 'id' and 'name'")
        return v
    
class PlaceSearchResult(BaseModel):
    place_id: str
    name: str
    formatted_address: str
    latitude: float
    longitude: float
    types: List[str]

    @validator('types')
    def validate_types(cls, v):
        if not v:
            raise ValueError("types must contain at least one value")
        if not all(isinstance(t, str) for t in v):
            raise ValueError("each type must be a string")
        return v
    
    
    
@router.get("/search-places")
async def search_places(
    query: str,
    current_user: Tourist = Depends(get_current_user),
):
    """Search for places using Google Places API"""
    try:
        import requests
        import os
        
        api_key = os.getenv("GOOGLE_MAPS_API_KEY")
        if not api_key:
            raise HTTPException(
                status_code=500,
                detail="Google Maps API key not configured"
            )
        
        # Use Places API Text Search
        url = f"https://maps.googleapis.com/maps/api/place/textsearch/json"
        params = {
            "query": query,
            "key": api_key
        }
        
        async with httpx.AsyncClient(timeout=10) as client:
            response = await client.get(url, params=params)
            data = response.json()
        
        if data.get("status") != "OK":
            return {"success": True, "results": []}
        
        results = []
        for place in data.get("results", [])[:10]:  # Limit to 10 results
            results.append({
                "place_id": place["place_id"],
                "name": place["name"],
                "formatted_address": place.get("formatted_address", ""),
                "latitude": place["geometry"]["location"]["lat"],
                "longitude": place["geometry"]["location"]["lng"],
                "types": place.get("types", [])
            })
        
        return {
            "success": True,
            "results": results
        }
        
    except Exception as e:
        logger.error(f"Place search failed: {e}")
        raise HTTPException(
            status_code=500,
            detail=f"Place search failed: {str(e)}"
        )

async def _calculate_destination_safety(
    latitude: float,
    longitude: float,
    tourist_id: str,
    db: AsyncSession
) -> Optional[Dict[str, Any]]:
    try:
        health_profile = await health_profile_extractor.get_health_profile_async(
            tourist_id, db
        )

        if not health_profile:
            health_profile = health_profile_extractor._get_default_profile()

        result = await safety_calculator.calculate_safety_score(
            lat=latitude,
            lon=longitude,
            health_profile=health_profile
        )

        return {
            "safety_score": result["safety_score"],
            "category": result["category"],
            "emoji": result["emoji"],
            "aqi": result["environmental_data"]["AQI"],
            "temperature": result["environmental_data"]["temperature_celsius"]
        }
    except Exception as e:
        logger.error(f"Safety calculation failed: {e}")
        return None


# Helper Functions
async def get_and_decrypt_profile(tourist: Tourist):
    """Decrypt tourist profile and return data"""
    try:
        master_key_hex = os.getenv("MASTER_KEY")
        if not master_key_hex:
            raise HTTPException(
                status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
                detail="Master key not configured"
            )
        
        master_key = binascii.unhexlify(master_key_hex)
        wrapped_dek = json.loads(tourist.profile_dek_wrapped)
        dek = await run_in_threadpool(unwrap_dek,wrapped_dek, master_key)
        encrypted_profile = json.loads(tourist.encrypted_profile)
        profile_data = await run_in_threadpool(
            decrypt_json,
            encrypted_profile,
            dek)
        
        return profile_data, dek, master_key
    except Exception as e:
        logger.error(f"Failed to decrypt profile: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to decrypt profile data"
        )

async def update_and_encrypt_profile(tourist: Tourist, profile_data: dict, dek: bytes, master_key: bytes, db: AsyncSession):
    """Encrypt updated profile and save to database"""
    try:
        # Update timestamp
        profile_data["last_updated"] = int(time.time() * 1000)
        
        # Re-encrypt profile
        encrypted_profile = await run_in_threadpool(
            encrypt_json,
            profile_data, 
            dek)
        
        # Calculate new hash
        profile_json = json.dumps(encrypted_profile, separators=(',', ':'), sort_keys=True)
        new_profile_hash = await run_in_threadpool(sha256_hex,profile_json.encode('utf-8'))
        
        # Update database
        tourist.encrypted_profile = json.dumps(encrypted_profile)
        tourist.profile_hash = new_profile_hash
        tourist.updated_at = int(time.time() * 1000)
        
        await db.commit()
        
        # Update blockchain
        try:
            from ..blockchain import get_blockchain_manager
            blockchain = get_blockchain_manager()
            await run_in_threadpool(
            blockchain.update_data_hash,
            tourist.id, 
            new_profile_hash)
        except Exception as e:
            logger.warning(f"Failed to update blockchain: {e}")

        # The trip's cities join the city registry (no user id goes with them); runs after the response.
        try:
            from ..intel.cities import register_in_background
            register_in_background(((profile_data.get("itinerary") or {}).get("destinations")) or [])
        except Exception as e:
            logger.warning(f"City registry hook failed: {e}")

        return new_profile_hash
    except Exception as e:
        await db.rollback()
        logger.error(f"Failed to encrypt and save profile: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to save profile updates"
        )


# --- Trips shared within a group -----------------------------------------------------------------
# Any member of a group can see the other members' trips and copy one into their own, once or kept in
# sync. "Kept in sync" is stored in the follower's own (encrypted) itinerary as
# {"follow": {"tourist_id", "group_id"}} and refreshed whenever the follower's trip is read, so the
# followed person's later changes arrive without anyone pushing them. The follower's own edits end it.

_TRIP_KEYS = ("name", "latitude", "longitude", "date_range_start", "date_range_end", "city", "place_id", "is_ai_suggestion")


def _clean_stop(d: Dict[str, Any], i: int) -> Dict[str, Any]:
    """A stop as it travels between people: where and when, no scores (they are worked out for the reader)."""
    out = {k: d.get(k) for k in _TRIP_KEYS}
    out["id"] = d.get("id") or d.get("place_id") or f"dest_{int(time.time() * 1000)}_{i}"
    out["is_ai_suggestion"] = bool(out.get("is_ai_suggestion"))
    return out


def _same_place(a: Dict[str, Any], b: Dict[str, Any]) -> bool:
    if a.get("place_id") and b.get("place_id"):
        return a["place_id"] == b["place_id"]
    try:
        near = abs(float(a.get("latitude")) - float(b.get("latitude"))) < 2e-4 and abs(float(a.get("longitude")) - float(b.get("longitude"))) < 2e-4
    except (TypeError, ValueError):
        near = False
    return near and (a.get("name") or "").strip().lower() == (b.get("name") or "").strip().lower()


def _trip_key(stops: List[Dict[str, Any]]) -> List[tuple]:
    return [tuple(d.get(k) for k in _TRIP_KEYS) for d in stops]


def merge_trips(mine: List[Dict[str, Any]], theirs: List[Dict[str, Any]], mode: str) -> tuple:
    """Their stops replacing mine, or added after mine without repeating a place. Returns (trip, added)."""
    incoming = [_clean_stop(d, i) for i, d in enumerate(theirs)]
    if mode == "replace":
        return incoming, len(incoming)
    out = list(mine)
    ids = {d.get("id") for d in out}
    added = 0
    for i, d in enumerate(incoming):
        if any(_same_place(d, m) for m in out):
            continue
        if d["id"] in ids:
            d["id"] = f"dest_{int(time.time() * 1000)}_{i}"
        ids.add(d["id"])
        out.append(d)
        added += 1
    return out, added


def _copy_plan(itinerary: Dict[str, Any], theirs: Dict[str, Any]) -> None:
    """With a groupmate's trip taken in place of one's own, their plan comes too (legs, stays and visits), without
    their booking references, seats or notes."""
    from ..intel.trips import plan as plan_mod

    their_plan = plan_mod.load((theirs.get("itinerary") or {}).get("plan"))
    if their_plan is None:
        itinerary.pop("plan", None)    # the stops are the whole trip; the plan is drawn from them when read
        return
    mine = plan_mod.load(itinerary.get("plan")) or plan_mod.Plan()
    copy = plan_mod.shareable(their_plan)
    copy.rev = mine.rev + 1
    itinerary["plan"] = plan_mod.dump(copy)


async def _co_members(db: AsyncSession, group_id: str, a: str, b: str) -> bool:
    rows = (
        await db.execute(
            select(GroupMember.tourist_id).where(GroupMember.group_id == group_id, GroupMember.tourist_id.in_([a, b]))
        )
    ).scalars().all()
    return a in rows and b in rows


async def _tourist(db: AsyncSession, tourist_id: str) -> Optional[Tourist]:
    return (await db.execute(select(Tourist).where(Tourist.id == tourist_id))).scalars().first()


async def refresh_followed_trip(current_user: Tourist, profile_data: dict, dek: bytes, master_key: bytes, db: AsyncSession) -> Optional[Dict[str, Any]]:
    """When the user keeps someone's trip in sync, makes their trip that person's latest one.
    Returns who is followed ({tourist_id, group_id, name}) or None. Never fails the read it is part of."""
    itinerary = profile_data.get("itinerary") or {}
    follow = itinerary.get("follow")
    if not isinstance(follow, dict) or not follow.get("tourist_id") or not follow.get("group_id"):
        return None
    try:
        leader = await _tourist(db, follow["tourist_id"])
        if leader is None or not await _co_members(db, follow["group_id"], current_user.id, leader.id):
            # They left the group (or it ended): the trip stays as it last was, and is the user's own now.
            itinerary.pop("follow", None)
            profile_data["itinerary"] = itinerary
            await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
            return None
        theirs, _, _ = await get_and_decrypt_profile(leader)
        stops = [_clean_stop(d, i) for i, d in enumerate((theirs.get("itinerary") or {}).get("destinations") or [])]
        if _trip_key(stops) != _trip_key(itinerary.get("destinations") or []):
            itinerary["destinations"] = stops
            _copy_plan(itinerary, theirs)
            profile_data["itinerary"] = itinerary
            await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
        return {**follow, "name": theirs.get("name")}
    except Exception as e:
        logger.warning(f"Followed trip not refreshed: {e}")
        return {**follow, "name": None}


class CopyTripRequest(BaseModel):
    group_id: str = Field(..., min_length=1, max_length=64)
    from_tourist_id: str = Field(..., min_length=1, max_length=64)
    mode: str = Field("replace", pattern="^(replace|add)$")
    keep_in_sync: bool = False


@router.get("/group/{group_id}")
async def group_trips(
    group_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Every member's trip in this group, for the group page. Members only."""
    member_ids = (
        await db.execute(select(GroupMember.tourist_id).where(GroupMember.group_id == group_id))
    ).scalars().all()
    if current_user.id not in member_ids:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="You are not a member of this group")

    mine, dek, master_key = await get_and_decrypt_profile(current_user)
    following = await refresh_followed_trip(current_user, mine, dek, master_key, db)

    trips = []
    for tid in member_ids:
        who = current_user if tid == current_user.id else await _tourist(db, tid)
        if who is None:
            continue
        try:
            data = mine if tid == current_user.id else (await get_and_decrypt_profile(who))[0]
        except HTTPException:
            continue  # one unreadable profile does not hide everyone else's trip
        stops = [_clean_stop(d, i) for i, d in enumerate((data.get("itinerary") or {}).get("destinations") or [])]
        trips.append({
            "tourist_id": tid,
            "name": data.get("name") or "Member",
            "is_me": tid == current_user.id,
            "stops": stops,
            "updated_at": who.updated_at,
        })
    trips.sort(key=lambda t: (not t["is_me"], -len(t["stops"]), t["name"].lower()))
    return {"group_id": group_id, "following": following, "trips": trips}


@router.post("/copy")
async def copy_trip(
    request: CopyTripRequest,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Copies a groupmate's trip into the user's own: in place of it, or added to it. With keep_in_sync
    the user's trip then follows theirs (always in place of it) until the user changes their own."""
    if request.from_tourist_id == current_user.id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="That is already your trip")
    if not await _co_members(db, request.group_id, current_user.id, request.from_tourist_id):
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="You can only copy a trip from someone in your group")
    leader = await _tourist(db, request.from_tourist_id)
    if leader is None:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="That member was not found")

    theirs, _, _ = await get_and_decrypt_profile(leader)
    their_stops = (theirs.get("itinerary") or {}).get("destinations") or []
    if not their_stops:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="Their trip has no places yet")

    profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
    itinerary = profile_data.get("itinerary") or {}
    mode = "replace" if request.keep_in_sync else request.mode
    trip, added = merge_trips(itinerary.get("destinations") or [], their_stops, mode)
    itinerary["destinations"] = trip
    if mode == "replace":
        _copy_plan(itinerary, theirs)
    if request.keep_in_sync:
        itinerary["follow"] = {"tourist_id": leader.id, "group_id": request.group_id}
    else:
        itinerary.pop("follow", None)
    profile_data["itinerary"] = itinerary
    new_hash = await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)

    their_name = theirs.get("name") or "a groupmate"
    try:
        from ..chat import service as chat
        me = profile_data.get("name") or "Someone"
        verb = "is following" if request.keep_in_sync else "copied"
        await chat.note(db, request.group_id, current_user.id, f"{me} {verb} {their_name}'s trip")
    except Exception as e:
        logger.warning(f"Trip copy note not posted: {e}")

    return {
        "success": True,
        "destinations": trip,
        "added": added,
        "following": itinerary.get("follow") and {**itinerary["follow"], "name": their_name},
        "new_data_hash": new_hash,
    }


@router.delete("/follow")
async def stop_following(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    """Stops keeping the user's trip in sync with someone's. The trip stays as it is, now the user's own."""
    profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
    itinerary = profile_data.get("itinerary") or {}
    if itinerary.pop("follow", None) is not None:
        profile_data["itinerary"] = itinerary
        await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
    return {"success": True}

# Endpoints
@router.get("/destinations")
async def get_destinations(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Get user's itinerary destinations WITH SAFETY SCORES"""
    try:
        profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
        following = await refresh_followed_trip(current_user, profile_data, dek, master_key, db)

        itinerary = profile_data.get("itinerary", {})
        destinations = itinerary.get("destinations", [])
        
        # Add safety scores to each destination
        for dest in destinations:
            safety_info = await _calculate_destination_safety(
                latitude=dest.get("latitude"),
                longitude=dest.get("longitude"),
                tourist_id=current_user.id,
                db=db
            )
            
            if safety_info:
                dest["safety_score"] = safety_info["safety_score"]
                dest["safety_category"] = safety_info["category"]
                dest["safety_emoji"] = safety_info["emoji"]
                dest["current_aqi"] = safety_info["aqi"]
                dest["current_temperature"] = safety_info["temperature"]
            else:
                # Fallback if calculation fails
                dest["safety_score"] = None
                dest["safety_category"] = "Unknown"
                dest["safety_emoji"] = "⚪"
        
        return {
            "success": True,
            "destinations": destinations,
            "total_count": len(destinations),
            "following": following,
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to get destinations: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to retrieve destinations"
        )

@router.post("/destinations")
async def add_destination(
    destination: DestinationCreate,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Add a new destination to itinerary WITH SAFETY SCORE"""
    try:
        profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
        
        if "itinerary" not in profile_data:
            profile_data["itinerary"] = {"destinations": []}
        
        destinations = profile_data["itinerary"].get("destinations", [])
        
        # Create new destination
        new_dest = {
            "id": destination.place_id or f"dest_{int(time.time() * 1000)}",
            "name": destination.name,
            "latitude": destination.latitude,
            "longitude": destination.longitude,
            "date_range_start": destination.date_range_start,
            "date_range_end": destination.date_range_end,
            "city": destination.city,
            "place_id": destination.place_id,
            "is_ai_suggestion": destination.is_ai_suggestion,
        }
        
        # CALCULATE SAFETY SCORE for new destination
        safety_info = await _calculate_destination_safety(
            latitude=destination.latitude,
            longitude=destination.longitude,
            tourist_id=current_user.id,
            db=db
        )
        
        if safety_info:
            new_dest["safety_score"] = safety_info["safety_score"]
            new_dest["safety_category"] = safety_info["category"]
            new_dest["safety_emoji"] = safety_info["emoji"]
            new_dest["calculated_at"] = int(time.time() * 1000)
        
        destinations.append(new_dest)
        profile_data["itinerary"]["destinations"] = destinations
        profile_data["itinerary"].pop("follow", None)  # the trip is the user's own again
        
        # Save
        new_hash = await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
        
        logger.info(f"Destination added with safety score {safety_info['safety_score'] if safety_info else 'N/A'}")
        
        return {
            "success": True,
            "message": "Destination added successfully",
            "destination": new_dest,
            "new_data_hash": new_hash,
            "safety_warning": _generate_safety_warning(safety_info) if safety_info else None
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to add destination: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to add destination"
        )
        
        
@router.post("/recalculate-safety-scores")
async def recalculate_all_safety_scores(
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """
    Recalculate safety scores for all destinations in itinerary
    Useful when health profile is updated
    """
    try:
        profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
        
        destinations = profile_data.get("itinerary", {}).get("destinations", [])
        
        if not destinations:
            return {
                "success": True,
                "message": "No destinations to recalculate",
                "updated_count": 0
            }
        
        updated_count = 0
        for dest in destinations:
            safety_info = await _calculate_destination_safety(
                latitude=dest.get("latitude"),
                longitude=dest.get("longitude"),
                tourist_id=current_user.id,
                db=db
            )
            
            if safety_info:
                dest["safety_score"] = safety_info["safety_score"]
                dest["safety_category"] = safety_info["category"]
                dest["safety_emoji"] = safety_info["emoji"]
                dest["current_aqi"] = safety_info["aqi"]
                dest["current_temperature"] = safety_info["temperature"]
                dest["calculated_at"] = int(time.time() * 1000)
                updated_count += 1
        
        # Save updated profile
        profile_data["itinerary"]["destinations"] = destinations
        new_hash = await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
        
        return {
            "success": True,
            "message": f"Recalculated safety scores for {updated_count} destinations",
            "updated_count": updated_count,
            "new_data_hash": new_hash
        }
        
    except Exception as e:
        logger.error(f"Recalculate failed: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail=str(e)
        )
        
def _generate_safety_warning(safety_info: Dict[str, Any]) -> Optional[str]:
    """Generate a warning message if safety score is concerning"""
    score = safety_info.get("safety_score", 100)
    
    if score < 50:
        return "⚠️ CRITICAL: This destination has poor safety conditions for your health profile. Consider alternatives."
    elif score < 70:
        return "⚠️ WARNING: This destination has moderate safety concerns. Take extra precautions."
    elif score < 85:
        return "ℹ️ NOTE: Some environmental factors may affect your health. Monitor conditions."
    
    return None

@router.put("/destinations/{destination_id}")
async def update_destination(
    destination_id: str,
    updates: DestinationUpdate,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Update a specific destination"""
    try:
        
        profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
        
        destinations = profile_data.get("itinerary", {}).get("destinations", [])
        
        # Find destination
        dest_index = next((i for i, d in enumerate(destinations) if d.get("id") == destination_id), None)
        if dest_index is None:
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Destination not found"
            )
        
        # Update fields - FIXED: Only update provided fields
        dest = destinations[dest_index]
        update_data = updates.dict(exclude_unset=True, exclude={'id'})  # FIX: exclude id and only use provided fields
        
        for key, value in update_data.items():
            if value is not None:  # FIX: Only update non-None values
                dest[key] = value
        
        if "latitude" in update_data or "longitude" in update_data:
            safety_info = await _calculate_destination_safety(
                latitude=dest["latitude"],
                longitude=dest["longitude"],
                tourist_id=current_user.id,
                db=db
            )
            if safety_info:
                dest.update({
                    "safety_score": safety_info["safety_score"],
                    "safety_category": safety_info["category"],
                    "safety_emoji": safety_info["emoji"],
                    "current_aqi": safety_info["aqi"],
                    "current_temperature": safety_info["temperature"],
                    "calculated_at": int(time.time() * 1000)
                })

        destinations[dest_index] = dest
        profile_data["itinerary"]["destinations"] = destinations
        profile_data["itinerary"].pop("follow", None)  # the trip is the user's own again
        
        # Save
        new_hash = await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
        
        return {
            "success": True,
            "message": "Destination updated successfully",
            "destination": dest,
            "new_data_hash": new_hash
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to update destination: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to update destination"
        )

@router.delete("/destinations/{destination_id}")
async def delete_destination(
    destination_id: str,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Delete a destination from itinerary"""
    try:
        profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
        
        destinations = profile_data.get("itinerary", {}).get("destinations", [])
        
        # Filter out the destination
        new_destinations = [d for d in destinations if d.get("id") != destination_id]
        
        if len(new_destinations) == len(destinations):
            raise HTTPException(
                status_code=status.HTTP_404_NOT_FOUND,
                detail="Destination not found"
            )
        
        profile_data["itinerary"]["destinations"] = new_destinations
        profile_data["itinerary"].pop("follow", None)  # the trip is the user's own again
        
        # Save
        new_hash = await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
        
        return {
            "success": True,
            "message": "Destination deleted successfully",
            "new_data_hash": new_hash
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to delete destination: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to delete destination"
        )

@router.put("/bulk-update")
async def bulk_update_itinerary(
    updates: BulkItineraryUpdate,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db)
):
    """Bulk update entire itinerary (useful for reordering)"""
    try:
        profile_data, dek, master_key = await get_and_decrypt_profile(current_user)
        
        # Validate and update destinations
        destinations = updates.destinations
        
        # Ensure all have required fields
        for i, dest in enumerate(destinations):
            if "id" not in dest:
                dest["id"] = f"dest_{int(time.time() * 1000)}_{i}"
            if "is_ai_suggestion" not in dest:
                dest["is_ai_suggestion"] = False
        
        # The trip plan stays: the stops are taken back into it when it is read (trip_v2).
        kept_plan = (profile_data.get("itinerary") or {}).get("plan")
        profile_data["itinerary"] = {"destinations": destinations, **({"plan": kept_plan} if kept_plan else {})}
        
        # Save
        new_hash = await update_and_encrypt_profile(current_user, profile_data, dek, master_key, db)
        
        return {
            "success": True,
            "message": "Itinerary updated successfully",
            "destinations": destinations,
            "new_data_hash": new_hash
        }
    except HTTPException:
        raise
    except Exception as e:
        logger.error(f"Failed to bulk update itinerary: {e}")
        raise HTTPException(
            status_code=status.HTTP_500_INTERNAL_SERVER_ERROR,
            detail="Failed to update itinerary"
        )