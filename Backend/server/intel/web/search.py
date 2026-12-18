"""General web search without the Custom Search JSON API (closed to new customers, shut down 1 January 2027).

Provider order, first one with results wins; a provider without its key is skipped, and each has a daily cap so
free credits last (SAARTHI_<NAME>_DAILY overrides it):
  1. Tavily (SAARTHI_TAVILY_SEARCH_KEY): free credits renew every month; 1 credit a basic search. 30 a day.
  2. Serper, Google's results (SAARTHI_SERPER_SEARCH_KEY): 2,500 free queries, kept for 6 months. 15 a day.
  3. You.com (SAARTHI_YOU_SEARCH_KEY): free starting credits. 15 a day.
  4. Exa (SAARTHI_EXA_SEARCH_KEY): free starting credits; good for "find pages about". 10 a day.
  5. Brave Search API, when BRAVE_SEARCH_API_KEY is set (paid per call; BRAVE_DAILY_LIMIT caps calls a day).
  6. DuckDuckGo's HTML results page (no key; best effort, low volume, cached; WEB_SEARCH_DDG=0 turns it off).
  7. Wikipedia and Wikivoyage search (always free; encyclopedic and travel-guide answers).
A provider that answers "out of credits" or "too many" rests for a while. (SAARTHI_YEP_SEARCH_KEY is kept on the
server for when Yep's API is added.) Every result has the same shape: title, url, snippet, domain, published (or
None), provider.
"""
from __future__ import annotations

import asyncio
import logging
import os
from datetime import datetime, timedelta, timezone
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


def _key(name: str) -> str:
    return os.getenv(f"SAARTHI_{name.upper()}_SEARCH_KEY", "").strip()


# Calls a day per provider, so each free credit lasts about a month of full use (SAARTHI_<NAME>_DAILY overrides):
# Tavily 1,000 credits a month; Serper 2,500 once; Exa about $10 once; You.com its starter credit.
DAILY = {"tavily": 33, "serper": 80, "you": 30, "exa": 50}


async def _may(name: str) -> bool:
    """The provider has a key, is not resting, and has calls left today."""
    if not _key(name):
        return False
    try:
        if await cache.redis().get(f"intel:web:rest:{name}"):
            return False
    except Exception:  # noqa: BLE001
        pass
    limit = int(os.getenv(f"SAARTHI_{name.upper()}_DAILY", "") or DAILY[name])
    used = await cache.incr_window(f"intel:web:{name}:day", 24 * 3600)
    return not used or used <= limit


async def _rest(name: str, status: int) -> None:
    """Out of credits rests a day; too many requests an hour."""
    seconds = 86400 if status in (402, 432, 433) else 3600 if status in (429, 403) else 0
    if seconds:
        logger.warning("web search %s -> %s: resting %s s", name, status, seconds)
        try:
            await cache.redis().set(f"intel:web:rest:{name}", "1", ex=seconds)
        except Exception:  # noqa: BLE001
            pass


async def _post(name: str, url: str, body: dict, headers: dict) -> Optional[dict]:
    try:
        resp = await client().post(url, json=body, headers={**headers, "Content-Type": "application/json"},
                                   timeout=15)
    except Exception as exc:  # noqa: BLE001
        logger.info("%s failed: %s", name, exc)
        return None
    if resp.status_code != 200:
        logger.info("%s -> %s", name, resp.status_code)
        await _rest(name, resp.status_code)
        return None
    try:
        return resp.json()
    except ValueError:
        return None


FRESHNESS_DAYS = {"day": 1, "week": 7, "month": 31, "year": 366}


async def _tavily(query: str, n: int, freshness: Optional[str], country: str) -> list[dict]:
    if not await _may("tavily"):
        return []
    body = {"query": query, "max_results": min(n, 20), "search_depth": "basic", "topic": "general",
            "include_published_date": True}
    if country.lower() == "in":
        body["country"] = "india"
    if freshness in FRESHNESS_DAYS:
        body["time_range"] = freshness
    data = await _post("tavily", "https://api.tavily.com/search", body,
                       {"Authorization": f"Bearer {_key('tavily')}"})
    return [_result(r.get("title", ""), r.get("url", ""), r.get("content", ""), "tavily", r.get("published_date"))
            for r in (data or {}).get("results") or [] if r.get("url")][:n]


async def _serper(query: str, n: int, freshness: Optional[str], country: str) -> list[dict]:
    if not await _may("serper"):
        return []
    body = {"q": query, "gl": country.lower(), "hl": "en"}          # 10 results, one credit
    if freshness in FRESHNESS_DAYS:
        body["tbs"] = f"qdr:{freshness[0]}"
    data = await _post("serper", "https://google.serper.dev/search", body, {"X-API-KEY": _key("serper")})
    return [_result(r.get("title", ""), r.get("link", ""), r.get("snippet", ""), "serper", r.get("date"))
            for r in (data or {}).get("organic") or [] if r.get("link")][:n]


async def _you(query: str, n: int, freshness: Optional[str], country: str) -> list[dict]:
    if not await _may("you"):
        return []
    body = {"query": query, "count": min(n, 20), "country": country.upper(), "language": "EN",
            "safesearch": "moderate"}
    if freshness in FRESHNESS_DAYS:
        body["freshness"] = freshness
    data = await _post("you", "https://ydc-index.io/v1/search", body, {"X-API-Key": _key("you")})
    web = ((data or {}).get("results") or {}).get("web") or []
    out = []
    for r in web:
        if not r.get("url"):
            continue
        snippet = r.get("description") or " ".join((r.get("snippets") or [])[:2])
        out.append(_result(r.get("title", ""), r["url"], snippet, "you", r.get("page_age")))
    return out[:n]


async def _exa(query: str, n: int, freshness: Optional[str], country: str) -> list[dict]:
    if not await _may("exa"):
        return []
    body: dict = {"query": query, "type": "auto", "numResults": min(n, 10), "userLocation": country.upper(),
                  "contents": {"highlights": True}}
    if freshness in FRESHNESS_DAYS:
        since = datetime.now(timezone.utc) - timedelta(days=FRESHNESS_DAYS[freshness])
        body["startPublishedDate"] = since.strftime("%Y-%m-%dT%H:%M:%S.000Z")
    data = await _post("exa", "https://api.exa.ai/search", body, {"x-api-key": _key("exa")})
    out = []
    for r in (data or {}).get("results") or []:
        if not r.get("url"):
            continue
        snippet = " ".join((r.get("highlights") or [])[:2]) or (r.get("text") or "")[:400]
        out.append(_result(r.get("title") or "", r["url"], snippet, "exa", r.get("publishedDate")))
    return out[:n]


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
        for name, fn in (("tavily", lambda: _tavily(query, n, freshness, country)),
                         ("serper", lambda: _serper(query, n, freshness, country)),
                         ("you", lambda: _you(query, n, freshness, country)),
                         ("exa", lambda: _exa(query, n, freshness, country)),
                         ("brave", lambda: _brave(query, n, freshness, country)),
                         ("duckduckgo", lambda: _ddg(query, n, freshness, country)),
                         ("wiki", lambda: _wikis(query, n))):
            results = await fn()
            if results:
                return {"query": query, "provider": name, "results": results}
        return {"query": query, "provider": None, "results": []}

    ttl = 3600 if freshness in ("day", "week") else 6 * 3600
    return await cache.cached(cache.key("web", query, n, freshness, country), ttl, run,
                              keep=lambda v: bool(v.get("results")))
