"""Where people stood when they took a sight: free photos on Wikimedia Commons carry the camera's place. Where most different people
stood close together is a good place to stand. A few small questions per sight, the answer kept for two months; no picture is loaded."""
from __future__ import annotations

import asyncio
import logging
import math
from collections import defaultdict
from typing import Any, Iterable, Optional

from .common import cache
from .common.http import client
from .geo.names import telling
from .kb import pictures
from .photo_ideas import Stand, bearing, wind

logger = logging.getLogger(__name__)
KEEP_S = 60 * 86400
CLOSE_M = 35                # as one place to stand
FEWEST = 3                  # different people, or it says nothing
NEAREST_M = 40              # nearer than this the pin is on the sight itself, not where the camera was
AT_ONCE = 500               # photos in one answer, the nearest first
_running: set[asyncio.Task] = set()


def _metres(a: tuple[float, float], b: tuple[float, float]) -> float:
    return math.hypot(b[0] - a[0], (b[1] - a[1]) * math.cos(math.radians(a[0]))) * 111_320


def best(photos: Iterable[dict], lat: float, lng: float, names: Iterable[str]) -> Optional[Stand]:
    """Where the most different people stood. [photos]: {"title", "user", "lat", "lng"}; only those named after the sight count: around a
    fort there are also streets and markets. A pin that several people share to the last digit was copied from somewhere."""
    words, shared = {w for n in names for w in telling(n)}, defaultdict(set)
    photos = list(photos)
    for p in photos:
        shared[(round(p["lat"], 5), round(p["lng"], 5))].add(p["user"])
    rows = [(p["user"], (p["lat"], p["lng"])) for p in photos if (not words or words & telling(p["title"])) and len(shared[(round(p["lat"], 5), round(p["lng"], 5))]) < 3
            and _metres((lat, lng), (p["lat"], p["lng"])) >= NEAREST_M]
    found = None
    for _, at in rows:
        near = [(u, q) for u, q in rows if _metres(at, q) <= CLOSE_M]
        people = len({u for u, _ in near})
        if found is None or people > found[0]:
            found = (people, near)
    if found is None or found[0] < FEWEST:
        return None
    one_each = {u: q for u, q in found[1]}                 # somebody with thirty photos counts once
    at = (sum(q[0] for q in one_each.values()) / len(one_each), sum(q[1] for q in one_each.values()) / len(one_each))
    far = _metres((lat, lng), at)
    return Stand(lat=round(at[0], 5), lng=round(at[1], 5), metres=int(round(far, -1)) or 10, side=wind(bearing((lat, lng), at)), people=found[0])


async def _around(lat: float, lng: float, metres: int) -> Optional[list[dict]]:
    """Photos taken there; None when Commons did not answer."""
    for again in (2.0, 0):
        got = await _asked(lat, lng, metres)
        if got is not None or not again or await pictures._resting():
            return got
        await asyncio.sleep(again)                         # "too busy, try again later"
    return None


async def _asked(lat: float, lng: float, metres: int) -> Optional[list[dict]]:
    if await pictures._resting():
        return None
    try:
        resp = await client().get(pictures.COMMONS, timeout=12, params={
            "action": "query", "format": "json", "formatversion": "2", "generator": "geosearch", "ggscoord": f"{lat:.5f}|{lng:.5f}", "ggsradius": metres,
            "ggslimit": AT_ONCE, "ggsnamespace": 6, "prop": "coordinates|imageinfo", "coprop": "type", "colimit": "max", "iiprop": "user"})
        if refused := pictures._refusal(resp):
            await pictures._rest(refused.seconds)
            return None
        said = resp.json() if resp.status_code == 200 else {"error": resp.status_code}
        pages = None if said.get("error") else (said.get("query") or {}).get("pages") or []
    except Exception as exc:  # noqa: BLE001
        logger.info("photo spots failed: %r", exc)
        return None
    if pages is None:
        return None
    out = []
    for p in pages:
        at, info = next((c for c in p.get("coordinates") or [] if c.get("type") == "camera"), None), (p.get("imageinfo") or [{}])[0]
        if at and info.get("user"):
            out.append({"title": p["title"].removeprefix("File:").rsplit(".", 1)[0], "user": info["user"], "lat": at["lat"], "lng": at["lon"]})
    return out


async def look(lat: float, lng: float, names: Iterable[str], reach_m: int) -> Optional[dict]:
    """{"stand": the place to stand or None}; None when Commons did not answer."""
    far = max(250, min(int(reach_m * 1.6), 900))
    got = await _around(lat, lng, far)
    if got is None:
        return None
    if len(got) > AT_ONCE * 0.8 and max(_metres((lat, lng), (p["lat"], p["lng"])) for p in got) < 150:
        # So famous that the nearest five hundred all lie on it: ask around it as well.
        y, x = 260 / 111_320, 260 / (111_320 * math.cos(math.radians(lat)))
        for a, b in ((y, 0), (-y, 0), (0, x), (0, -x)):
            got += await _around(lat + a, lng + b, 180) or []
    found = best({(p["title"], p["user"]): p for p in got}.values(), lat, lng, names)
    return {"stand": found.model_dump() if found else None}


async def stand(p: Any, reach_m: int, wait_s: float = 2.5) -> Optional[Stand]:
    """The place to stand for the sight [p] of our guide, or None. Nobody waits longer than [wait_s]: a later look has it."""
    if p.lat is None or p.lng is None:
        return None
    key = cache.key("photo_spot", p.id)
    kept = await cache.get_json(key)
    if kept is None:
        where, names, about = (p.lat, p.lng), (p.name, *(p.aliases or ())), f"photo_spot {p.id}"
        task = next((t for t in _running if t.get_name() == about), None)
        if task is None:
            async def fetch() -> Optional[dict]:
                if (got := await look(*where, names, reach_m)) is not None:
                    await cache.set_json(key, got, KEEP_S)
                return got
            task = asyncio.create_task(fetch(), name=about)
            _running.add(task)
            task.add_done_callback(_running.discard)
        done, _ = await asyncio.wait({task}, timeout=wait_s)
        kept = task.result() if done and not task.exception() else None
    return Stand(**kept["stand"]) if kept and kept["stand"] else None
