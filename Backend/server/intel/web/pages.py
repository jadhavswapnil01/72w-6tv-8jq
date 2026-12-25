"""A page of the web as lines of text, when its owner lets programs read it.

The rules of robots.txt are kept (RFC 9309: the longest rule that fits decides, a site that cannot be asked is left alone), two pages of one
site are never asked for at once, and nothing of a page is kept here: whoever reads it keeps facts and the link, not its words."""
from __future__ import annotations

import asyncio
import html
import ipaddress
import json
import logging
import re
import time
from dataclasses import dataclass, field
from datetime import date
from typing import Any, Iterable, Iterator, Optional
from urllib.parse import unquote, urlparse

from bs4 import BeautifulSoup

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)
NAME = "SaarthiTravelSafety"
MOST_BYTES = 2_500_000
PAUSE_S = 2.0                                   # between two pages of one site
LONGEST_PAUSE_S = 10.0                          # a site that wants more time between them is read another day

_last: dict[str, float] = {}


@dataclass
class Page:
    url: str
    site: str                                   # "kstdc.co"
    title: str
    lines: list[str]
    changed: Optional[date] = None              # when the page says it was written or changed
    kinds: set[str] = field(default_factory=set)            # what it says it is: "TravelAgency", "NewsArticle"

    @property
    def text(self) -> str:
        return "\n".join(self.lines)


# --------------------------------------------------------------------------------------------- what robots may do

def rules_for(text: str, name: str = NAME) -> tuple[list[tuple[bool, str]], float]:
    """The rules of robots.txt that hold for us ((may, path) each) and the pause it asks for."""
    groups: list[tuple[set[str], list[tuple[bool, str]], list[float]]] = []
    naming = False
    for line in text.splitlines():
        key, _, value = line.partition("#")[0].partition(":")
        key, value = key.strip().lower(), value.strip()
        if key == "user-agent":
            if not naming:
                groups.append((set(), [], []))
            groups[-1][0].add(value.lower())
            naming = True
        elif groups and key in ("allow", "disallow", "crawl-delay"):
            naming = False
            if key == "crawl-delay":
                if re.fullmatch(r"\d+(?:\.\d+)?", value):
                    groups[-1][2].append(float(value))
            elif value:
                groups[-1][1].append((key == "allow", value))
    ours = [g for g in groups if name.lower() in g[0]] or [g for g in groups if "*" in g[0]]
    return [r for g in ours for r in g[1]], max((d for g in ours for d in g[2]), default=0.0)


def may(rules: Iterable[tuple[bool, str]], path: str) -> bool:
    path, best = unquote(path) or "/", (-1, True)
    for allow, rule in rules:
        rx = "".join(".*" if c == "*" else re.escape(c) for c in unquote(rule.rstrip("$"))) + ("$" if rule.endswith("$") else "")
        if re.match(rx, path):
            best = max(best, (len(rule), allow))
    return best[1]


async def _robots(scheme: str, host: str) -> Optional[str]:
    """The site's robots.txt; "" when it has none, None when it cannot be asked now."""
    async def fetch() -> dict:
        r = await client().get(f"{scheme}://{host}/robots.txt", timeout=10)
        return {"text": r.text[:500_000] if r.status_code == 200 else "" if 400 <= r.status_code < 500 else None}
    try:
        return (await cache.cached(cache.key("robots", host), 86400, fetch, keep=lambda v: v["text"] is not None))["text"]
    except Exception as exc:  # noqa: BLE001
        logger.info("robots of %s: %s", host, type(exc).__name__)
        return None


def _public(host: str) -> bool:
    """A name on the open web, never an address or something inside our own network."""
    try:
        ipaddress.ip_address(host.strip("[]"))
        return False
    except ValueError:
        return "." in host and not host.endswith((".local", ".internal", ".localhost"))


# --------------------------------------------------------------------------------------------------- what it says

def _plain(text: Any) -> str:
    return re.sub(r"\s+", " ", BeautifulSoup(html.unescape(str(text)), "lxml").get_text(" ")).strip() if text else ""


def _facts(node: Any, kinds: set[str], dates: list[str]) -> Iterator[str]:
    """What a page says of itself for machines (schema.org), as lines; often the only place where a price stands in plain numbers."""
    if isinstance(node, list):
        for x in node:
            yield from _facts(x, kinds, dates)
        return
    if not isinstance(node, dict):
        return
    kind = node.get("@type")
    kinds.update(k for k in (kind if isinstance(kind, list) else [kind]) if isinstance(k, str))
    dates += [node[k] for k in ("dateModified", "datePublished") if isinstance(node.get(k), str)]
    if kind in ("BreadcrumbList", "ImageObject", "SearchAction", "WebSite", "Person", "Review", "AggregateRating"):
        return
    if kind == "Question":
        yield f"{_plain(node.get('name'))} {_plain((node.get('acceptedAnswer') or {}).get('text') if isinstance(node.get('acceptedAnswer'), dict) else '')}"[:900]
        return
    if (price := node.get("price") or node.get("lowPrice")) and str(node.get("priceCurrency", "INR")).upper() == "INR":
        yield f"Price: ₹{price}" + (f" ({_plain(node.get('name'))})" if node.get("name") else "")
    elif kind not in ("WebPage", "Organization", "ListItem"):
        if said := " - ".join(x for x in (_plain(node.get("name")), _plain(node.get("description"))[:900]) if x):
            yield said
    if kind in ("TravelAgency", "LocalBusiness", "TouristInformationCenter", "Hotel", "LodgingBusiness") and node.get("telephone"):
        yield f"{_plain(node.get('name'))}, phone for bookings: {_plain(node['telephone'])}"
    for k in ("@graph", "mainEntity", "offers", "itinerary", "itemListElement", "hasOfferCatalog", "makesOffer", "item", "subjectOf", "about"):
        if isinstance(node.get(k), (dict, list)):
            yield from _facts(node[k], kinds, dates)


def _numbers(soup: BeautifulSoup) -> Iterator[str]:
    """Numbers behind buttons: "Call" and "WhatsApp" often show none."""
    for a in soup.find_all("a", href=True):
        href = unquote(a["href"])
        if m := re.search(r"(?:wa\.me/|whatsapp\.com/send/?\?(?:.*&)?phone=)\+?(\d{10,13})", href):
            yield f"WhatsApp for bookings: +{m[1]}"
        elif href.lower().startswith("tel:"):
            yield f"Phone: {href[4:].strip()}"


def _day(text: Optional[str]) -> Optional[date]:
    try:
        return date.fromisoformat((text or "")[:10])
    except ValueError:
        return None


def read(url: str, markup: str) -> Page:
    soup = BeautifulSoup(markup, "lxml")
    kinds: set[str] = set()
    dates: list[str] = [m["content"] for m in soup.find_all("meta", content=True)
                        if (m.get("property") or m.get("name") or "").lower() in ("article:modified_time", "article:published_time", "og:updated_time")]
    said: list[str] = []
    for tag in soup.find_all("script", type="application/ld+json"):
        try:
            said += _facts(json.loads(tag.string or "null", strict=False), kinds, dates)
        except (ValueError, RecursionError):
            continue
    said += _numbers(soup)
    title = _plain(soup.title.string) if soup.title and soup.title.string else ""
    for tag in soup(["script", "style", "nav", "form", "noscript", "svg", "iframe", "template", "select"]):
        tag.decompose()
    for tag in soup(["br"]):
        tag.replace_with("\n")
    for row in soup("tr"):                                               # a table's row is one line: "Sedan | 4 | 3500"
        row.replace_with(soup.new_string("\n" + " | ".join(c.get_text(" ", strip=True) for c in row(["td", "th"])) + "\n"))
    for tag in soup(["p", "li", "h1", "h2", "h3", "h4", "h5", "h6", "div", "section", "article", "dt", "dd"]):
        tag.insert_before("\n")
        tag.append("\n")
    lines, seen = [], set()
    for line in [*(re.sub(r"\s+", " ", x).strip() for x in soup.get_text(" ").split("\n")), *said]:
        if len(line) > 1 and line not in seen:
            seen.add(line)
            lines.append(line[:1200])
    on = [d for d in map(_day, dates) if d is not None and d <= date.today()]
    return Page(url, urlparse(url).netloc.removeprefix("www."), title[:200], lines, max(on, default=None), kinds)


async def fetch(url: str) -> tuple[Optional[Page], str]:
    """The page, or None and why: refused (the site does not want it), slow (it asks for long pauses), failed."""
    p = urlparse(url)
    if p.scheme not in ("http", "https") or not p.hostname or not _public(p.hostname):
        return None, "refused"
    robots = await _robots(p.scheme, p.netloc)
    if robots is None:
        return None, "failed"
    rules, pause = rules_for(robots)
    if not may(rules, p.path + (f"?{p.query}" if p.query else "")):
        return None, "refused"
    if pause > LONGEST_PAUSE_S:
        return None, "slow"
    wait = _last.get(p.netloc, 0.0) + max(PAUSE_S, pause) - time.monotonic()
    if wait > 0:
        await asyncio.sleep(wait)
    _last[p.netloc] = time.monotonic()
    try:
        async with client().stream("GET", url, timeout=15) as r:
            if r.status_code != 200 or "html" not in r.headers.get("content-type", "") or not _public(r.url.host):
                return None, "refused" if r.status_code in (401, 403, 451) else "failed"
            body = bytearray()
            async for part in r.aiter_bytes():
                body += part
                if len(body) > MOST_BYTES:
                    break
            markup = bytes(body).decode(r.encoding or "utf-8", "replace")
        return await asyncio.to_thread(read, url, markup), "read"
    except Exception as exc:  # noqa: BLE001 - one page less
        logger.info("page of %s: %s", p.netloc, type(exc).__name__)
        return None, "failed"
