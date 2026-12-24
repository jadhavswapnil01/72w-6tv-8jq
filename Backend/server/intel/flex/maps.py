"""A small piece of the map as shapes to draw (GET /v2/flex/map): water, green, rivers, roads and rails around a town, from OpenStreetMap.

The app draws them into pictures of a trip, in its own colours and with the credit on it. Google's map may not be used for that. Borders
are not asked for: which line is right is not ours to say."""
from __future__ import annotations

import asyncio
import logging
import math
from typing import Optional

from shapely import make_valid
from shapely.geometry import LineString, MultiLineString, Point, Polygon, box
from shapely.geometry.base import BaseGeometry
from shapely.ops import linemerge, polygonize, unary_union

from ..common import cache
from ..geo import osm

logger = logging.getLogger(__name__)

CREDIT = "© OpenStreetMap contributors"
KEPT_S = 30 * 86400
WIDEST_KM = 180
ACROSS = 1400                                           # what is smaller than one part of so many is not seen
ROADS = {"motorway": 1, "trunk": 1, "primary": 2, "secondary": 3, "tertiary": 3, "unclassified": 4, "residential": 4, "living_street": 4,
         "pedestrian": 4}


def _km(s: float, w: float, n: float, e: float) -> float:
    return (e - w) * 111.32 * math.cos(math.radians((s + n) / 2))


def wide(s: float, w: float, n: float, e: float) -> tuple[float, float, float, float]:
    """A little larger than asked, on a grid: nearly the same view twice is one question, and nobody's exact place is in it."""
    step = 0.01 if _km(s, w, n, e) < 30 else 0.05
    return tuple(round(f(v / step) * step, 4) for f, v in ((math.floor, s), (math.floor, w), (math.ceil, n), (math.ceil, e)))


def question(s: float, w: float, n: float, e: float) -> str:
    km, at = _km(s, w, n, e), f"({s},{w},{n},{e})"
    roads = [k for k, v in ROADS.items() if v <= (4 if km <= 7 else 3 if km <= 30 else 2 if km <= 90 else 1)]
    if 30 < km <= 60:
        roads.append("secondary")
    parts = [f'way["highway"~"^({"|".join(roads)})(_link)?$"]{at};' if km <= 30 else f'way["highway"~"^({"|".join(roads)})$"]{at};',
             f'way["natural"="coastline"]{at};', f'way["natural"="water"]{at};', f'relation["natural"="water"]{at};',
             f'way["waterway"="river"]{at};', f'way["railway"~"^(rail|narrow_gauge)$"]["service"!~"."]{at};']
    if km <= 30:
        parts += [f'way["leisure"~"^(park|garden|nature_reserve)$"]{at};', f'way["landuse"~"^(forest|meadow|grass|orchard)$"]{at};',
                  f'way["natural"~"^(wood|scrub|beach)$"]{at};']
    if km <= 12:
        parts.append(f'way["waterway"~"^(stream|canal)$"]{at};')
    return f"[out:json][timeout:50][maxsize:67108864];({''.join(parts)});out geom{at};"


def packed(points) -> str:
    out, la, lo = [], 0, 0
    for x, y in points:
        a, o = round(y * 1e5), round(x * 1e5)
        for d in (a - la, o - lo):
            v = ~(d << 1) if d < 0 else d << 1
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        la, lo = a, o
    return "".join(out)


def _runs(geometry: list) -> list[list[tuple[float, float]]]:
    """The points of a way; Overpass leaves a hole where it went out of the view."""
    out, run = [], []
    for p in geometry or []:
        if p and "lat" in p:
            run.append((p["lon"], p["lat"]))
        elif run:
            out.append(run)
            run = []
    return [r for r in [*out, run] if len(r) > 1]


def _flat(g: BaseGeometry, kind: str) -> list:
    return [] if g.is_empty else [p for x in g.geoms for p in _flat(x, kind)] if hasattr(g, "geoms") else [g] if g.geom_type == kind else []


def _rings(el: dict) -> list[Polygon]:
    """The areas of a way or of a relation's outer rings, without its inner ones."""
    if el["type"] == "way":
        runs = _runs(el.get("geometry"))
        return [Polygon(runs[0])] if len(runs) == 1 and len(runs[0]) > 3 and runs[0][0] == runs[0][-1] else []
    lines = {"outer": [], "inner": []}
    for m in el.get("members") or []:
        if m.get("type") == "way" and m.get("role") in lines:
            lines[m["role"]] += [LineString(r) for r in _runs(m.get("geometry"))]
    outer, inner = (unary_union(list(polygonize(unary_union(v)))) if v else Polygon() for v in lines.values())
    return _flat(make_valid(outer).difference(make_valid(inner)), "Polygon")


def sea(coast: list[LineString], view: Polygon) -> list[Polygon]:
    """The water of a view with a coast in it. OpenStreetMap draws the coast with the land on its left."""
    lines = [x for x in _flat(linemerge(MultiLineString(coast)).intersection(view) if len(coast) > 1 else coast[0].intersection(view), "LineString")]
    if not lines:
        return []
    out = []
    for area in polygonize(unary_union([view.exterior, *lines])):
        inside, votes = area.representative_point(), 0.0
        for x in lines:
            if x.distance(area.exterior) > 1e-9 or not x.intersection(area.exterior).length:
                continue
            for a, b in zip(x.coords, x.coords[1:]):
                mid = Point((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
                if area.exterior.distance(mid) > 1e-9:
                    continue
                length = math.dist(a, b)
                right = Point(mid.x + (b[1] - a[1]) / length * 1e-6, mid.y - (b[0] - a[0]) / length * 1e-6) if length else None
                if right is not None:
                    votes += length if area.contains(right) else -length
        if votes > 0 and not inside.is_empty:
            out.append(area)
    return out


def drawn(elements: list[dict], s: float, w: float, n: float, e: float) -> dict:
    view, fine = box(w, s, e, n), (e - w) / ACROSS
    least = (fine * 6) ** 2
    water, green, coast = [], [], []
    ways: dict[str, dict[int, list]] = {"roads": {}, "rivers": {}, "rails": {}}
    for el in elements:
        tags = el.get("tags") or {}
        if tags.get("natural") == "coastline":
            coast += [LineString(r) for r in _runs(el.get("geometry"))]
        elif tags.get("natural") == "water":
            water += _rings(el)
        elif "highway" in tags:
            level = ROADS.get(tags["highway"].removesuffix("_link"), 4)
            ways["roads"].setdefault(level, []).extend(LineString(r) for r in _runs(el.get("geometry")))
        elif "railway" in tags:
            ways["rails"].setdefault(1, []).extend(LineString(r) for r in _runs(el.get("geometry")))
        elif "waterway" in tags:
            level = 1 if tags["waterway"] == "river" else 3
            ways["rivers"].setdefault(level, []).extend(LineString(r) for r in _runs(el.get("geometry")))
        else:
            green += _rings(el)

    def areas(of: list[Polygon]) -> list[list[str]]:
        whole = unary_union([g for p in of if (g := make_valid(p).intersection(view)).area > least / 4]).simplify(fine)
        return [[packed(p.exterior.coords), *(packed(h.coords) for h in p.interiors if Polygon(h).area > least)]
                for p in _flat(whole, "Polygon") if p.area > least]

    def lines(of: dict[int, list]) -> list[list]:
        out = []
        for level, got in sorted(of.items()):
            merged = linemerge(got) if len(got) > 1 else got[0]
            out += [[level, packed(x.simplify(fine).coords)] for x in _flat(merged.intersection(view), "LineString") if x.length > fine * 8]
        return out

    return {"water": areas(water + (sea(coast, view) if coast else [])), "green": areas(green), **{k: lines(v) if v else [] for k, v in ways.items()},
            "credit": CREDIT}


_making: dict[tuple, asyncio.Task] = {}                 # OpenStreetMap's servers take up to a minute: one question for all who wait


async def soon(s: float, w: float, n: float, e: float, wait_s: float = 12) -> Optional[dict]:
    """The shapes of a view; {"waiting": True} while they are being made; None when nobody can draw them now."""
    at = wide(s, w, n, e)
    task = _making.get(at)
    if task is None:
        task = _making[at] = asyncio.create_task(piece(*at))
        task.add_done_callback(lambda _: _making.pop(at, None))
    done, _ = await asyncio.wait({task}, timeout=wait_s)
    return task.result() if done else {"waiting": True}


async def piece(s: float, w: float, n: float, e: float) -> Optional[dict]:
    """The shapes of a view, or None while OpenStreetMap's servers have no time for us."""
    at = wide(s, w, n, e)

    async def made() -> Optional[dict]:
        got = await osm.overpass_or_none(question(*at), ttl=600)
        if not got:
            return None
        out = await asyncio.to_thread(drawn, got, *at)
        logger.info("flex map: %d parts of the map, %d roads", len(got), len(out["roads"]))
        return out

    return await cache.cached(cache.key("flex:map:1", *at), KEPT_S, made, keep=lambda v: v is not None)
