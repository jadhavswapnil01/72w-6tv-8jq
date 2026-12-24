"""A day plan outside the chat (intel/plans): new times after they changed the day on its card, and a first plan for an empty day of
their trip. The answer is the same card the chat shows; the app decides whether it goes into the trip."""
from __future__ import annotations

import logging
from datetime import date as Date
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from server.db import Tourist
from server.routers.auth import get_current_user

from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.models import City

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/plan", tags=["Day plans"])
IST = timezone(timedelta(hours=5, minutes=30))
CLOCK = r"^([01]\d|2[0-3]):[0-5]\d$"


class PlanStop(BaseModel):
    key: str = Field(..., min_length=1, max_length=90, description="as on the card; a place that is not on our map: n:<name> or g:<Google id>")
    name: str = Field(..., min_length=1, max_length=160)
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    stay: Optional[int] = Field(None, ge=10, le=600, description="minutes, when they chose them")
    at: Optional[str] = Field(None, pattern=CLOCK, description="when they want to be there")
    own: bool = Field(False, description="they put it there themselves: with [fit] it is left out last")


class PlanDayIn(BaseModel):
    date: Date
    city_id: Optional[int] = Field(None, ge=1)
    city: Optional[str] = Field(None, max_length=120)
    lat: Optional[float] = Field(None, ge=-90, le=90, description="where they are; for a day of their own stops, where it begins")
    lng: Optional[float] = Field(None, ge=-180, le=180)
    start: Optional[str] = Field(None, pattern=CLOCK)
    end: Optional[str] = Field(None, pattern=CLOCK)
    pace: Optional[Literal["easy", "normal", "full"]] = None
    wishes: str = Field("", max_length=200)
    without: list[str] = Field(default_factory=list, max_length=60)
    stops: list[PlanStop] = Field(default_factory=list, max_length=20, description="the places of the day, meals included")
    keep_order: bool = Field(False, description="exactly these stops in this order; else they are put into the best one")
    fit: bool = Field(False, description="the day runs late: these stops in their order while they fit, else without the least important ones")
    fill: bool = Field(False, description="places may be added for them")
    use_trip: bool = Field(True, description="build the day around what their trip holds on it")
    on_time: bool = Field(False, description="today, and the next step stays the next one: they are on their way to it since [start], which may be past")


def _minutes(v: Optional[str]) -> Optional[int]:
    return int(v[:2]) * 60 + int(v[3:]) if v else None


@router.post("/day")
async def plan_day(body: PlanDayIn, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """{"card": the day}, or {"card": null, "notes": [why there is none]}."""
    if not intel_db.FEATURES["postgis"]:
        raise HTTPException(503, "day plans need the guide database; it starts after the next deploy")
    from ..intel.chat import blocks, day_plan, memory
    from ..intel.me import likes
    from ..intel.plans import draft
    from ..intel.plans.day import Stop
    from ..intel.plans.when import When
    from ..intel.trips.plan import Plan
    from . import intel_v2, trip_v2

    uid = intel_v2._uid(user)
    if await cache.incr_window(f"intel:plan:{uid}:{datetime.now(timezone.utc):%Y%m%d%H%M}", 120) > 30:
        raise HTTPException(429, "Too many changes at once; try again in a minute.")
    now = datetime.now(IST).replace(tzinfo=None)
    if not now.date() <= body.date <= now.date() + timedelta(days=400):
        raise HTTPException(422, "that day is over or too far away")
    town = await s.get(City, body.city_id) if body.city_id else None
    town = town or await day_plan.town_called(s, body.city)
    keys = [x.key for x in body.stops]
    if (town is None or town.id is None) and (ours := await draft.by_keys(s, keys)):
        town = await s.get(City, ours[0].city_id) or town
    if town is None and (at := [(x.lat, x.lng) for x in body.stops if x.lat is not None and x.lng is not None]) and not body.fill:
        town = SimpleNamespace(id=None, name=body.city or body.stops[0].name, aliases=[], lat=at[0][0], lng=at[0][1], state=None)
    if town is None:
        raise HTTPException(404, "this town is not known")
    trip: Optional[Plan] = None
    if body.use_trip:
        try:
            trip, *_ = await trip_v2.load(user)
        except Exception as exc:  # noqa: BLE001 - a day without what the trip holds is better than none
            logger.info("plan: the trip was not read: %s", exc)
    needs = day_plan.needs_of({m["key"]: m["value"] for m in await memory.items(s, uid)}, taste=await likes.of(s, user.id))
    needs["pace"] = body.pace or needs["pace"]
    own_order = body.keep_order or body.fit
    ask = draft.Ask(When((body.date,), _minutes(body.start), _minutes(body.end), True), wishes=body.wishes, without=body.without,
                    order=keys if own_order and keys else None, stays={x.key: x.stay for x in body.stops if x.stay},
                    at={x.key: _minutes(x.at) for x in body.stops if x.at}, on_time=body.on_time,
                    fit=body.fit, own={x.key for x in body.stops if x.own}, **needs)
    others = [Stop(x.key, x.name, x.lat, x.lng, stay=x.stay or 60, value=0.9, open=None if own_order else ((9 * 60, 20 * 60),), must=True)
              for x in body.stops if x.key[:2] in ("n:", "g:") and x.lat is not None and x.lng is not None]
    here = (body.lat, body.lng) if body.lat is not None and body.lng is not None else None
    if keys and not body.fill:
        t, made = await draft.rework(s, town, ask, keys, now=now, here=here, plan=trip, others=others)
    else:
        t, made = await draft.draft(s, town, ask, now=now, here=here, plan=trip, named=await draft.by_keys(s, keys), others=others)
    fields = draft.card(t, made, diet=ask.diet)
    if not fields:
        return {"card": None, "notes": [n["text"] for m in made for n in m.notes]}
    fields["asked"] = {k: v for k, v in {"pace": needs["pace"], "wishes": body.wishes, "without": body.without, "start": ask.when.start,
                                         "end": ask.when.end}.items() if v not in (None, "", [])}
    return {"card": blocks.day_timeline(**fields)}
