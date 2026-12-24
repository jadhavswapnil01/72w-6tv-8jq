"""OpenStreetMap: Nominatim (names to places and boundaries) and Overpass (named roads as lines).

Both are free community services with usage policies: an identifying User-Agent, at most one Nominatim request
a second, results cached. Calls are paced through Redis so the API and workers share the allowance.
"""
from __future__ import annotations

import asyncio
import logging
import os
import time
from typing import Optional

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)

NOMINATIM = os.getenv("NOMINATIM_URL", "https://nominatim.openstreetmap.org")
OVERPASS = os.getenv("OVERPASS_URL", "https://overpass-api.de/api/interpreter")
# Public mirrors tried in turn when one is down or refuses (each is a full copy of OSM).
OVERPASS_MIRRORS = [OVERPASS] + [m for m in ("https://maps.mail.ru/osm/tools/overpass/api/interpreter",
                                             "https://overpass.kumi.systems/api/interpreter",
                                             "https://overpass.private.coffee/api/interpreter") if m != OVERPASS]
TTL = 30 * 24 * 3600


async def _slot(name: str, gap_ms: int) -> None:
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        try:
            if await cache.redis().set(f"intel:slot:{name}", "1", nx=True, px=gap_ms):
                return
        except Exception:  # noqa: BLE001
            await asyncio.sleep(gap_ms / 1000)
            return
        await asyncio.sleep(0.25)


async def _nominatim(path: str, params: dict) -> Optional[list | dict]:
    params = {**params, "format": "jsonv2"}

    async def fetch():
        await _slot("nominatim", 1100)
        try:
            resp = await client().get(f"{NOMINATIM}/{path}", params=params, timeout=15)
            if resp.status_code == 200:
                return resp.json()
            logger.info("nominatim %s -> %s", path, resp.status_code)
        except Exception as exc:  # noqa: BLE001
            logger.info("nominatim %s failed: %s", path, exc)
        return None

    return await cache.cached(cache.key("nom", path, params), TTL, fetch, keep=lambda v: v is not None)


def _place(r: dict) -> dict:
    bb = r.get("boundingbox") or []
    addr = r.get("address") or {}
    return {
        "osm_id": f"{(r.get('osm_type') or 'x')[0].upper()}{r.get('osm_id')}" if r.get("osm_id") else None,
        "name": r.get("name") or (r.get("display_name") or "").split(",")[0],
        "display": r.get("display_name"),
        "category": r.get("category") or r.get("class"), "type": r.get("type"),
        "lat": float(r["lat"]) if r.get("lat") else None, "lng": float(r["lon"]) if r.get("lon") else None,
        "bbox": [float(bb[0]), float(bb[2]), float(bb[1]), float(bb[3])] if len(bb) == 4 else None,
        "city": addr.get("city") or addr.get("town") or addr.get("village") or addr.get("municipality"),
        "district": addr.get("state_district") or addr.get("county"),
        "state": addr.get("state"), "country": (addr.get("country_code") or "").upper() or None,
        "geojson": r.get("geojson"),
        "wikidata": (r.get("extratags") or {}).get("wikidata"),
        "importance": r.get("importance"),
    }


async def search(query: str, bbox: Optional[list[float]] = None, polygon: bool = False, limit: int = 5,
                 bounded: bool = False) -> list[dict]:
    params = {"q": query, "limit": limit, "addressdetails": 1, "extratags": 1, "countrycodes": "in",
              "accept-language": "en"}
    if polygon:
        params.update({"polygon_geojson": 1, "polygon_threshold": 0.0003})
    if bbox:
        params["viewbox"] = f"{bbox[1]},{bbox[2]},{bbox[3]},{bbox[0]}"   # left, top, right, bottom
        if bounded:
            params["bounded"] = 1
    data = await _nominatim("search", params)
    return [_place(r) for r in data or []] if isinstance(data, list) else []


async def reverse(lat: float, lng: float, zoom: int = 10) -> Optional[dict]:
    data = await _nominatim("reverse", {"lat": f"{lat:.5f}", "lon": f"{lng:.5f}", "zoom": zoom,
                                        "addressdetails": 1, "extratags": 1, "accept-language": "en"})
    return _place(data) if isinstance(data, dict) and data.get("osm_id") else None


async def overpass(query: str, ttl: int = TTL) -> list[dict]:
    """Raw Overpass QL (must ask for [out:json]); elements list."""
    return await overpass_or_none(query, ttl) or []


async def overpass_or_none(query: str, ttl: int = TTL) -> Optional[list[dict]]:
    """The same, but None when no server answered: "nothing there" and "not known" are different things."""
    async def fetch():
        await _slot("overpass", 2000)
        for url in OVERPASS_MIRRORS:
            try:
                resp = await client().post(url, data={"data": query}, timeout=60)
                if resp.status_code == 200:
                    said = resp.json()
                    if "runtime error" not in (said.get("remark") or ""):      # it ran out of time and gives what it has, or nothing
                        return said.get("elements") or []
                logger.info("overpass %s -> %s", url.split("/")[2], resp.status_code if resp.status_code != 200 else "half an answer")
            except Exception as exc:  # noqa: BLE001
                logger.info("overpass %s failed: %r", url.split("/")[2], exc)
        return None

    return await cache.cached(cache.key("ovp", query), ttl, fetch, keep=lambda v: v is not None)


def _escape(name: str) -> str:
    """A name as an exact, case-insensitive Overpass regex inside a double-quoted string."""
    import re
    rx = re.sub(r"([.^$*+?()\[\]{}|\\])", r"\\\1", name)
    return rx.replace("\\", "\\\\").replace('"', '\\"')


async def named_ways(name: str, bbox: list[float], kinds: str = "highway") -> list[list[tuple[float, float]]]:
    """Lines (lng, lat) of ways called `name` (case-insensitive, also old/alt names) inside bbox."""
    s, w, n, e = bbox
    esc = _escape(name.strip())
    q = (f'[out:json][timeout:25];('
         f'way["{kinds}"]["name"~"^{esc}$",i]({s},{w},{n},{e});'
         f'way["{kinds}"]["alt_name"~"^{esc}$",i]({s},{w},{n},{e});'
         f'way["{kinds}"]["old_name"~"^{esc}$",i]({s},{w},{n},{e});'
         f'way["{kinds}"]["name:en"~"^{esc}$",i]({s},{w},{n},{e}););out geom;')
    lines = []
    for el in await overpass(q):
        pts = [(p["lon"], p["lat"]) for p in el.get("geometry") or [] if "lat" in p]
        if len(pts) >= 2:
            lines.append(pts)
    return lines
