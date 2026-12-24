"""What the app needs from us for pictures, films and books of a trip (`/v2/flex`, intel/flex/)."""
from __future__ import annotations

import logging
from datetime import datetime, timezone

from fastapi import APIRouter, Depends, HTTPException, Query

from server.db import Tourist
from server.routers.auth import get_current_user

from ..intel.common import cache

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/flex", tags=["Pictures of a trip"])


async def theirs(user: Tourist = Depends(get_current_user)) -> Tourist:
    from .intel_v2 import _uid
    if await cache.incr_window(f"intel:flex:rl:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d%H%M}", 120) > 40:
        raise HTTPException(429, "Too many at once; try again in a minute.")
    return user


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
