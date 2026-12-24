"""The cell towers of India, from OpenCelliD's daily files, one per country code.

Without them a phone places itself by its tower only where it has been before: the crowd places a tower after three different
travellers measured it, which a small pilot never reaches. The files hold what was seen in the last 18 months. They are read
into a small database file of its own that is built aside and put in the old one's place at once: nothing of it weighs on
MySQL or its backups, and a tower that is gone from the files is gone here too.

In India positions often come rounded to two decimals (about 1 km); such a tower never claims to be known better than that.
Needs OPENCELLID_TOKEN; each file may be fetched twice a day, so nothing is tried a second time. "Cell tower data from
OpenCellID, licensed under CC BY-SA 4.0" is credited in the app under "About Saarthi".
"""
from __future__ import annotations

import gzip
import io
import logging
import math
import os
import sqlite3
import time
from contextlib import closing
from pathlib import Path
from typing import Iterable, Iterator, Optional

from .packs import key64, tile_bounds

logger = logging.getLogger(__name__)

FILE = Path(os.getenv("CELLS_FILE", "/app/storage/cells/india.db"))
URL = "https://opencellid.org/ocid/downloads"
MUST, MAY = ("404", "405"), ("406",)             # India's country codes; the last is hardly used
RADIO = {"GSM": "gsm", "UMTS": "wcdma", "LTE": "lte", "NR": "nr"}   # CDMA and NB-IoT: phones never key them
INDIA = (6.0, 38.0, 68.0, 98.0)                  # south, north, west, east: what lies outside is a mistake in the data
SEEN_S = 548 * 86400                             # 18 months
EXACT_M, ROUNDED_M, AREA_M = 300.0, 800.0, 2000.0
AGAIN_S = 6.5 * 86400
MOST = 30_000                                    # towers of one tile a phone is given, the best known first

_FORM = """
PRAGMA journal_mode=OFF; PRAGMA synchronous=OFF; PRAGMA cache_size=-65536;
CREATE TABLE towers (k INTEGER, tile INTEGER, area INTEGER, lat REAL, lon REAL, radius REAL, samples INTEGER);
"""
_AREAS = """
CREATE INDEX towers_k ON towers(k);
CREATE INDEX towers_tile ON towers(tile, area);
CREATE TABLE areas AS SELECT area AS k, avg(lat) AS lat, avg(lon) AS lon,
  avg(lat * lat) - avg(lat) * avg(lat) AS dlat, avg(lon * lon) - avg(lon) * avg(lon) AS dlon
  FROM towers WHERE area IS NOT NULL GROUP BY area;
CREATE INDEX areas_k ON areas(k);
"""


class NoFile(Exception):
    """The files did not come; what is there stays."""


# ---- reading the files ------------------------------------------------------------------------------------

def rows(lines: Iterable[str], now: float, codes: tuple[str, ...] = MUST + MAY) -> Iterator[dict]:
    """The towers a phone can see: radio, mcc, net, area, cell, unit, lon, lat, range, samples, changeable, created, updated,
    averageSignal (the country files come without a header, the whole one with it)."""
    south, north, west, east = INDIA
    for line in lines:
        f = line.rstrip().split(",")
        if len(f) < 13 or f[1] not in codes or (radio := RADIO.get(f[0])) is None:
            continue
        try:
            net, area, cell, samples, updated = int(f[2]), int(f[3]), int(f[4]), int(f[9]), int(f[12])
            lon, lat, reach = float(f[6]), float(f[7]), float(f[8])
        except ValueError:
            continue
        if cell <= 0 or not (south <= lat <= north and west <= lon <= east) or 0 < updated < now - SEEN_S:
            continue
        rounded = all(len(v.partition(".")[2]) <= 2 for v in (f[6], f[7]))
        yield {"key": f"{radio}:{f[1]}:{net}:{area}:{cell}", "lat": lat, "lon": lon, "samples": max(1, samples),
               "accuracy_m": max(ROUNDED_M if rounded else EXACT_M, reach)}


def area_of(key: str) -> Optional[str]:
    """The tracking area a phone falls back to when it does not know the tower itself; only LTE and 5G have one."""
    p = key.split(":")
    return "tac:" + ":".join(p[:4]) if len(p) == 5 and p[0] in ("lte", "nr") else None


def _signed(k: int) -> int:
    return k - (1 << 64) if k >> 63 else k       # SQLite's whole numbers have a sign


def _tile(lat: float, lon: float) -> int:
    """The number of the geohash tile of four characters, the same cut as [tile_bounds]."""
    return int((lon + 180.0) / 360.0 * 1024) << 10 | int((lat + 90.0) / 180.0 * 1024)


def build(towers: Iterable[dict], path: Path) -> int:
    """Writes the towers to [path] beside the old file, then takes its place; returns how many there are."""
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_suffix(".part")
    part.unlink(missing_ok=True)
    areas: dict[str, int] = {}

    def row(t: dict) -> tuple:
        name = area_of(t["key"])
        if name is not None and name not in areas:
            areas[name] = _signed(key64(name))
        return (_signed(key64(t["key"])), _tile(t["lat"], t["lon"]), areas.get(name), t["lat"], t["lon"], t["accuracy_m"], t["samples"])

    try:
        with closing(sqlite3.connect(part)) as db:
            db.executescript(_FORM)
            db.executemany("INSERT INTO towers VALUES (?,?,?,?,?,?,?)", map(row, towers))
            db.commit()
            db.executescript(_AREAS)
            n = db.execute("SELECT count(*) FROM towers").fetchone()[0]
        if n < max(1, count(path) // 2):
            raise NoFile(f"only {n} towers in the files")
        os.replace(part, path)
        return n
    finally:
        part.unlink(missing_ok=True)


def _fetched(token: str, kind: str, name: str) -> Iterator[str]:
    """The lines of one file while it comes in. Nothing that is raised here carries the address: the token is in it."""
    import requests
    try:
        with requests.get(URL, params={"token": token, "type": kind, "file": name}, stream=True, timeout=(15, 120)) as answer:
            answer.raw.auto_close = False        # it would close itself at its end, under the readers around it
            body = io.BufferedReader(answer.raw, 1 << 20)
            if answer.status_code != 200:
                raise NoFile(f"{name}: answer {answer.status_code}")
            if body.peek(2)[:2] != b"\x1f\x8b":  # a refusal comes as a few words with 200
                raise NoFile(f"{name}: {body.read(120).decode('utf-8', 'replace').replace(token, '***')}")
            with gzip.GzipFile(fileobj=body) as packed:
                yield from io.TextIOWrapper(packed, encoding="utf-8", errors="replace")
    except NoFile:
        raise
    except Exception as exc:  # noqa: BLE001 - the text of the network's errors holds the address
        raise NoFile(f"{name}: {type(exc).__name__}") from None


def _country(token: str, now: float) -> Iterator[dict]:
    for code in MUST + MAY:
        try:
            yield from rows(_fetched(token, "mcc", f"{code}.csv.gz"), now)
        except NoFile:
            if code in MUST:
                raise


def load(token: str, path: Optional[Path] = None) -> int:
    """Fetches the files of India; when they do not come, the one of the whole world, of which only India is kept."""
    path, now = path or FILE, time.time()
    try:
        return build(_country(token, now), path)
    except NoFile as why:
        logger.info("cells: country files: %s", why)
    return build(rows(_fetched(token, "full", "cell_towers.csv.gz"), now), path)


# ---- asking the file --------------------------------------------------------------------------------------

def since(path: Optional[Path] = None) -> float:
    """When the file was made (seconds since 1970); 0 without one."""
    try:
        return (path or FILE).stat().st_mtime
    except OSError:
        return 0.0


def _ask(path: Optional[Path], sql: str, *args) -> list[tuple]:
    path = path or FILE
    if not path.exists():
        return []
    with closing(sqlite3.connect(f"{path.resolve().as_uri()}?mode=ro&immutable=1", uri=True)) as db:
        return db.execute(sql, args).fetchall()


def count(path: Optional[Path] = None) -> int:
    try:
        return _ask(path, "SELECT count(*) FROM towers")[0][0]
    except (IndexError, sqlite3.DatabaseError):  # none yet, or not one of ours
        return 0


def find(keys: list[str], path: Optional[Path] = None) -> list[dict]:
    """The towers with these keys."""
    names = {_signed(key64(k)): k for k in keys}
    found = _ask(path, f"SELECT k, lat, lon, radius, samples FROM towers WHERE k IN ({','.join('?' * len(names))}) ORDER BY samples", *names)
    return [{"key": names[k], "lat": lat, "lon": lon, "accuracy_m": r, "samples": n} for k, lat, lon, r, n in found]


def within(tile: str, path: Optional[Path] = None) -> tuple[list[dict], list[dict]]:
    """The towers of a geohash tile, the best known first, and the tracking areas they belong to (each as wide as most of its
    towers lie apart, wherever in the country they stand)."""
    south, north, west, east = tile_bounds(tile)
    n = _tile((south + north) / 2, (west + east) / 2)
    towers = _ask(path, "SELECT k, lat, lon, radius FROM towers WHERE tile = ? ORDER BY samples DESC LIMIT ?", n, MOST)
    areas = [(k, lat, lon, max(AREA_M, 2 * 111_200 * math.sqrt(max(0.0, dlat + dlon * math.cos(math.radians(lat)) ** 2))))
             for k, lat, lon, dlat, dlon in _ask(
                 path, "SELECT k, lat, lon, dlat, dlon FROM areas WHERE k IN"
                       " (SELECT DISTINCT area FROM towers WHERE tile = ? AND area IS NOT NULL)", n)]
    return tuple([{"key64": k & (1 << 64) - 1, "lat": lat, "lon": lon, "accuracy_m": r} for k, lat, lon, r in part]
                 for part in (towers, areas))


async def tick() -> dict:
    """Once a week; without a token, or with a file younger than that, there is nothing to do."""
    import asyncio

    from sqlalchemy import delete

    from ..async_db import AsyncSessionLocal
    from ..db import CellTower

    token = os.getenv("OPENCELLID_TOKEN", "").strip()
    if not token or time.time() - since() < AGAIN_S:
        return {}
    n = await asyncio.to_thread(load, token)
    logger.info("cells: %s towers of India", n)
    async with AsyncSessionLocal() as s:         # what was asked for area by area before; the file knows it better
        await s.execute(delete(CellTower).where(CellTower.source == "opencellid"))
        await s.commit()
    return {"towers": n}
