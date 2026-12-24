"""Wikipedia and Wikivoyage through the MediaWiki API (CC BY-SA: show the source link and licence with any text)."""
from __future__ import annotations

import asyncio
import logging
import re
from typing import Iterable, Optional
from urllib.parse import unquote

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)

SITES = {"wikipedia": "https://en.wikipedia.org/w/api.php", "wikivoyage": "https://en.wikivoyage.org/w/api.php"}
WIKIDATA = "https://www.wikidata.org/w/api.php"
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


async def intros(titles: list[str]) -> dict[str, dict]:
    """The beginning of many Wikipedia articles, twenty to a question: {title as asked: {title, text, url}}. One that is missing has
    no article, or there was no answer."""
    out: dict[str, dict] = {}
    for i in range(0, len(titles), 20):
        batch = titles[i:i + 20]
        if i:
            await asyncio.sleep(0.3)
        data = await _api("wikipedia", {"action": "query", "prop": "extracts|info", "titles": "|".join(batch), "redirects": 1, "exintro": 1,
                                        "explaintext": 1, "exlimit": "max", "inprop": "url"}, 14 * 24 * 3600)
        q = (data or {}).get("query") or {}
        to = {x["from"]: x["to"] for x in [*(q.get("normalized") or []), *(q.get("redirects") or [])]}
        pages = {p["title"]: p for p in q.get("pages") or [] if p.get("extract")}
        for t in batch:
            name = t
            for _ in range(3):
                name = to.get(name, name)
            if p := pages.get(name):
                out[t] = {"title": name, "text": p["extract"], "url": p.get("fullurl") or PAGE_URL["wikipedia"] + name.replace(" ", "_")}
    return out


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
        m = re.search(r"\[\[([^\]|#]+)", text)
        if m:
            return await page_wikitext(m.group(1).strip(), site)
    return text


def english(article: Optional[str]) -> Optional[str]:
    """The title of an article in the English Wikipedia, as the map writes it ("en:Shaniwar Wada"); None for another language."""
    lang, colon, title = (article or "").partition(":")
    if not colon or not re.fullmatch(r"[a-z]{2,3}(-[a-z]+)*", lang):
        return article or None
    return title if lang == "en" else None


def _about(entity: dict) -> dict:
    def value(prop: str):
        said = [c for c in (entity.get("claims") or {}).get(prop) or [] if c.get("rank") != "deprecated"]
        for c in sorted(said, key=lambda c: c.get("rank") != "preferred"):
            v = ((c.get("mainsnak") or {}).get("datavalue") or {}).get("value")
            if v is not None:
                return v
        return None
    at = value("P625") or {}
    return {"title": ((entity.get("sitelinks") or {}).get("enwiki") or {}).get("title"), "lat": at.get("latitude"),
            "lng": at.get("longitude"), "file": value("P18")}


async def entities(numbers: Iterable[str]) -> dict[str, dict]:
    """What Wikidata says of these numbers: {title: its English article, lat, lng, file: its picture on Commons}. Something without a
    position is no place but a person or an idea. A number is missing when there was no answer."""
    out: dict[str, dict] = {}
    ids = sorted({n for n in numbers if re.fullmatch(r"Q\d+", n or "")})
    for i in range(0, len(ids), 50):
        batch = ids[i:i + 50]

        async def fetch(batch=batch):
            try:
                resp = await client().get(WIKIDATA, timeout=30, params={
                    "action": "wbgetentities", "ids": "|".join(batch), "props": "sitelinks|claims", "sitefilter": "enwiki",
                    "format": "json"})
                if resp.status_code == 200:
                    return {q: _about(e) for q, e in (resp.json().get("entities") or {}).items() if "missing" not in e}
                logger.info("wikidata -> %s", resp.status_code)
            except Exception as exc:  # noqa: BLE001
                logger.info("wikidata failed: %s", exc)
            return None

        if i:
            await asyncio.sleep(0.5)
        out.update(await cache.cached(cache.key("wd-about", batch), 30 * 86400, fetch, keep=lambda v: v is not None) or {})
    return out


_AROUND = """SELECT ?q ?qLabel ?qAltLabel ?at ?picture ?links WHERE {
 SERVICE wikibase:around { ?q wdt:P625 ?at . bd:serviceParam wikibase:center "Point(%.4f %.4f)"^^geo:wktLiteral ; wikibase:radius "%d" . }
 ?q wdt:P18 ?picture ; wikibase:sitelinks ?links .
 SERVICE wikibase:label { bd:serviceParam wikibase:language "en" . }
} LIMIT 4000"""


def _things(rows: list[dict]) -> dict[str, dict]:
    out: dict[str, dict] = {}
    for r in rows:
        q = r["q"]["value"].rsplit("/", 1)[-1]
        at = re.match(r"Point\(([-\d.eE]+) ([-\d.eE]+)\)", r["at"]["value"])
        names = [r.get("qLabel", {}).get("value") or "", *(r.get("qAltLabel", {}).get("value") or "").split(", ")]
        names = [n for n in dict.fromkeys(names) if n and n != q]
        if at and names and q not in out:
            out[q] = {"names": names[:12], "lat": float(at[2]), "lng": float(at[1]), "links": int(r["links"]["value"]),
                      "file": unquote(r["picture"]["value"].rsplit("/", 1)[-1])}
    return out


async def around(lat: float, lng: float, radius_km: float) -> Optional[dict[str, dict]]:
    """Everything around a point that Wikidata has a picture of, in one question: {number: {names, lat, lng, file, links: in how many
    encyclopedias}}. None when it did not answer."""
    question = _AROUND % (lng, lat, round(radius_km))

    async def fetch() -> Optional[dict]:
        try:
            resp = await client().get("https://query.wikidata.org/sparql", params={"query": question}, timeout=70,
                                      headers={"Accept": "application/sparql-results+json"})
            if resp.status_code == 200:
                return _things(resp.json()["results"]["bindings"])
            logger.info("wikidata around -> %s", resp.status_code)
        except Exception as exc:  # noqa: BLE001
            logger.info("wikidata around failed: %r", exc)
        return None

    return await cache.cached(cache.key("wd-around", question), 7 * 86400, fetch, keep=lambda v: v is not None)
