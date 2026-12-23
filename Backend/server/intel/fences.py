"""OS geofences for the phone (plan section 10).

Android watches at most 100 circles per app, with low-power location, even while Saarthi is closed. This picks the
99 that matter most around a traveller (level in the next 12 hours, closeness, and their trip's stops for today and
tomorrow), splits long road corridors into a few circles, and adds one "refresh" circle around where the set was
chosen: leaving it wakes the phone to ask for the next set, so the limit never matters wherever the traveller goes.

Each fence carries what the phone needs to decide offline whether to warn when it is entered: the zone's schedule
or hourly pattern, its real shape (encoded rings) and the words for the notification.

The same mechanism serves two quieter kinds, when the traveller wants travel tips: an "arrival" circle around the
next trip city (entering it offers the city's arrival brief) and "place" circles around the best-known sights
within walking distance (staying a while at one gives one short tip: a scam to watch for first, else the most useful
line of its card).
"""
from __future__ import annotations

import math
from datetime import datetime, timedelta, timezone
from typing import Optional

from geoalchemy2.shape import to_shape
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .alerts import LEVEL_W, _day, _peak, _watch
from .cities import km
from .geo import shapes
from .models import City, Fact, Place, Zone
from .signals.taxonomy import CATEGORIES
from .signals.zones import NOTICES

MAX_FENCES = 99
SEARCH_KM = 40.0
TRIP_KM = 6.0
MIN_RADIUS_M = 100.0        # Google's advice: smaller circles miss entries
CORRIDOR_SPLIT_M = 1500.0   # a corridor wider than this as one circle would warn far from the road
REFRESH_MIN_M, REFRESH_MAX_M = 1500.0, 5000.0
ARRIVAL_HOURS = 48          # trip cities reached within this time get an arrival circle
MAX_ARRIVALS = 2
PLACE_KM = 3.0              # sights within this distance get a dwell circle
MAX_PLACES = 12
PLACE_SQUEEZE = 6           # when zones need the room, places keep at most this many
PLACE_RADIUS = {"park": 250, "nature": 300, "zoo": 250, "viewpoint": 150, "heritage": 150, "religious": 120,
                "museum": 120, "market": 150, "trek": 300}
SERVICE = ("atm", "toilets", "fuel", "pharmacy", "clinic", "hospital", "police", "information", "transport")
KINDS = ("zones", "arrival", "places")


def _point(lng: float, lat: float):
    return func.ST_SetSRID(func.ST_MakePoint(lng, lat), 4326)


def circles(z: Zone) -> list[tuple[float, float, float]]:
    """The circles that cover a zone: one, or 2 to 5 along a long corridor. (lat, lng, radius_m)."""
    one = [(z.center_lat, z.center_lng, max(MIN_RADIUS_M, z.radius_m))]
    if z.shape != "corridor" or z.radius_m <= CORRIDOR_SPLIT_M:
        return one
    rect = to_shape(z.geom).minimum_rotated_rectangle
    if rect.geom_type != "Polygon":
        return one
    c = list(rect.exterior.coords)[:4]                       # (lng, lat)

    def m(a, b) -> float:
        return km(a[1], a[0], b[1], b[0]) * 1000.0

    def mid(a, b) -> tuple[float, float]:
        return (a[0] + b[0]) / 2, (a[1] + b[1]) / 2

    e1, e2 = m(c[0], c[1]), m(c[1], c[2])
    if e1 >= e2:
        a, b, width, length = mid(c[1], c[2]), mid(c[3], c[0]), e2, e1
    else:
        a, b, width, length = mid(c[0], c[1]), mid(c[2], c[3]), e1, e2
    n = min(5, max(2, math.ceil(length / max(width * 2.0, 600.0))))
    r = max(MIN_RADIUS_M, math.hypot(width / 2.0, length / n / 2.0) * 1.05)
    return [(a[1] + (b[1] - a[1]) * (i + 0.5) / n, a[0] + (b[0] - a[0]) * (i + 0.5) / n, r) for i in range(n)]


def _trip_stops(w: Optional[dict], now: datetime) -> list[tuple[float, float, float]]:
    """Trip stops for today and tomorrow, with how much they count (today more)."""
    out = []
    for st in (w or {}).get("trip") or []:
        a, b = _day(st.get("start")), _day(st.get("end")) or _day(st.get("start"))
        if a is None or b is None or b + timedelta(days=1) < now or a > now + timedelta(hours=30):
            continue
        out.append((st["lat"], st["lng"], 0.6 if a <= now + timedelta(hours=12) else 0.4))
    return out[:6]


def _box(lat: float, lng: float, km_: float) -> tuple[float, float, float, float]:
    d_lat = km_ / 111.0
    d_lng = km_ / (111.0 * max(0.2, math.cos(math.radians(lat))))
    return lat - d_lat, lng - d_lng, lat + d_lat, lng + d_lng


def _in_city(c: City, lat: float, lng: float, margin_km: float = 0.0) -> bool:
    if c.bbox and len(c.bbox) == 4:
        south, west, north, east = c.bbox
        d_lat = margin_km / 111.0
        d_lng = margin_km / (111.0 * max(0.2, math.cos(math.radians(lat))))
        return south - d_lat <= lat <= north + d_lat and west - d_lng <= lng <= east + d_lng
    return km(lat, lng, c.lat, c.lng) <= 8.0 + margin_km


def city_radius_m(c: City) -> float:
    """A circle that is entered on the way into town, not 40 km out: half the box, 2 to 12 km."""
    if c.bbox and len(c.bbox) == 4:
        south, west, north, east = c.bbox
        corner = max(km(c.lat, c.lng, a, b) for a in (south, north) for b in (west, east))
        return min(12000.0, max(2000.0, corner * 500.0))
    return 5000.0


async def arrivals(s: AsyncSession, w: Optional[dict], lat: float, lng: float, now: datetime) -> list[dict]:
    """A circle around each trip city reached in the next two days that has a guide and is not where the phone is."""
    stops = []
    for st in (w or {}).get("trip") or []:
        a, b = _day(st.get("start")), _day(st.get("end")) or _day(st.get("start"))
        if a is None or b is None or b + timedelta(days=1) < now or a > now + timedelta(hours=ARRIVAL_HOURS):
            continue
        stops.append((st["lat"], st["lng"], a))
    if not stops:
        return []
    cities = (await s.execute(select(City).where(City.kb_version > 0))).scalars().all()
    out: dict[int, dict] = {}
    for s_lat, s_lng, start in sorted(stops, key=lambda x: x[2]):
        c = next((c for c in cities if _in_city(c, s_lat, s_lng, 5.0)), None)
        if c is None or c.id in out or _in_city(c, lat, lng, 5.0):
            continue
        brief = (c.meta or {}).get("kb_arrival") or {}
        step = next(iter(brief.get("first_steps") or []), None)
        body = brief.get("headline") or (step or {}).get("text") or ""
        out[c.id] = {"id": f"a{c.id}", "type": "arrival", "city_id": c.id, "title": f"Welcome to {c.name}",
                     "body": ((body + ". ") if body else "") + "Getting around, prices and what to watch out for.",
                     "lat": round(c.lat, 6), "lng": round(c.lng, 6), "radius_m": round(city_radius_m(c))}
        if len(out) >= MAX_ARRIVALS:
            break
    return list(out.values())


def place_tip(p: Place, scams: list[str]) -> Optional[str]:
    """One line worth a notification at the place: a known scam first, then its card's warning, tip or basics."""
    card = (p.details or {}).get("card") or {}

    def short(t: Optional[str]) -> str:
        t = " ".join((t or "").split()).rstrip(".")
        return t if 0 < len(t) <= 150 else ""

    for t in scams:
        if short(t):
            return f"Watch out: {short(t)}"
    for t in card.get("warnings") or []:
        if short(t):
            return f"Watch out: {short(t)}"
    for t in card.get("tips") or []:
        if short(t):
            return short(t)
    basics = [x for x in (short(card.get("tickets")), short(card.get("hours"))) if x]
    if basics:
        return " · ".join(basics[:2])
    return None


async def places(s: AsyncSession, lat: float, lng: float) -> list[dict]:
    """The best-known sights within walking distance, each with its tip; nearest and best-known first."""
    south, west, north, east = _box(lat, lng, PLACE_KM)
    rows = list((await s.execute(select(Place).where(
        Place.status == "active", Place.category.notin_(SERVICE), Place.lat.between(south, north),
        Place.lng.between(west, east)).order_by(Place.popularity.desc()).limit(60))).scalars().all())
    if not rows:
        return []
    scams: dict[int, list[str]] = {}
    for f in (await s.execute(select(Fact).where(
            Fact.place_id.in_([p.id for p in rows]), Fact.topic == "scams", Fact.status == "active",
            Fact.confidence >= 0.5).order_by(Fact.confidence.desc()))).scalars():
        scams.setdefault(f.place_id, []).append(f.text)
    from .kb import tour

    top = max(p.popularity for p in rows) or 1.0
    ranked = []
    for p in rows:
        d = km(lat, lng, p.lat, p.lng)
        guide = tour.current(p) is not None  # a written tour: the tip offers "Guide me"
        tip = place_tip(p, scams.get(p.id, [])) or ("Saarthi can show you around, stop by stop" if guide else None)
        if d > PLACE_KM or not tip:
            continue
        ranked.append((0.6 * (p.popularity / top) + 0.4 * math.exp(-d / 1.5) + (0.1 if guide else 0), p, tip, guide))
    ranked.sort(key=lambda r: -r[0])
    return [{"id": f"p{p.id}", "type": "place", "place_id": p.id, "city_id": p.city_id, "title": p.name,
             "body": tip, "lat": round(p.lat, 6), "lng": round(p.lng, 6), "guide": guide,
             "radius_m": PLACE_RADIUS.get(p.category, 150)} for _, p, tip, guide in ranked[:MAX_PLACES]]


async def pick(s: AsyncSession, uid: str, lat: float, lng: float, limit: int = MAX_FENCES,
               now: Optional[datetime] = None, kinds: tuple[str, ...] = ("zones",)) -> dict:
    now = now or datetime.now(timezone.utc)
    w = await _watch(uid)
    stops = _trip_stops(w, now)
    room = max(1, min(limit, MAX_FENCES))
    extra = await arrivals(s, w, lat, lng, now) if "arrival" in kinds else []
    sights = await places(s, lat, lng) if "places" in kinds else []
    if "zones" not in kinds:
        fences = (extra + sights)[:room]
        radius = min(REFRESH_MAX_M, PLACE_KM * 1000.0 * 0.8) if sights else REFRESH_MAX_M
        return {"fences": fences, "refresh": {"lat": round(lat, 6), "lng": round(lng, 6), "radius_m": round(radius)},
                "considered": 0, "generated_at": now.isoformat()}
    found: dict[int, Zone] = {}
    for p_lat, p_lng, radius_km in [(lat, lng, SEARCH_KM)] + [(a, b, TRIP_KM) for a, b, _ in stops]:
        rows = (await s.execute(select(Zone).where(
            Zone.deleted.is_(False), Zone.valid_until > now, Zone.kind.notin_(NOTICES),
            func.ST_DWithin(func.Geography(Zone.geom), func.Geography(_point(p_lng, p_lat)), radius_km * 1000.0))
            .order_by(func.ST_Distance(func.Geography(Zone.geom), func.Geography(_point(p_lng, p_lat))))
            .limit(400))).scalars().all()
        for z in rows:
            found[z.id] = z

    ranked: list[tuple[float, float, Zone, str]] = []
    for z in found.values():
        peak, _ = _peak(z, now, hours=12)
        if peak is None:
            continue
        edge_km = max(0.0, km(lat, lng, z.center_lat, z.center_lng) - z.radius_m / 1000.0)
        weight = LEVEL_W[peak] * (0.75 if z.kind == "checking" else 1.0) * math.exp(-edge_km / 10.0)
        for s_lat, s_lng, boost in stops:
            d = max(0.0, km(s_lat, s_lng, z.center_lat, z.center_lng) - z.radius_m / 1000.0)
            if d <= TRIP_KM:
                weight = max(weight, LEVEL_W[peak] * boost * math.exp(-d / 3.0))
        ranked.append((weight, edge_km, z, peak))
    ranked.sort(key=lambda r: -r[0])

    zone_room = max(1, room - len(extra) - min(len(sights), PLACE_SQUEEZE))
    fences, dropped_km = [], []
    for weight, edge_km, z, peak in ranked:
        cs = circles(z)
        if len(fences) + len(cs) > zone_room:
            dropped_km.append(edge_km)
            continue
        cat = CATEGORIES.get(z.category)
        base = {
            "type": "zone", "zone_id": z.id, "kind": z.kind, "level": z.level, "peak": peak, "title": z.title,
            "advice": z.advice, "category_label": cat.label if cat else z.category,
            "schedule": z.schedule or [], "hourly": (z.recurrence or {}).get("hourly"),
            "valid_until": z.valid_until.isoformat() if z.valid_until else None,
            "rings": shapes.rings(to_shape(z.geom)), "weight": round(weight, 3),
        }
        for i, (c_lat, c_lng, r) in enumerate(cs):
            fences.append({**base, "id": f"z{z.id}" if len(cs) == 1 else f"z{z.id}.{i}",
                           "lat": round(c_lat, 6), "lng": round(c_lng, 6), "radius_m": round(r)})
    left = room - len(fences) - len(extra)
    fences = fences + extra + sights[:max(0, left)]
    # Leaving the refresh circle asks for the next set: sooner when zones were left out for lack of room, and before
    # the walk leaves the sights it knows about.
    radius = REFRESH_MAX_M
    if dropped_km:
        radius = min(REFRESH_MAX_M, max(REFRESH_MIN_M, min(dropped_km) * 1000.0))
    if sights:
        radius = min(radius, PLACE_KM * 1000.0 * 0.8)
    return {"fences": fences, "refresh": {"lat": round(lat, 6), "lng": round(lng, 6), "radius_m": round(radius)},
            "considered": len(ranked), "generated_at": now.isoformat()}
