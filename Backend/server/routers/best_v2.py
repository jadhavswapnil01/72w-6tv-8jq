"""Ready plans for a town (`/v2/plans`, intel/plans/{best,shelf}.py): the list, one plan worked out for a day, the tours and cars that
arrange it, and a poster read from a photo."""
from __future__ import annotations

import logging
from datetime import date as Date
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from pydantic import BaseModel
from sqlalchemy.ext.asyncio import AsyncSession

from server.db import Tourist
from server.routers.auth import get_current_user

from .. import switches
from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.models import BestPlan, City

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/plans", tags=["Ready plans"])
IST = timezone(timedelta(hours=5, minutes=30))
CLOCK = r"^([01]\d|2[0-3]):[0-5]\d$"
OFFER = r"^\d{1,9}-\d{1,2}$"


async def theirs(user: Tourist = Depends(get_current_user)) -> Tourist:
    from .intel_v2 import _uid
    if not intel_db.FEATURES["postgis"]:
        raise HTTPException(503, "ready plans need the guide database; it starts after the next deploy")
    await switches.begin(user)
    if await cache.incr_window(f"intel:plans:rl:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d%H%M}", 120) > 40:
        raise HTTPException(429, "Too many at once; try again in a minute.")
    return user


async def _taste(s: AsyncSession, user: Tourist):
    from ..intel.me import likes
    try:
        return await likes.of(s, user.id)
    except Exception as exc:  # noqa: BLE001 - without it the list has its usual order
        logger.info("ready plans: no taste (%s)", type(exc).__name__)
        return None


@router.get("")
async def plans(city_id: Optional[int] = Query(None, ge=1), city: Optional[str] = Query(None, max_length=120), lat: Optional[float] = Query(None, ge=-90, le=90),
                lng: Optional[float] = Query(None, ge=-180, le=180), user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """{"city", "plans", "offers"}: of the town named, else of the one they are in or near."""
    from ..intel.chat.day_plan import town_called
    from ..intel.kb import prefetch
    from ..intel.plans import shelf
    town = await s.get(City, city_id) if city_id else await town_called(s, city) if city else None
    if town is None and lat is not None and lng is not None:
        town = await prefetch.city_at(s, lat, lng, register=False) or await prefetch.nearest_guide(s, lat, lng)
    if town is None or getattr(town, "id", None) is None:
        return {"city": {"name": city} if city else None, "plans": [], "offers": []}
    return await shelf.listing(s, town, datetime.now(IST), await _taste(s, user), switches.on("offers"))


@router.get("/{plan_id}")
async def plan(plan_id: int, date: Optional[Date] = None, length: Literal["half", "day", "two"] = "day", whom: Literal["everyone", "parents", "children"] = "everyone",
               start: Optional[str] = Query(None, pattern=CLOCK), lat: Optional[float] = Query(None, ge=-90, le=90), lng: Optional[float] = Query(None, ge=-180, le=180),
               use_trip: bool = True, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """One plan for a day: {"plan", "card" (as /v2/plan/day has it), "verdict", "week", "offers", "tickets"}."""
    from ..intel.chat import blocks, day_plan, memory
    from ..intel.plans import shelf
    from ..intel.plans.verdict import LATE
    from . import intel_v2, trip_v2
    row = await s.get(BestPlan, plan_id)
    if row is None or row.state != "live" or (town := await s.get(City, row.city_id)) is None:
        raise HTTPException(404, "this plan is not there any more")
    now = datetime.now(IST).replace(tzinfo=None)
    day = date or (now.date() if now.hour * 60 + now.minute < LATE or length == "half" and now.hour < 17 else now.date() + timedelta(days=1))
    if not now.date() <= day <= now.date() + timedelta(days=400):
        raise HTTPException(422, "that day is over or too far away")
    trip = None
    if use_trip:
        try:
            trip, *_ = await trip_v2.load(user)
        except Exception as exc:  # noqa: BLE001 - a plan without what the trip holds is better than none
            logger.info("ready plans: the trip was not read: %s", type(exc).__name__)
    about = {m["key"]: m["value"] for m in await memory.items(s, intel_v2._uid(user))}
    needs = day_plan.needs_of(about, taste=await _taste(s, user))
    got = await shelf.one(s, row, town, day, now, length=length, whom=whom, start=int(start[:2]) * 60 + int(start[3:]) if start else None,
                          here=(lat, lng) if lat is not None and lng is not None else None, trip=trip, diet=needs["diet"],
                          needs={"pace": needs["pace"], "gentle": needs["gentle"]}, with_offers=switches.on("offers"))
    if got["card"]:
        got["card"] = blocks.day_timeline(**got["card"])
    return got


class WrongIn(BaseModel):
    what: Literal["number", "price", "gone"]


@router.post("/offers/{offer_id}/wrong")
async def wrong(offer_id: str, body: WrongIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """A number that does not answer, another price, no tour any more. After two travellers it is gone from the lists."""
    import re

    from ..intel.plans import shelf
    from .intel_v2 import _uid
    if not re.fullmatch(OFFER, offer_id):
        raise HTTPException(404, "not known")
    return {"gone": await shelf.report(s, _uid(user), offer_id, body.what, datetime.now(timezone.utc))}


@router.post("/poster")
async def poster(files: list[UploadFile] = File(...), city_id: Optional[int] = Form(None), lat: Optional[float] = Form(None), lng: Optional[float] = Form(None),
                 user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """A photo of a poster as an offer: {"id", "city", "offers", "contact"}. The photo is not kept."""
    from ..intel.chat.day_plan import town_called
    from ..intel.kb import prefetch
    from ..intel.llm import LLMError
    from ..intel.plans import posters
    from ..intel.trips.extract import MAX_FILE
    from .intel_v2 import _uid
    if await cache.incr_window(f"intel:plans:poster:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d}", 90_000) > 15:
        raise HTTPException(429, "That was many posters for one day; tomorrow again.")
    photos = [d for f in files[:3] if (d := await f.read(MAX_FILE + 1))]
    if not photos:
        raise HTTPException(422, "no photo")
    if any(len(p) > MAX_FILE for p in photos):
        raise HTTPException(413, "This photo is larger than 8 MB")
    near = await s.get(City, city_id) if city_id else None
    if near is None and lat is not None and lng is not None:
        near = await prefetch.city_at(s, lat, lng, register=False)
    try:
        return await posters.look(s, user.id, photos, near, lambda name: town_called(s, name), datetime.now(IST))
    except LLMError:
        raise HTTPException(503, "Saarthi cannot read pictures right now. Try again in a few minutes.") from None
    except OSError:
        raise HTTPException(422, "This is not a picture Saarthi can open.") from None


@router.post("/poster/{poster_id}/share")
async def share_poster(poster_id: str, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """Lets others profit from it, once somebody has looked at it."""
    from ..intel.plans import posters
    if not await posters.share(s, user.id, poster_id[:24], datetime.now(timezone.utc)):
        raise HTTPException(404, "This was too long ago. Take the photo again.")
    return {"ok": True}
