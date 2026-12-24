"""Free pictures of sights: from Wikimedia Commons, small copies on our own server, each with who took it and its licence.

Which picture: the one Wikidata names for the sight, else the one the travel guide's listing or the map names for it. Nothing is
searched for by name, so a sight without one keeps its coloured sign. Commons asks for one request at a time and ready-made widths, and
whoever does not stop when it refuses is locked out: the first refusal ends the round (https://wikitech.wikimedia.org/wiki/Robot_policy).
"""
from __future__ import annotations

import asyncio
import hashlib
import html
import io
import logging
import math
import os
import re
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Optional
from urllib.parse import unquote, urlsplit

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db as intel_db
from ..common import cache
from ..common.http import client
from ..geo.names import norm, same_sight
from ..models import City, Place
from ..web import wiki
from .guide import SERVICE

logger = logging.getLogger(__name__)
DIR = os.getenv("PLACE_PICTURES_DIR", "storage/place_pictures")
COMMONS = "https://commons.wikimedia.org/w/api.php"
MOST = 60                   # sights of one town with a picture, the best known first
KEEP_DAYS = 90              # then it is looked at again: another picture, another licence
AT_ONCE = 40                # titles in one question
PAUSE_S = 1.0
WIDTH = 960                 # one of the widths Commons keeps ready
SMALL = (480, 360)
SINCE = 1990                # older pictures show another town
_RESTING = "intel:pictures:rest"
_NAME = re.compile(r"[0-9a-f]{16}(-s)?\.webp")
_FREE = re.compile(r"(?:CC0|CC[ -]BY(?:-SA)?[ -]\d|Public domain|PD\b|No restrictions|GODL|Attribution\b)", re.I)


class Refused(Exception):
    """Commons does not want to be asked for now."""

    def __init__(self, seconds: int):
        super().__init__(f"refused, again in {seconds} s")
        self.seconds = seconds


# ------------------------------------------------------------------------------------------------- one picture

def _plain(value: Any) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", str(value or "")))).strip()


def credit(meta: dict) -> Optional[dict]:
    """{by, licence, licence_url} of a picture that may be shown with one line under it, else None."""
    said = {k: _plain((meta.get(k) or {}).get("value")) for k in ("Artist", "LicenseShortName", "LicenseUrl", "DateTimeOriginal", "Restrictions")}
    year = re.search(r"\b(1[6-9]\d\d|20\d\d)\b", said["DateTimeOriginal"])
    if not _FREE.match(said["LicenseShortName"]) or (year and int(year[1]) < SINCE) or "personality" in said["Restrictions"].lower():
        return None
    by = re.sub(r"\s*\(\s*(?:talk|contribs|\W)+\s*\)", "", said["Artist"]).strip(" ,;")
    by = re.sub(r"^(.{3,}?)\s*\1$", r"\1", by) or "Wikimedia Commons"
    return {"by": by if len(by) <= 80 else by[:79].rsplit(" ", 1)[0].rstrip(" ,;") + "…", "licence": said["LicenseShortName"][:40],
            "licence_url": said["LicenseUrl"] or None}


def make(raw: bytes) -> Optional[tuple[bytes, bytes, float]]:
    """(large, small, width by height) as WebP without what the camera wrote into it; None for one that is no picture to show."""
    from PIL import Image, ImageOps
    try:
        with Image.open(io.BytesIO(raw)) as opened:
            im = ImageOps.exif_transpose(opened).convert("RGB")
    except Exception:  # noqa: BLE001 - whatever is wrong with it, it cannot be shown
        return None
    w, h = im.size
    if min(w, h) < 360 or max(w, h) > 3 * min(w, h) or _grey(im):
        return None
    small = ImageOps.fit(im, SMALL, Image.Resampling.LANCZOS, centering=(0.5, 0.35))        # heads and towers are above the middle
    im.thumbnail((WIDTH, WIDTH), Image.Resampling.LANCZOS)
    out = []
    for picture, quality in ((im, 80), (small, 76)):
        buffer = io.BytesIO()
        picture.save(buffer, "WEBP", quality=quality, method=4)
        out.append(buffer.getvalue())
    return out[0], out[1], round(w / h, 2)


def _grey(im: Any) -> bool:
    """A black-and-white photo: nearly no pixel has a colour."""
    import numpy as np
    tiny = im.copy()
    tiny.thumbnail((96, 96))
    a = np.asarray(tiny).astype(int)
    return float(np.percentile(a.max(2) - a.min(2), 90)) < 10


def _keep(large: bytes, small: bytes) -> str:
    name = hashlib.sha256(large).hexdigest()[:16]
    os.makedirs(DIR, exist_ok=True)
    for file, data in ((f"{name}.webp", large), (f"{name}-s.webp", small)):
        there = os.path.join(DIR, file)
        with open(there + ".tmp", "wb") as fh:
            fh.write(data)
        os.replace(there + ".tmp", there)
    return name


def path(name: str) -> Optional[Path]:
    """The file behind an address we gave out, else None."""
    file = Path(DIR) / name if _NAME.fullmatch(name or "") else None
    return file if file is not None and file.is_file() else None


def shown(place: Any) -> Optional[dict]:
    """What a phone needs to show the picture of a place: the addresses on our server, and who took it."""
    p = (place.details or {}).get("picture") or {}
    if not p.get("id"):
        return None
    where = f"/v2/guide/pictures/{p['id']}"
    return {"url": f"{where}.webp", "small": f"{where}-s.webp", "by": p["by"], "licence": p["licence"], "link": p["page"], "ratio": p["ratio"]}


def ours(said: Any) -> Optional[dict]:
    """The same as a phone sends it back, with nothing in it but what we gave out."""
    if not isinstance(said, dict) or not all(isinstance(said.get(k), str) and re.fullmatch(rf"/v2/guide/pictures/{_NAME.pattern}", said[k]) for k in ("url", "small")):
        return None
    out = {k: said[k] for k in ("url", "small")} | {k: re.sub(r"\s+", " ", v)[:n] for k, n in (("by", 80), ("licence", 40)) if isinstance(v := said.get(k), str)}
    if isinstance(link := said.get("link"), str) and link.startswith("https://commons.wikimedia.org/"):
        out["link"] = link[:600]
    if isinstance(ratio := said.get("ratio"), (int, float)) and 0.2 < ratio < 5:
        out["ratio"] = ratio
    return out


async def sight(s: AsyncSession, name: str, lat: float, lng: float, *, place_id: Optional[int] = None,
                google_id: Optional[str] = None, pictured: bool = True) -> Optional[Place]:
    """The sight of the guide a phone's map shows, when it has a picture ([pictured]) or not: the one of that number, ours or Google's,
    else the one of that name around the point."""
    if place_id is not None and (p := await s.get(Place, place_id)) is not None and p.status == "active" and (shown(p) or not pictured):
        return p
    y, wide = 0.02, max(0.2, math.cos(math.radians(lat)))          # 2 km: as far as the points of one sight lie apart (same_sight)
    rows = (await s.execute(select(Place, City.name).join(City, City.id == Place.city_id).where(
        Place.status == "active", *([Place.details["picture"]["id"].astext.isnot(None)] if pictured else [Place.category.notin_(SERVICE)]),
        Place.lat.between(lat - y, lat + y), Place.lng.between(lng - y / wide, lng + y / wide)).limit(300))).all()
    fits = []
    for p, town in rows:
        if google_id and p.google_place_id == google_id:
            return p
        far = math.hypot(p.lat - lat, (p.lng - lng) * wide) * 111.2
        if any(same_sight(name, known, far, re.findall(r"[a-z]+", town.lower())) or far < 0.15 and norm(name) == norm(known) != ""     # "Old Fort"
               for known in (p.name, *(p.aliases or ()))):
            fits.append((far, p.id, p))
    return min(fits)[2] if fits else None


async def tidy() -> int:
    """Files no place shows any more go. A new one is left alone for a day: its place may not be written yet."""
    async with intel_db.session() as s:
        used = set((await s.execute(select(Place.details["picture"]["id"].astext).where(Place.details["picture"]["id"].astext.isnot(None)))).scalars())

    def go() -> int:
        old = [f for f in Path(DIR).glob("*.webp") if _NAME.fullmatch(f.name) and f.name[:16] not in used and f.stat().st_mtime < time.time() - 86400]
        for f in old:
            f.unlink(missing_ok=True)
        return len(old)
    return await asyncio.to_thread(go)


# ------------------------------------------------------------------------------------------------- Commons

def _file(raw: Any) -> Optional[str]:
    """The name of a file on Commons as the map, a listing or Wikidata writes it."""
    name = unquote(str(raw or "")).split("commons.wikimedia.org/wiki/")[-1].replace("_", " ").strip()
    name = re.sub(r"^(?:file|image):\s*", "", name, flags=re.I)
    return name[:1].upper() + name[1:] if re.search(r"\.(?:jpe?g|png|webp)$", name, re.I) and "/" not in name and "|" not in name else None


def _files(p: Place, known: dict[str, dict]) -> list[str]:
    d = p.details or {}
    named = [(known.get(p.wikidata_qid or "") or {}).get("file"), (d.get("wikivoyage") or {}).get("image"), d.get("wikimedia_commons")]
    return list(dict.fromkeys(f for f in map(_file, named) if f))


def _refusal(resp: Any) -> Optional[Refused]:
    if resp.status_code not in (403, 429):
        return None
    after = resp.headers.get("retry-after") or ""
    return Refused(max(int(after) if after.isdigit() else 0, 86400 if resp.status_code == 403 else 3600))


async def _describe(files: list[str]) -> Optional[dict[str, dict]]:
    """{file: {url: of the ready-made width, page, sha1, meta}} for files that are there; None when there was no answer."""
    try:
        resp = await client().post(COMMONS, timeout=30, data={
            "action": "query", "format": "json", "formatversion": "2", "prop": "imageinfo", "titles": "|".join(f"File:{f}" for f in files),
            "redirects": "1", "iiprop": "url|sha1|mime|extmetadata", "iiurlwidth": str(WIDTH),
            "iiextmetadatafilter": "Artist|LicenseShortName|LicenseUrl|DateTimeOriginal|Restrictions"})
        if refused := _refusal(resp):
            raise refused
        said = resp.json()["query"] if resp.status_code == 200 else None
    except Refused:
        raise
    except Exception as exc:  # noqa: BLE001
        logger.info("commons failed: %r", exc)
        said = None
    if said is None:
        return None
    called = {x["to"]: x["from"] for x in [*(said.get("normalized") or []), *(said.get("redirects") or [])]}
    out = {}
    for page in said.get("pages") or []:
        info = (page.get("imageinfo") or [None])[0]
        title = page["title"]
        while title in called and title.removeprefix("File:") not in files:
            title = called.pop(title)
        if info and info.get("mime") in ("image/jpeg", "image/png", "image/webp") and info.get("thumburl"):
            out[title.removeprefix("File:")] = {"url": info["thumburl"], "page": info.get("descriptionurl"), "sha1": info.get("sha1"),
                                                "meta": info.get("extmetadata") or {}}
    return out


async def _load(url: str) -> Optional[bytes]:
    """The picture itself; b"" when it is not there, None when there was no answer."""
    if not (urlsplit(url).hostname or "").endswith(".wikimedia.org"):
        return b""
    try:
        resp = await client().get(url, timeout=30)
    except Exception as exc:  # noqa: BLE001
        logger.info("picture failed: %r", exc)
        return None
    if refused := _refusal(resp):
        raise refused
    return resp.content if resp.status_code == 200 and len(resp.content) < 12_000_000 else b"" if resp.status_code < 500 else None


async def _resting() -> bool:
    return bool(await cache.redis().exists(_RESTING))


async def _rest(seconds: int) -> None:
    await cache.redis().set(_RESTING, "1", ex=min(seconds, 7 * 86400))


# ------------------------------------------------------------------------------------------------- a town

def _fresh(kept: dict) -> bool:
    try:
        return datetime.now(timezone.utc) - datetime.fromisoformat(kept.get("at") or "") < timedelta(days=KEEP_DAYS)
    except ValueError:
        return False


async def find(s: AsyncSession, city: City, budget_s: float = 300) -> dict:
    """Pictures for the best known sights of a town, each picture once. {found: new ones, none: not one that may be shown, left: for
    another day}."""
    out, end = {"found": 0, "none": 0, "left": 0}, time.monotonic() + budget_s
    rows = [p for p in (await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active").order_by(
        Place.popularity.desc(), Place.id))).scalars() if p.category not in SERVICE][:300]
    known = await wiki.entities([p.wikidata_qid for p in rows if p.wikidata_qid])

    def next_ones() -> list[tuple[Place, str]]:
        used: set[str] = set()
        todo = []
        for p in rows:
            kept = (p.details or {}).get("picture") or {}
            if p.wikidata_qid and p.wikidata_qid not in known and kept.get("id"):            # no answer about it today
                used.add(kept["file"])
                continue
            no = kept.get("not") or [] if _fresh(kept) else []
            file = next((f for f in _files(p, known) if f not in no and f not in used), None)
            if file is None:
                if kept.get("id"):                                                          # it is another sight's, or not this one's
                    p.details = {**p.details, "picture": {"not": kept.get("not") or [], "at": kept.get("at")}}
                continue
            if len(used) >= MOST:
                break
            used.add(file)
            if not (kept.get("file") == file and _fresh(kept) and path(f"{kept.get('id')}.webp")):
                todo.append((p, file))
        return todo

    def no(p: Place, file: str) -> None:
        kept = (p.details or {}).get("picture") or {}
        before = kept.get("not") or [] if _fresh(kept) else []
        p.details = {**(p.details or {}), "picture": {"not": [*before, file], "at": _now()}}

    try:
        for _ in range(3):                                          # the second name for whom the first was not one to show
            todo = next_ones()
            if not todo or await _resting():
                out["left"] = len(todo)
                break
            out["left"], refused = len(todo), 0
            for i in range(0, len(todo), AT_ONCE):
                about = await _describe([f for _, f in todo[i:i + AT_ONCE]])
                if about is None:
                    continue
                for p, file in todo[i:i + AT_ONCE]:
                    if time.monotonic() > end:
                        break
                    got = await _one(p, file, about.get(file))
                    if got is None:
                        continue                                    # no answer: the next round
                    out["left"] -= 1
                    if got:
                        out["found"] += 1
                    else:
                        no(p, file)
                        refused += 1
                await s.commit()
            out["none"] += refused
            if not refused or out["left"]:
                break
    except Refused as r:
        logger.info("pictures of %s: %s", city.name, r)
        await _rest(r.seconds)
    await s.commit()
    return out


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


async def _one(p: Place, file: str, about: Optional[dict]) -> Optional[bool]:
    """Whether the place has this picture now; None when there was no answer."""
    said = credit(about["meta"]) if about else None
    if said is None:
        return False
    kept = (p.details or {}).get("picture") or {}
    if about.get("sha1") and kept.get("sha1") == about["sha1"] and path(f"{kept.get('id')}.webp"):
        p.details = {**p.details, "picture": {**kept, **said, "file": file, "page": about["page"], "at": _now()}}      # the same picture as before
        return True
    await asyncio.sleep(PAUSE_S)
    raw = await _load(about["url"])
    if raw is None:
        return None
    made = await asyncio.to_thread(make, raw)
    if made is None:
        return False
    large, small, ratio = made
    p.details = {**(p.details or {}), "picture": {**said, "id": _keep(large, small), "file": file, "page": about["page"], "ratio": ratio,
                                                  "sha1": about.get("sha1"), "at": _now()}}
    return True
