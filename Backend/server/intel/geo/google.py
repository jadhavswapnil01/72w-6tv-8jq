"""Google Maps Platform web services with the server key (IP-restricted to the VM).

India pricing gives 70,000 free Essentials calls a month per SKU (Geocoding is Essentials). Results are cached
for at most 30 days as the Maps terms allow; place IDs may be kept indefinitely.
"""
from __future__ import annotations

import logging
import os
from typing import Optional

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)

GEOCODE_URL = "https://maps.googleapis.com/maps/api/geocode/json"
CACHE_TTL = 29 * 24 * 3600


def server_key() -> str:
    return (os.getenv("GOOGLE_MAPS_SERVER_KEY") or os.getenv("GOOGLE_MAPS_API_KEY") or "").strip()


def _component(result: dict, *types: str, short: bool = False) -> Optional[str]:
    for t in types:
        for c in result.get("address_components") or []:
            if t in (c.get("types") or []):
                return c.get("short_name" if short else "long_name")
    return None


def _shape(result: dict) -> dict:
    geo = result.get("geometry") or {}
    loc = geo.get("location") or {}
    box = geo.get("bounds") or geo.get("viewport") or {}
    ne, sw = box.get("northeast") or {}, box.get("southwest") or {}
    return {
        "place_id": result.get("place_id"),
        "name": _component(result, "locality", "postal_town", "administrative_area_level_3", "sublocality",
                           "natural_feature", "point_of_interest", "establishment", "route")
        or (result.get("formatted_address") or "").split(",")[0],
        "locality": _component(result, "locality", "postal_town"),
        "district": _component(result, "administrative_area_level_3", "administrative_area_level_2"),
        "state": _component(result, "administrative_area_level_1"),
        "country": _component(result, "country", short=True),
        "formatted": result.get("formatted_address"),
        "types": result.get("types") or [],
        "lat": loc.get("lat"), "lng": loc.get("lng"),
        "bbox": [sw.get("lat"), sw.get("lng"), ne.get("lat"), ne.get("lng")] if ne and sw else None,
        "location_type": geo.get("location_type"),
    }


async def _call(params: dict) -> list[dict]:
    key = server_key()
    if not key:
        return []

    async def fetch() -> list[dict]:
        try:
            resp = await client().get(GEOCODE_URL, params={**params, "key": key}, timeout=12)
            data = resp.json()
        except Exception as exc:  # noqa: BLE001
            logger.info("geocode failed: %s", exc)
            return []
        status = data.get("status")
        if status not in ("OK", "ZERO_RESULTS"):
            logger.warning("geocode status %s: %s", status, (data.get("error_message") or "")[:160])
            return []
        return [_shape(r) for r in data.get("results") or []]

    return await cache.cached(cache.key("gcode", params), CACHE_TTL, fetch, keep=lambda v: v is not None)


async def reverse_locality(lat: float, lng: float) -> Optional[dict]:
    """The town or city that contains a point (falls back to the taluk / district level)."""
    results = await _call({"latlng": f"{lat:.5f},{lng:.5f}",
                           "result_type": "locality|administrative_area_level_3|administrative_area_level_2",
                           "language": "en"})
    for wanted in ("locality", "administrative_area_level_3", "administrative_area_level_2"):
        for r in results:
            if wanted in r["types"]:
                return r
    return results[0] if results else None


async def geocode(address: str, bbox: Optional[list[float]] = None, region: str = "in") -> list[dict]:
    """Forward geocoding, biased to a city's box (south, west, north, east) when given."""
    params = {"address": address, "region": region, "language": "en", "components": "country:IN"}
    if bbox and all(v is not None for v in bbox):
        params["bounds"] = f"{bbox[0]},{bbox[1]}|{bbox[2]},{bbox[3]}"
    return await _call(params)


ROUTES_URL = "https://routes.googleapis.com/directions/v2:computeRoutes"


async def route_line(points: list[tuple[float, float]], mode: str = "WALK") -> Optional[list[tuple[float, float]]]:
    """Road-following line through points [(lat, lng), ...] as [(lng, lat), ...] (Routes API, Essentials)."""
    key = server_key()
    if not key or len(points) < 2:
        return None
    ll = lambda p: {"location": {"latLng": {"latitude": p[0], "longitude": p[1]}}}
    body = {"origin": ll(points[0]), "destination": ll(points[-1]), "travelMode": mode,
            "intermediates": [ll(p) for p in points[1:-1]][:8], "languageCode": "en", "units": "METRIC"}

    async def fetch():
        try:
            resp = await client().post(ROUTES_URL, json=body, timeout=15, headers={
                "X-Goog-Api-Key": key, "X-Goog-FieldMask": "routes.polyline.encodedPolyline,routes.distanceMeters"})
            data = resp.json()
        except Exception as exc:  # noqa: BLE001
            logger.info("routes failed: %s", exc)
            return None
        routes = data.get("routes") or []
        if not routes:
            logger.info("routes: none (%s)", str(data.get("error", ""))[:160])
            return None
        return routes[0].get("polyline", {}).get("encodedPolyline")

    encoded = await cache.cached(cache.key("route", body), CACHE_TTL, fetch, keep=lambda v: bool(v))
    if not encoded:
        return None
    from .shapes import decode_polyline
    return decode_polyline(encoded)


def _seconds(v: Optional[str]) -> Optional[float]:
    try:
        return float(str(v).rstrip("s")) if v else None
    except ValueError:
        return None


async def traffic_ratio(start: tuple[float, float], end: tuple[float, float]) -> Optional[dict]:
    """Driving time between two points now (live traffic) against the typical time, for spotting a march or a
    blockage: {"now_s", "usual_s", "ratio"}. Cached 10 minutes; None without a key or a route."""
    key = server_key()
    if not key:
        return None
    ll = lambda p: {"location": {"latLng": {"latitude": p[0], "longitude": p[1]}}}
    body = {"origin": ll(start), "destination": ll(end), "travelMode": "DRIVE",
            "routingPreference": "TRAFFIC_AWARE", "languageCode": "en", "units": "METRIC"}

    async def fetch():
        try:
            resp = await client().post(ROUTES_URL, json=body, timeout=15, headers={
                "X-Goog-Api-Key": key, "X-Goog-FieldMask": "routes.duration,routes.staticDuration"})
            routes = resp.json().get("routes") or []
        except Exception as exc:  # noqa: BLE001
            logger.info("traffic check failed: %s", exc)
            return None
        if not routes:
            return None
        now, usual = _seconds(routes[0].get("duration")), _seconds(routes[0].get("staticDuration"))
        if not now or not usual:
            return None
        return {"now_s": now, "usual_s": usual, "ratio": round(now / usual, 2)}

    return await cache.cached(cache.key("traffic", body), 600, fetch, keep=lambda v: bool(v))


async def road_km(start: tuple[float, float], end: tuple[float, float], mode: str = "DRIVE") -> Optional[float]:
    """Road distance in km between two points (Routes API, Essentials), cached a week; None without a key."""
    key = server_key()
    if not key:
        return None
    ll = lambda p: {"location": {"latLng": {"latitude": round(p[0], 4), "longitude": round(p[1], 4)}}}
    body = {"origin": ll(start), "destination": ll(end), "travelMode": mode, "languageCode": "en", "units": "METRIC"}

    async def fetch():
        try:
            resp = await client().post(ROUTES_URL, json=body, timeout=12, headers={
                "X-Goog-Api-Key": key, "X-Goog-FieldMask": "routes.distanceMeters"})
            routes = resp.json().get("routes") or []
        except Exception as exc:  # noqa: BLE001
            logger.info("road distance failed: %s", exc)
            return None
        m = routes[0].get("distanceMeters") if routes else None
        return round(m / 1000, 2) if m else None

    return await cache.cached(cache.key("roadkm", body), 7 * 86400, fetch, keep=lambda v: bool(v))


async def routes(start: tuple[float, float], end: tuple[float, float], mode: str = "WALK",
                 via: Optional[tuple[float, float]] = None, alternatives: bool = True) -> list[dict]:
    """Routes between two points, alternatives included: [{"line": [(lat, lng)], "metres", "seconds"}].
    Cached a day; [] without a key."""
    key = server_key()
    if not key:
        return []
    ll = lambda p: {"location": {"latLng": {"latitude": round(p[0], 5), "longitude": round(p[1], 5)}}}
    body = {"origin": ll(start), "destination": ll(end), "travelMode": mode, "languageCode": "en", "units": "METRIC",
            "computeAlternativeRoutes": bool(alternatives and not via)}
    if via:
        body["intermediates"] = [ll(via)]

    async def fetch():
        try:
            resp = await client().post(ROUTES_URL, json=body, timeout=15, headers={
                "X-Goog-Api-Key": key,
                "X-Goog-FieldMask": "routes.polyline.encodedPolyline,routes.distanceMeters,routes.duration"})
            data = resp.json()
        except Exception as exc:  # noqa: BLE001
            logger.info("routes failed: %s", exc)
            return None
        out = []
        for r in data.get("routes") or []:
            enc = r.get("polyline", {}).get("encodedPolyline")
            if enc:
                out.append({"poly": enc, "metres": r.get("distanceMeters") or 0,
                            "seconds": _seconds(r.get("duration")) or 0})
        return out or None

    got = await cache.cached(cache.key("routes", body), 86400, fetch, keep=lambda v: bool(v)) or []
    from .shapes import decode_polyline
    return [{"line": [(lat, lng) for lng, lat in decode_polyline(r["poly"])], "metres": r["metres"],
             "seconds": r["seconds"]} for r in got]
