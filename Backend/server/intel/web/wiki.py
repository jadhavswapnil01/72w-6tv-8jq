"""Wikipedia and Wikivoyage through the MediaWiki API (CC BY-SA: show the source link and licence with any text)."""
from __future__ import annotations

import logging
from typing import Optional

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)

SITES = {"wikipedia": "https://en.wikipedia.org/w/api.php", "wikivoyage": "https://en.wikivoyage.org/w/api.php"}
PAGE_URL = {"wikipedia": "https://en.wikipedia.org/wiki/", "wikivoyage": "https://en.wikivoyage.org/wiki/"}


async def _api(site: str, params: dict, ttl: int) -> Optional[dict]:
    params = {**params, "format": "json", "formatversion": "2"}

    async def fetch() -> Optional[dict]:
        try:
            resp = await client().get(SITES[site], params=params, timeout=15)
            if resp.status_code == 200:
                return resp.json()
            logger.info("%s api %s -> %s", site, params.get("action"), resp.status_code)
        except Exception as exc:  # noqa: BLE001
            logger.info("%s api failed: %s", site, exc)
        return None

    return await cache.cached(cache.key("wiki", site, params), ttl, fetch)


async def search(query: str, site: str = "wikipedia", limit: int = 5) -> list[dict]:
    data = await _api(site, {"action": "query", "list": "search", "srsearch": query, "srlimit": limit,
                             "srprop": "snippet|timestamp"}, 24 * 3600)
    out = []
    for hit in ((data or {}).get("query") or {}).get("search") or []:
        title = hit.get("title", "")
        snippet = (hit.get("snippet") or "").replace('<span class="searchmatch">', "").replace("</span>", "")
        out.append({"title": title, "url": PAGE_URL[site] + title.replace(" ", "_"), "snippet": snippet,
                    "site": site, "updated": hit.get("timestamp")})
    return out


async def extract(title: str, site: str = "wikipedia", intro_only: bool = True, chars: int = 4000) -> Optional[dict]:
    """Plain-text extract of a page (follows redirects)."""
    params = {"action": "query", "prop": "extracts|info|pageprops|coordinates", "titles": title, "redirects": 1,
              "explaintext": 1, "inprop": "url", "exchars": chars}
    if intro_only:
        params["exintro"] = 1
    data = await _api(site, params, 7 * 24 * 3600)
    pages = ((data or {}).get("query") or {}).get("pages") or []
    if not pages or pages[0].get("missing"):
        return None
    p = pages[0]
    coords = (p.get("coordinates") or [{}])[0]
    return {"title": p.get("title"), "text": p.get("extract", ""), "url": p.get("fullurl"),
            "wikidata": (p.get("pageprops") or {}).get("wikibase_item"),
            "lat": coords.get("lat"), "lng": coords.get("lon"), "site": site,
            "licence": "CC BY-SA 4.0"}


async def page_wikitext(title: str, site: str = "wikivoyage") -> Optional[str]:
    """Raw wikitext (Wikivoyage listings such as {{see|name=...|lat=...}} live there)."""
    data = await _api(site, {"action": "parse", "page": title, "prop": "wikitext", "redirects": 1}, 7 * 24 * 3600)
    text = (((data or {}).get("parse") or {}).get("wikitext")) or None
    if text:
        return text

    async def raw() -> Optional[str]:
        # index.php?action=raw is lighter for the wiki and answers when the API is rate limited.
        try:
            resp = await client().get(SITES[site].replace("api.php", "index.php"),
                                      params={"title": title, "action": "raw", "redirect": "yes"}, timeout=20)
            if resp.status_code == 200 and resp.text.strip():
                return resp.text
        except Exception as exc:  # noqa: BLE001
            logger.info("%s raw %s failed: %s", site, title, exc)
        return None

    text = await cache.cached(cache.key("wikiraw", site, title), 7 * 24 * 3600, raw, keep=lambda v: bool(v))
    if text and text.lstrip().lower().startswith("#redirect"):
        import re
        m = re.search(r"\[\[([^\]|#]+)", text)
        if m:
            return await page_wikitext(m.group(1).strip(), site)
    return text
