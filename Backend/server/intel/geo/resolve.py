"""Geometry resolver (plan section 8.5): words about a place become the place's real shape.

  route  "march from A to B via C Road"  -> road-following line A..C..B (Routes API), else the named roads
  road   "waterlogging on X Road near Y"  -> the OSM way(s) called X, cut to ~800 m around Y when Y is known
  area   "flooding in Kurla"             -> the locality polygon (OSM), else a 500 m disc at its centre
  venue  "fire at Crawford Market"        -> the building or point (Google, then OSM)
  city / district                         -> the town boundary / the district polygon
Nothing is guessed: a place that cannot be found inside (or close to) the city gives no shape.
"""
from __future__ import annotations

import logging
import re
from dataclasses import dataclass
from typing import Optional

from shapely import geometry as sg
from shapely import ops
from shapely.geometry.base import BaseGeometry

from ..models import City
from . import google, osm, shapes

logger = logging.getLogger(__name__)

NEAR_SPREAD = 1.6
MAX_ROAD_M = 6000


@dataclass
class Resolved:
    geom: BaseGeometry           # lng/lat, any type
    kind: str                    # point | line | area | city
    source: str                  # google | osm | routes | feed | city
    precision_m: float
    label: str = ""


def _city_box(city: City, pad_km: float = 25.0) -> list[float]:
    if city.bbox and len(city.bbox) == 4:
        s, w, n, e = city.bbox
    else:
        s, w, n, e = city.lat - 0.1, city.lng - 0.1, city.lat + 0.1, city.lng + 0.1
    d = pad_km / 111.0
    return [s - d, w - d, n + d, e + d]


def _inside(city: City, g: BaseGeometry, pad_km: float = 30.0) -> bool:
    s, w, n, e = _city_box(city, pad_km)
    return g.intersects(sg.box(w, s, e, n))


def _variants(name: str, city: City) -> list[str]:
    """The name as written, then without the city's own names ("Ooty Botanical Garden" is "Botanical Garden")."""
    out = [name.strip()]
    words = sorted({w for w in [city.name, *(city.aliases or [])] if w and len(w) > 2}, key=len, reverse=True)
    bare = name
    for w in words:
        bare = re.sub(rf"(?i)\b{re.escape(w)}('s)?\b", " ", bare)
    bare = re.sub(r"\s+", " ", bare).strip(" ,-")
    if bare and bare.lower() != name.strip().lower() and len(bare) > 3:
        out.append(bare)
    return out


async def point_of(name: str, city: City, locality: Optional[str] = None) -> Optional[Resolved]:
    """A named venue, landmark or junction in this city."""
    if not name:
        return None
    for variant in _variants(name, city):
        r = await _point_of(variant, city, locality)
        if r:
            return r
    return None


async def _point_of(name: str, city: City, locality: Optional[str] = None) -> Optional[Resolved]:
    query = ", ".join(x for x in (name, locality, city.name, city.state) if x)
    for r in await google.geocode(query, bbox=_city_box(city, 5)):
        if r.get("lat") is None:
            continue
        p = sg.Point(r["lng"], r["lat"])
        # A geocode that only found the city itself is not a place.
        if "locality" in r["types"] or "administrative_area_level_3" in r["types"]:
            continue
        if _inside(city, p, 15):
            precise = r.get("location_type") in ("ROOFTOP", "RANGE_INTERPOLATED")
            return Resolved(p, "point", "google", 60 if precise else 250, r.get("formatted") or name)
    for h in await osm.search(f"{name}, {locality + ', ' if locality else ''}{city.name}", bbox=_city_box(city, 10),
                              polygon=True, limit=3):
        if h.get("lat") is None:
            continue
        gj = h.get("geojson") or {}
        g = shapes.from_geojson(gj) if gj.get("type") in ("Polygon", "MultiPolygon") else sg.Point(h["lng"], h["lat"])
        if _inside(city, g, 15) and (g.geom_type == "Point" or shapes.area_m2(g) < 4e6):
            return Resolved(g, "area" if g.geom_type != "Point" else "point", "osm", 80, h.get("display") or name)
    return None


async def area_of(name: str, city: City) -> Optional[Resolved]:
    """A locality / neighbourhood polygon, else a disc at its centre."""
    hits = await osm.search(f"{name}, {city.name}, {city.state or ''}", bbox=_city_box(city, 10), polygon=True,
                            limit=4)
    for h in hits:
        gj = h.get("geojson") or {}
        if gj.get("type") in ("Polygon", "MultiPolygon"):
            g = shapes.from_geojson(gj)
            if _inside(city, g, 10) and 2e4 < shapes.area_m2(g) < 6e7:
                return Resolved(g, "area", "osm", 100, h.get("display") or name)
    p = await point_of(name, city)
    if p:
        return Resolved(shapes.circle(p.geom.centroid.y, p.geom.centroid.x, 500), "area", p.source, 400, p.label)
    return None


async def road_of(name: str, city: City, near: Optional[BaseGeometry] = None) -> Optional[Resolved]:
    """The named road as lines, cut to 800 m around `near` when given, at most MAX_ROAD_M long."""
    lines = await osm.named_ways(name, _city_box(city, 8))
    if not lines:
        return None
    g = ops.linemerge(sg.MultiLineString(lines))
    if near is not None:
        c = near.centroid
        g = g.intersection(shapes.circle(c.y, c.x, 800, 16))
        if g.is_empty:
            return None
    if shapes.length_m(g) > MAX_ROAD_M:
        # A whole highway is not a zone: keep the part closest to the city centre.
        g = g.intersection(shapes.circle(city.lat, city.lng, MAX_ROAD_M / 2, 16))
        if g.is_empty:
            return None
    return Resolved(g, "line", "osm", 30, name)


async def route_of(from_place: str, to_place: str, via: list[str], city: City) -> Optional[Resolved]:
    a = await point_of(from_place, city)
    b = await point_of(to_place, city) if to_place else None
    if not a or not b:
        return None
    pts = [(a.geom.centroid.y, a.geom.centroid.x)]
    for v in via[:4]:
        vp = await point_of(v, city)
        if vp:
            pts.append((vp.geom.centroid.y, vp.geom.centroid.x))
    pts.append((b.geom.centroid.y, b.geom.centroid.x))
    line = await google.route_line(pts, "WALK")
    if line and len(line) >= 2:
        return Resolved(sg.LineString(line), "line", "routes", 40, f"{from_place} to {to_place}")
    # No routing: the named via roads, joined to the end points.
    parts = [sg.LineString([(p[1], p[0]) for p in pts])]
    for v in via[:3]:
        r = await road_of(v, city)
        if r:
            parts.append(r.geom)
    return Resolved(ops.unary_union(parts), "line", "osm", 150, f"{from_place} to {to_place}")


def city_area(city: City, boundary_geojson: Optional[dict]) -> Resolved:
    if boundary_geojson:
        return Resolved(shapes.from_geojson(boundary_geojson), "city", "city", 2000, city.name)
    s, w, n, e = city.bbox or _city_box(city, 0)
    return Resolved(sg.box(w, s, e, n), "city", "city", 3000, city.name)


async def resolve(loc, city: City, boundary_geojson: Optional[dict] = None) -> Optional[Resolved]:
    """loc: extract.Location. Returns a Resolved shape or None (never a guess)."""
    kind = loc.kind
    try:
        if kind == "route" and loc.from_place:
            r = await route_of(loc.from_place, loc.to_place or "", loc.via or [], city)
            if r:
                return r
            kind = "road" if (loc.via or loc.road) else "area"
        if kind == "road" or (loc.road and kind in ("point", "venue", "unknown")):
            anchor_name = loc.landmark or loc.locality or (loc.name if loc.name != loc.road else None)
            anchor = await point_of(anchor_name, city) if anchor_name else None
            road = loc.road or loc.name or (loc.via[0] if loc.via else None)
            if road:
                r = await road_of(road, city, anchor.geom if anchor else None)
                if r:
                    return r
            if anchor:
                return anchor
        if kind in ("venue", "point"):
            r = await point_of(loc.name or loc.landmark or "", city, loc.locality)
            if r:
                return r
            if loc.locality:
                return await area_of(loc.locality, city)
        if kind == "area":
            r = await area_of(loc.name or loc.locality or "", city)
            if r:
                return r
        if kind == "district" and loc.name:
            for h in await osm.search(f"{loc.name} district, {city.state or ''}", polygon=True, limit=3):
                gj = h.get("geojson") or {}
                if gj.get("type") in ("Polygon", "MultiPolygon"):
                    g = shapes.simplify_m(shapes.from_geojson(gj), 80)
                    if g.intersects(sg.Point(city.lng, city.lat).buffer(0.3)):
                        return Resolved(g, "area", "osm", 2000, h.get("display") or loc.name)
        if kind == "city":
            return city_area(city, boundary_geojson)
    except Exception as exc:  # noqa: BLE001 - a bad place never stops the batch
        logger.info("resolve %s in %s failed: %s", loc, city.name, exc)
    return None
