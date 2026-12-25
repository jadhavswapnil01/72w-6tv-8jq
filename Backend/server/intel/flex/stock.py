"""Free photos for a place nobody photographed, for the traveller to choose from; nothing is ever put in without them.

They come from Wikimedia Commons and only when their owner gave them away without any condition (CC0): then a story needs no line about
who took it and may be shared anywhere. The app still says so, and calls each one a stock photo. Commons wants one question at a time and a
rest after a refusal (kb/pictures.py)."""
from __future__ import annotations

import asyncio
import logging
import re
from typing import Optional

from ..common import cache
from ..common.http import client
from ..kb import pictures

logger = logging.getLogger(__name__)
KEPT_S = 30 * 86400
MOST, SMALL, LARGE = 18, 330, 1280          # widths Commons keeps ready
_WORDS = {"wide": "landscape", "food": "food", "road": "road", "detail": "flower", "person": "tourists", "any": "travel"}
_one = asyncio.Lock()


def questions(place: Optional[str], town: Optional[str], role: str, said: Optional[str] = None) -> list[str]:
    """What to look for, the nearest first."""
    def clean(t: Optional[str]) -> str:          # signs mean something to their search
        return " ".join(re.sub(r"[^\w\s'-]|_", " ", t or "").split())[:80]
    if clean(said):
        return [clean(said)]
    word = _WORDS.get(role, "travel")
    found = [clean(place) if role in ("wide", "any") else "", f"{clean(town)} {word}" if clean(town) else "", clean(town) if role in ("wide", "any") else "", f"India {word}"]
    return list(dict.fromkeys(q for q in found if q))


def _photos(pages: list[dict]) -> list[dict]:
    out = []
    for p in sorted(pages, key=lambda p: p.get("index", 0)):
        i = (p.get("imageinfo") or [{}])[0]
        w, h, small, meta = i.get("width") or 0, i.get("height") or 0, i.get("thumburl") or "", i.get("extmetadata") or {}
        said = pictures.credit(meta)
        if i.get("mime") != "image/jpeg" or min(w, h) < 900 or max(w, h) > 2.4 * min(w, h) or said is None or not said["licence"].upper().startswith("CC0"):
            continue
        if f"/{SMALL}px-" not in small or not small.startswith("https://upload.wikimedia.org/"):
            continue
        out.append({"small": small, "large": small.replace(f"/{SMALL}px-", f"/{LARGE}px-") if w > LARGE else i["url"], "by": said["by"], "page": i.get("descriptionurl"),
                    "width": w, "height": h})
    return out


async def _ask(words: str) -> Optional[list[dict]]:
    """None when there was no answer."""
    try:
        resp = await client().get(pictures.COMMONS, timeout=15, params={
            "action": "query", "format": "json", "formatversion": "2", "generator": "search", "gsrsearch": f"{words} filetype:bitmap incategory:CC-Zero", "gsrnamespace": "6",
            "gsrlimit": "40", "prop": "imageinfo", "iiprop": "url|size|mime|extmetadata", "iiurlwidth": str(SMALL),
            "iiextmetadatafilter": "Artist|LicenseShortName|LicenseUrl|DateTimeOriginal|Restrictions"})
        if refused := pictures._refusal(resp):
            await pictures._rest(refused.seconds)
            return None
        said = resp.json() if resp.status_code == 200 else {"error": resp.status_code}
    except Exception as exc:  # noqa: BLE001
        logger.info("stock photos failed: %r", exc)
        return None
    if "error" in said:                     # "search is too busy" comes with status 200
        logger.info("stock photos: %s", str(said["error"])[:120])
        return None
    return _photos((said.get("query") or {}).get("pages") or [])


async def find(place: Optional[str], town: Optional[str], role: str, said: Optional[str] = None) -> Optional[list[dict]]:
    """Up to MOST photos, the nearest first; None when nobody answers just now."""
    out: dict[str, dict] = {}
    silent = False
    for words in questions(place, town, role, said):
        async def asked(words: str = words) -> Optional[list[dict]]:
            async with _one:
                return None if await pictures._resting() else await _ask(words)
        got = await cache.cached(cache.key("flex:stock:1", words.lower()), KEPT_S, asked, keep=lambda v: v is not None)
        silent |= got is None
        for p in got or ():
            out.setdefault(p["small"], p)
        if len(out) >= 6 or got is None:
            break
    return list(out.values())[:MOST] if out or not silent else None
