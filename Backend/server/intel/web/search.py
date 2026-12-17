"""General web search without the Custom Search JSON API (closed to new customers, shut down 1 January 2027).

Provider order, first one with results wins:
  1. Brave Search API, when BRAVE_SEARCH_API_KEY is set (paid per call; BRAVE_DAILY_LIMIT caps calls a day).
  2. DuckDuckGo's HTML results page (no key; best effort, low volume, cached; WEB_SEARCH_DDG=0 turns it off).
  3. Wikipedia and Wikivoyage search (always free; encyclopedic and travel-guide answers).
Every result has the same shape: title, url, snippet, domain, published (or None), provider.
"""
from __future__ import annotations

import asyncio
import logging
import os
from typing import Optional
from urllib.parse import parse_qs, unquote, urlparse

from bs4 import BeautifulSoup

from ..common import cache
from ..common.http import client
from . import wiki

logger = logging.getLogger(__name__)

BRAVE_KEY = os.getenv("BRAVE_SEARCH_API_KEY", "").strip()
BRAVE_DAILY_LIMIT = int(os.getenv("BRAVE_DAILY_LIMIT", "33") or 33)    # ~1,000 a month (the $5 monthly credit)
DDG_ON = os.getenv("WEB_SEARCH_DDG", "1") != "0"
BROWSER_UA = "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0 Mobile Safari/537.36"

FRESHNESS_BRAVE = {"day": "pd", "week": "pw", "month": "pm", "year": "py"}
FRESHNESS_DDG = {"day": "d", "week": "w", "month": "m", "year": "y"}


def _result(title: str, url: str, snippet: str, provider: str, published: Optional[str] = None) -> dict:
    return {"title": (title or "").strip(), "url": url, "snippet": (snippet or "").strip()[:600],
            "domain": urlparse(url).netloc.replace("www.", ""), "published": published, "provider": provider}


async def _brave(query: str, n: int, freshness: Optional[str], country: str) -> list[dict]:
    if not BRAVE_KEY:
        return []
    used = await cache.incr_window("intel:brave:day", 24 * 3600)
    if used and used > BRAVE_DAILY_LIMIT:
        return []
    params = {"q": query, "count": str(min(n, 20)), "country": country.upper(), "search_lang": "en",
              "safesearch": "moderate", "extra_snippets": "true"}
    if freshness in FRESHNESS_BRAVE:
        params["freshness"] = FRESHNESS_BRAVE[freshness]
    try:
        resp = await client().get("https://api.search.brave.com/res/v1/web/search", params=params,
                                  headers={"X-Subscription-Token": BRAVE_KEY, "Accept": "application/json"},
                                  timeout=12)
        if resp.status_code != 200:
            logger.info("brave -> %s", resp.status_code)
            return []
        data = resp.json()
    except Exception as exc:  # noqa: BLE001
        logger.info("brave failed: %s", exc)
        return []
    out = []
    for r in ((data.get("web") or {}).get("results") or [])[:n]:
        extra = " ".join((r.get("extra_snippets") or [])[:2])
        snippet = BeautifulSoup(f"{r.get('description', '')} {extra}", "lxml").get_text(" ", strip=True)
        out.append(_result(r.get("title", ""), r.get("url", ""), snippet, "brave", r.get("page_age") or r.get("age")))
    return out


def _ddg_target(href: str) -> str:
    """DuckDuckGo wraps links as //duckduckgo.com/l/?uddg=<target>."""
    if href.startswith("//"):
        href = "https:" + href
    parsed = urlparse(href)
    if parsed.netloc.endswith("duckduckgo.com") and parsed.path.startswith("/l/"):
        target = parse_qs(parsed.query).get("uddg", [""])[0]
        return unquote(target)
    return href


async def _ddg(query: str, n: int, freshness: Optional[str], country: str) -> list[dict]:
    if not DDG_ON:
        return []
    data = {"q": query, "kl": f"{country.lower()}-en"}
    if freshness in FRESHNESS_DDG:
        data["df"] = FRESHNESS_DDG[freshness]
    try:
        resp = await client().post("https://html.duckduckgo.com/html/", data=data, timeout=12,
                                   headers={"User-Agent": BROWSER_UA, "Referer": "https://html.duckduckgo.com/"})
        if resp.status_code != 200:
            logger.info("ddg -> %s", resp.status_code)
            return []
    except Exception as exc:  # noqa: BLE001
        logger.info("ddg failed: %s", exc)
        return []
    soup = BeautifulSoup(resp.text, "lxml")
    out = []
    for block in soup.select("div.result"):
        if "result--ad" in (block.get("class") or []):
            continue
        a = block.select_one("a.result__a")
        if not a or not a.get("href"):
            continue
        url = _ddg_target(a["href"])
        if not url.startswith("http") or "duckduckgo.com/y.js" in url:
            continue
        snippet = block.select_one(".result__snippet")
        out.append(_result(a.get_text(" ", strip=True), url, snippet.get_text(" ", strip=True) if snippet else "",
                           "duckduckgo"))
        if len(out) >= n:
            break
    return out


async def _wikis(query: str, n: int) -> list[dict]:
    voyage, pedia = await asyncio.gather(wiki.search(query, "wikivoyage", 3), wiki.search(query, "wikipedia", n))
    out = [_result(h["title"], h["url"], h["snippet"], h["site"], h.get("updated")) for h in voyage + pedia]
    return out[:n]


async def web_search(query: str, n: int = 6, freshness: Optional[str] = None, country: str = "in") -> dict:
    """{"query", "provider", "results": [...]}; never raises. freshness: day | week | month | year."""
    query = (query or "").strip()
    if not query:
        return {"query": "", "provider": None, "results": []}

    async def run() -> dict:
        for name, fn in (("brave", lambda: _brave(query, n, freshness, country)),
                         ("duckduckgo", lambda: _ddg(query, n, freshness, country)),
                         ("wiki", lambda: _wikis(query, n))):
            results = await fn()
            if results:
                return {"query": query, "provider": name, "results": results}
        return {"query": query, "provider": None, "results": []}

    ttl = 3600 if freshness in ("day", "week") else 6 * 3600
    return await cache.cached(cache.key("web", query, n, freshness, country), ttl, run,
                              keep=lambda v: bool(v.get("results")))
