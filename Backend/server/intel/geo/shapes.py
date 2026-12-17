"""Shape helpers in metres around a local origin (equirectangular; accurate to well under 1% at city scale)."""
from __future__ import annotations

import json
import math
from typing import Iterable, Optional

from shapely import geometry as sg
from shapely import ops
from shapely.geometry.base import BaseGeometry

M_PER_DEG_LAT = 110_574.0


def _m_per_deg_lng(lat: float) -> float:
    return 111_320.0 * math.cos(math.radians(lat))


def to_metres(g: BaseGeometry, lat0: float, lng0: float) -> BaseGeometry:
    k = _m_per_deg_lng(lat0)
    return ops.transform(lambda x, y, z=None: ((x - lng0) * k, (y - lat0) * M_PER_DEG_LAT), g)


def to_degrees(g: BaseGeometry, lat0: float, lng0: float) -> BaseGeometry:
    k = _m_per_deg_lng(lat0)
    return ops.transform(lambda x, y, z=None: (x / k + lng0, y / M_PER_DEG_LAT + lat0), g)


def buffer_m(g: BaseGeometry, metres: float, resolution: int = 8) -> BaseGeometry:
    """Buffer a lng/lat geometry by metres (round caps), result in lng/lat."""
    c = g.centroid
    m = to_metres(g, c.y, c.x).buffer(metres, resolution=resolution)
    return to_degrees(m, c.y, c.x)


def circle(lat: float, lng: float, radius_m: float, resolution: int = 12) -> sg.Polygon:
    return buffer_m(sg.Point(lng, lat), radius_m, resolution)


def simplify_m(g: BaseGeometry, tolerance_m: float = 8.0) -> BaseGeometry:
    c = g.centroid
    m = to_metres(g, c.y, c.x).simplify(tolerance_m, preserve_topology=True)
    return to_degrees(m, c.y, c.x)


def smooth_m(g: BaseGeometry, metres: float) -> BaseGeometry:
    """Buffer out then in: rounds the stair-steps of merged hexagons and fills slivers."""
    c = g.centroid
    m = to_metres(g, c.y, c.x).buffer(metres, resolution=4).buffer(-metres * 0.8, resolution=4)
    return to_degrees(m, c.y, c.x)


def area_m2(g: BaseGeometry) -> float:
    c = g.centroid
    return to_metres(g, c.y, c.x).area


def length_m(g: BaseGeometry) -> float:
    c = g.centroid
    return to_metres(g, c.y, c.x).length


def distance_m(a: BaseGeometry, b: BaseGeometry) -> float:
    c = a.centroid
    return to_metres(a, c.y, c.x).distance(to_metres(b, c.y, c.x))


def bounding_circle(g: BaseGeometry) -> tuple[float, float, float]:
    """(lat, lng, radius_m) of a circle that covers the shape (centroid-based; slightly larger than minimal)."""
    c = g.centroid
    m = to_metres(g, c.y, c.x)
    hull = m.convex_hull
    pts = list(hull.exterior.coords) if hasattr(hull, "exterior") else list(getattr(hull, "coords", [(0, 0)]))
    r = max((math.hypot(x, y) for x, y in pts), default=0.0)
    return c.y, c.x, max(30.0, r)


def from_geojson(obj: dict | str) -> BaseGeometry:
    return sg.shape(json.loads(obj) if isinstance(obj, str) else obj)


def to_geojson(g: BaseGeometry, precision: int = 6) -> dict:
    def rnd(o):
        if isinstance(o, float):
            return round(o, precision)
        if isinstance(o, (list, tuple)):
            return [rnd(x) for x in o]
        return o
    gj = sg.mapping(g)
    return {"type": gj["type"], "coordinates": rnd(gj["coordinates"])}


def decode_polyline(encoded: str) -> list[tuple[float, float]]:
    """Google encoded polyline to [(lng, lat), ...]."""
    coords, index, lat, lng = [], 0, 0, 0
    while index < len(encoded):
        for which in (0, 1):
            shift, result = 0, 0
            while True:
                b = ord(encoded[index]) - 63
                index += 1
                result |= (b & 0x1F) << shift
                shift += 5
                if b < 0x20:
                    break
            delta = ~(result >> 1) if result & 1 else result >> 1
            if which == 0:
                lat += delta
            else:
                lng += delta
        coords.append((lng / 1e5, lat / 1e5))
    return coords


def encode_polyline(points: Iterable[tuple[float, float]], precision: int = 5) -> str:
    """[(lng, lat), ...] to an encoded polyline (compact transport of rings to phones)."""
    factor = 10 ** precision
    out, plat, plng = [], 0, 0
    for lng, lat in points:
        ilat, ilng = int(round(lat * factor)), int(round(lng * factor))
        for d in (ilat - plat, ilng - plng):
            v = ~(d << 1) if d < 0 else d << 1
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        plat, plng = ilat, ilng
    return "".join(out)


def rings(g: BaseGeometry) -> list[list[str]]:
    """Polygons as encoded rings: [[outer, hole, ...], ...] (what phones store and test points against)."""
    polys = [g] if isinstance(g, sg.Polygon) else list(getattr(g, "geoms", []))
    out = []
    for p in polys:
        if not isinstance(p, sg.Polygon) or p.is_empty:
            continue
        out.append([encode_polyline(p.exterior.coords)] + [encode_polyline(i.coords) for i in p.interiors])
    return out


def as_polygonal(g: Optional[BaseGeometry], default_spread_m: float = 150.0) -> Optional[BaseGeometry]:
    """Any geometry as an area: points and lines get a buffer, polygons stay."""
    if g is None or g.is_empty:
        return None
    if g.geom_type in ("Polygon", "MultiPolygon"):
        return g if g.is_valid else g.buffer(0)
    return buffer_m(g, default_spread_m)
