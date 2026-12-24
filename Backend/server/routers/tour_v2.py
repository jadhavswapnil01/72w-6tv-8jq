"""Saarthi as a guide (`/v2/guide`): the guided tour of a place, the guide-worthy places around the traveller, pictures of sights."""
from __future__ import annotations

import asyncio
import logging
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import FileResponse, JSONResponse
from sqlalchemy import text

from server.db import Tourist
from server.routers.auth import get_current_user

from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.kb import pictures, tour
from ..intel.models import City, Place

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/guide", tags=["Guide v2"])
_writing: set[asyncio.Task] = set()  # kept so the loop does not drop a tour being written


async def _write(place_id: int) -> None:
    r = cache.redis()
    try:
        async with intel_db.session() as s:
            p = await s.get(Place, place_id)
            if p is not None and await tour.build(s, p) is None:
                await r.set(f"intel:tour:thin:{place_id}", "1", ex=3 * 86400)
    except Exception:  # noqa: BLE001
        logger.exception("tour %s could not be written", place_id)
    finally:
        await r.delete(f"intel:tour:lock:{place_id}")


def _ready():
    if not intel_db.FEATURES["postgis"]:
        raise HTTPException(503, "The guide needs the new Saarthi server, which is not running yet.")


@router.get("/tour/{place_id}")
async def get_tour(place_id: int, _: Tourist = Depends(get_current_user)):
    """The place's tour. The first ask starts writing it (20 to 60 s) and answers 202 {"building": true}, as does
    every ask until it is ready: ask again every few seconds. 404 when the sources say too little to guide."""
    _ready()
    async with intel_db.session() as s:
        p = await s.get(Place, place_id)
        if p is None or p.status != "active":
            raise HTTPException(404, "That place is not in the guide")
        if not tour.is_tour_place(p):
            raise HTTPException(404, f"Saarthi guides at sights, museums and heritage places, not a {p.category}")
        city = await s.get(City, p.city_id) if p.city_id else None
        t = tour.current(p)
        if t is None:
            r = cache.redis()
            if await r.exists(f"intel:tour:thin:{p.id}"):
                raise HTTPException(404, "Saarthi does not know enough about this place yet to guide you")
            if await r.set(f"intel:tour:lock:{p.id}", "1", nx=True, ex=180):
                task = asyncio.create_task(_write(p.id))
                _writing.add(task)
                task.add_done_callback(_writing.discard)
            return JSONResponse({"building": True, "place": tour.view(p, {}, city)["place"]}, status_code=202)
        return tour.view(p, t, city)


@router.get("/pictures/{name}")
async def picture(name: str):
    """A free picture of a sight (`picture` of a place in the guide, in a card, in a plan). Open to everybody, and the same for ever
    under this name: phones and servers in between keep it."""
    file = pictures.path(name)
    if file is None:
        raise HTTPException(404, "No such picture")
    return FileResponse(file, media_type="image/webp", headers={"Cache-Control": "public, max-age=31536000, immutable"})


@router.get("/photo")
async def photo(name: str = Query(..., min_length=2, max_length=200), lat: float = Query(..., ge=-90, le=90),
                lng: float = Query(..., ge=-180, le=180), place_id: Optional[int] = Query(None),
                google_id: Optional[str] = Query(None, max_length=255), _: Tourist = Depends(get_current_user)):
    """The free picture of a place somebody opened on the map, when it is a sight of the guide; {} for any other. The phone asks
    before it loads a photo from Google, which costs."""
    _ready()
    async with intel_db.session() as s:
        p = await pictures.sight(s, name, lat, lng, place_id=place_id, google_id=google_id)
        return {"place_id": p.id, "picture": pictures.shown(p)} if p is not None else {}


@router.get("/near")
async def near(lat: float = Query(..., ge=-90, le=90), lng: float = Query(..., ge=-180, le=180),
               radius_m: int = Query(700, ge=50, le=3000), _: Tourist = Depends(get_current_user)):
    """Guide-worthy places within [radius_m], nearest first: "Guide me here" picks the one the traveller is at."""
    _ready()
    async with intel_db.session() as s:
        rows = (await s.execute(text(
            "SELECT id, name, category, details ? 'tour' AS has_tour, "
            "ST_Distance(geom::geography, ST_SetSRID(ST_MakePoint(:lng, :lat), 4326)::geography) AS m "
            "FROM places WHERE status = 'active' AND category = ANY(:kinds) AND geom IS NOT NULL AND "
            "ST_DWithin(geom::geography, ST_SetSRID(ST_MakePoint(:lng, :lat), 4326)::geography, :r) "
            "ORDER BY m, popularity DESC LIMIT 6"),
            {"lat": lat, "lng": lng, "r": radius_m, "kinds": sorted(tour.TOUR_KINDS)})).all()
    return {"places": [{"id": r.id, "name": r.name, "category": r.category, "has_tour": bool(r.has_tour),
                        "m": int(r.m)} for r in rows]}
