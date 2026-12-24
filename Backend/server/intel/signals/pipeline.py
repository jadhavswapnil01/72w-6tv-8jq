"""News and official alerts to events to zones (plan sections 7 and 8).

Every 30 minutes, for each active city: fetch incident headlines (Google News in English and the local language,
GDELT), keep new ones, read them in batches of 10 with a small model, place each event on the map (a point, a
stretch of road, a march route, an area), merge it with what other outlets said, then rebuild the city's zones.
Every 15 minutes: official alerts (NDMA SACHET with their polygons, Google Weather alerts, USGS earthquakes)
become regional events directly, without a model.
"""
from __future__ import annotations

import asyncio
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from geoalchemy2.shape import from_shape, to_shape
from shapely import geometry as sg
from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.exc import DBAPIError
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..cities import _box_around, active_cities, norm, note
from ..common import cache
from ..geo import shapes
from ..geo.resolve import Resolved, city_area, resolve
from ..models import City, Event, RawItem, Signal, Zone
from . import events as ev_mod
from . import close_calls, extract, reading, sources, worth, zones
from .taxonomy import CATEGORIES, LASTING, TOWNWIDE, looks_like_incident

logger = logging.getLogger(__name__)

MAX_ITEMS_PER_RUN = 60
SEVERITY = {"extreme": 0.9, "severe": 0.7, "moderate": 0.45, "minor": 0.25}
CERTAINTY = {"observed": 0.95, "likely": 0.8, "possible": 0.55, "unlikely": 0.3}
OFFICIAL_MAP = [
    (("landslide", "land slide", "mudslide", "debris flow"), "landslide"),
    (("flood", "inundation", "dam release", "reservoir", "water level"), "flood"),
    (("earthquake", "tremor"), "nature"),
    (("avalanche", "tsunami", "storm surge", "high wave", "swell", "rip current"), "nature"),
    (("forest fire", "wildfire", "fire"), "fire_collapse"),
    (("air quality", "pollution", "smog"), "air"),
    (("epidemic", "outbreak", "disease"), "health"),
    (("rain", "thunder", "lightning", "storm", "cyclone", "wind", "fog", "hail", "dust", "snow", "heat",
      "cold", "weather", "squall"), "weather"),
]


# ------------------------------------------------------------------------------------------------- storage

def title_key(title: str) -> str:
    t = re.sub(r"\s[-|\u2013]\s[^-|\u2013]{2,60}$", "", title or "")
    return re.sub(r"\W+", "", t.lower())[:90]


async def store(s: AsyncSession, rows: list[dict], status: str = "new") -> list[int]:
    """Inserts raw items, ignoring ones already stored. Returns the ids of the new rows."""
    ids: list[int] = []
    for i in range(0, len(rows), 150):
        vals = []
        for r in rows[i:i + 150]:
            g = r.get("geom")
            vals.append({
                "source": r["source"], "source_key": r["source_key"], "url": (r.get("url") or "")[:2000] or None,
                "title": (r.get("title") or "")[:1000], "text": (r.get("text") or "")[:6000] or None,
                "lang": (r.get("lang") or "")[:8] or None, "outlet": (r.get("outlet") or "")[:200] or None,
                "published_at": r.get("published_at"), "city_id": r.get("city_id"), "status": status,
                "meta": r.get("meta") or {}, "geom": from_shape(g, srid=4326) if g is not None else None,
            })
        if not vals:
            continue
        stmt = (insert(RawItem).values(vals).on_conflict_do_nothing(constraint="uq_raw_source_key")
                .returning(RawItem.id))
        ids.extend((await s.execute(stmt)).scalars().all())
    await s.commit()
    return ids


def _news_rows(city: City, items: list[dict]) -> list[dict]:
    """One row per headline per city, whichever feed carried it (same title in GDELT and Google News = one)."""
    rows, seen = [], set()
    old = datetime.now(timezone.utc) - timedelta(days=15)
    for it in items:
        tk = title_key(it.get("title") or "")
        if len(tk) < 12 or tk in seen:
            continue
        if it.get("published_at") and it["published_at"] < old:
            continue
        seen.add(tk)
        rows.append({**it, "source": "news", "source_key": sources.skey("news", city.id, tk),
                     "meta": {**(it.get("meta") or {}), "provider": it.get("source")}})
    return rows


# ---------------------------------------------------------------------------------------------- city news

def _names(city: City) -> set[str]:
    out = {norm(city.name)} | {norm(a) for a in city.aliases or []}
    return {n for n in out if len(n) >= 3}


def _boundary(city: City) -> Optional[dict]:
    try:
        return shapes.to_geojson(to_shape(city.boundary)) if city.boundary is not None else None
    except Exception:  # noqa: BLE001
        return None


def _other_city(loc_city: Optional[str], here: City, cities: list[City]) -> Optional[City]:
    """The registered city a place belongs to when the text names a different town than the one searched."""
    n = norm(loc_city or "")
    if len(n) < 3 or n in _names(here) or any(x in n for x in _names(here)):
        return None
    for c in cities:
        if c.id != here.id and (n in _names(c) or any(len(x) > 4 and x in n for x in _names(c))):
            return c
    return None


def _place_text(loc) -> Optional[str]:
    if loc.kind == "route" and loc.from_place:
        return f"{loc.from_place} to {loc.to_place}" if loc.to_place else loc.from_place
    bits = [b for b in (loc.name, loc.road if loc.road != loc.name else None, loc.locality) if b]
    return ", ".join(bits)[:200] or None


async def _place(loc, city: City, category: str, other_town: bool) -> Optional[Resolved]:
    if other_town and loc.kind in ("city", "unknown"):
        return None                       # "in <another town>" with nothing more precise: not ours
    r = await resolve(loc, city, _boundary(city))
    # A scam by phone names no place at all: it is told to the whole town (worth.py), a tout without a place is dropped there.
    if r is None and category in TOWNWIDE | {"scam"} and not other_town and loc.kind in ("city", "unknown", "district"):
        r = city_area(city, _boundary(city))
    return r


async def _events_of(s: AsyncSession, city: City, cities: list[City], it: RawItem, res: Any) -> list[tuple[Event, bool, bool]]:
    """What one headline tells of, each put to its event: the event, whether it has a place, whether it is a new one."""
    out: list[tuple[Event, bool, bool]] = []
    for x in res.events[:4]:
        if x.category not in CATEGORIES:
            continue
        if not x.still_relevant and x.category not in LASTING:
            continue
        loc_city = norm(x.location.city or "")
        here = not loc_city or loc_city in _names(city) or any(n in loc_city for n in _names(city))
        target = city if here else (_other_city(x.location.city, city, cities) or city)
        other_town = not here and target is city
        place = await _place(x.location, target, x.category, other_town)
        start, end = extract.window(x, it.published_at)
        sig = Signal(raw_item_id=it.id, city_id=target.id, category=x.category, subtype=(x.subtype or "")[:48] or None,
                     summary=x.summary[:400], severity=x.severity, confidence=x.confidence,
                     place_text=_place_text(x.location), place_kind=place.kind if place else "unknown",
                     geom=from_shape(place.geom, srid=4326) if place else None,
                     geo_source=place.source if place else None,
                     geo_precision_m=place.precision_m if place else None,
                     time_start=start, time_end=end, tourist_relevance=x.tourist_relevance,
                     recurrence={"planned": x.time.planned, "near": x.location.near,
                                 "timed": bool(extract.parse_time(x.time.start) and x.time.end),
                                 "recurring": x.time.recurring, "time_of_day": x.time.time_of_day},
                     extraction=x.model_dump())
        s.add(sig)
        await s.flush()
        ev = await ev_mod.attach(s, sig, place.geom if place else None,
                                 {"source": it.source, "outlet": it.outlet, "url": it.url,
                                  "published_at": it.published_at.isoformat() if it.published_at else None,
                                  "kind": "news"}, it.title or x.summary, at=close_calls.SURE)
        await s.flush()
        out.append((ev, place is not None, ev.n_signals == 1))
    return out


async def extract_city(s: AsyncSession, city: City, cities: list[City], limit: int = MAX_ITEMS_PER_RUN) -> dict:
    """Reads the city's unread headlines and turns them into signals and events. Commits."""
    stats = {"items": 0, "relevant": 0, "signals": 0, "placed": 0, "failed": 0}
    items = list((await s.execute(
        select(RawItem).where(RawItem.city_id == city.id, RawItem.status == "new")
        .order_by(RawItem.published_at.desc().nullslast()).limit(limit))).scalars().all())
    if not items:
        return stats
    todo = []
    for it in items:
        if looks_like_incident(f"{it.title} {it.text or ''}"):
            todo.append(it)
        else:
            it.status = "skipped"
    await extract.add_article_texts(todo)
    fresh: dict[int, Event] = {}
    for i in range(0, len(todo), extract.BATCH):
        batch = todo[i:i + extract.BATCH]
        results = await extract.extract_batch(city, batch)
        stats["items"] += len(batch)
        for it in batch:
            res = results.get(it.id)
            if res is None:
                tries = int((it.meta or {}).get("tries", 0)) + 1
                it.meta = {**(it.meta or {}), "tries": tries}
                if tries >= 3:                       # until then the next run asks again
                    it.status = "failed"
                    stats["failed"] += 1
                continue
            it.status = "extracted"
            it.relevance = 1.0 if res.relevant else 0.0
            if not res.relevant:
                continue
            stats["relevant"] += 1
            try:
                async with s.begin_nested():             # what one story brings must not cost the others of its batch
                    new = await _events_of(s, city, cities, it, res)
            except DBAPIError as exc:
                logger.warning("signals %s: one story was not kept (%s)", city.name, type(exc.orig).__name__)
                it.status = "failed"
                stats["failed"] += 1
                continue
            for ev, placed, first in new:
                if first:
                    fresh[ev.id] = ev
                stats["signals"] += 1
                stats["placed"] += 1 if placed else 0
        await s.commit()
    stats["joined"] = await close_calls.settle(s, list(fresh.values()))
    await s.commit()
    return stats


async def refresh_city(city_id: int) -> dict:
    """Fetch, read and map one city's news, then rebuild its zones."""
    async with db.session() as s:
        city = await s.get(City, city_id)
        if city is None:
            return {"error": "no such city"}
        cities = await active_cities(s, limit=200)
        first = city.signals_refreshed_at is None
        fetched = await sources.city_news(city, days=14 if first else 2)
        new_ids = await store(s, _news_rows(city, fetched))
        stats = await extract_city(s, city, cities, limit=120 if first else MAX_ITEMS_PER_RUN)
        city.signals_refreshed_at = datetime.now(timezone.utc)
        stats["read"] = await reading.read_new(s, city)
        z = await zones.rebuild_city(s, city)
        await s.commit()
    logger.info("signals %s: fetched %d new %d %s zones %s", city.name, len(fetched), len(new_ids), stats, z)
    return {"city": city.name, "fetched": len(fetched), "new": len(new_ids), **stats, "zones": z}


async def refresh_all(limit: int = 20) -> list[dict]:
    lock = await cache.redis().set("intel:lock:refresh_news", "1", nx=True, ex=50 * 60)
    if not lock:
        return [{"skipped": "another run is in progress"}]
    try:
        async with db.session() as s:
            ids = [c.id for c in await active_cities(s, limit=limit)]
        out = []
        for cid in ids:
            try:
                out.append(await refresh_city(cid))
            except Exception as exc:  # noqa: BLE001 - one city never stops the others
                logger.exception("signals for city %s failed", cid)
                out.append({"city_id": cid, "error": str(exc)[:200]})
        return out
    finally:
        await cache.redis().delete("intel:lock:refresh_news")


# ------------------------------------------------------------------------------------------ official alerts

def official_category(meta: dict, title: str) -> str:
    t = f"{meta.get('event') or ''} {title or ''}".lower()
    for words, cat in OFFICIAL_MAP:
        if any(w in t for w in words):
            return cat
    return "weather"


def _parse(raw: Optional[str]) -> Optional[datetime]:
    if not raw:
        return None
    try:
        d = datetime.fromisoformat(str(raw).replace("Z", "+00:00"))
        return d if d.tzinfo else d.replace(tzinfo=extract.IST)
    except ValueError:
        return None


def _near_any(g, cities: list[City], pad_km: float = 50.0) -> bool:
    for c in cities:
        s_, w, n, e = _box_around(c.lat, c.lng, pad_km)
        if g.intersects(sg.box(w, s_, e, n)):
            return True
    return False


async def official_event(s: AsyncSession, it: RawItem, cities: list[City]) -> Optional[Event]:
    meta = it.meta or {}
    if it.geom is None:
        return None
    g = to_shape(it.geom)
    sev_word = (meta.get("severity") or "").lower()
    sev = SEVERITY.get(sev_word, 0.4)
    if sev_word in ("minor", "") and not _near_any(g, cities):
        return None                       # many small alerts all over India: keep the ones near our cities
    now = datetime.now(timezone.utc)
    cat_key = official_category(meta, it.title or "")
    cat = CATEGORIES[cat_key]
    start = _parse(meta.get("onset")) or it.published_at or now
    end = _parse(meta.get("expires"))
    if end is None or end <= start:
        end = start + timedelta(hours=cat.default_duration_h or 24)
    if end < now:
        return None
    conf = CERTAINTY.get((meta.get("certainty") or "").lower(), 0.8)
    # The alert says when it ends: a short grace after that (aftershocks are the exception).
    half_life = 6.0 if "earthquake" in (meta.get("event") or "").lower() else 0.5
    entry = {"outlet": it.outlet, "url": it.url, "title": (it.title or "")[:200], "kind": "official",
             "published_at": it.published_at.isoformat() if it.published_at else None, "r": ev_mod.OFFICIAL,
             "s": conf}
    summary = re.sub(r"\s+", " ", it.text or it.title or "").strip()[:400]
    ev = Event(city_id=None, category=cat_key, subtype=(meta.get("event") or "")[:48] or None,
               title=(it.title or cat.label)[:300], summary=summary, geom=it.geom,
               place_text=(meta.get("area") or "")[:200] or None, place_kind="area", severity=sev,
               confidence=round(ev_mod.OFFICIAL * conf, 3), status="confirmed", time_start=start, time_end=end,
               half_life_h=half_life, last_signal_at=now, n_signals=1, n_sources=1, sources=[entry],
               evidence=[], tourist_relevance=0.85 if _near_any(g, cities, 30) else 0.7)
    s.add(ev)
    await s.flush()
    s.add(Signal(raw_item_id=it.id, city_id=None, category=cat_key, subtype=ev.subtype, summary=summary,
                 severity=sev, confidence=conf, place_text=ev.place_text, place_kind="area", geom=it.geom,
                 geo_source="feed", geo_precision_m=500, time_start=start, time_end=end,
                 tourist_relevance=ev.tourist_relevance, event_id=ev.id,
                 extraction={"official": True, **{k: meta.get(k) for k in ("event", "severity", "certainty",
                                                                             "urgency", "area")}}))
    return ev


async def ingest_official() -> dict:
    """Polls official feeds; each new alert becomes a confirmed regional event. Commits and rebuilds zones."""
    lock = await cache.redis().set("intel:lock:official", "1", nx=True, ex=14 * 60)
    if not lock:
        return {"skipped": "another run is in progress"}
    try:
        async with db.session() as s:
            cities = await active_cities(s, limit=60)
            since = datetime.now(timezone.utc) - timedelta(days=10)
            known = set((await s.execute(select(RawItem.source_key).where(
                RawItem.source.in_(["sachet", "usgs", "weather_api"]), RawItem.fetched_at > since))).scalars().all())
            results = await asyncio.gather(sources.sachet(known), sources.usgs_quakes(known),
                                           *(sources.weather_alerts(c) for c in cities[:20]),
                                           return_exceptions=True)
            rows = []
            for r in results:
                if isinstance(r, list):
                    rows.extend({**x, "city_id": None} for x in r)
                elif isinstance(r, Exception):
                    logger.info("official feed failed: %s", r)
            new_ids = await store(s, rows, status="extracted")
            made = 0
            if new_ids:
                for it in (await s.execute(select(RawItem).where(RawItem.id.in_(new_ids)))).scalars().all():
                    if await official_event(s, it, cities):
                        made += 1
                await s.commit()
            z = await zones.rebuild_city(s, None)
            await s.commit()
        logger.info("official alerts: fetched %d new %d events %d zones %s", len(rows), len(new_ids), made, z)
        return {"fetched": len(rows), "new": len(new_ids), "events": made, "zones": z}
    finally:
        await cache.redis().delete("intel:lock:official")


async def rejudge(limit: int = 5) -> dict:
    """Once whenever the rules changed (worth.RULE): a model reads what is still shown of every town, also of those on hold,
    whose news nobody reads any more. While no model answers, the word lists judge, and the town comes again next time."""
    now, towns, gone = datetime.now(timezone.utc), 0, 0
    async with db.session() as s:
        rows = (await s.execute(select(City).where(
            func.coalesce(City.meta["judged"].astext, "") != str(worth.RULE),
            City.id.in_(select(Zone.city_id).where(Zone.deleted.is_(False), Zone.valid_until > now, Zone.event_id.isnot(None))))
            .order_by(City.trip_count.desc(), City.id).limit(limit))).scalars().all()
        for city in rows:
            await reading.read_new(s, city, now)
            gone += (await zones.rebuild_city(s, city, now))["retired"]
            if not await reading.unread(s, city, now):
                await note(s, city, judged=worth.RULE)
                towns += 1
            await s.commit()
    return {"towns": towns, "areas gone": gone} if rows else {}


async def rebuild_all_zones() -> dict:
    """Decay and schedules move with time even when no news arrives."""
    out = {}
    async with db.session() as s:
        # Towns on hold as well while they still have zones: an old warning must fade there too.
        zoned = (await s.execute(select(City).where(City.id.in_(
            select(Zone.city_id).where(Zone.deleted.is_(False)).distinct())))).scalars().all()
        for c in {c.id: c for c in [*await active_cities(s, limit=200), *zoned]}.values():
            out[c.name] = await zones.rebuild_city(s, c)
            await s.commit()
        out["regional"] = await zones.rebuild_city(s, None)
        await s.commit()
    return out
