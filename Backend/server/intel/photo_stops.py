"""Photo ideas for the stops of a trip and for a place on the map: brings together what photo_ideas.py needs, the guide's place and
facts, the weather of that day, where people stand, and what the traveller likes."""
from __future__ import annotations

import asyncio
import logging
from datetime import date, datetime, timedelta
from typing import Any, Iterable, Optional

from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from . import photo_ideas as P
from . import photo_spots
from .chat import live
from .kb import pictures, serves, spots
from .me import likes
from .models import Fact, Place
from .plans.hours import light_of
from .signals import whom
from .trips.plan import Item

logger = logging.getLogger(__name__)
AT_DUSK = {"view", "beach", "lake", "hike"}      # with no time on the plan: the hour before sunset is what one goes for
TOPICS = ("photography", "tip", "best_time", "overview", "etiquette", "warnings", "dress_code")


def _clock(v: Optional[str]) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(v) if v and "T" in v else None
    except ValueError:
        return None


def times(start: Optional[str], end: Optional[str], day: date, kinds: Iterable[str], lat: float, lng: float) -> tuple[datetime, datetime, bool]:
    """(from, until, whether the plan says so). Without a time the best hour of such a place."""
    a, b = _clock(start), _clock(end)
    if a is not None:
        return a, b if b is not None and b > a else a + timedelta(minutes=75), True
    midnight = datetime(day.year, day.month, day.day)
    _, sets = light_of(lat, lng, day)
    if AT_DUSK & set(kinds):
        return midnight + timedelta(minutes=sets - 80), midnight + timedelta(minutes=sets + 20), False
    return midnight + timedelta(hours=9, minutes=30), midnight + timedelta(hours=11), False


async def _weather(lat: float, lng: float, day: date) -> Optional[dict]:
    try:
        return (await asyncio.wait_for(live.days(lat, lng), 4)).get(day.isoformat())
    except Exception as exc:  # noqa: BLE001 - without the weather the clock decides
        logger.info("photo ideas without weather: %s", type(exc).__name__)
        return None


async def _guide(s: AsyncSession, name: str, lat: float, lng: float, place_id: Optional[int], gid: Optional[str]) -> tuple[Optional[Place], list[Fact]]:
    p = await pictures.sight(s, name, lat, lng, place_id=place_id, google_id=gid, pictured=False)
    if p is None:
        return None, []
    return p, list((await s.execute(select(Fact).where(Fact.place_id == p.id, Fact.status == "active", or_(
        Fact.topic.in_(TOPICS), Fact.key.in_(("fee.camera", "fee.video")))).order_by(Fact.confidence.desc()).limit(60))).scalars())


async def of_place(s: Optional[AsyncSession], name: str, lat: float, lng: float, *, category: Optional[str] = None, place_id: Optional[int] = None, gid: Optional[str] = None,
                   start: Optional[str] = None, end: Optional[str] = None, day: date, taste: Any = None) -> dict:
    """{"name", "from", "until", "planned", "weather", "ideas", "first", "fee", "stay", "rises", "sets"}."""
    place, facts = await _guide(s, name, lat, lng, place_id, gid) if s is not None else (None, [])
    category = (place.category if place is not None else category) or ""
    does = serves.of(place) if place is not None else None
    a, b, planned = times(start, end, day, P.groups(name, category, does), lat, lng)
    wx, stand = await asyncio.gather(_weather(lat, lng, a.date()), photo_spots.stand(place, spots.reach_m(place)) if place is not None else asyncio.sleep(0))
    named = [{"name": st.get("title") or "", "lat": st.get("lat"), "lng": st.get("lng")} for st in ((place.details or {}).get("tour") or {}).get("stops") or []] if place is not None else []
    known = {d: taste[d] for d in ("street_food", "new_food", "restaurants", "local_life", "late")} if taste is not None else {}
    got = P.ideas(place.name if place is not None else name, category, lat, lng, a, b, facts=facts, does=does, wx=wx, stand=stand, spots=named, likes=known)
    return {"name": place.name if place is not None else name, "from": f"{a:%Y-%m-%dT%H:%M}", "until": f"{b:%Y-%m-%dT%H:%M}", "planned": planned,
            "weather": {k: wx.get(k) for k in ("icon", "text", "rain_pct", "max_c")} if wx else None, **got.model_dump(exclude_none=True)}


async def somebody(s: Optional[AsyncSession], account: str) -> tuple[Any, bool]:
    """(what they like, whether they travel alone)."""
    async def alone() -> bool:
        return str((await asyncio.to_thread(whom.profile_of, account)).get("tour_type") or "").lower() in ("individual", "solo")
    taste, one = await asyncio.gather(likes.of(s, account) if s is not None else asyncio.sleep(0), alone(), return_exceptions=True)
    return None if isinstance(taste, BaseException) else taste, one is True


async def of_items(s: Optional[AsyncSession], items: Iterable[Item], account: str, today: date) -> dict:
    """{"stops": in the order of the plan, "alone": bool}. A ride has ideas too; a stay and what nobody knows the place of have none."""
    taste, alone = await somebody(s, account)
    out = []
    for it in items:
        day = date.fromisoformat((it.start or "")[:10]) if it.start else today
        if it.kind == "travel":
            a, b, at = _clock(it.start), _clock(it.end), it.origin or it.to
            if a is None or at is None or at.lat is None:
                continue
            got = P.on_the_way(it.mode, at.lat, at.lng, a, b if b and b > a else a + timedelta(hours=2))
            if got.ideas:
                out.append({"item": it.id, "name": it.label(), "from": f"{a:%Y-%m-%dT%H:%M}", "planned": True, **got.model_dump(exclude_none=True)})
        elif it.kind == "visit" and it.place is not None and it.place.lat is not None and it.place.lng is not None:
            sp = it.place
            out.append({"item": it.id, **await of_place(s, sp.name, sp.lat, sp.lng, category=sp.category, place_id=sp.place_id, gid=sp.gplace, start=it.start, end=it.end,
                                                        day=day, taste=taste)})
    return {"stops": out, "alone": alone}
