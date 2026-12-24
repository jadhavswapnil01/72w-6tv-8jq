"""Safest route: the ways Google offers between two points (and, when one way crosses an avoid or danger zone, a
detour around it), each scored by how far it runs through the risk zones active at that hour. The safest is the
one with the least weighted exposure; within a few percent of exposure the faster wins.
"""
from __future__ import annotations

import math
from datetime import datetime, timezone
from typing import Optional

from geoalchemy2.shape import to_shape
from shapely.geometry import LineString, Point
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .geo import google
from .geo.shapes import M_PER_DEG_LAT, _m_per_deg_lng
from .models import Zone
from .signals.zones import NOTICES, level_now

WEIGHT = {"caution": 1.0, "avoid": 4.0, "danger": 10.0}
GOOGLE_MODE = {"walk": "WALK", "drive": "DRIVE", "two_wheeler": "TWO_WHEELER"}
STEP_M = 25.0


def _sample(line: list[tuple[float, float]]) -> list[tuple[float, float]]:
    """Points every STEP_M metres along a [(lat, lng)] line."""
    out = [line[0]]
    for (a_lat, a_lng), (b_lat, b_lng) in zip(line, line[1:]):
        k = _m_per_deg_lng(a_lat)
        d = math.hypot((b_lat - a_lat) * M_PER_DEG_LAT, (b_lng - a_lng) * k)
        n = int(d // STEP_M)
        for i in range(1, n + 1):
            t = i * STEP_M / d
            out.append((a_lat + (b_lat - a_lat) * t, a_lng + (b_lng - a_lng) * t))
    out.append(line[-1])
    return out


async def _zones_near(s: AsyncSession, lines: list[list[tuple[float, float]]], at: datetime) -> list:
    """Zones within 60 m of any of the lines, valid at `at`."""
    geoms = [LineString([(lng, lat) for lat, lng in ln]) for ln in lines if len(ln) >= 2]
    if not geoms:
        return []
    found: dict[int, Zone] = {}
    for g in geoms:
        rows = (await s.execute(select(Zone).where(
            Zone.deleted.is_(False), Zone.valid_until > at, Zone.kind.notin_(NOTICES),
            func.ST_DWithin(func.Geography(Zone.geom), func.Geography(func.ST_GeomFromText(g.wkt, 4326)), 60)
        ))).scalars().all()
        for z in rows:
            found[z.id] = z
    return list(found.values())


def _exposure(line: list[tuple[float, float]], zones: list, at: datetime) -> tuple[float, list[dict]]:
    """(weighted metres in zones, [{id, title, level, metres}]) for a route."""
    pts = _sample(line)
    total, hits = 0.0, []
    for z in zones:
        lvl = level_now(z, at)
        if lvl is None:
            continue
        shape = to_shape(z.geom)
        near = shape.buffer(0.0002)  # about 20 m: a street along the edge counts
        metres = sum(STEP_M for lat, lng in pts if near.contains(Point(lng, lat)))
        if metres <= 0:
            continue
        w = WEIGHT.get(lvl, 1.0) * (0.6 if z.kind == "checking" else 1.0)
        total += metres * w
        hits.append({"id": z.id, "title": z.title, "level": lvl, "metres": int(metres), "category": z.category})
    hits.sort(key=lambda h: -WEIGHT.get(h["level"], 1) * h["metres"])
    return total, hits


def _detour_points(z, start: tuple[float, float], end: tuple[float, float]) -> list[tuple[float, float]]:
    """Two waypoints beside a zone, either side of the straight line from start to end."""
    lat0, lng0 = z.center_lat, z.center_lng
    k = _m_per_deg_lng(lat0)
    dx, dy = (end[1] - start[1]) * k, (end[0] - start[0]) * M_PER_DEG_LAT
    n = math.hypot(dx, dy) or 1.0
    px, py = -dy / n, dx / n                      # unit perpendicular, in metres
    off = min(max(z.radius_m, 80.0) + 150.0, 1500.0)
    return [(lat0 + side * py * off / M_PER_DEG_LAT, lng0 + side * px * off / k) for side in (1, -1)]


def _thin(line: list[tuple[float, float]], keep: int = 160) -> list[list[float]]:
    step = max(1, len(line) // keep)
    pts = line[::step]
    if pts[-1] != line[-1]:
        pts.append(line[-1])
    return [[round(a, 5), round(b, 5)] for a, b in pts]


async def _ranked(s: AsyncSession, start: tuple[float, float], end: tuple[float, float], mode: str, at: datetime,
                  traffic: bool = False) -> list[dict]:
    """The ways there scored for safety at `at`, safest first, at most three, each with its label and its worst level."""
    gmode = GOOGLE_MODE.get(mode, "WALK")
    found = await google.routes(start, end, gmode, traffic=traffic)
    if not found:
        return []
    zones = await _zones_near(s, [r["line"] for r in found], at)
    scored = []
    for r in found:
        exp, hits = _exposure(r["line"], zones, at)
        scored.append({**r, "exposure": exp, "zones": hits, "via": None})
    # One way only and it runs through an avoid or danger zone: try going round that zone.
    worst = min(scored, key=lambda r: r["exposure"])
    bad = [h for h in worst["zones"] if h["level"] in ("avoid", "danger")]
    if bad:
        z = next(z for z in zones if z.id == bad[0]["id"])
        for via in _detour_points(z, start, end):
            alt = await google.routes(start, end, gmode, via=via, alternatives=False, traffic=traffic)
            if not alt:
                continue
            r = alt[0]
            if r["seconds"] > worst["seconds"] * 1.8 + 600:
                continue                          # a detour this long is not a real option
            more = await _zones_near(s, [r["line"]], at)
            exp, hits = _exposure(r["line"], {z.id: z for z in [*zones, *more]}.values(), at)
            scored.append({**r, "exposure": exp, "zones": hits, "via": via})
    fastest = min(scored, key=lambda r: r["seconds"])
    floor = min(r["exposure"] for r in scored)
    ordered = sorted(scored, key=lambda r: (r["exposure"] > floor * 1.05 + 25, r["exposure"], r["seconds"]))
    out = []
    for i, r in enumerate(ordered[:3]):
        label = "Safest" if i == 0 else ("Fastest" if r is fastest else "Another way")
        if i == 0 and r is fastest:
            label = "Safest and fastest"
        worst_lvl = max((h["level"] for h in r["zones"]), key=lambda lv: WEIGHT.get(lv, 0), default=None)
        out.append({**r, "label": label, "worst": worst_lvl})
    return out


async def safest(s: AsyncSession, start: tuple[float, float], end: tuple[float, float], mode: str = "walk",
                 at: Optional[datetime] = None) -> list[dict]:
    """For a card in the chat, safest first: [{label, minutes, km, exposure, worst, zones, line, via}]."""
    return [{"label": r["label"], "minutes": max(1, round(r["seconds"] / 60)), "km": round(r["metres"] / 1000, 1),
             "exposure": round(r["exposure"]), "worst": r["worst"], "zones": r["zones"][:3],
             "line": _thin(r["line"]), "via": list(r["via"]) if r["via"] else None}
            for r in await _ranked(s, start, end, mode, at or datetime.now(timezone.utc))]


async def ways(s: AsyncSession, start: tuple[float, float], end: tuple[float, float], mode: str) -> list[dict]:
    """The ways there now for the map, with the traffic, safest first. The line keeps every bend: the phone compares the
    traveller's position with it."""
    from .geo.shapes import encode_polyline
    from .trips.roads import thin
    return [{"label": r["label"], "seconds": round(r["seconds"]), "metres": round(r["metres"]), "worst": r["worst"],
             "zones": [h["id"] for h in r["zones"]], "poly": encode_polyline([(lng, lat) for lat, lng in thin(r["line"], 2000)])}
            for r in await _ranked(s, start, end, mode, datetime.now(timezone.utc), traffic=True)]
