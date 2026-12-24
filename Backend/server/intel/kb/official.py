"""The official page of a town and of its sights: Incredible India, by the Ministry of Tourism.

Only the addresses are used, from the list the site publishes for this. Its texts and pictures may not be copied or adapted
without a written consent (incredibleindia.gov.in/en/terms-of-use), so a guide links to them and writes nothing from them; the
links open in a browser window of their own, as its terms ask.
"""
from __future__ import annotations

import logging
import re
from typing import Optional

from ..common import cache
from ..common.http import client
from ..geo.names import plain, similar, spelt_alike
from ..models import City

logger = logging.getLogger(__name__)
SITE = "https://www.incredibleindia.gov.in/en/"
_STATES = {"delhi": "delhi", "nct of delhi": "delhi", "orissa": "odisha", "pondicherry": "puducherry", "uttaranchal": "uttarakhand",
           "daman and diu": "dadra-and-nagar-haveli-and-daman-and-diu", "dadra and nagar haveli": "dadra-and-nagar-haveli-and-daman-and-diu"}


def read(sitemap: str) -> list[str]:
    """"tamil-nadu/ooty/rose-garden" of every town and sight in the site's list."""
    paths = (u.removeprefix(SITE).strip("/") for u in re.findall(r"<loc>\s*([^<\s]+)\s*</loc>", sitemap) if u.startswith(SITE))
    return sorted({p for p in paths if p.count("/") in (1, 2)})


async def _pages() -> list[str]:
    async def fetch():
        try:
            resp = await client().get("https://www.incredibleindia.gov.in/sitemap.xml", timeout=40)
            if resp.status_code == 200:
                return read(resp.text) or None
            logger.info("official pages -> %s", resp.status_code)
        except Exception as exc:  # noqa: BLE001
            logger.info("official pages failed: %s", type(exc).__name__)
        return None
    return await cache.cached(cache.key("official-pages"), 14 * 86400, fetch, keep=lambda v: bool(v)) or []


def _said(slug: str) -> str:
    return slug.replace("-", " ")


def find(pages: list[str], city: City, sights: list[tuple[int, list[str]]]) -> tuple[Optional[str], dict[int, str]]:
    """The address of the town's page, and those of its [sights] (id, names)."""
    state = (city.state or "").strip().lower()
    state = _STATES.get(state) or re.sub(r"[^a-z]+", "-", state).strip("-")
    names = {plain(n) for n in [city.name, *(city.aliases or [])] if n}
    town = next((p for p in pages if p.count("/") == 1 and p.split("/")[0] == state and plain(_said(p.split("/")[1])) in names), None)
    if town is None:
        return None, {}
    words, out = {w for n in names for w in n.split()} | set(_said(town.split("/")[1]).split()), {}
    for page in (p for p in pages if p.startswith(town + "/")):
        said = _said(page.rsplit("/", 1)[1])
        fits = [(0 if plain(said) in {plain(n) for n in ns} else 1, i) for i, ns in sights if i not in out
                and any(spelt_alike(said, n) or similar(said, n, words) for n in ns)]
        if fits:
            out[min(fits)[1]] = SITE + page
    return SITE + town, out


async def links(city: City, sights: list[tuple[int, list[str]]]) -> tuple[Optional[str], dict[int, str]]:
    pages = await _pages()
    return find(pages, city, sights) if pages else (None, {})
