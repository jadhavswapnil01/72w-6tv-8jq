"""OS geofences for the phone (plan section 10).

Android watches at most 100 circles per app, with low-power location, even while Saarthi is closed. This picks the
99 that matter most around a traveller (level in the next 12 hours, closeness, and their trip's stops for today and
tomorrow), splits long road corridors into a few circles, and adds one "refresh" circle around where the set was
chosen: leaving it wakes the phone to ask for the next set, so the limit never matters wherever the traveller goes.

Each fence carries what the phone needs to decide offline whether to warn when it is entered: the zone's schedule
or hourly pattern, its real shape (encoded rings) and the words for the notification.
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
from .models import Zone
from .signals.taxonomy import CATEGORIES

MAX_FENCES = 99
SEARCH_KM = 40.0
TRIP_KM = 6.0
MIN_RADIUS_M = 100.0        # Google's advice: smaller circles miss entries
CORRIDOR_SPLIT_M = 1500.0   # a corridor wider than this as one circle would warn far from the road
REFRESH_MIN_M, REFRESH_MAX_M = 1500.0, 5000.0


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


async def pick(s: AsyncSession, uid: str, lat: float, lng: float, limit: int = MAX_FENCES,
               now: Optional[datetime] = None) -> dict:
    now = now or datetime.now(timezone.utc)
    stops = _trip_stops(await _watch(uid), now)
    found: dict[int, Zone] = {}
    for p_lat, p_lng, radius_km in [(lat, lng, SEARCH_KM)] + [(a, b, TRIP_KM) for a, b, _ in stops]:
        rows = (await s.execute(select(Zone).where(
            Zone.deleted.is_(False), Zone.valid_until > now,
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

    room = max(1, min(limit, MAX_FENCES))
    fences, dropped_km = [], []
    for weight, edge_km, z, peak in ranked:
        cs = circles(z)
        if len(fences) + len(cs) > room:
            dropped_km.append(edge_km)
            continue
        cat = CATEGORIES.get(z.category)
        base = {
            "zone_id": z.id, "kind": z.kind, "level": z.level, "peak": peak, "title": z.title,
            "advice": z.advice, "category_label": cat.label if cat else z.category,
            "schedule": z.schedule or [], "hourly": (z.recurrence or {}).get("hourly"),
            "valid_until": z.valid_until.isoformat() if z.valid_until else None,
            "rings": shapes.rings(to_shape(z.geom)), "weight": round(weight, 3),
        }
        for i, (c_lat, c_lng, r) in enumerate(cs):
            fences.append({**base, "id": f"z{z.id}" if len(cs) == 1 else f"z{z.id}.{i}",
                           "lat": round(c_lat, 6), "lng": round(c_lng, 6), "radius_m": round(r)})
    # Leaving the refresh circle asks for the next set: sooner when zones were left out for lack of room.
    radius = REFRESH_MAX_M
    if dropped_km:
        radius = min(REFRESH_MAX_M, max(REFRESH_MIN_M, min(dropped_km) * 1000.0))
    return {"fences": fences, "refresh": {"lat": round(lat, 6), "lng": round(lng, 6), "radius_m": round(radius)},
            "considered": len(ranked), "generated_at": now.isoformat()}
