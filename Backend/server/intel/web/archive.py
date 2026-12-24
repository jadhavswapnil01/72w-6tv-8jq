"""The news of India from GDELT's files, one pair every 15 minutes (https://www.gdeltproject.org, free for any use with credit).

One download serves every town, however many are in use, where a question per town and half hour would soon be refused. A file
lists every article of its quarter of an hour in the world (about 4 MB for English, 7 MB for all other languages, both packed);
kept is what an Indian town is named in, for a few days, in a small file of its own beside the cell towers.
"""
from __future__ import annotations

import asyncio
import html
import io
import logging
import os
import re
import sqlite3
import time
import zipfile
from collections import Counter
from contextlib import closing
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable, Iterator, Optional

from ..cities import km
from ..common.http import client

logger = logging.getLogger(__name__)

FILE = Path(os.getenv("NEWS_FILE", "/app/storage/news/archive.db"))
URL = "https://storage.googleapis.com/data.gdeltproject.org/gdeltv2/{name}"
KINDS = ("gkg.csv.zip", "translation.gkg.csv.zip")
QUARTER, KEEP_S = 900, 4 * 86400
BACK_S, GONE_S = 12 * 3600, 3 * 3600            # how far back a gap is filled; a file that late never comes
A_RUN, AT_ONCE = 16, 2                          # files
MOST_PACKED, MOST_OPEN = 60_000_000, 400_000_000
ENOUGH = 0.8                                    # so much of a stretch of time has to be there to stand for it
NEAR_KM = 15.0                                  # quarters of a town have positions of their own
# Urdu is left out: nearly all of it here comes from papers across the border.
LANGUAGES = {"hin": "hi", "mar": "mr", "tam": "ta", "tel": "te", "kan": "kn", "mal": "ml", "ben": "bn", "guj": "gu", "pan": "pa", "ori": "or",
             "asm": "as"}
_FORM = """
CREATE TABLE IF NOT EXISTS files (name TEXT PRIMARY KEY, at INTEGER NOT NULL);
CREATE TABLE IF NOT EXISTS articles (id INTEGER PRIMARY KEY, at INTEGER NOT NULL, url TEXT NOT NULL UNIQUE, title TEXT NOT NULL, outlet TEXT, lang TEXT);
CREATE INDEX IF NOT EXISTS articles_at ON articles(at);
CREATE TABLE IF NOT EXISTS spots (article INTEGER NOT NULL, lat REAL NOT NULL, lng REAL NOT NULL);
CREATE INDEX IF NOT EXISTS spots_lat ON spots(lat, lng);
CREATE INDEX IF NOT EXISTS spots_article ON spots(article);
"""
_TITLE = re.compile(r"<PAGE_TITLE>(.*?)</PAGE_TITLE>", re.S)
_SPOKEN = re.compile(r"srclc:(\w+)")


def _open() -> sqlite3.Connection:
    FILE.parent.mkdir(parents=True, exist_ok=True)
    c = sqlite3.connect(FILE, timeout=20)
    c.executescript(_FORM)
    return c


# ---- reading a file ----------------------------------------------------------------------------------------

def rows(lines: Iterable[str]) -> Iterator[dict]:
    """The articles that name an Indian town: url, title, outlet, lang, spots [(lat, lng)]."""
    for line in lines:
        c = line.rstrip("\r\n").split("\t")
        if len(c) < 27 or "#IN#" not in c[10] or not c[4].startswith(("http://", "https://")):
            continue
        said = _SPOKEN.search(c[25])
        lang = "en" if said is None else LANGUAGES.get(said.group(1))
        title = _TITLE.search(c[26])
        if lang is None or title is None:
            continue
        spots, lands = set(), Counter()
        for p in (x.split("#") for x in c[10].split(";")):
            if len(p) < 7:
                continue
            lands[p[2]] += 1
            if p[2] == "IN" and p[0] in ("3", "4"):
                try:
                    spots.add((round(float(p[5]), 3), round(float(p[6]), 3)))
                except ValueError:
                    continue
        # A story of elsewhere that names Mumbai in passing is no news of Mumbai.
        if spots and lands["IN"] * 2 >= sum(lands.values()):
            yield {"url": c[4][:900], "title": " ".join(html.unescape(title.group(1)).split())[:300], "outlet": c[3][:120], "lang": lang,
                   "spots": sorted(spots)[:12]}


def _read(packed: bytes) -> list[dict]:
    with zipfile.ZipFile(io.BytesIO(packed)) as z:
        first = z.infolist()[0]
        if first.file_size > MOST_OPEN:
            raise ValueError("far larger than it should be")
        with z.open(first) as f:
            return list(rows(io.TextIOWrapper(f, encoding="utf-8", errors="replace", newline="\n")))


def _keep(name: str, at: int, found: list[dict]) -> int:
    n = 0
    with closing(_open()) as c, c:
        for a in found:
            new = c.execute("INSERT OR IGNORE INTO articles (at, url, title, outlet, lang) VALUES (?, ?, ?, ?, ?)",
                            (at, a["url"], a["title"], a["outlet"], a["lang"]))
            if new.rowcount:
                n += 1
                c.executemany("INSERT INTO spots VALUES (?, ?, ?)", [(new.lastrowid, lat, lng) for lat, lng in a["spots"]])
        c.execute("INSERT OR REPLACE INTO files VALUES (?, ?)", (name, at))
    return n


# ---- fetching ----------------------------------------------------------------------------------------------

def _stamp(at: int) -> str:
    return datetime.fromtimestamp(at, timezone.utc).strftime("%Y%m%d%H%M%S")


def _open_ones(now: float) -> list[tuple[str, int]]:
    """The files of the last hours that were not read yet, the newest first."""
    newest = int(now // QUARTER * QUARTER)
    with closing(_open()) as c:
        have = {r[0] for r in c.execute("SELECT name FROM files WHERE at >= ?", (newest - BACK_S,))}
    return [(name, at) for at in range(newest, newest - BACK_S, -QUARTER) for kind in KINDS if (name := f"{_stamp(at)}.{kind}") not in have]


async def _fetch(name: str, at: int, now: float) -> Optional[int]:
    """How many new articles a file brought; None when it is not there."""
    try:
        r = await client().get(URL.format(name=name), timeout=90)
    except Exception as exc:  # noqa: BLE001
        logger.info("news archive: %s did not come (%s)", name, type(exc).__name__)
        return None
    if r.status_code == 404:
        if now - at > GONE_S:                    # it happens that a quarter is left out
            await asyncio.to_thread(_keep, name, at, [])
        return None
    if r.status_code != 200 or len(r.content) > MOST_PACKED:
        logger.info("news archive: %s -> %s, %d bytes", name, r.status_code, len(r.content))
        return None
    try:
        found = await asyncio.to_thread(_read, r.content)
    except (zipfile.BadZipFile, ValueError, IndexError) as exc:
        logger.info("news archive: %s cannot be read (%s)", name, exc)
        found = []
    return await asyncio.to_thread(_keep, name, at, found)


def _tidy(now: float) -> None:
    with closing(_open()) as c, c:
        old = int(now - KEEP_S)
        c.execute("DELETE FROM spots WHERE article IN (SELECT id FROM articles WHERE at < ?)", (old,))
        c.execute("DELETE FROM articles WHERE at < ?", (old,))
        c.execute("DELETE FROM files WHERE at < ?", (old,))


async def tick(now: Optional[float] = None) -> dict:
    """Reads the files that came since the last time."""
    now = now or time.time()
    todo = (await asyncio.to_thread(_open_ones, now))[:A_RUN]
    got: list[Optional[int]] = []
    for i in range(0, len(todo), AT_ONCE):
        got += await asyncio.gather(*(_fetch(name, at, now) for name, at in todo[i:i + AT_ONCE]))
    await asyncio.to_thread(_tidy, now)
    files = [x for x in got if x is not None]
    return {"files": len(files), "articles": sum(files)} if files else {}


# ---- asking ------------------------------------------------------------------------------------------------

def _covers(days: float, now: float) -> bool:
    if not FILE.exists():
        return False
    first = int(now - days * 86400)
    with closing(_open()) as c:
        n = c.execute("SELECT count(*) FROM files WHERE at >= ?", (first,)).fetchone()[0]
    return n >= ENOUGH * len(KINDS) * days * 86400 / QUARTER


def _about(lat: float, lng: float, words: list[str], days: float, limit: int, now: float) -> list[dict]:
    d = NEAR_KM / 111.0
    with closing(_open()) as c:
        near = c.execute("SELECT a.id, a.at, a.url, a.title, a.outlet, a.lang, s.lat, s.lng FROM spots s JOIN articles a ON a.id = s.article "
                         "WHERE s.lat BETWEEN ? AND ? AND s.lng BETWEEN ? AND ? AND a.at >= ? ORDER BY a.at DESC LIMIT 3000",
                         (lat - d, lat + d, lng - 1.2 * d, lng + 1.2 * d, int(now - days * 86400))).fetchall()
    out: dict[int, dict] = {}
    for i, at, url, title, outlet, lang, a, b in near:
        if i not in out and km(lat, lng, a, b) <= NEAR_KM:
            out[i] = {"title": title, "url": url, "source": outlet, "published_at": datetime.fromtimestamp(at, timezone.utc).isoformat(),
                      "language": lang, "provider": "gdelt", "snippet": ""}
    # A headline that names the town first: of a long list only so many are read.
    named = [w.lower() for w in words if w]
    return sorted(out.values(), key=lambda x: not any(w in x["title"].lower() for w in named))[:limit]


async def about(lat: float, lng: float, words: list[str], days: float = 2, limit: int = 75) -> Optional[list[dict]]:
    """Articles that name a town or a quarter of it, as web/news.py gives them. None while the files do not reach back so far."""
    now = time.time()
    try:
        if not await asyncio.to_thread(_covers, days, now):
            return None
        return await asyncio.to_thread(_about, lat, lng, words, days, limit, now)
    except sqlite3.Error as exc:
        logger.warning("news archive: cannot be asked: %s", exc)
        return None
