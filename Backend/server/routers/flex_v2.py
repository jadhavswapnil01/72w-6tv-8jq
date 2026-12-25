"""What the app needs from us for pictures, films and books of a trip (`/v2/flex`, intel/flex/)."""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query

from server.db import Tourist
from server.routers.auth import get_current_user

from ..intel.common import cache
from ..intel.flex import director, photos

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/flex", tags=["Pictures of a trip"])


async def theirs(user: Tourist = Depends(get_current_user)) -> Tourist:
    from .intel_v2 import _uid
    if await cache.incr_window(f"intel:flex:rl:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d%H%M}", 120) > 40:
        raise HTTPException(429, "Too many at once; try again in a minute.")
    return user


@router.get("/ideas")
async def ideas(name: str = Query(min_length=1, max_length=200), lat: float = Query(ge=-90, le=90), lng: float = Query(ge=-180, le=180),
                place_id: Optional[int] = None, gid: Optional[str] = Query(None, max_length=255), category: Optional[str] = Query(None, max_length=40),
                at: Optional[datetime] = None, user: Tourist = Depends(theirs)):
    """What to photograph at a place that is on no plan, at that hour (the clock in India), else at its best one."""
    from ..intel import db as intel_db
    from ..intel import photo_stops
    today = datetime.now(timezone(timedelta(hours=5, minutes=30))).date()
    start = f"{at:%Y-%m-%dT%H:%M}" if at else None

    async def made(s) -> dict:
        taste, alone = await photo_stops.somebody(s, user.id)
        known = {"category": category, "place_id": place_id, "gid": gid, "taste": taste}
        got = await photo_stops.of_place(s, name, lat, lng, start=start, day=at.date() if at else today, **known)
        if at and not got["ideas"] and not got.get("first"):          # dark by now: then for its best hour
            got = await photo_stops.of_place(s, name, lat, lng, start=None, day=today, **known)
        return {"stops": [got], "alone": alone}
    if not intel_db.FEATURES.get("postgis"):
        return await made(None)
    async with intel_db.session() as s:
        return await made(s)


@router.post("/plan")
async def plan(body: director.Ask, user: Tourist = Depends(theirs)):
    """{"versions": [{"style", "photos", "title", "words", "idea"}]}: up to three ways to tell it, the best first; none when no model
    answers. Words about the photos come in, never a picture, and nothing of them is kept."""
    from .intel_v2 import _uid
    if await cache.incr_window(f"intel:flex:plan:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d}", 90000) > 30:
        return {"versions": []}
    return {"versions": await director.plan(body)}


@router.put("/photos", status_code=204)
async def album(body: photos.Album, user: Tourist = Depends(theirs)):
    """How many photos there are of each place of a trip and what is on them, counted on the phone. No picture, no exact place."""
    await photos.put(user.id, body)


@router.get("/map")
async def map_piece(south: float = Query(ge=-60, le=80), west: float = Query(ge=-180, le=180), north: float = Query(ge=-60, le=80),
                    east: float = Query(ge=-180, le=180), user: Tourist = Depends(theirs)):
    """Shapes to draw for a view: {"water", "green", "roads", "rivers", "rails", "credit"}, lines packed as Google packs them.
    {"waiting": true} while they are being made: ask again in a few seconds."""
    from ..intel.flex import maps
    if not (0 < north - south < 4 and 0 < east - west and maps._km(south, west, north, east) <= maps.WIDEST_KM):
        raise HTTPException(422, "That part of the map is too large or empty.")
    got = await maps.soon(south, west, north, east)
    if got is None:
        raise HTTPException(503, "The map cannot be drawn right now.")
    return got
