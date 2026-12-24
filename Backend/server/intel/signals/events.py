"""Signals about the same thing become one event; independent sources raise its confidence (plan section 7.4).

What "the same thing" is, same_event.py decides from the words, the place and the time of the stories; where they leave it open,
close_calls.py asks a model.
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

from ..cities import note
from ..geo import shapes
from ..models import City, Event, RawItem, Signal
from .same_event import FAR_M, JOIN_AT, SPAN_DEFAULT_H, SPAN_H, Story, alike
from .taxonomy import CATEGORIES

logger = logging.getLogger(__name__)

OFFICIAL = 0.95
MAJOR = 0.8
LOCAL = 0.62
UNKNOWN = 0.5
CLIP = 0.3                     # a video or a post: often a copy, often of another place or day
MAJOR_OUTLETS = (
    "thehindu", "timesofindia", "indianexpress", "hindustantimes", "deccanherald", "newindianexpress", "ndtv",
    "indiatoday", "deccanchronicle", "thenewsminute", "news18", "livemint", "economictimes", "dinamalar",
    "dinamani", "dailythanthi", "vikatan", "maalaimalar", "prajavani", "vijaykarnataka", "udayavani",
    "mathrubhumi", "manoramaonline", "onmanorama", "bangaloremirror", "thequint", "scroll", "pti", "ani",
    "pib.gov.in", "dtnext", "starofmysore", "tv9", "suvarnanews", "publictv", "kannadaprabha", "polimer",
    "puthiyathalaimurai", "sunnews", "zeenews", "aajtak", "abplive", "republicworld", "firstpost",
)
_MAJOR = tuple(sorted((re.sub(r"[^a-z0-9]", "", m) for m in MAJOR_OUTLETS), key=len, reverse=True))
OFFICIAL_HINTS = ("gov.in", "nic.in", "police", "sachet", "ndma", "imd", "usgs", "weather_api")
COMPATIBLE = [{"protest", "traffic", "unrest", "transport", "crowd"}, {"flood", "traffic", "weather"},
              {"landslide", "road_hazard", "traffic", "weather"}, {"street_crime", "violent_crime"}]
SAME = "same"                  # the note on an event that a model put another story into
QUIET = timedelta(days=2)      # a story that is told again after so long is news again
JOIN_RULE = 2                  # raise it when the rule for joining changes: every town's events are sorted again once


# Who found a page is not who wrote it: these names stood where the paper's should (rows before 3.3.9 still have them).
SERVICES = {"tavily", "serper", "you", "exa", "brave", "duckduckgo", "wiki", "web"}
_SOCIAL = re.compile(r"(^|\.)(youtube\.com|youtu\.be|instagram\.com|facebook\.com|fb\.watch|twitter\.com|x\.com|threads\.(net|com)|reddit\.com|"
                     r"quora\.com|t\.me|telegram\.\w+|whatsapp\.com|linkedin\.com|pinterest\.\w+|sharechat\.com)$")


def is_social(url: Optional[str]) -> bool:
    return bool(_SOCIAL.search(urlparse(url or "").netloc.lower()))


def reliability(source: str, outlet: Optional[str], url: Optional[str]) -> float:
    o = f"{outlet or ''} {urlparse(url or '').netloc}".lower()
    if source not in ("sachet", "usgs", "weather_api", "authority") and is_social(url):
        return CLIP
    if source in ("sachet", "usgs", "weather_api", "authority") or any(h in o for h in OFFICIAL_HINTS):
        return OFFICIAL
    if outlet_key(outlet, url) in _MAJOR:
        return MAJOR
    if source == "report":
        return 0.5
    return LOCAL if outlet else UNKNOWN


_TLD = re.compile(r"\.(com|in|co|net|org|news|tv|live|gov|nic)(\.[a-z]{2})?$")


def outlet_key(outlet: Optional[str], url: Optional[str] = None) -> str:
    """One key per publisher whichever feed carried it ("The Hindu" and thehindu.com are the same outlet)."""
    raw = (outlet or "").lower().strip()
    raw = urlparse(url or "").netloc.lower() if not raw or raw in SERVICES else raw
    raw = re.sub(r"^www\.", "", raw)
    raw = _TLD.sub("", raw)
    flat = re.sub(r"[^a-z0-9\u0080-\uffff]", "", raw)
    for mk in _MAJOR:              # the longest name first: The New Indian Express is not The Indian Express
        if mk == flat or (len(mk) > 3 and mk in flat):
            return mk
    return flat or (url or "?")


_PAPERS = {"thehindu": "The Hindu", "timesofindia": "The Times of India", "indianexpress": "The Indian Express",
           "hindustantimes": "Hindustan Times", "deccanherald": "Deccan Herald", "newindianexpress": "The New Indian Express",
           "ndtv": "NDTV", "indiatoday": "India Today", "deccanchronicle": "Deccan Chronicle",
           "thenewsminute": "The News Minute", "livemint": "Mint", "economictimes": "The Economic Times",
           "dtnext": "DT Next", "bangaloremirror": "Bangalore Mirror", "onmanorama": "Onmanorama",
           "dailythanthi": "Daily Thanthi", "starofmysore": "Star of Mysore", "dinamalar": "Dinamalar",
           "zeenews": "Zee News", "tv9": "TV9", "pti": "PTI", "ani": "ANI"}


def paper_name(outlet: Optional[str], url: Optional[str] = None) -> str:
    """A publisher as people know it: "The Hindu" for thehindu.com; a name that is no address stays as it is."""
    raw = (outlet or "").strip()
    raw = urlparse(url or "").netloc.strip() if not raw or raw.lower() in SERVICES else raw
    if " " in raw or (raw and "." not in raw):
        return raw
    host = re.sub(r"^www\.", "", raw.lower())
    known = outlet_key(host)
    if known in _PAPERS and known in host.replace(".", ""):
        return _PAPERS[known]
    return host if host != "news.google.com" else ""


def _headline(t: Optional[str]) -> str:
    return re.sub(r"\W+", "", (t or "").lower())[:80]


def combine(sources: list[dict]) -> float:
    """1 - prod(1 - r*s) over distinct outlets (best signal per outlet); a headline printed again adds nothing."""
    best: dict[str, float] = {}
    told: dict[str, str] = {}
    weight = lambda x: min(float(x.get("r", 0.5)), CLIP if is_social(x.get("url")) else 1.0) * float(x.get("s", 0.5))  # noqa: E731
    for s in sorted(sources, key=lambda x: -weight(x)):
        k = outlet_key(s.get("outlet"), s.get("url"))
        h = _headline(s.get("title"))
        if len(h) > 20 and told.setdefault(h, k) != k:
            continue
        best[k] = max(best.get(k, 0.0), weight(s))
    p = 1.0
    for v in best.values():
        p *= (1.0 - min(0.98, v))
    return round(1.0 - p, 3)


def town_names(city: Optional[City]) -> str:
    return " ".join(x for x in [city.name, *(city.aliases or [])] if x) if city else ""


def story_of_event(ev: Event, town: str = "") -> Story:
    heads = [x.get("title") for x in ev.sources or [] if x.get("title")]
    return Story(texts=(ev.title or "", *(heads or [ev.summary or ""])), category=ev.category, start=ev.time_start,
                 end=ev.time_end, geom=to_shape(ev.geom) if ev.geom is not None and ev.place_kind != "city" else None,
                 place=ev.place_text or "", town=town)


def story_of_signal(sig: Signal, geom: Optional[BaseGeometry], title: str, town: str = "") -> Story:
    return Story(texts=(sig.summary or title, title), category=sig.category, start=sig.time_start, end=sig.time_end,
                 geom=geom if sig.place_kind != "city" else None, place=sig.place_text or "", town=town)


async def candidates(s: AsyncSession, city_id: Optional[int], category: str, start: datetime, end: datetime,
                     geom: Optional[BaseGeometry]) -> list[Event]:
    """Every event a story could belong to: of a kind that goes with it, near enough in time and place."""
    cats = sorted({category} | set().union(*[g for g in COMPATIBLE if category in g]))
    slack = timedelta(hours=max(SPAN_H.get(c, SPAN_DEFAULT_H) for c in cats))
    q = (select(Event).where(Event.category.in_(cats), Event.status.notin_(["refuted"]),
                             Event.time_start <= end + slack,
                             Event.time_end >= start - slack))
    q = q.where(Event.city_id == city_id) if city_id else q.where(Event.city_id.is_(None))
    if geom is not None:
        q = q.where(text("(events.geom IS NULL OR ST_DWithin(events.geom::geography, "
                         "ST_GeomFromText(:wkt, 4326)::geography, :d))").bindparams(wkt=geom.wkt, d=FAR_M))
    return list((await s.execute(q.order_by(Event.last_signal_at.desc()).limit(200))).scalars().all())


def _entry(sig: Signal, source: dict, title: str) -> dict:
    return {"outlet": source.get("outlet"), "url": source.get("url"), "title": title[:200],
            "published_at": source.get("published_at"), "kind": source.get("kind", "news"),
            "r": reliability(source.get("source", ""), source.get("outlet"), source.get("url")),
            "s": round(sig.confidence, 2)}


def _start(sig: Signal, geom: Optional[BaseGeometry], entry: dict, title: str, now: datetime) -> Event:
    cat = CATEGORIES.get(sig.category)
    ev = Event(city_id=sig.city_id, category=sig.category, subtype=sig.subtype, title=(sig.summary or title)[:300],
               summary=sig.summary, place_text=sig.place_text, place_kind=sig.place_kind,
               severity=sig.severity, confidence=combine([entry]), time_start=sig.time_start, time_end=sig.time_end,
               recurrence=sig.recurrence, half_life_h=cat.half_life_h if cat else 24, last_signal_at=now,
               n_signals=1, n_sources=1, sources=[entry], evidence=[],
               tourist_relevance=sig.tourist_relevance,
               geom=from_shape(geom, srid=4326) if geom is not None else None,
               status="confirmed" if entry["r"] >= OFFICIAL else "checking")
    if ev.confidence >= 0.75:
        ev.status = "confirmed"
    return ev


def join(ev: Event, sig: Signal, geom: Optional[BaseGeometry], entry: dict, now: datetime) -> None:
    start, end = sig.time_start, sig.time_end
    if ev.status == "over" and (end > now or now - (ev.last_signal_at or now) > QUIET):
        ev.status = "checking"                   # told on: whether it is over is judged again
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


def retold(sig: Signal, raw: Optional[RawItem]) -> tuple[Optional[BaseGeometry], str, dict]:
    """A story that was stored before, as it is needed to put it to an event: its place, its headline, its source."""
    title = raw.title if raw is not None and raw.title else sig.summary or ""
    return to_shape(sig.geom) if sig.geom is not None else None, title, _entry(sig, {
        "source": raw.source, "outlet": raw.outlet, "url": raw.url, "kind": "news",
        "published_at": raw.published_at.isoformat() if raw.published_at else None} if raw is not None else {}, title)


def _best(events: list[Event], me: Story, town: str, at: float = JOIN_AT) -> Optional[Event]:
    scored = [(alike(story_of_event(ev, town), me), i) for i, ev in enumerate(events)]
    top = max(scored, key=lambda x: (x[0], -x[1]), default=(0.0, 0))
    return events[top[1]] if top[0] >= at else None


async def attach(s: AsyncSession, sig: Signal, geom: Optional[BaseGeometry], source: dict, title: str, at: float = JOIN_AT) -> Event:
    """Adds a signal to its event (creating one when no event tells the same story, [at] least so surely). Caller commits."""
    town = town_names(await s.get(City, sig.city_id)) if sig.city_id else ""
    near = await candidates(s, sig.city_id, sig.category, sig.time_start, sig.time_end, geom)
    ev = _best(near, story_of_signal(sig, geom, title, town), town, at)
    entry, now = _entry(sig, source, title), datetime.now(timezone.utc)
    if ev is None:
        ev = _start(sig, geom, entry, title, now)
        s.add(ev)
        await s.flush()
    else:
        join(ev, sig, geom, entry, now)
    sig.event_id = ev.id
    return ev


# What a story says about an event; everything else (its id, what a check or the desk noted) stays with the row.
_TOLD = ("category", "subtype", "title", "summary", "geom", "place_text", "place_kind", "severity", "confidence", "status",
         "time_start", "time_end", "recurrence", "half_life_h", "last_signal_at", "n_signals", "n_sources", "sources",
         "tourist_relevance")


async def regroup(s: AsyncSession, city: City, now: Optional[datetime] = None) -> int:
    """Once per joining rule: events that an earlier rule put together from different stories are taken apart.
    The first story keeps the event, the others get their own. Returns how many were made. Caller commits."""
    if (city.meta or {}).get("events_rule") == JOIN_RULE:
        return 0
    now, town, made = now or datetime.now(timezone.utc), town_names(city), 0
    rows = (await s.execute(select(Event).where(
        Event.city_id == city.id, Event.n_signals > 1, Event.status.in_(["checking", "confirmed"]),
        Event.time_end > now - timedelta(days=200)))).scalars().all()
    for ev in rows:
        told = (await s.execute(select(Signal, RawItem).join(RawItem, RawItem.id == Signal.raw_item_id, isouter=True)
                                .where(Signal.event_id == ev.id).order_by(Signal.created_at, Signal.id))).all()
        if len(told) < 2 or any(raw is None or raw.source == "authority" for _, raw in told) or \
                any(e.get("kind") == SAME for e in ev.evidence or []):
            continue
        groups: list[tuple[Event, list[Signal]]] = []
        for sig, raw in told:
            geom, title, entry = retold(sig, raw)
            home = _best([g for g, _ in groups], story_of_signal(sig, geom, title, town), town)
            if home is None:
                groups.append((_start(sig, geom, entry, title, sig.created_at or now), [sig]))
            else:
                join(home, sig, geom, entry, sig.created_at or now)
                next(sigs for g, sigs in groups if g is home).append(sig)
        if len(groups) < 2:
            continue
        first = groups[0][0]
        if any(e.get("verdict") == "confirmed" for e in ev.evidence or []):
            first.status = "confirmed"
        for k in _TOLD:
            setattr(ev, k, getattr(first, k))
        for g, sigs in groups[1:]:
            s.add(g)
            await s.flush()
            for sig in sigs:
                sig.event_id = g.id
            made += 1
    await s.flush()
    await note(s, city, events_rule=JOIN_RULE)
    if made:
        logger.info("events %s: %d stories taken out of events they did not belong to", city.name, made)
    return made
