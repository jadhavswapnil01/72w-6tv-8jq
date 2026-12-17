"""Signals about the same thing become one event; independent sources raise its confidence (plan section 7.4).

confidence = 1 - prod over distinct outlets (1 - reliability(outlet) * specificity(signal))
Wire copies count once (same outlet, or the same headline in several places).
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional
from urllib.parse import urlparse

from geoalchemy2.shape import from_shape, to_shape
from shapely.geometry.base import BaseGeometry
from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..geo import shapes
from ..models import Event, Signal
from .taxonomy import CATEGORIES, LASTING

logger = logging.getLogger(__name__)

OFFICIAL = 0.95
MAJOR = 0.8
LOCAL = 0.62
UNKNOWN = 0.5
MAJOR_OUTLETS = (
    "thehindu", "timesofindia", "indianexpress", "hindustantimes", "deccanherald", "newindianexpress", "ndtv",
    "indiatoday", "deccanchronicle", "thenewsminute", "news18", "livemint", "economictimes", "dinamalar",
    "dinamani", "dailythanthi", "vikatan", "maalaimalar", "prajavani", "vijaykarnataka", "udayavani",
    "mathrubhumi", "manoramaonline", "onmanorama", "bangaloremirror", "thequint", "scroll", "pti", "ani",
    "pib.gov.in", "dtnext", "starofmysore", "tv9", "suvarnanews", "publictv", "kannadaprabha", "polimer",
    "puthiyathalaimurai", "sunnews", "zeenews", "aajtak", "abplive", "republicworld", "firstpost",
)
OFFICIAL_HINTS = ("gov.in", "nic.in", "police", "sachet", "ndma", "imd", "usgs", "weather_api")
COMPATIBLE = [{"protest", "traffic", "unrest", "transport", "crowd"}, {"flood", "traffic", "weather"},
              {"landslide", "road_hazard", "traffic", "weather"}, {"street_crime", "violent_crime"}]
MATCH_KM = 1.5


def reliability(source: str, outlet: Optional[str], url: Optional[str]) -> float:
    o = f"{outlet or ''} {urlparse(url or '').netloc}".lower()
    if source in ("sachet", "usgs", "weather_api", "authority") or any(h in o for h in OFFICIAL_HINTS):
        return OFFICIAL
    if any(m in o.replace(" ", "").replace(".", "") or m in o for m in MAJOR_OUTLETS):
        return MAJOR
    if source == "report":
        return 0.5
    return LOCAL if outlet else UNKNOWN


_TLD = re.compile(r"\.(com|in|co|net|org|news|tv|live|gov|nic)(\.[a-z]{2})?$")


def outlet_key(outlet: Optional[str], url: Optional[str] = None) -> str:
    """One key per publisher whichever feed carried it ("The Hindu" and thehindu.com are the same outlet)."""
    raw = (outlet or "").lower().strip() or urlparse(url or "").netloc.lower()
    raw = re.sub(r"^www\.", "", raw)
    raw = _TLD.sub("", raw)
    flat = re.sub(r"[^a-z0-9\u0080-\uffff]", "", raw)
    for m in MAJOR_OUTLETS:
        mk = re.sub(r"[^a-z0-9]", "", m)
        if mk and mk in flat:
            return mk
    return flat or (url or "?")


def _tokens(t: str) -> set[str]:
    return {w for w in re.findall(r"[a-z]{4,}", (t or "").lower())}


def _similar(a: str, b: str) -> float:
    ta, tb = _tokens(a), _tokens(b)
    return len(ta & tb) / max(1, len(ta | tb))


def _compatible(a: str, b: str) -> bool:
    return a == b or any(a in grp and b in grp for grp in COMPATIBLE)


def combine(sources: list[dict]) -> float:
    """1 - prod(1 - r*s) over distinct outlets (best signal per outlet)."""
    best: dict[str, float] = {}
    for s in sources:
        k = outlet_key(s.get("outlet"), s.get("url"))
        best[k] = max(best.get(k, 0.0), float(s.get("r", 0.5)) * float(s.get("s", 0.5)))
    p = 1.0
    for v in best.values():
        p *= (1.0 - min(0.98, v))
    return round(1.0 - p, 3)


async def candidates(s: AsyncSession, city_id: Optional[int], category: str, start: datetime, end: datetime,
                     geom: Optional[BaseGeometry]) -> list[Event]:
    cats = sorted({category} | set().union(*[g for g in COMPATIBLE if category in g]))
    # A repeat of a lasting risk at the same spot (another leopard sighting, another snatching) strengthens the
    # same event for up to two weeks; one-off incidents only merge when their times overlap.
    slack = timedelta(hours=12)
    if category in LASTING and category in CATEGORIES:
        slack = timedelta(hours=min(CATEGORIES[category].half_life_h, 14 * 24))
    q = (select(Event).where(Event.category.in_(cats), Event.status.notin_(["refuted"]),
                             Event.time_start <= end + slack,
                             Event.time_end >= start - slack))
    q = q.where(Event.city_id == city_id) if city_id else q.where(Event.city_id.is_(None))
    if geom is not None:
        q = q.where(text("(events.geom IS NULL OR ST_DWithin(events.geom::geography, "
                         "ST_GeomFromText(:wkt, 4326)::geography, :d))").bindparams(wkt=geom.wkt,
                                                                                    d=MATCH_KM * 1000))
    return list((await s.execute(q.order_by(Event.last_signal_at.desc()).limit(20))).scalars().all())


async def attach(s: AsyncSession, sig: Signal, geom: Optional[BaseGeometry], source: dict, title: str) -> Event:
    """Adds a signal to its event (creating one when nothing matches). Caller commits."""
    cat = CATEGORIES.get(sig.category)
    start, end = sig.time_start, sig.time_end
    match: Optional[Event] = None
    for ev in await candidates(s, sig.city_id, sig.category, start, end, geom):
        sim = _similar(f"{ev.title} {ev.summary or ''}", f"{title} {sig.summary or ''}")
        if geom is None or ev.geom is None:
            if sim < 0.3:
                continue
        elif ev.category != sig.category and sim < 0.2:
            continue          # a crowd at the garden is not the march 600 m away, unless the reports say so
        match = ev
        break
    entry = {"outlet": source.get("outlet"), "url": source.get("url"), "title": title[:200],
             "published_at": source.get("published_at"), "kind": source.get("kind", "news"),
             "r": reliability(source.get("source", ""), source.get("outlet"), source.get("url")),
             "s": round(sig.confidence, 2)}
    now = datetime.now(timezone.utc)
    if match is None:
        ev = Event(city_id=sig.city_id, category=sig.category, subtype=sig.subtype, title=(sig.summary or title)[:300],
                   summary=sig.summary, place_text=sig.place_text, place_kind=sig.place_kind,
                   severity=sig.severity, confidence=combine([entry]), time_start=start, time_end=end,
                   recurrence=sig.recurrence, half_life_h=cat.half_life_h if cat else 24, last_signal_at=now,
                   n_signals=1, n_sources=1, sources=[entry], evidence=[],
                   tourist_relevance=sig.tourist_relevance,
                   geom=from_shape(geom, srid=4326) if geom is not None else None,
                   status="confirmed" if entry["r"] >= OFFICIAL else "checking")
        s.add(ev)
        await s.flush()
        sig.event_id = ev.id
        if ev.confidence >= 0.75:
            ev.status = "confirmed"
        return ev

    ev = match
    sources = list(ev.sources or [])
    if not any((x.get("url") and x.get("url") == entry["url"]) for x in sources):
        sources.append(entry)
    ev.sources = sources[-30:]
    ev.n_signals += 1
    ev.n_sources = len({outlet_key(x.get("outlet"), x.get("url")) for x in sources})
    ev.confidence = combine(sources)
    ev.severity = round(max(ev.severity, sig.severity) * 0.7 + (ev.severity + sig.severity) / 2 * 0.3, 3)
    ev.tourist_relevance = max(ev.tourist_relevance, sig.tourist_relevance)
    ev.time_start = min(ev.time_start, start) if ev.time_start else start
    ev.time_end = max(ev.time_end, end) if ev.time_end else end
    ev.last_signal_at = now
    if geom is not None:
        if ev.geom is None:
            ev.geom = from_shape(geom, srid=4326)
            ev.place_text, ev.place_kind = sig.place_text, sig.place_kind
        else:
            old = to_shape(ev.geom)
            new_line, old_line = "LineString" in geom.geom_type, "LineString" in old.geom_type
            # Keep the more precise shape; two pieces of one route are joined; a road or route is never
            # replaced by a single point.
            if new_line and old_line:
                ev.geom = from_shape(old.union(geom), srid=4326)
            elif old_line and geom.geom_type.endswith("Point"):
                pass
            elif shapes.area_m2(shapes.as_polygonal(geom, 50)) < shapes.area_m2(shapes.as_polygonal(old, 50)) * 0.5:
                ev.geom = from_shape(geom, srid=4326)
                ev.place_text, ev.place_kind = sig.place_text or ev.place_text, sig.place_kind or ev.place_kind
    if ev.status == "checking" and (ev.confidence >= 0.75 or entry["r"] >= OFFICIAL):
        ev.status = "confirmed"
    sig.event_id = ev.id
    return ev
