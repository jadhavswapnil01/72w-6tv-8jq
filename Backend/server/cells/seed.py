"""Fills the cell-tower directory from OpenCelliD's free API: around the towns travellers go to ([tick]), and the one tower a phone
asks about and nobody knows yet ([ask]).

Without this the directory stays empty: the crowd only places a tower after three different travellers measured it, which a small
pilot never reaches. Phones then have nothing to download in their cell packs and can place themselves by cell only where they have
been before.

OpenCelliD's daily files are no way around it: they hold no tower of India (looked at in December 2026: no file for 404 and 405, none
in the one of the whole world, none in its copy of June 2024). The API has them. A free key allows 1,000 requests a day, boxes up to
4 km^2 and 50 towers per answer; in India it rounds positions to two decimals (about 1 km), so every tower carries at least that much
uncertainty. Each box is fetched once a month. Needs OPENCELLID_TOKEN.
"""
from __future__ import annotations

import asyncio
import logging
import math
import os
import time
from datetime import datetime, timezone

from ..intel.cities import active_cities
from ..intel.common import cache
from ..intel.common.http import client
from ..intel.db import session as intel_session
from ..intel.models import City

logger = logging.getLogger(__name__)

API = "https://opencellid.org/cell/getInArea"
ONE = "https://opencellid.org/cell/get"
CREDIT = "Cell tower data from OpenCellID (https://opencellid.org), licensed under CC BY-SA 4.0 (https://creativecommons.org/licenses/by-sa/4.0/)"
RADIO = {"GSM": "gsm", "UMTS": "wcdma", "LTE": "lte", "NR": "nr"}   # CDMA and NB-IoT: phones never key them
MCCS = {404, 405, 406}
DAY_CREDITS = int(os.getenv("OPENCELLID_DAILY", "900"))             # of the 1,000 a day, some kept for retries
BOXES_PER_TICK = 60                                                 # each box takes 1 to 12 requests
RING = 9                                                           # so many boxes of a town are its middle, about 6 x 6 km
BOX_KM = 1.9                                                       # 1.9 x 1.9 km stays under 4 km^2
MAX_SIDE_KM = 26.0                                                 # a metro's bbox is cut to its centre
PAGES = 12                                                         # 600 towers in one box at most
MIN_ACCURACY_M = 800.0                                             # positions rounded to ~1 km in India
REFRESH_DAYS = 30
ASKED_CREDITS = 250                                                # of the day, for single towers phones ask about
AT_ONCE = 4                                                        # towers looked up while a phone waits
NOT_THERE_S = 14 * 86400


def boxes(south: float, west: float, north: float, east: float, lat: float, lng: float) -> list[tuple]:
    """1.9 km boxes covering the city (its bbox, cut to 26 km around the centre), centre first."""
    half_lat = MAX_SIDE_KM / 2 / 111.0
    half_lng = half_lat / max(0.2, math.cos(math.radians(lat)))
    south, north = max(south, lat - half_lat), min(north, lat + half_lat)
    west, east = max(west, lng - half_lng), min(east, lng + half_lng)
    dlat = BOX_KM / 111.0
    dlng = dlat / max(0.2, math.cos(math.radians(lat)))
    out = []
    y = south
    while y < north - 1e-9:
        x = west
        while x < east - 1e-9:
            out.append((round(y, 5), round(x, 5), round(min(y + dlat, north), 5), round(min(x + dlng, east), 5)))
            x += dlng
        y += dlat
    out.sort(key=lambda b: (((b[0] + b[2]) / 2 - lat) ** 2 + ((b[1] + b[3]) / 2 - lng) ** 2))
    return out


def rows_of(cells: list) -> list[dict]:
    """API cells as directory rows keyed like the phone keys them (`radio:mcc:mnc:area:cell`)."""
    out = []
    for c in cells:
        if not isinstance(c, dict):
            continue
        radio = RADIO.get(str(c.get("radio") or "").upper())
        try:
            mcc, mnc, area, cell = int(c["mcc"]), int(c["mnc"]), int(c["lac"]), int(c["cellid"])
            lat, lon = float(c["lat"]), float(c["lon"])
        except (KeyError, TypeError, ValueError):
            continue
        if radio is None or mcc not in MCCS or cell <= 0 or not (-90 <= lat <= 90 and -180 <= lon <= 180):
            continue
        rng = float(c.get("range") or 0)
        out.append({"key": f"{radio}:{mcc}:{mnc}:{area}:{cell}", "lat": lat, "lon": lon,
                    "accuracy_m": max(MIN_ACCURACY_M, rng), "samples": max(1, int(c.get("samples") or 1)),
                    "radio": radio, "range_m": rng or None})
    return out


def _upsert(rows: list[dict]) -> int:
    """Into MySQL; a tower the crowd measured well (5+ samples) keeps its own position."""
    if not rows:
        return 0
    from sqlalchemy import text
    from server.db import SessionLocal

    sql = text(
        "INSERT INTO cell_towers (`key`, lat, lon, accuracy_m, samples, source, updated_at, radio, range_m) "
        "VALUES (:key, :lat, :lon, :accuracy_m, :samples, 'opencellid', :now, :radio, :range_m) "
        "ON DUPLICATE KEY UPDATE "
        "lat = IF(source = 'crowd' AND samples >= 5, lat, VALUES(lat)), "
        "lon = IF(source = 'crowd' AND samples >= 5, lon, VALUES(lon)), "
        "accuracy_m = IF(source = 'crowd' AND samples >= 5, accuracy_m, VALUES(accuracy_m)), "
        "samples = IF(source = 'crowd' AND samples >= 5, samples, VALUES(samples)), "
        "source = IF(source = 'crowd' AND samples >= 5, source, VALUES(source)), "
        "updated_at = IF(source = 'crowd' AND samples >= 5, updated_at, VALUES(updated_at)), "
        "radio = VALUES(radio), range_m = VALUES(range_m)")
    now = int(time.time() * 1000)
    with SessionLocal() as s:
        s.execute(sql, [{**r, "now": now} for r in rows])
        s.commit()
    return len(rows)


def _day() -> str:
    return datetime.now(timezone.utc).strftime("%Y%m%d")


async def _credit(asked: bool = False) -> bool:
    """One request of today's allowance; False once it is used up. A quarter is kept for the towers phones ask for ([asked])."""
    r, key = cache.redis(), f"intel:cells:credits:{_day()}"
    if await r.exists("intel:cells:shut"):
        return False
    most = int(await r.get("intel:cells:allowance") or DAY_CREDITS)
    if int(await r.get(key) or 0) >= (most if asked else most * 3 // 4):
        return False
    await cache.incr_window(key, 26 * 3600)
    return True


async def _used_up() -> None:
    """They say it is enough for today. How many requests that were is written nowhere, nor when their day begins: the number is
    remembered, and it is tried again after three hours."""
    r = cache.redis()
    used = int(await r.get(f"intel:cells:credits:{_day()}") or 0)
    await r.set("intel:cells:shut", 1, ex=3 * 3600)
    if used >= 60:
        await r.set("intel:cells:allowance", used, ex=14 * 86400)


class _Stop(Exception):
    pass


async def _box(token: str, box: tuple) -> int:
    """Every tower in one box, page by page; the number written."""
    written = 0
    for page in range(PAGES):
        if not await _credit():
            raise _Stop("daily allowance used")
        r = await client().get(API, params={"key": token, "BBOX": ",".join(str(v) for v in box), "format": "json",
                                            "limit": 50, "offset": page * 50})
        try:
            j = r.json()
        except ValueError:
            raise _Stop(f"answer {r.status_code} was not JSON")
        if r.status_code == 429 or j.get("code") == 7:
            await _used_up()
            raise _Stop("OpenCelliD's daily limit")
        if "error" in j:
            raise _Stop(f"OpenCelliD: {str(j.get('error'))[:80]} ({j.get('code')})")
        cells = j.get("cells") or []
        written += await asyncio.to_thread(_upsert, rows_of(cells))
        if len(cells) < 50:
            break
        await asyncio.sleep(0.3)
    return written


async def _one(token: str, key: str) -> list[dict]:
    radio, mcc, mnc, area, cell = key.split(":")
    r = await client().get(ONE, timeout=4, params={"key": token, "mcc": mcc, "mnc": mnc, "lac": area, "cellid": cell, "format": "json",
                                                   "radio": next(k for k, v in RADIO.items() if v == radio)})
    j = r.json()
    if r.status_code == 429 or j.get("code") == 7:
        await _used_up()
    elif rows := [x for x in rows_of([j]) if x["key"] == key]:
        return rows
    elif j.get("code") == 1:
        await cache.set_json(cache.key("cells:none", key), {"at": int(time.time())}, NOT_THERE_S)
    return []


async def ask(keys: list[str]) -> list[dict]:
    """The towers among [keys] that nobody here knows, looked up one by one while the phone waits: at most [AT_ONCE], the first ones
    first, for a phone names the tower it hangs on before those it only hears."""
    token = os.getenv("OPENCELLID_TOKEN", "").strip()
    out: list[dict] = []
    if not token:
        return out
    try:
        todo = []
        for k in keys:
            p = k.split(":")
            if len(p) == 5 and p[0] in RADIO.values() and all(x.isdigit() for x in p[1:]) and int(p[1]) in MCCS \
                    and await cache.get_json(cache.key("cells:none", k)) is None:
                todo.append(k)
            if len(todo) == AT_ONCE:
                break
        todo = [k for k in todo if await cache.incr_window(f"intel:cells:asked:{_day()}", 26 * 3600) <= ASKED_CREDITS and await _credit(asked=True)]
        for found in await asyncio.gather(*(_one(token, k) for k in todo), return_exceptions=True):
            if isinstance(found, list):
                out += found
            else:
                logger.info("cells: a tower was not looked up (%s)", type(found).__name__)   # its text would hold the key
        await asyncio.to_thread(_upsert, out)
    except Exception as exc:  # noqa: BLE001 - what the directory knows is an answer too
        logger.info("cells: nothing was looked up (%s)", type(exc).__name__)
    return out


async def _cities() -> list[City]:
    async with intel_session() as s:
        return [c for c in await active_cities(s, limit=40) if c.kind != "destination_area"][:25]


async def tick() -> dict:
    """Beat: up to 60 boxes on the cities that need towers most, the middle of each before the outskirts of any.
    Idle without OPENCELLID_TOKEN."""
    token = os.getenv("OPENCELLID_TOKEN", "").strip()
    if not token:
        return {}
    r = cache.redis()
    if not await r.set("intel:cells:tick", "1", nx=True, ex=40 * 60):
        return {"skipped": "running"}
    stats = {"boxes": 0, "towers": 0, "cities": []}
    try:
        plan = []
        for n, city in enumerate(await _cities()):
            b = city.bbox or []
            if len(b) == 4:
                south, west, north, east = b
            else:  # no outline yet: 6 km around the centre
                d = 3.0 / 111.0
                south, west, north, east = city.lat - d, city.lng - d * 1.1, city.lat + d, city.lng + d * 1.1
            done_key = f"intel:cells:done:{city.id}"
            done = {x.decode() if isinstance(x, bytes) else x for x in await r.smembers(done_key)}
            plan += [(i // RING, n, i, bx, city.name, done_key)
                     for i, bx in enumerate(boxes(south, west, north, east, city.lat, city.lng)) if str(i) not in done]
        for _, _, i, bx, name, done_key in sorted(plan, key=lambda x: x[:3])[:BOXES_PER_TICK]:
            try:
                stats["towers"] += await _box(token, bx)
            except _Stop as stop:
                stats["stopped"] = str(stop)
                logger.info("cells: %s", stop)
                return stats
            stats["boxes"] += 1
            if name not in stats["cities"]:
                stats["cities"].append(name)
            await r.sadd(done_key, str(i))
            if await r.ttl(done_key) < 0:
                await r.expire(done_key, REFRESH_DAYS * 86400)
        return stats
    except Exception as exc:  # noqa: BLE001 - next tick goes on from the boxes already done
        logger.warning("cells: loading stopped (%s)", type(exc).__name__)      # its text may hold the address, with the key
        return {**stats, "error": type(exc).__name__}
    finally:
        await r.delete("intel:cells:tick")
        if stats["towers"]:
            logger.info("cells: %s towers in %s boxes of %s towns", stats["towers"], stats["boxes"], len(stats["cities"]))
