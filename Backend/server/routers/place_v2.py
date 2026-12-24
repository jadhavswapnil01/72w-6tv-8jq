"""One place on the map (`/v2/place`): what Google says about it now, and next to it what only our guide knows. And the places a
traveller saved (`/v2/saved`)."""
from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy import select

from server.db import Tourist
from server.routers.auth import get_current_user

from ..intel import db as intel_db, near, saved, trace
from ..intel.common import cache
from ..intel.geo import google
from ..intel.kb import export, pictures
from ..intel.models import City, Fact
from ..intel.plans import draft

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2", tags=["Places v2"])


async def _guide(name: Optional[str], lat: Optional[float], lng: Optional[float], place_id: Optional[int], gid: Optional[str]) -> Optional[dict]:
    """Our own knowledge of it, when it is a place of a guide."""
    if not intel_db.FEATURES["postgis"] or lat is None or lng is None:
        return None
    async with intel_db.session() as s:
        p = await pictures.sight(s, name or "", lat, lng, place_id=place_id, google_id=gid, pictured=False)
        if p is None:
            return None
        city = await s.get(City, p.city_id) if p.city_id else None
        facts = list((await s.execute(select(Fact).where(Fact.place_id == p.id, Fact.status == "active").order_by(
            Fact.confidence.desc()))).scalars())
        return {"city": {"id": city.id, "name": city.name} if city else None, "place": export.place_entry(p, tour=False),
                "minutes": draft.stay_known(p, facts), "photo": next((f.text for f in facts if f.topic == "photography"), None)}


@router.get("/place")
async def place(gid: Optional[str] = Query(None, min_length=10, max_length=255, pattern=r"^[A-Za-z0-9_-]+$"), place_id: Optional[int] = None,
                name: Optional[str] = Query(None, max_length=200), lat: Optional[float] = Query(None, ge=-90, le=90),
                lng: Optional[float] = Query(None, ge=-180, le=180), user: Tourist = Depends(get_current_user)):
    """For the card of a place. Google's texts are passed on and not stored; "Google Maps" is to be named with them."""
    if await cache.incr_window(f"intel:place:rl:{trace.who(user.id)}:{datetime.now(timezone.utc):%Y%m%d%H}", 3700) > 120:
        raise HTTPException(429, "Too many places for now; try again later.")
    theirs, ours = await asyncio.gather(google.place(gid) if gid else asyncio.sleep(0), _guide(name, lat, lng, place_id, gid),
                                        return_exceptions=True)
    for what, got in (("google", theirs), ("guide", ours)):
        if isinstance(got, BaseException):
            logger.warning("place: the %s part is missing: %s", what, type(got).__name__)
    theirs = theirs if isinstance(theirs, dict) else None
    if theirs:
        theirs |= {"opens": near.local(theirs["opens"]), "closes": near.local(theirs["closes"])}
    return {"google": theirs, "guide": ours if isinstance(ours, dict) else None, "credit": "Google Maps" if theirs else None}


class SavedChanges(BaseModel):
    changes: list[saved.SavedChange] = Field(..., min_length=1, max_length=100)


@router.get("/saved")
async def saved_places(user: Tourist = Depends(get_current_user)):
    return {"places": await saved.of(user.id)}


@router.post("/saved")
async def change_saved(body: SavedChanges, user: Tourist = Depends(get_current_user)):
    return {"places": await saved.change(user.id, body.changes)}
