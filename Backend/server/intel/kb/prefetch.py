"""Which city guides a phone should hold, and when to download them.

The guide of the next stop on the itinerary is on the phone before the traveller gets there: as soon as they
are within NEAR_KM of it (in a nearby city, on the way) or 3 days before the stop starts, on any network
(packs are small). At the latest it comes on arrival, when the city they are in has no guide on the phone.
Later stops come on Wi-Fi in the 10 days before. A city without a guide yet is built first (build.want). A hamlet on
the way gets no guide of its own: the nearest bigger town's guide comes instead.
"""
from __future__ import annotations

import logging
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import cities
from ..cities import ATTACH_KM, km, parse_day
from ..common import cache
from ..geo import towns
from ..models import City
from . import build, skeleton, vectors

logger = logging.getLogger(__name__)
NEAR_KM = 150.0
SOON_DAYS = 3
WIFI_DAYS = 10
MIN_PLACES = 15              # fewer known places than this is not a town worth a guide of its own
NEAREST_KM = 60.0            # how far the guide used instead may be
THIN_KM = 20.0               # and how far a finished one that is better than a few places
IST = timezone(timedelta(hours=5, minutes=30))


async def city_at(s: AsyncSession, lat: float, lng: float, register: bool = True) -> Optional[City]:
    """The registry city containing a point: its box, else the nearest centre within ATTACH_KM. An unknown town
    is looked up (once per 2 km cell a week) and added, so the places travellers go get guides."""
    near = (await s.execute(select(City).where(func.abs(City.lat - lat) < 0.5,
                                               func.abs(City.lng - lng) < 0.5))).scalars().all()
    inside = [c for c in near if c.bbox and c.bbox[0] <= lat <= c.bbox[2] and c.bbox[1] <= lng <= c.bbox[3]
              and c.kind != "destination_area"]
    if inside:
        return min(inside, key=lambda c: (c.bbox[2] - c.bbox[0]) * (c.bbox[3] - c.bbox[1]))
    close = sorted((km(lat, lng, c.lat, c.lng), c) for c in near)
    if close and close[0][0] <= ATTACH_KM:
        return close[0][1]
    if not register:
        return None
    cell = cache.key("intel:kb:cell", round(lat / 0.02), round(lng / 0.02))
    if await cache.get_json(cell) is not None:
        return None
    await cache.set_json(cell, 1, 7 * 86400)
    try:
        r = await cities.town_for(lat, lng, towns.at(lat, lng))
    except Exception as exc:  # noqa: BLE001
        logger.info("prefetch: no city at %.3f,%.3f: %s", lat, lng, exc)
        return None
    if not r or r.get("kind") == "destination_area":
        return None
    known = await skeleton.known_places(r["lat"], r["lng"], r.get("bbox"))
    if known is not None and known < MIN_PLACES:
        logger.info("prefetch: %s has %d known places; not registered", r["name"], known)
        return None
    return await cities.upsert(s, r)


async def nearest_guide(s: AsyncSession, lat: float, lng: float) -> Optional[City]:
    """The closest town that has a guide, a finished one before a thin one."""
    d = NEAREST_KM / 111.0
    rows = (await s.execute(select(City).where(City.kb_version > 0, func.abs(City.lat - lat) < d,
                                               func.abs(City.lng - lng) < d * 1.3))).scalars().all()
    near = [(c.kb_status != "ready", km(lat, lng, c.lat, c.lng), c) for c in rows if not build.set_aside(c)]
    near = sorted((x for x in near if x[1] <= NEAREST_KM), key=lambda x: x[:2])
    return near[0][2] if near else None


async def serving(s: AsyncSession, c: Optional[City], lat: float, lng: float) -> Optional[City]:
    """The guide that serves this point: the town's own, but for a hamlet the one of the town beside it."""
    if c is None or build.set_aside(c):
        return await nearest_guide(s, lat, lng)
    places = ((c.meta or {}).get("kb_counts") or {}).get("places")
    if not c.pilot and c.kb_status != "ready" and places is not None and int(places) < MIN_PLACES:
        other = await nearest_guide(s, lat, lng)
        if other is not None and other.kb_status == "ready" and km(lat, lng, other.lat, other.lng) <= THIN_KM:
            return other
    return c


def _today() -> date:
    return datetime.now(IST).date()


async def plan(s: AsyncSession, lat: Optional[float], lng: Optional[float], trip: list[dict],
               have: dict[int, int]) -> dict:
    today = _today()
    out: dict[int, dict] = {}

    def add(c: City, reason: str, download: str, distance: Optional[float] = None, start: Optional[date] = None):
        prev = out.get(c.id)
        order = {"now": 0, "wifi": 1, "later": 2}
        if prev and order[prev["download"]] <= order[download]:
            return
        out[c.id] = {"city": c, "reason": reason, "download": download,
                     "distance_km": round(distance, 1) if distance is not None else None,
                     "starts": start.isoformat() if start else None}

    def small(c: Optional[City]) -> bool:
        return c is None or build.set_aside(c)

    here = None
    if lat is not None and lng is not None:
        here = await city_at(s, lat, lng)
        if small(here):
            other = await nearest_guide(s, lat, lng)
            if other:
                add(other, "near", "now", km(lat, lng, other.lat, other.lng))
        if here and not small(here):
            add(here, "here", "now", 0.0)

    # Itinerary stops still ahead (or under way), in date order; stops without dates keep their order.
    stops = []
    for i, d in enumerate(trip[:40]):
        start, end = parse_day(d.get("start")), parse_day(d.get("end"))
        if (end or start) and (end or start) < today:
            continue
        stops.append((start or date.max, i, d, start))
    stops.sort(key=lambda t: (t[0], t[1]))
    looked_up = 0
    next_done = False
    for _, _, d, start in stops:
        c = await city_at(s, d["lat"], d["lng"], register=looked_up < 3)
        looked_up += 1
        c = await serving(s, c, d["lat"], d["lng"])
        if c is None or (here and c.id == here.id):
            continue
        dist = km(lat, lng, c.lat, c.lng) if lat is not None and lng is not None else None
        days = (start - today).days if start else None
        soon = days is not None and days <= SOON_DAYS
        near = dist is not None and dist <= NEAR_KM
        if not next_done:
            next_done = True
            add(c, "next", "now" if (soon or near) else ("wifi" if days is None or days <= WIFI_DAYS else "later"),
                dist, start)
        else:
            add(c, "trip", "now" if soon and near else ("wifi" if days is None or days <= WIFI_DAYS else "later"),
                dist, start)

    # A traveller is there or goes there: these towns are in use (cities.in_use).
    now = datetime.now(timezone.utc)
    stale = [e["city"] for e in out.values() if not e["city"].last_seen or now - e["city"].last_seen > timedelta(hours=1)]
    for c in stale:
        c.last_seen = now
    if stale:
        await s.commit()

    items = []
    building = False
    for e in out.values():
        c: City = e.pop("city")
        ready = (c.kb_version or 0) > 0
        if not ready and e["download"] != "later":
            await build.want(c.id)
            building = True
        m = c.meta or {}
        items.append({
            **e,
            "city": {"id": c.id, "name": c.name, "state": c.state, "lat": c.lat, "lng": c.lng,
                     "aliases": c.aliases or []},
            "kb": {"status": c.kb_status, "version": c.kb_version or 0, "bytes": m.get("kb_pack_bytes"),
                   "refreshed_at": c.kb_refreshed_at.isoformat() if c.kb_refreshed_at else None,
                   "vectors": vec.get("stamp") if (vec := m.get("kb_vec") or {}).get("bytes") else None},
            "current": ready and have.get(c.id, 0) >= c.kb_version,
            "pack_url": f"/v2/cities/{c.id}/kb/pack" if ready else None,
            # The same guide under /knowledge-base (the assistant's offline search on current app versions).
            "legacy_guide": m.get("kb_legacy"),
        })
    items.sort(key=lambda x: ({"now": 0, "wifi": 1, "later": 2}[x["download"]],
                              {"here": 0, "near": 0, "next": 1, "trip": 2}[x["reason"]]))
    # Hidden, deleted or unknown here: the phone puts it away (names: the same guides in their older form).
    held = {c.id: c for c in (await s.execute(select(City).where(City.id.in_(list(have))))).scalars()} if have else {}
    gone = [i for i in have if i not in held or "kb_hidden" in (held[i].meta or {}) or (
        not held[i].kb_version and "kb_last" in (held[i].meta or {}))]
    names = {n for i in gone if i in held for n in [((held[i].meta or {}).get("kb_legacy") or {}).get("name"), held[i].name, *(held[i].aliases or [])] if n}
    # Phones check again sooner while a guide they need is being built, or when the next stop is close.
    near_next = any(x["reason"] == "next" and x["download"] != "now" for x in items) and lat is not None
    return {"cities": items, "check_again_s": 900 if building else (1800 if near_next else 6 * 3600),
            "gone": gone, "gone_names": sorted(names), "basics": vectors.basics_stamp(), "near_km": NEAR_KM, "server_time": datetime.now(timezone.utc).isoformat()}
