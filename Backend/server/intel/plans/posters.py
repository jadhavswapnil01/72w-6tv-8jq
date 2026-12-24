"""A poster of a tour, photographed by a traveller: read, shown to them as an offer, and only with their yes given to others.

The picture itself is never kept. What was read lies sealed for two hours; shared, it goes to the developer as a draft, without a word about
who sent it."""
from __future__ import annotations

import hashlib
import json
import secrets
from datetime import datetime
from typing import Optional

from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..common import kept
from ..models import City, PlanSource
from . import best, read

KIND, KEEP_S = "poster", 2 * 3600


async def look(s: AsyncSession, uid: str, photos: list[bytes], near: Optional[City], town_of, now: datetime) -> dict:
    """{"id", "city", "offers", "contact"}; no offers when it is no such poster. [town_of]: finds a town by its name. Raises LLMError."""
    x, page = await read.poster(photos, near.name if near else "")
    city = await town_of(x.town) if x.town.strip() else None
    city = city if city is not None and getattr(city, "id", None) else near
    names = [city.name, *(city.aliases or [])] if city else [x.town]
    got = read.checked(x, page, await best.sights(s, city) if city else [], names, now.date(), seen=True)
    if not got.offers:
        return {"id": None, "offers": []}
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
