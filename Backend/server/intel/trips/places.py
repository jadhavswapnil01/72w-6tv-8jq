"""Names on tickets and notes become places on the map: the city guide first (it knows the sights and their
cards), then Google geocoding biased to the city, then OpenStreetMap. Stations and airports are looked up as such
("CBE" and "Coimbatore Jn" are Coimbatore Junction railway station)."""
from __future__ import annotations

import asyncio
import logging
import re
from typing import Optional

from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km, norm
from ..common import cache
from ..geo import google, osm
from ..models import City, Place
from .plan import Item, Plan, Spot

logger = logging.getLogger(__name__)
TTL = 29 * 86400
STATION = re.compile(r"\b(jn|junction|station|stn|railway|terminus|central|cantt|halt|rly)\b", re.I)
AIRPORT = re.compile(r"\b(airport|international|domestic|terminal|aerodrome)\b", re.I)
BUS = re.compile(r"\b(bus stand|bus station|ksrtc|tnstc|setc|majestic|depot|kbs|cmbt)\b", re.I)


async def city_named(s: AsyncSession, name: Optional[str]) -> Optional[City]:
    if not name or len(name.strip()) < 3:
        return None
    n = norm(name)
    rows = (await s.execute(select(City).where(City.kind != "destination_area"))).scalars().all()
    exact = [c for c in rows if n in {norm(a) for a in [c.name, *(c.aliases or [])]}]
    if exact:
        return max(exact, key=lambda c: (c.kb_version or 0, c.trip_count or 0))
    return None


async def _guide_place(s: AsyncSession, name: str, city: Optional[City]) -> Optional[Place]:
    q = name.strip()
    if len(q) < 4:
        return None
    where = "city_id = :c AND " if city else ""
    rows = (await s.execute(text(
        f"SELECT id, similarity(lower(name), lower(:q)) AS sim FROM places WHERE {where}status = 'active' AND "
        "similarity(lower(name), lower(:q)) > 0.45 ORDER BY sim DESC, popularity DESC LIMIT 3"),
        {"q": q, **({"c": city.id} if city else {})})).all()
    return await s.get(Place, rows[0].id) if rows else None


def _query(sp: Spot, role: str) -> str:
    name = sp.name.strip()
    if role == "station" and not STATION.search(name):
        name = f"{name} railway station"
    elif role == "airport" and not AIRPORT.search(name):
        name = f"{name} airport"
    parts = [name]
    if sp.city and norm(sp.city) not in norm(name):
        parts.append(sp.city)
    return ", ".join(parts)


def role_of(it: Item, sp: Spot) -> str:
    if it.kind == "travel":
        if it.mode == "train" or STATION.search(sp.name) or (sp.code and it.mode in (None, "train")):
            return "station"
        if it.mode == "flight" or AIRPORT.search(sp.name):
            return "airport"
        if it.mode == "bus" or BUS.search(sp.name):
            return "bus"
        return "city"
    return "stay" if it.kind == "stay" else "visit"


def _names_it(hit: dict, words: set[str]) -> int:
    """How well a map hit fits the station asked for: by its own name, else by the town it is in."""
    said = lambda v: set(re.findall(r"[a-z]{3,}", str(v or "").lower()))  # noqa: E731
    return 2 if words & said(hit.get("name")) else 1 if words & said(hit.get("city")) else 0


async def _geocode(q: str, box: Optional[list[float]], hub: str = "") -> Optional[dict]:
    """[hub]: the name of a station or airport. The map lists others of the same district too, and not always last."""
    words = {w for w in re.findall(r"[a-z]{3,}", hub.lower()) if not (STATION.fullmatch(w) or AIRPORT.fullmatch(w))}

    async def produce() -> Optional[dict]:
        rough = None
        for r in await google.geocode(q, box):
            if r.get("lat") is None:
                continue
            hit = {"lat": r["lat"], "lng": r["lng"], "city": r.get("locality"), "src": "google"}
            known = {"locality", "airport", "transit_station", "train_station", "bus_station", "lodging",
                     "tourist_attraction", "point_of_interest"} & set(r.get("types") or [])
            if r.get("location_type") != "APPROXIMATE" or known:
                return hit
            rough = rough or hit           # most likely the town's centre: only when nothing better turns up
        hits = [h for h in await osm.search(q, bbox=box, limit=5) if h.get("lat") is not None]
        if hits:
            h = max(hits, key=lambda x: _names_it(x, words))          # the first of equals, as the map ranks them
            return {"lat": h["lat"], "lng": h["lng"], "city": h.get("city"), "src": "osm"}
        return rough or {}
    hit = await cache.cached(cache.key("tripgeo2", q, box), TTL, produce, keep=lambda v: v is not None)
    return hit or None


async def resolve(s: AsyncSession, sp: Spot, role: str, near: Optional[tuple[float, float]] = None) -> Spot:
    """[sp] with a position (and its guide place and city when known). Unchanged when nothing fits."""
    city = await city_named(s, sp.city)
    if sp.lat is not None and sp.lng is not None:
        if sp.place_id is None and role in ("visit", "stay"):
            p = await _guide_place(s, sp.name, city)
            if p and p.lat is not None and km(sp.lat, sp.lng, p.lat, p.lng) < 0.4:
                return sp.model_copy(update={"place_id": p.id, "city_id": p.city_id, "category": p.category})
        return sp.model_copy(update={"city_id": sp.city_id or (city.id if city else None)})
    if role in ("visit", "stay"):
        p = await _guide_place(s, sp.name, city)
        if p and p.lat is not None:
            return sp.model_copy(update={"lat": p.lat, "lng": p.lng, "place_id": p.id, "city_id": p.city_id,
                                         "category": p.category, "city": sp.city or (city.name if city else None)})
    if role == "city" and city is None:
        city = await city_named(s, sp.name)
    if role == "city" and city is not None:
        return sp.model_copy(update={"lat": city.lat, "lng": city.lng, "city_id": city.id, "city": city.name})
    box = None
    if city and city.bbox and len(city.bbox) == 4:
        d = 0.15
        box = [city.bbox[0] - d, city.bbox[1] - d, city.bbox[2] + d, city.bbox[3] + d]
    hit = await _geocode(_query(sp, role), box, sp.name if role in ("station", "airport") else "")
    if hit is None and role in ("visit", "stay") and sp.address:
        hit = await _geocode(f"{sp.address}", box)
    if hit is None and role == "station" and sp.code:
        hit = await _geocode(f"{sp.code} railway station", box)
    if hit is None:
        return sp.model_copy(update={"city_id": city.id if city else None})
    if near and km(near[0], near[1], hit["lat"], hit["lng"]) > 2500:
        return sp                      # a namesake on the other side of the country
    return sp.model_copy(update={"lat": hit["lat"], "lng": hit["lng"], "city": sp.city or hit.get("city")
                                 or (city.name if city else None), "city_id": city.id if city else None})


async def resolve_plan(s: AsyncSession, items: list[Item]) -> list[str]:
    """Positions for every place on [items] (in place). Returns the names that could not be found."""
    missing: list[str] = []

    async def one(it: Item, attr: str) -> None:
        sp = getattr(it, attr)
        if sp is None:
            return
        try:
            new = await asyncio.wait_for(resolve(s, sp, role_of(it, sp)), 25)
        except Exception as exc:  # noqa: BLE001 - an unplaced name is shown as such
            logger.info("trip place %s: %s", sp.name, exc)
            new = sp
        setattr(it, attr, new)
        if new.lat is None:
            missing.append(sp.name)

    # One at a time: the session is shared and OpenStreetMap allows one request a second.
    for it in items:
        for attr in ("origin", "to", "place"):
            await one(it, attr)
    return missing


def cities_of(plan: Plan) -> list[str]:
    out: list[str] = []
    for it in plan.items:
        for sp in (it.origin, it.to, it.place):
            if sp and sp.city and sp.city not in out:
                out.append(sp.city)
    return out
