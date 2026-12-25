"""A poster of a tour, photographed by a traveller: read, shown to them as an offer, and only with their yes given to others.

The picture itself is never kept. What was read lies sealed for two hours; shared, it goes to the developer as a draft, without a word about
who sent it."""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import secrets
from datetime import datetime
from typing import Optional

from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km
from ..common import kept
from ..models import City, PlanSource
from . import best, read
from .draft import AROUND_KM

logger = logging.getLogger(__name__)
KIND, KEEP_S = "poster", 2 * 3600


async def _find(s: AsyncSession, city: City, stops: list) -> None:
    """What the guide does not have: the map may. A tour goes to ten places, and the day somebody makes of it should have them all."""
    from ..trips import places
    from ..trips.plan import Spot
    try:
        async with asyncio.timeout(8):
            for x in stops:
                at = await places.resolve(s, Spot(name=x.name, city=city.name), "visit")
                if at.lat is not None and km(at.lat, at.lng, city.lat, city.lng) <= AROUND_KM and km(at.lat, at.lng, city.lat, city.lng) > 0.05:
                    x.place_id, x.lat, x.lng = at.place_id, at.lat, at.lng
    except Exception as exc:  # noqa: BLE001 - then they are named, but not on the map
        logger.info("poster: places not looked up: %s", type(exc).__name__)


async def look(s: AsyncSession, uid: str, photos: list[bytes], near: Optional[City], town_of, now: datetime) -> dict:
    """{"id", "city", "offers", "contact"}; no offers when it is no such poster. [town_of]: finds a town by its name. Raises LLMError."""
    x, page = await read.poster(photos, near.name if near else "")
    city = await town_of(x.town) if x.town.strip() else None
    city = city if city is not None and getattr(city, "id", None) else near
    names = [city.name, *(city.aliases or [])] if city else [x.town]
    got = read.checked(x, page, await best.sights(s, city) if city else [], names, now.date(), seen=True)
    if not got.offers:
        logger.info("poster: nothing read (%s), %d offers seen", got.why, len(x.offers))
        return {"id": None, "offers": []}
    if city is not None:
        await _find(s, city, [stop for o in got.offers for stop in o.stops if stop.place_id is None][:12])
    data = {"uid": uid, "city_id": city.id if city else None, "town": city.name if city else x.town[:80], "seen_on": now.date().isoformat(),
            "offers": [o.model_dump(mode="json", exclude_none=True) for o in got.offers], "contact": got.contact.model_dump(mode="json", exclude_none=True) if got.contact else None}
    token = secrets.token_hex(12)
    await kept.put(token, KIND, "read", data, keep_s=KEEP_S)
    return {"id": token, "city": {"id": data["city_id"], "name": data["town"]}, "offers": data["offers"], "contact": data["contact"], "seen_on": data["seen_on"]}


async def share(s: AsyncSession, uid: str, token: str, now: datetime) -> bool:
    """Gives what stood on it to the others, as a draft that somebody looks at first."""
    row = await kept.get(token)
    if row is None or row.data.get("uid") != uid or not row.data.get("city_id"):
        return False
    d = row.data
    key = hashlib.sha256(json.dumps([d["contact"], [(o["title"], [x["name"] for x in o.get("stops") or []]) for o in d["offers"]]], sort_keys=True).encode()).hexdigest()[:40]
    await s.execute(insert(PlanSource).values(
        city_id=d["city_id"], key=key, url=None, site="Poster", title=((d["contact"] or {}).get("name") or "Poster")[:200], kind="poster", state="draft", found_at=now,
        read_at=now, seen_on=datetime.fromisoformat(d["seen_on"]).date(), offers=d["offers"], contact=d["contact"], why="Photographed by a traveller").on_conflict_do_nothing())
    await s.commit()
    return True
