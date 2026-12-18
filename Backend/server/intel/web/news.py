"""Free news sources: GDELT DOC 2.0 (open data, any use with credit) and Google News RSS (multi-language).

Google News RSS terms describe it as a feed for personal feed readers; set NEWS_GOOGLE_RSS=0 to turn it off.
GDELT asks for at most one request every 5 seconds per IP, so its calls are serialised through Redis.
"""
from __future__ import annotations

import asyncio
import html
import logging
import os
import re
import time
from datetime import datetime, timezone
from email.utils import parsedate_to_datetime
from typing import Optional
from urllib.parse import quote_plus, urlparse

import feedparser

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)

GOOGLE_RSS_ON = os.getenv("NEWS_GOOGLE_RSS", "1") != "0"
GDELT_URL = "https://api.gdeltproject.org/api/v2/doc/doc"
GDELT_GAP_SECONDS = 5.2

# Google News editions for the languages travellers and local papers use. hl / gl / ceid as Google expects.
EDITIONS = {
    "en": ("en-IN", "IN", "IN:en"), "hi": ("hi", "IN", "IN:hi"), "ta": ("ta", "IN", "IN:ta"),
    "kn": ("kn", "IN", "IN:kn"), "ml": ("ml", "IN", "IN:ml"), "te": ("te", "IN", "IN:te"),
    "mr": ("mr", "IN", "IN:mr"), "bn": ("bn", "IN", "IN:bn"), "gu": ("gu", "IN", "IN:gu"),
}


def _iso(dt: Optional[datetime]) -> Optional[str]:
    return dt.astimezone(timezone.utc).isoformat() if dt else None


def _strip_html(text: str) -> str:
    return re.sub(r"\s+", " ", html.unescape(re.sub(r"<[^>]+>", " ", text or ""))).strip()


def _article(title: str, url: str, source: str, published: Optional[datetime], snippet: str = "",
             language: str = "en", provider: str = "", image: Optional[str] = None) -> dict:
    return {
        "title": title.strip(), "url": url, "source": source or urlparse(url).netloc.replace("www.", ""),
        "published_at": _iso(published), "snippet": snippet[:500], "language": language,
        "provider": provider, "image_url": image,
    }


async def google_news(query: str, language: str = "en", days: int = 7, limit: int = 20) -> list[dict]:
    """Google News search feed. `days` uses the when: operator (1..30)."""
    if not GOOGLE_RSS_ON or not query.strip():
        return []
    hl, gl, ceid = EDITIONS.get(language, EDITIONS["en"])
    q = f"{query} when:{max(1, min(int(days), 30))}d"
    url = f"https://news.google.com/rss/search?q={quote_plus(q)}&hl={hl}&gl={gl}&ceid={ceid}"

    async def fetch() -> list[dict]:
        try:
            resp = await client().get(url, timeout=15)
            if resp.status_code != 200:
                logger.info("google news %s -> %s", query, resp.status_code)
                return []
        except Exception as exc:  # noqa: BLE001
            logger.info("google news %s failed: %s", query, exc)
            return []
        feed = feedparser.parse(resp.content)
        out = []
        for e in feed.entries[: limit]:
            title = e.get("title", "")
            source = (e.get("source") or {}).get("title", "") if isinstance(e.get("source"), dict) else ""
            if source and title.endswith(f" - {source}"):
                title = title[: -len(source) - 3]
            published = None
            if e.get("published"):
                try:
                    published = parsedate_to_datetime(e["published"])
                except (TypeError, ValueError):
                    published = None
            out.append(_article(title, e.get("link", ""), source, published,
                                _strip_html(e.get("summary", "")), language, "google_news"))
        return out

    return await cache.cached(cache.key("gnews", query, language, days, limit), 15 * 60, fetch)


async def _gdelt_slot() -> None:
    """Waits for this server's turn at GDELT (one call every ~5 s across API and workers)."""
    deadline = time.monotonic() + 30
    while time.monotonic() < deadline:
        try:
            if await cache.redis().set("intel:gdelt:slot", "1", nx=True, px=int(GDELT_GAP_SECONDS * 1000)):
                return
        except Exception:  # noqa: BLE001 - no Redis: just pace this process
            await asyncio.sleep(GDELT_GAP_SECONDS)
            return
        await asyncio.sleep(0.7)


def _gdelt_time(raw: str) -> Optional[datetime]:
    try:
        return datetime.strptime(raw, "%Y%m%dT%H%M%SZ").replace(tzinfo=timezone.utc)
    except (TypeError, ValueError):
        return None


async def gdelt(query: str, timespan: str = "3d", limit: int = 50, india_only: bool = True,
                languages: Optional[list[str]] = None) -> list[dict]:
    """GDELT DOC 2.0 article list, newest first. query uses GDELT syntax (quoted phrases, OR in parentheses)."""
    if not query.strip():
        return []
    q = query
    if india_only:
        q += " sourcecountry:IN"
    if languages:
        langs = " OR ".join(f"sourcelang:{l}" for l in languages)
        q += f" ({langs})" if len(languages) > 1 else f" {langs}"
    params = {"query": q, "mode": "artlist", "format": "json", "maxrecords": str(max(1, min(limit, 250))),
              "timespan": timespan, "sort": "datedesc"}

    async def fetch() -> list[dict]:
        await _gdelt_slot()
        try:
            resp = await client().get(GDELT_URL, params=params, timeout=25)
        except Exception as exc:  # noqa: BLE001
            logger.info("gdelt %s failed: %s", query, exc)
            return []
        if resp.status_code != 200 or not resp.text.strip().startswith("{"):
            logger.info("gdelt %s -> %s %s", query, resp.status_code, resp.text[:120])
            return []
        try:
            data = resp.json()
        except ValueError:
            return []
        out = []
        for a in data.get("articles") or []:
            lang = (a.get("language") or "English").lower()
            out.append(_article(a.get("title", ""), a.get("url", ""), a.get("domain", ""),
                                _gdelt_time(a.get("seendate", "")), "", lang[:2] if lang != "english" else "en",
                                "gdelt", a.get("socialimage") or None))
        return out

    return await cache.cached(cache.key("gdelt", q, timespan, limit), 10 * 60, fetch)


def _dedupe(articles: list[dict]) -> list[dict]:
    seen, out = set(), []
    for a in articles:
        k = re.sub(r"[^a-z0-9]+", "", a["title"].lower())[:80]
        if not k or k in seen:
            continue
        seen.add(k)
        out.append(a)
    return out


async def latest_news(query: str, days: int = 7, limit: int = 8, languages: tuple[str, ...] = ("en",)) -> list[dict]:
    """What a traveller asks for: recent news about a place or topic, from every free source, newest first."""
    tasks = [google_news(query, lang, days, limit) for lang in languages]
    # GDELT: unquoted words are ANDed and "(a OR b)" groups work as in Google News; words under 3 letters are refused.
    gq = " ".join(w for w in query.split() if len(w.strip("()\"")) >= 3 or w.upper() == "OR")
    if gq:
        tasks.append(gdelt(gq, timespan=f"{max(1, min(days, 90))}d", limit=limit * 2))
    results = await asyncio.gather(*tasks, return_exceptions=True)
    merged: list[dict] = []
    for r in results:
        if isinstance(r, list):
            merged.extend(r)
    merged.sort(key=lambda a: a.get("published_at") or "", reverse=True)
    return _dedupe(merged)[:limit]
