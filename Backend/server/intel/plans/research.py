"""Looks on the web for tours and day cars around the towns in use, page by page, and keeps what holds (read.py).

Once a month per town: three searches, at most forty pages, two of a site. A page that was read is asked again after a month, for prices go
up and numbers change. Who does not want programs on their pages is left alone (web/pages.py)."""
from __future__ import annotations

import hashlib
import logging
import re
import time
from datetime import date, datetime, timedelta, timezone
from typing import Iterable, Optional
from urllib.parse import urlparse, urlunparse

from sqlalchemy import func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import cities, db
from ..cities import norm
from ..common import cache
from ..llm import LLMError
from ..models import BestPlan, City, PlanSource
from ..web import pages
from ..web.search import web_search
from . import best, read
from .draft import IST

logger = logging.getLogger(__name__)
AGAIN = timedelta(days=30)
A_MONTH, A_RUN, A_SITE = 40, 6, 2
LATER = timedelta(hours=6)
MISSED = "The page was not there last time"
TRIES = ("{town} one day sightseeing tour package price places covered", "{town} local sightseeing taxi rates full day places covered {year}",
         "{town} {state} tourism corporation sightseeing bus tour fare timings")
_LEAVE = re.compile(r"(?:^|\.)(?:youtube|youtu|facebook|instagram|pinterest|quora|reddit|x|twitter|wikipedia|wikivoyage|wikimedia|amazon|flipkart|linkedin|google|"
                    r"tripadvisor|scribd|slideshare|medium|threads|telegram|t)\.", re.I)
_ABOUT = re.compile(r"\b(?:tours?|sightsee\w*|packages?|taxi|cab|jeep|safari|rates?|tariff|fare|darshan)\b", re.I)


def key_of(url: str) -> str:
    """One key for the ways an address is written."""
    p = urlparse(url)
    return hashlib.sha256(f"{p.netloc.lower().removeprefix('www.')}{p.path.rstrip('/')}?{p.query}".encode()).hexdigest()[:40]


def chosen(results: Iterable[dict], town: str, aliases: Iterable[str] = ()) -> list[dict]:
    """The pages worth reading, the official ones first, two of a site."""
    called, out, seen, per_site = {norm(n) for n in (town, *aliases) if len(norm(n)) > 2}, [], set(), {}
    for r in results:
        url = r.get("url") or ""
        site, words = read.site_of(url), f"{r.get('title')} {r.get('snippet')} {url}"
        if not url.startswith("http") or _LEAVE.search(f"{site}") or re.search(r"\.(?:pdf|docx?|jpe?g|png)$", urlparse(url).path, re.I):
            continue
        if not _ABOUT.search(words) or not any(n in norm(words) for n in called) or (k := key_of(url)) in seen or per_site.get(site, 0) >= A_SITE:
            continue
        seen.add(k)
        per_site[site] = per_site.get(site, 0) + 1
        out.append({**r, "key": k, "site": site, "url": urlunparse(urlparse(url)._replace(fragment=""))})
    return sorted(out, key=lambda r: read.kind_of(r["site"], "") != "government")


async def search(s: AsyncSession, city: City, now: datetime) -> int:
    """Finds pages about a town; the new ones wait to be read."""
    results = []
    for q in TRIES:
        got = await web_search(re.sub(r"\s+", " ", q.format(town=city.name, state=city.state or "", year=now.year)), n=10, country="in")
        results += got.get("results") or []
    have = set((await s.execute(select(PlanSource.key).where(PlanSource.city_id == city.id))).scalars())
    fresh = [r for r in chosen(results, city.name, city.aliases or ()) if r["key"] not in have]
    for r in fresh:
        s.add(PlanSource(city_id=city.id, key=r["key"], url=r["url"][:1500], site=r["site"][:120], title=(r.get("title") or "")[:200], found_at=now,
                         kind=read.kind_of(r["site"], ""), state="found"))
    if results:
        await cities.note(s, city, plans={**((city.meta or {}).get("plans") or {}), "searched_at": now.isoformat()})
    else:                                               # nothing at all: the searches are used up, tried again tomorrow
        await cache.set_json(cache.key("plans:searched", city.id), 1, 86400)
    await s.commit()
    return len(fresh)


async def _ask(s: AsyncSession, city: City, src: PlanSource, places: list, today: date, now: datetime) -> str:
    """Reads one page into its row. What the developer hid stays hidden."""
    page, how = await pages.fetch(src.url)
    if page is None:
        if how == "failed" and src.state == "live" and src.why != MISSED:
            src.read_at, src.why = now, MISSED          # not there today: what was read a month ago still holds for one more
            return "missed"
        src.state, src.read_at, src.why = "failed" if how == "failed" else "refused", now, {"slow": "It asks for long pauses"}.get(how)
        return src.state
    got = await read.page(page, city.name, places, [city.name, *(city.aliases or [])], today)
    hidden = {o.get("title") for o in src.offers or [] if o.get("hidden")}
    src.offers = [o.model_copy(update={"hidden": o.title in hidden}).model_dump(mode="json") for o in got.offers]
    src.contact = got.contact.model_dump(mode="json") if got.contact else None
    src.title, src.seen_on, src.read_at, src.why = page.title[:200] or src.title, got.seen_on, now, got.why[:160] or None
    src.kind = got.contact.kind if got.contact else src.kind
    src.state = got.state
    return got.state


async def _next(s: AsyncSession, city: City, now: datetime) -> list[PlanSource]:
    return list((await s.execute(select(PlanSource).where(
        PlanSource.city_id == city.id, PlanSource.url.isnot(None),
        or_((PlanSource.state == "found") & (PlanSource.read_at.is_(None) | (PlanSource.read_at < now - LATER)),
            (PlanSource.read_at < now - AGAIN) & PlanSource.state.in_(("live", "failed", "empty"))))
        .order_by(PlanSource.state != "found", PlanSource.read_at.isnot(None), PlanSource.kind != "government", PlanSource.id).limit(A_RUN))).scalars())


async def town(s: AsyncSession, city: City, *, search_now: bool = False, now: Optional[datetime] = None, limit_s: float = 400) -> dict:
    """One round for a town: search when that is a month ago, read a few pages, and make its plans anew when tours were found."""
    now, began, name = now or datetime.now(timezone.utc), time.monotonic(), city.name
    said = ((city.meta or {}).get("plans") or {}).get("searched_at")
    out: dict = {}
    if search_now or (not said or datetime.fromisoformat(said) < now - AGAIN) and not await cache.get_json(cache.key("plans:searched", city.id)):
        out["found"] = await search(s, city, now)
    todo = await _next(s, city, now)
    places = await best.sights(s, city) if todo else []
    month = f"{now:%Y%m}"
    for src in todo:
        if time.monotonic() - began > limit_s or (await cache.incr_window(f"intel:plans:pages:{city.id}:{month}", 32 * 86400) or 0) > A_MONTH:
            break
        try:
            async with s.begin_nested():
                how = await _ask(s, city, src, places, now.astimezone(IST).date(), now)
        except LLMError as exc:                         # no model has time: the page waits, and lets the others go first
            logger.info("plans of %s: %s", name, str(exc)[:120])
            src.read_at = now if src.state == "found" else src.read_at
            await s.commit()
            break
        except Exception as exc:  # noqa: BLE001 - one odd page costs only itself
            logger.warning("plans of %s: a page was not kept (%s)", name, type(exc).__name__)
            how = src.state = "failed"
            src.read_at, src.why = now, type(exc).__name__[:160]
        out[how] = out.get(how, 0) + 1
        await s.commit()
    if out.get("live"):
        await best.make(s, city)
    return out


async def tick() -> dict:
    """The job: plans for every town in use that has none or old ones, then one round of reading for the town that waited longest."""
    done: dict = {}
    async with db.session() as s:
        now = datetime.now(timezone.utc)
        for c in await cities.active_cities(s, limit=60):
            rows = (await s.execute(select(BestPlan).where(BestPlan.city_id == c.id))).scalars().all()
            if best.due(rows, c, now) and (got := await best.make(s, c, now)).get("plans"):
                done.setdefault("made", []).append(f"{c.name} {got['plans']}")
        ids = [c.id for c in await cities.active_cities(s, limit=60)]
        last = dict((await s.execute(select(PlanSource.city_id, func.max(PlanSource.read_at)).where(PlanSource.city_id.in_(ids)).group_by(PlanSource.city_id))).all())
        for i in sorted(ids, key=lambda i: last.get(i) or datetime.min.replace(tzinfo=timezone.utc)):
            city = await s.get(City, i)
            if city is None or (city.kb_version or 0) < 1:
                continue
            got = await town(s, city, now=now)
            if got:
                return {**done, "town": city.name, **got}
    return done


__all__ = ["A_MONTH", "chosen", "key_of", "search", "tick", "town"]
