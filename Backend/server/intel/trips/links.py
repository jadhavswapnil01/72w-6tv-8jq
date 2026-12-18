"""Share to Saarthi (plan section 16, feature 2): links in shared text become something trip import can read.

- YouTube videos and Shorts: the video itself goes to the model (it watches it and names the places), with the
  title from YouTube's oEmbed.
- Google Maps links: followed to the place's name and coordinates.
- Instagram reels and other pages: the page's title and caption (Open Graph tags), which name the place in most
  travel reels.
Pages are fetched without cookies or login; a link that gives nothing is left as it was in the text.
"""
from __future__ import annotations

import html
import logging
import re
from typing import Optional
from urllib.parse import parse_qs, unquote_plus, urlparse

from ..common.http import client

logger = logging.getLogger(__name__)

URL = re.compile(r"https?://[^\s<>\"']+", re.I)
YOUTUBE = re.compile(r"(?:youtube\.com/(?:watch\?[^ ]*v=|shorts/|live/)|youtu\.be/)([\w-]{11})", re.I)
MAPS = re.compile(r"(?:maps\.app\.goo\.gl|goo\.gl/maps|google\.[a-z.]+/maps|maps\.google\.)", re.I)
MAX_LINKS = 4
MAX_VIDEOS = 2
UA = "facebookexternalhit/1.1 (+http://www.facebook.com/externalhit_uatext.php)"


def _meta(page: str, prop: str) -> Optional[str]:
    m = re.search(rf'<meta[^>]+(?:property|name)=["\']{prop}["\'][^>]+content=["\']([^"\']*)', page, re.I) or \
        re.search(rf'<meta[^>]+content=["\']([^"\']*)["\'][^>]+(?:property|name)=["\']{prop}["\']', page, re.I)
    return html.unescape(m.group(1)).strip() if m and m.group(1).strip() else None


async def _youtube_title(vid: str) -> Optional[str]:
    try:
        r = await client().get("https://www.youtube.com/oembed",
                               params={"url": f"https://www.youtube.com/watch?v={vid}", "format": "json"}, timeout=6)
        if r.status_code == 200:
            j = r.json()
            return f"{j.get('title', '')} (by {j.get('author_name', '')})".strip()
    except Exception as exc:  # noqa: BLE001
        logger.info("youtube oembed failed: %s", exc)
    return None


def _maps_place(url: str) -> Optional[str]:
    """Place name and point from an expanded Maps URL."""
    p = urlparse(url)
    name = None
    m = re.search(r"/place/([^/@]+)", p.path)
    if m:
        name = unquote_plus(m.group(1))
    q = parse_qs(p.query)
    name = name or (q.get("q") or q.get("query") or [None])[0]
    at = re.search(r"@(-?\d+\.\d+),(-?\d+\.\d+)", url) or re.search(r"!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)", url)
    if not name and not at:
        return None
    where = f" at {at.group(1)}, {at.group(2)}" if at else ""
    return f"A place from a Google Maps link: {name or 'a pinned point'}{where}"


async def _page(url: str) -> Optional[str]:
    try:
        r = await client().get(url, timeout=8, headers={"User-Agent": UA, "Accept-Language": "en-IN,en"})
    except Exception as exc:  # noqa: BLE001
        logger.info("link fetch failed: %s", exc)
        return None
    final = str(r.url)
    if MAPS.search(final):
        return _maps_place(final)
    if r.status_code >= 400:
        return None
    page = r.text[:400_000]
    title = _meta(page, "og:title") or (re.search(r"<title>([^<]+)</title>", page, re.I) or [None, None])[1]
    desc = _meta(page, "og:description") or _meta(page, "description")
    bits = [b for b in (title, desc) if b]
    if not bits:
        return None
    return f"Shared link ({urlparse(final).netloc}): " + " | ".join(html.unescape(b) for b in bits)[:1500]


async def expand(text: str) -> tuple[str, list[dict]]:
    """(text with what each link says appended, videos [{"url", "title"}]) for the links in shared text."""
    urls = list(dict.fromkeys(URL.findall(text or "")))[:MAX_LINKS]
    if not urls:
        return text, []
    notes, videos = [], []
    for u in urls:
        u = u.rstrip(").,;")
        yt = YOUTUBE.search(u)
        if yt:
            if len(videos) < MAX_VIDEOS:
                vid = yt.group(1)
                title = await _youtube_title(vid)
                videos.append({"url": f"https://www.youtube.com/watch?v={vid}", "title": title})
                if title:
                    notes.append(f"Shared YouTube video: {title}")
            continue
        if MAPS.search(u) and (got := _maps_place(u)):
            notes.append(got)
            continue
        got = await _page(u)
        if got:
            notes.append(got)
    if notes:
        text = (text or "").strip() + "\n\nWhat the shared links say:\n" + "\n".join(f"- {n}" for n in notes)
    return text, videos
