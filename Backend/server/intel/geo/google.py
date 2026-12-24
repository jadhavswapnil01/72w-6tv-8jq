"""Google Maps Platform web services with the server key (IP-restricted to the VM).

India pricing gives 70,000 free Essentials calls a month per SKU (Geocoding is Essentials). Results are cached
for at most 30 days as the Maps terms allow; place IDs may be kept indefinitely.
"""
from __future__ import annotations

import logging
import os
from datetime import datetime, timedelta, timezone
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
                 via: Optional[tuple[float, float]] = None, alternatives: bool = True, traffic: bool = False) -> list[dict]:
    """Routes between two points, alternatives included: [{"line": [(lat, lng)], "metres", "seconds"}].
    Cached a day, with the [traffic] of now (by car, inside its share a day) ten minutes; [] without a key."""
    key = server_key()
    if not key:
        return []
    ll = lambda p: {"location": {"latLng": {"latitude": round(p[0], 5), "longitude": round(p[1], 5)}}}
    body = {"origin": ll(start), "destination": ll(end), "travelMode": mode, "languageCode": "en", "units": "METRIC",
            "computeAlternativeRoutes": bool(alternatives and not via)}
    if via:
        body["intermediates"] = [ll(via)]
    traffic = traffic and mode == "DRIVE"
    if traffic:
        body["routingPreference"] = "TRAFFIC_AWARE"

    async def fetch():
        ask = body
        if traffic and not await _allowed("traffic"):
            ask = {k: v for k, v in body.items() if k != "routingPreference"}
        try:
            resp = await client().post(ROUTES_URL, json=ask, timeout=15, headers={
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

    got = await cache.cached(cache.key("routes", body), 600 if traffic else 86400, fetch, keep=lambda v: bool(v)) or []
    from .shapes import decode_polyline
    return [{"line": [(lat, lng) for lng, lat in decode_polyline(r["poly"])], "metres": r["metres"],
             "seconds": r["seconds"]} for r in got]


_NOT_ON_RAILS = {"BUS", "INTERCITY_BUS", "TROLLEYBUS", "SHARE_TAXI", "FERRY", "CABLE_CAR", "GONDOLA_LIFT"}
_IST = timezone(timedelta(hours=5, minutes=30))


def _next_time(leaves: Optional[str]) -> Optional[datetime]:
    """The next day of the week and time a train leaves at: Google only knows timetables around now."""
    try:
        t = datetime.fromisoformat(leaves or "")
    except ValueError:
        return None
    if len(leaves) <= 10:
        return None
    now = datetime.now(_IST)
    t = t.replace(tzinfo=_IST) if t.tzinfo is None else t.astimezone(_IST)
    day = now + timedelta(days=(t.weekday() - now.weekday()) % 7)
    out = day.replace(hour=t.hour, minute=t.minute, second=0, microsecond=0)
    return out if out > now else out + timedelta(days=7)


def _on_rails(route: dict, start: tuple[float, float], end: tuple[float, float]) -> Optional[tuple[tuple, dict]]:
    """The part of a public transport route that runs on rails, with how well it fits: fewest changes, then how close its
    first and last station are. None when it takes a bus, or begins or ends somewhere else."""
    from ..cities import km
    from .shapes import decode_polyline
    rides = [st for leg in route.get("legs") or [] for st in leg.get("steps") or [] if st.get("travelMode") == "TRANSIT"]
    kinds = {((st.get("transitDetails") or {}).get("transitLine") or {}).get("vehicle", {}).get("type") for st in rides}
    line = [(lat, lng) for st in rides for lng, lat in decode_polyline((st.get("polyline") or {}).get("encodedPolyline") or "")]
    if len(line) < 2 or kinds & _NOT_ON_RAILS:
        return None
    off = [km(*start, *line[0]), km(*end, *line[-1])]
    if max(off) > 4 + 0.05 * km(*start, *end):
        return None
    metres = sum(st.get("distanceMeters") or 0 for st in rides)
    return (len(rides), sum(off)), {"line": line, "metres": metres}


async def rail_line(start: tuple[float, float], end: tuple[float, float], leaves: Optional[str] = None,
                    metro: bool = False) -> Optional[dict]:
    """The railway between two stations, as the trains run: {"line": [(lat, lng)], "metres"}. None when Google knows no
    train there. Computed once per pair and hour of the week, kept 29 days."""
    key = server_key()
    if not key:
        return None
    at = _next_time(leaves)
    ll = lambda p: {"location": {"latLng": {"latitude": round(p[0], 4), "longitude": round(p[1], 4)}}}
    body = {"origin": ll(start), "destination": ll(end), "travelMode": "TRANSIT", "computeAlternativeRoutes": True,
            "transitPreferences": {"allowedTravelModes": ["SUBWAY", "LIGHT_RAIL"] if metro else ["TRAIN"]},
            "languageCode": "en", "units": "METRIC"}
    named = cache.key("rail", body, at and f"{at:%w %H}")
    if at:
        body["departureTime"] = at.astimezone(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")

    async def fetch():
        try:
            resp = await client().post(ROUTES_URL, json=body, timeout=20, headers={
                "X-Goog-Api-Key": key,
                "X-Goog-FieldMask": "routes.legs.steps.travelMode,routes.legs.steps.distanceMeters,"
                                    "routes.legs.steps.polyline.encodedPolyline,"
                                    "routes.legs.steps.transitDetails.transitLine.vehicle.type"})
            data = resp.json()
        except Exception as exc:  # noqa: BLE001
            logger.info("rail line failed: %s", type(exc).__name__)
            return None
        found = [r for r in (_on_rails(r, start, end) for r in data.get("routes") or []) if r]
        best = min(found, key=lambda f: f[0])[1] if found else None
        logger.info("rail line: %s routes, %s on rails, %s points, status %s", len(data.get("routes") or []), len(found),
                    len(best["line"]) if best else 0, resp.status_code)
        return best

    return await cache.cached(named, CACHE_TTL, fetch, keep=lambda v: bool(v))


# ------------------------------------------------------------------------------------------- places close by

PLACES_URL = "https://places.googleapis.com/v1/places"
MATRIX_URL = "https://routes.googleapis.com/distanceMatrix/v2:computeRouteMatrix"
# Calls a day this app allows itself, inside India's free monthly amounts: 35,000 plain searches of each kind, 7,000
# with hours, phone and rating, 70,000 walking times, 35,000 ways with the traffic of now.
PER_DAY = {"near": 1100, "text": 1100, "near_full": 220, "text_full": 220, "walk": 2200, "place_full": 220, "traffic": 1100}
_PLAIN = ("id", "displayName", "location", "types", "primaryType", "businessStatus", "shortFormattedAddress")
_FULL = ("currentOpeningHours.openNow", "currentOpeningHours.nextOpenTime", "currentOpeningHours.nextCloseTime",
         "nationalPhoneNumber", "rating", "userRatingCount", "priceLevel")
_PRICES = {"PRICE_LEVEL_FREE": 0, "PRICE_LEVEL_INEXPENSIVE": 1, "PRICE_LEVEL_MODERATE": 2, "PRICE_LEVEL_EXPENSIVE": 3, "PRICE_LEVEL_VERY_EXPENSIVE": 4}


async def _allowed(kind: str, by: int = 1) -> bool:
    n = await cache.incr_window(f"intel:gmaps:{kind}:{datetime.now(timezone.utc):%Y%m%d}", 26 * 3600, by)
    if n and n > PER_DAY[kind]:
        logger.info("google %s: today's share is used", kind)
        return False
    return True


async def places_near(lat: float, lng: float, radius_m: float, *, types: tuple[str, ...] = (), words: str = "",
                      full: bool = False, by_distance: bool = True, language: str = "en") -> Optional[list[dict]]:
    """Up to 20 open businesses around a point, by [types] (Google's table A) or by [words]; None when Google could not
    be asked. [full]: also opening, phone and rating, as long as today's share of that lasts. The texts are to be shown
    ("Google Maps" must be named with them) and not stored: only the place id may be kept."""
    key = server_key()
    way = "near" if types else "text"
    if not key or not (types or words):
        return None
    full = full and await _allowed(f"{way}_full")
    if not full and not await _allowed(way):
        return None
    circle = {"circle": {"center": {"latitude": lat, "longitude": lng}, "radius": float(min(max(radius_m, 1), 50_000))}}
    body = {"languageCode": language, "regionCode": "IN"}
    if types:
        body |= {"includedTypes": list(types), "maxResultCount": 20, "locationRestriction": circle,
                 "rankPreference": "DISTANCE" if by_distance else "POPULARITY"}
    else:
        body |= {"textQuery": words, "pageSize": 20, "locationBias": circle,
                 "rankPreference": "DISTANCE" if by_distance else "RELEVANCE"}
    mask = ",".join(f"places.{f}" for f in _PLAIN + (_FULL if full else ()))
    try:
        resp = await client().post(f"{PLACES_URL}:{'searchNearby' if types else 'searchText'}", json=body, timeout=8,
                                   headers={"X-Goog-Api-Key": key, "X-Goog-FieldMask": mask})
        if resp.status_code != 200:
            logger.warning("places near: %s %s", resp.status_code, resp.text[:200])
            return None
        found = resp.json().get("places") or []
    except Exception as exc:  # noqa: BLE001
        logger.info("places near failed: %s", exc)
        return None
    out = []
    for p in found:
        at_ = p.get("location") or {}
        if (p.get("businessStatus") or "OPERATIONAL") != "OPERATIONAL" or at_.get("latitude") is None:
            continue
        hours = p.get("currentOpeningHours") or {}
        out.append({"gid": p.get("id"), "name": (p.get("displayName") or {}).get("text") or "", "lat": at_["latitude"],
                    "lng": at_["longitude"], "types": p.get("types") or [], "type": p.get("primaryType"),
                    "address": p.get("shortFormattedAddress"), "open_now": hours.get("openNow"),
                    "opens": hours.get("nextOpenTime"), "closes": hours.get("nextCloseTime"),
                    "phone": p.get("nationalPhoneNumber"), "rating": p.get("rating"), "ratings": p.get("userRatingCount"),
                    "price": _PRICES.get(p.get("priceLevel"))})
    return [p for p in out if p["name"]]


_ABOUT = ("primaryTypeDisplayName", "businessStatus", "currentOpeningHours.openNow", "currentOpeningHours.nextOpenTime",
          "currentOpeningHours.nextCloseTime", "nationalPhoneNumber", "websiteUri", "priceLevel", "rating", "userRatingCount")


async def place(gid: str, language: str = "en") -> Optional[dict]:
    """What Google knows of one place right now: its type, opening, phone, page, price and stars. None without a key, past today's
    share, or when it does not answer. To be shown with Google's name and not stored, like all its texts."""
    key = server_key()
    if not key or not await _allowed("place_full"):
        return None
    try:
        resp = await client().get(f"{PLACES_URL}/{gid}", params={"languageCode": language, "regionCode": "IN"}, timeout=6,
                                  headers={"X-Goog-Api-Key": key, "X-Goog-FieldMask": ",".join(_ABOUT)})
        if resp.status_code != 200:
            logger.warning("place: %s %s", resp.status_code, resp.text[:200])
            return None
        p = resp.json()
    except Exception as exc:  # noqa: BLE001
        logger.info("place failed: %s", type(exc).__name__)
        return None
    hours = p.get("currentOpeningHours") or {}
    page = p.get("websiteUri")
    return {"type": (p.get("primaryTypeDisplayName") or {}).get("text"), "open_now": hours.get("openNow"), "opens": hours.get("nextOpenTime"),
            "closes": hours.get("nextCloseTime"), "phone": p.get("nationalPhoneNumber"),
            "website": page if (page or "").startswith(("https://", "http://")) else None, "price": _PRICES.get(p.get("priceLevel")),
            "rating": p.get("rating"), "ratings": p.get("userRatingCount"),
            "shut": {"CLOSED_PERMANENTLY": "for good", "CLOSED_TEMPORARILY": "for now"}.get(p.get("businessStatus"))}


async def walks(start: tuple[float, float], ends: list[tuple[float, float]]) -> list[Optional[tuple[int, int]]]:
    """(metres, seconds) on foot to each of [ends]; None where no way is known or Google could not be asked."""
    none: list[Optional[tuple[int, int]]] = [None] * len(ends)
    key = server_key()
    if not key or not ends or not await _allowed("walk", len(ends)):
        return none
    point = lambda p: {"waypoint": {"location": {"latLng": {"latitude": p[0], "longitude": p[1]}}}}
    try:
        resp = await client().post(MATRIX_URL, timeout=6, headers={
            "X-Goog-Api-Key": key, "X-Goog-FieldMask": "destinationIndex,status,condition,distanceMeters,duration"},
            json={"origins": [point(start)], "destinations": [point(e) for e in ends], "travelMode": "WALK"})
        rows = resp.json() if resp.status_code == 200 else []
    except Exception as exc:  # noqa: BLE001
        logger.info("walking times failed: %s", exc)
        return none
    for r in rows if isinstance(rows, list) else []:
        secs, i = _seconds(r.get("duration")), r.get("destinationIndex", 0)
        if r.get("condition") == "ROUTE_EXISTS" and secs is not None and 0 <= i < len(ends):
            none[i] = (int(r.get("distanceMeters") or 0), int(secs))
    return none
