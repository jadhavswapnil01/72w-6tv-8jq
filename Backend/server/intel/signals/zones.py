"""Events become zones that phones draw and check offline (plan sections 8.5 to 8.7).

score(t) = severity x confidence x traveller weight x intensity(t) x hour weight(t)
  intensity = 1 while the event is on, 0.5^(hours since end / half-life) after, 0.4 in the hour before a planned
  start; hour weight follows the category's time-of-day pattern for lasting risks (crime, animals).
An event known only by its town makes no zone: a whole town in red helps nobody. What does concern a whole town (a
bandh, a transport strike) becomes a notice of kind "town" once it is confirmed: alerts, the score, the arrival brief
and Saarthi's answers use it, the map, the fences and the directions do not.
What each story is worth, worth.py decides. What happened once and is over is of kind "past", and what has no place to keep
away from (a scam by phone, an illness going round) of kind "note": both are told as information, never as an area, and
change neither the score nor a route.
Levels: danger >= 0.55, avoid >= 0.32, caution >= the category's minimum. A schedule in 30-minute steps covers
60 hours from the last 12-hour mark (00:00 or 12:00 IST), so it always reaches 48 hours ahead and only changes
twice a day unless the event itself changes (phones download a zone again only when its seq moves). After the
schedule, an hourly pattern lets phones keep switching levels offline until valid_until.
"""
from __future__ import annotations

import hashlib
import json
import logging
import math
import re
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Optional
from zoneinfo import ZoneInfo

from geoalchemy2.shape import from_shape, to_shape
from sqlalchemy import func, select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..geo import shapes
from ..models import City, Event, Signal, Zone
from . import events as ev_mod
from . import whom, worth
from .taxonomy import CATEGORIES, LASTING, TOWNWIDE, Category

logger = logging.getLogger(__name__)
IST = ZoneInfo("Asia/Kolkata")
STEP = timedelta(minutes=30)
ANCHOR_H = 12
SPAN = timedelta(hours=60)
HORIZON = timedelta(hours=48)
TOWN_M2 = 8e6                  # a named area larger than this (about 3 km across) is a town, not a place in one
LEVELS = ("caution", "avoid", "danger")
RANK = {None: 0, "caution": 1, "avoid": 2, "danger": 3}
LEGACY = {"caution": "MEDIUM", "avoid": "HIGH", "danger": "CRITICAL", "checking": "LOW", "past": "LOW", "note": "LOW"}
TOLD = ("past", "note")        # good to know: no danger any more, or none that a place could be avoided for
NOTICES = ("town", *TOLD)      # told in words: never an area on the map, a fence or a reason for a detour
SETTLED = timedelta(days=2)    # so long a story worth nothing is still judged again: a follow-up may change it
PAST_ADVICE = "It is over; usual care is enough."
# 1930 and cybercrime.gov.in are the national help against such fraud (the Cyber Crime Coordination Centre's advisory).
SCAM_ADVICE = "Never pay or share a code because of a call, a message or a link. Report fraud on 1930."


def level_for(score: float, cat: Category) -> Optional[str]:
    if score >= 0.55:
        return "danger"
    if score >= 0.32:
        return "avoid"
    if score >= cat.min_level_score:
        return "caution"
    return None


def intensity(ev: Event, t: datetime, planned: bool) -> float:
    start, end = ev.time_start, ev.time_end
    if start and t < start:
        return 0.4 if planned and (start - t) <= timedelta(hours=1) else 0.0
    if end is None or t <= end:
        return 1.0
    return 0.5 ** ((t - end).total_seconds() / 3600.0 / max(0.5, ev.half_life_h))


def hour_weight(cat: Category, t: datetime, lasting: bool = True) -> float:
    if not lasting or cat.key not in LASTING:
        return 1.0
    w = cat.hours[t.astimezone(IST).hour]
    return max(0.35, min(1.8, w))


def peak_score(ev: Event, cat: Category) -> float:
    return ev.severity * ev.confidence * cat.tourist_weight * (0.6 + 0.4 * ev.tourist_relevance)


def anchor(now: datetime) -> datetime:
    local = now.astimezone(IST)
    return local.replace(hour=(local.hour // ANCHOR_H) * ANCHOR_H, minute=0, second=0,
                         microsecond=0).astimezone(timezone.utc)


def cap_level(lvl: Optional[str], checking: bool, may_be_danger: bool) -> Optional[str]:
    if lvl and checking:
        return "caution"
    if lvl == "danger" and not may_be_danger:
        return "avoid"
    return lvl


def schedule(ev: Event, cat: Category, now: datetime, checking: bool, lasting: bool = True, may_be_danger: bool = True,
             stop: Optional[datetime] = None, dark: bool = False) -> tuple[list[dict], float, Optional[datetime]]:
    """([{from, to, level}], best score in the span, when the zone stops mattering). [stop]: over by then for sure. [dark]: by day
    it is a place like any other."""
    base = peak_score(ev, cat)
    planned = bool((ev.recurrence or {}).get("planned"))
    t0 = anchor(now)
    steps, best = [], 0.0
    t = t0
    while t < t0 + SPAN:
        sc = base * intensity(ev, t + STEP / 2, planned) * hour_weight(cat, t + STEP / 2, lasting)
        sleeps = dark and not whom.is_dark(t + STEP / 2)
        lvl = cap_level(level_for(sc, cat), checking, may_be_danger) if (stop is None or t < stop) and not sleeps else None
        best = max(best, sc)
        steps.append((t, lvl))
        t += STEP
    out: list[dict] = []
    for t, lvl in steps:
        if not lvl:
            continue
        if out and out[-1]["level"] == lvl and out[-1]["to"] == t.isoformat():
            out[-1]["to"] = (t + STEP).isoformat()
        else:
            out.append({"from": t.isoformat(), "to": (t + STEP).isoformat(), "level": lvl})
    # When does it stop mattering at all (ignoring the time of day)?
    until = None
    if ev.time_end:
        ratio = base * (hour_cap(cat) if lasting else 1.0) / max(1e-6, cat.min_level_score)
        hours_after = math.log2(ratio) * max(0.5, ev.half_life_h) if ratio > 1 else 0
        until = ev.time_end + timedelta(hours=max(0.0, hours_after))
    if stop is not None:
        until = min(until or stop, stop)
    return out, best, until


def hour_cap(cat: Category) -> float:
    return max(1.0, min(1.8, max(cat.hours))) if cat.key in LASTING else 1.0


def hourly_pattern(ev: Event, cat: Category, checking: bool, lasting: bool = True,
                   may_be_danger: bool = True, dark: bool = False) -> Optional[dict]:
    """Level per hour of day for lasting risks after the 48-hour schedule (phones apply it until valid_until)."""
    if not lasting or cat.key not in LASTING:
        return None
    base = peak_score(ev, cat)
    levels = []
    for h in range(24):
        lvl = level_for(base * max(0.35, min(1.8, cat.hours[h])), cat) if not dark or h >= whom.DARK_FROM or h < whom.DARK_TO else None
        levels.append(cap_level(lvl, checking, may_be_danger))
    return {"tz": "Asia/Kolkata", "hourly": levels, "decay_half_life_h": ev.half_life_h,
            "ends_at": ev.time_end.isoformat() if ev.time_end else None}


def zone_shape(ev: Event, cat: Category):
    g = to_shape(ev.geom)
    spread = cat.spread_m or 0
    near = bool((ev.recurrence or {}).get("near"))
    if g.geom_type in ("Point", "MultiPoint"):
        return shapes.buffer_m(g, max(80, spread or 150) * (1.5 if near else 1.0), 10), "circle"
    if "LineString" in g.geom_type:
        return shapes.buffer_m(g, max(20, spread or 30) * (1.5 if near else 1.0), 6), "corridor"
    poly = g if g.is_valid else g.buffer(0)
    if spread and spread < 400 and shapes.area_m2(poly) < 2e6:
        poly = shapes.buffer_m(poly, spread * 0.3, 6)
    return poly, "polygon"


# As large as a country: "sightings in Karnataka" is about no place anybody could go round. (Goa, Delhi, Chandigarh and Puducherry
# are places people do go to.)
REGIONS = frozenset("""andhra pradesh|arunachal pradesh|assam|bihar|chhattisgarh|gujarat|haryana|himachal pradesh|himachal|jharkhand|karnataka|kerala
|madhya pradesh|maharashtra|manipur|meghalaya|mizoram|nagaland|odisha|orissa|punjab|rajasthan|sikkim|tamil nadu|telangana|tripura|uttar pradesh
|uttarakhand|west bengal|jammu and kashmir|jammu & kashmir|ladakh|india|north india|south india""".replace("\n", "").split("|"))


def nowhere(ev: Event) -> bool:
    """The story names a whole state and nothing in it."""
    words = re.findall(r"[a-z&]+", (ev.place_text or "").lower())
    return " ".join(words) in REGIONS or " ".join(w for w in words if w not in ("state", "india")) in REGIONS


def town_only(ev: Event) -> bool:
    """The story names the town and nothing more exact in it (or an area as large as a town)."""
    if ev.place_kind == "city":
        return True
    g = to_shape(ev.geom)
    return g.geom_type in ("Polygon", "MultiPolygon") and shapes.area_m2(g) > TOWN_M2


def when_text(cat: Category) -> Optional[str]:
    """When a category's risk peaks, in words ("after dark", "at dawn and dusk"), from its hourly weights."""
    top = max(cat.hours)
    peak = {h for h, w in enumerate(cat.hours) if w >= top * 0.8}
    if len(peak) >= 20:
        return None
    noon = bool(peak & {11, 12, 13, 14})
    if peak <= set(range(17, 24)):
        return "in the evening"
    if peak & {5, 6} and peak & {17, 18} and not noon and not peak & {8, 9}:
        return "at dawn and dusk"
    if peak & {8, 9} and peak & {18, 19} and not noon:
        return "at rush hours"
    if peak <= set(range(19, 24)) | set(range(0, 7)):
        return "after dark"
    if peak <= set(range(4, 11)):
        return "in the early morning"
    if noon and not peak & {22, 23, 0, 1}:
        return "during the day"
    return None


def _papers(ev: Event) -> list[str]:
    """Who reported it, each publisher once, the most reliable first."""
    names: dict[str, str] = {}
    for x in sorted(ev.sources or [], key=lambda x: -float(x.get("r") or 0)):
        if x.get("kind") not in ("traffic", "sos", "saarthi", "official") and not ev_mod.is_social(x.get("url")):
            names.setdefault(ev_mod.outlet_key(x.get("outlet"), x.get("url")), ev_mod.paper_name(x.get("outlet"), x.get("url")))
    return [n for n in names.values() if n]


def _date_line(ev: Event) -> Optional[str]:
    """The day it happened; the hours only when the story gave them."""
    if not ev.time_start:
        return None
    a, b = ev.time_start.astimezone(IST), (ev.time_end or ev.time_start).astimezone(IST)
    day = lambda t: f"{t:%a} {t.day} {t:%b}"  # noqa: E731
    if b - a >= timedelta(days=2):
        return f"Since {day(a)}"
    if not any((ev.recurrence or {}).get(k) for k in ("planned", "timed")) or b <= a:
        return day(a)
    return f"{day(a)}, {a:%H:%M} to {b:%H:%M}" if a.date() == b.date() else f"{day(a)} {a:%H:%M} to {day(b)} {b:%H:%M}"


def _day(t: datetime) -> str:
    t = t.astimezone(IST)
    return f"{t:%a} {t.day} {t:%b}"


def _happened(ev: Event) -> str:
    return f"Happened once, on {_day(ev.time_start)}" if ev.time_start else "Happened once"


def days_ago(t: Optional[datetime], now: datetime) -> str:
    days = (now.astimezone(IST).date() - (t or now).astimezone(IST).date()).days
    return "today" if days <= 0 else "yesterday" if days == 1 else f"{days} days ago"


def _reasons(ev: Event, cat: Category, kind: str = "explicit", pattern: Optional[worth.Pattern] = None, dark: bool = False) -> list[str]:
    reasons = []
    if any(x.get("r", 0) >= 0.95 for x in ev.sources or []):
        reasons.append("Official alert")
    papers = _papers(ev)
    if kind in TOLD:
        first = _happened(ev) if kind == "past" else f"In the news on {_day(ev.time_start or datetime.now(IST))}"
        return [first, *([f"Reported by {' and '.join(papers[:2])}"] if papers else [])]
    if pattern is not None and pattern.shown:
        reasons.append(pattern.in_words(datetime.now(timezone.utc)))
    if len(papers) > 2:
        reasons.append(f"Reported by {papers[0]}, {papers[1]} and {len(papers) - 2} more")
    elif len(papers) == 2:
        reasons.append(f"Reported by {papers[0]} and {papers[1]}")
    elif papers and not reasons:
        reasons.append(f"Only {papers[0]} so far; being checked" if ev.status == "checking" else f"Reported by {papers[0]}")
    if (day := _date_line(ev)) is not None:
        reasons.append(day)
    when = "after dark" if dark else when_text(cat) if cat.key in LASTING else None
    if when:
        reasons.append(f"Most relevant {when}")
    return reasons


def _title(ev: Event, cat: Category, kind: str = "explicit") -> str:
    label = "Accident" if kind == "past" and cat.key == "road_hazard" else cat.label
    if kind == "note":                           # it has no place: what it is says more than where it was in the news
        what = (ev.subtype or "").replace("_", " ").strip()
        return f"{label}: {what}" if 3 < len(what) < 40 and what.lower() not in label.lower() else label
    place = (ev.place_text or "").strip()
    if place and len(place) < 60:
        return f"{label}: {place}"
    return label


def _advice_for(ev: Event, cat: Category, kind: str, line: Optional[str]) -> str:
    """[line]: what the story itself advises."""
    if kind == "past":
        # The thief is gone; the river, the ledge and the weir are as they were.
        stays = cat.key == "nature" or (cat.key == "road_hazard" and not worth.was_a_crash(ev))
        return (line or (cat.advice if cat.key == "nature" else PAST_ADVICE)) if stays else PAST_ADVICE
    return line or (SCAM_ADVICE if kind == "note" and cat.key == "scam" else cat.advice)


async def next_seq(s: AsyncSession) -> int:
    return int((await s.execute(text("SELECT nextval('intel_zone_seq')"))).scalar_one())


def _fingerprint(z: dict) -> str:
    return hashlib.sha1(json.dumps(z, sort_keys=True, default=str).encode()).hexdigest()


async def _advice(s: AsyncSession, event_ids: list[int]) -> dict[int, str]:
    """The newest model-written advice line per event (taken from its signals' extraction)."""
    out: dict[int, str] = {}
    if not event_ids:
        return out
    rows = await s.execute(select(Signal.event_id, Signal.extraction).where(Signal.event_id.in_(event_ids))
                           .order_by(Signal.created_at.asc()))
    for eid, ex in rows.all():
        a = (ex or {}).get("advice")
        if a and isinstance(a, str) and 10 < len(a) < 160:
            out[eid] = a.strip()
    return out


@dataclass(frozen=True)
class Judged:
    """What the rules make of one event. Only an outcome of worth.py that is not [lost] is shown to anybody."""
    value: worth.Worth
    cases: worth.Pattern
    cat: Optional[Category]
    official: bool                              # somebody whose word is final
    feed: bool                                  # an alert with its own window
    authority: bool
    checking: bool
    wide: bool                                  # known only by its town
    lost: bool                                  # nothing can be drawn

    @property
    def by_authority(self) -> bool:
        return self.official or self.feed or self.authority


async def judged(s: AsyncSession, ev: Event, now: datetime) -> Judged:
    cat = CATEGORIES.get(ev.category)
    official = any(x.get("r", 0) >= 0.95 for x in ev.sources or [])
    feed = any(x.get("kind") == "official" for x in ev.sources or [])
    authority = any(x.get("kind") == "authority" for x in ev.sources or [])
    wide = ev.geom is not None and not feed and not authority and town_only(ev)
    value, cases = worth.Worth("nothing"), worth.Pattern()
    if cat is not None and ev.geom is not None and ev.status != "refuted":
        if not (official or feed or authority):
            cases = await worth.others_near(s, ev, now)
        value = worth.judge(ev, now, official or feed or authority, cases.others, wide, cases.newest)
    # Known only by its town: there is no area to draw, but what has no place anyway is told.
    lost = value.outcome != "note" and (cat is None or ev.geom is None or ev.status == "refuted" or
                                        (wide and (cat.key not in TOWNWIDE or ev.status == "checking")) or
                                        (nowhere(ev) and not (official or feed or authority)))
    return Judged(value, cases, cat, official, feed, authority, ev.status == "checking" and ev.confidence < 0.5 and not official, wide, lost)


async def build_for_events(s: AsyncSession, events: list[Event], now: Optional[datetime] = None) -> dict:
    """Creates, updates or retires the zone of each event. Caller commits."""
    now = now or datetime.now(timezone.utc)
    stats = {"created": 0, "updated": 0, "retired": 0, "kept": 0}
    if not events:
        return stats
    existing = {z.event_id: z for z in (await s.execute(
        select(Zone).where(Zone.event_id.in_([e.id for e in events]), Zone.deleted.is_(False)))).scalars().all()}
    advice = await _advice(s, [e.id for e in events])
    for ev in events:
        j = await judged(s, ev, now)
        z, value, cases, cat = existing.get(ev.id), j.value, j.cases, j.cat
        official, feed, authority, checking, wide, by_authority = j.official, j.feed, j.authority, j.checking, j.wide, j.by_authority
        if j.lost or value.outcome == "nothing":
            if value.outcome == "nothing" and ev.status in ("checking", "confirmed") and \
                    (ev.last_signal_at or ev.time_start or now) < now - SETTLED:
                ev.status = "over"               # nobody tells it on, and nothing came of it
            if z:
                z.deleted, z.seq, z.version = True, await next_seq(s), z.version + 1
                stats["retired"] += 1
            continue
        in_words = value.outcome in TOLD
        # "Stay away" needs an event that is dangerous in itself, or an official word for it; a crime needs that word.
        may_be_danger = official or (ev.severity >= 0.6 and cat.key not in worth.CRIME)
        said = None if by_authority else worth.reading_of(ev)
        who = said.who if said else []
        dark = not in_words and whom.only_after_dark(who, cat.key)
        sched, best, until, pattern = [], 0.0, value.until or now, None
        if value.outcome == "zone":
            sched, best, until = schedule(ev, cat, now, checking or value.mild, lasting=not feed, may_be_danger=may_be_danger,
                                          stop=value.until, dark=dark)
            if value.until is None or value.until > now + HORIZON:
                pattern = hourly_pattern(ev, cat, checking or value.mild, lasting=not feed, may_be_danger=may_be_danger, dark=dark)
        future = [x for x in sched if datetime.fromisoformat(x["to"]) > now]
        if not in_words and not future and not (pattern and until and until > now + HORIZON):
            if until is not None and until <= now:
                ev.status = "over" if ev.status != "refuted" else ev.status
            if z:
                z.deleted, z.seq, z.version = True, await next_seq(s), z.version + 1
                stats["retired"] += 1
            continue
        last_to = datetime.fromisoformat(sched[-1]["to"]) if sched else None
        poly, shape = zone_shape(ev, cat)
        poly = shapes.simplify_m(poly, 6)
        lat, lng, radius = shapes.bounding_circle(poly)
        top_level = max((x["level"] for x in sched), key=lambda l: RANK[l], default="caution")
        kind = (value.outcome if in_words else "official" if feed else "authority" if authority else "town" if wide else
                "checking" if checking else "explicit")
        payload = {
            "kind": kind, "level": top_level, "category": cat.key, "title": _title(ev, cat, kind)[:200],
            "summary": ev.summary, "advice": _advice_for(ev, cat, kind, advice.get(ev.id)),
            "shape": shape, "center_lat": round(lat, 6), "center_lng": round(lng, 6), "radius_m": round(radius),
            "score": round(best, 3), "confidence": round(ev.confidence, 3), "schedule": sched,
            "recurrence": pattern, "valid_from": ev.time_start,
            "valid_until": max([t for t in (until, last_to) if t] or [now + HORIZON]),
            "reasons": _reasons(ev, cat, kind, cases, dark),
            "sources": [{**{k: x.get(k) for k in ("url", "title", "published_at", "kind")},
                         "outlet": ev_mod.paper_name(x.get("outlet"), x.get("url"))}
                        for x in (ev.sources or [])][-6:],
        }
        if who:                                  # only then: an area that says nothing new must not look new to the phones
            payload["who"] = who
        fp = _fingerprint({**payload, "geom": poly.wkt[:20000]})
        if z is None:
            z = Zone(city_id=ev.city_id, event_id=ev.id, geom=from_shape(poly, srid=4326), seq=await next_seq(s),
                     version=1, **payload)
            s.add(z)
            stats["created"] += 1
        elif z.fingerprint != fp:
            for k, v in {"who": None, **payload}.items():
                setattr(z, k, v)
            z.geom = from_shape(poly, srid=4326)
            z.version += 1
            z.seq = await next_seq(s)
            stats["updated"] += 1
        else:
            stats["kept"] += 1
        z.fingerprint = fp
    return stats


async def rebuild_city(s: AsyncSession, city: Optional[City], now: Optional[datetime] = None) -> dict:
    """All events of a city (or the regional ones when city is None) that may still matter."""
    now = now or datetime.now(timezone.utc)
    if city:
        await ev_mod.regroup(s, city, now)
    q = select(Event).where(Event.status.in_(["checking", "confirmed"]),
                            Event.time_end > now - timedelta(days=200))
    q = q.where(Event.city_id == city.id) if city else q.where(Event.city_id.is_(None))
    events = list((await s.execute(q)).scalars().all())
    stats = await build_for_events(s, events, now)
    # Zones whose event disappeared or was refuted elsewhere.
    orphan = (await s.execute(select(Zone).where(
        Zone.deleted.is_(False), Zone.event_id.isnot(None),
        (Zone.city_id == city.id) if city else Zone.city_id.is_(None),
        Zone.valid_until < now))).scalars().all()
    for z in orphan:
        z.deleted, z.seq, z.version = True, await next_seq(s), z.version + 1
        stats["retired"] += 1
    if city:
        city.risk_refreshed_at = now
    return stats


def zone_json(z: Zone, detail: bool = False, at: Optional[datetime] = None) -> dict:
    g = to_shape(z.geom)
    at = at or datetime.now(timezone.utc)
    minx, miny, maxx, maxy = g.bounds
    cat = CATEGORIES.get(z.category)
    icon = "directions_car" if z.kind == "past" and z.category == "road_hazard" else cat.icon if cat else "warning"
    out = {
        "id": z.id, "version": z.version, "seq": z.seq, "kind": z.kind, "level": z.level,
        "level_now": level_now(z, at),
        "legacy_level": LEGACY[z.kind if z.kind in ("checking", *TOLD) else z.level],
        "category": z.category, "category_label": cat.label if cat else z.category,
        "icon": icon, "title": z.title, "summary": z.summary, "advice": z.advice,
        "shape": z.shape, "center": {"lat": z.center_lat, "lng": z.center_lng}, "radius_m": z.radius_m,
        "bbox": [round(miny, 6), round(minx, 6), round(maxy, 6), round(maxx, 6)],
        "rings": shapes.rings(g), "schedule": z.schedule or [], "pattern": z.recurrence,
        "valid_from": z.valid_from.isoformat() if z.valid_from else None,
        "valid_until": z.valid_until.isoformat() if z.valid_until else None,
        "confidence": z.confidence, "score": z.score, "reasons": z.reasons or [], "who": z.who or [],
        "sources": (z.sources or [])[-3:], "city_id": z.city_id,
        "updated_at": z.updated_at.isoformat() if z.updated_at else None,
    }
    if detail:
        out["geometry"] = shapes.to_geojson(g)
        out["sources"] = z.sources or []
    return out


def level_now(z: Zone, at: datetime) -> Optional[str]:
    """The level a zone has at a moment (schedule first, then the hourly pattern until valid_until)."""
    if z.kind in TOLD:
        return None
    for step in z.schedule or []:
        if datetime.fromisoformat(step["from"]) <= at < datetime.fromisoformat(step["to"]):
            return step["level"]
    if z.schedule and at < datetime.fromisoformat(z.schedule[-1]["to"]):
        return None
    if z.recurrence and z.valid_until and at < z.valid_until:
        return z.recurrence["hourly"][at.astimezone(IST).hour]
    return None


async def zones_at(s: AsyncSession, lat: float, lng: float, at: Optional[datetime] = None,
                   radius_m: float = 0) -> list[tuple[Zone, Optional[str], float]]:
    """Zones containing (or within radius_m of) a point, with their level at `at` and distance in metres."""
    at = at or datetime.now(timezone.utc)
    rows = (await s.execute(select(Zone, func.ST_Distance(
        func.Geography(Zone.geom), func.Geography(func.ST_SetSRID(func.ST_MakePoint(lng, lat), 4326))))
        .where(Zone.deleted.is_(False), Zone.valid_until > at,
               func.ST_DWithin(func.Geography(Zone.geom),
                               func.Geography(func.ST_SetSRID(func.ST_MakePoint(lng, lat), 4326)),
                               max(0.0, radius_m))))).all()
    return [(z, level_now(z, at), float(d)) for z, d in rows]


LEGACY_ID_OFFSET = 10_000_000
NOTES = 3                      # so many things to know at a time: a list of ten is read by nobody


async def legacy_nearby(points: list[tuple[float, float, float]], limit: int = 300, past: bool = False,
                        notes: bool = False) -> list[dict]:
    """v2 zones active now near any (lat, lng, radius_km), as v1 circles, for app versions before zones v2 and for the
    list on Home. [past], [notes]: also what is only good to know; an app that does not know these kinds would draw them as
    areas, so they are given on request. Of the notes the newest few, each thing once."""
    from .. import db
    if not db.FEATURES["postgis"] or not points:
        return []
    now = datetime.now(timezone.utc)
    wanted = {k for k, on in (("past", past), ("note", notes)) if on}
    found: dict[int, tuple[Zone, Optional[str], float]] = {}
    async with db.session() as s:
        for lat, lng, radius_km in points[:25]:
            for z, lvl, dist in await zones_at(s, lat, lng, now, radius_km * 1000):
                found.setdefault(z.id, (z, lvl, dist))
    return as_circles(list(found.values()), wanted, now)[:limit]


def as_circles(found: list[tuple[Zone, Optional[str], float]], wanted: set[str], now: datetime) -> list[dict]:
    """[found] in the v1 form. [wanted]: the kinds of what is only good to know that the app understands."""
    def shown(z: Zone, lvl: Optional[str]) -> bool:
        if z.kind in TOLD:
            return z.kind in wanted and (z.kind == "note" or z.radius_m <= 25_000)
        return lvl is not None and z.kind != "town" and z.radius_m <= 25_000      # a district-wide ring would mislead

    rows = [r for r in found if shown(r[0], r[1])]
    notes: dict[str, tuple] = {}
    for r in sorted((r for r in rows if r[0].kind == "note"), key=lambda r: -(r[0].valid_from or now).timestamp()):
        notes.setdefault(r[0].title, r)
    out = []
    for z, lvl, dist in [*list(notes.values())[:NOTES], *(r for r in rows if r[0].kind != "note")]:
        if z.kind == "past":
            parts = [f"{(z.reasons or ['Happened once'])[0]}.", z.summary, z.advice if z.advice != PAST_ADVICE else None]
            about = " ".join(x for x in parts if x)
        else:
            about = " ".join(x for x in (z.summary, z.advice) if x) if z.kind == "note" else z.summary or z.advice
        out.append({
            "id": LEGACY_ID_OFFSET + z.id, "title": z.title, "description": about,
            "lat": z.center_lat, "lng": z.center_lng, "radius": int(max(50, z.radius_m)),
            "risk_level": LEGACY[z.kind if z.kind in ("checking", *TOLD) else lvl],
            "severity_score": round(min(1.0, z.score), 3), "category": z.kind if z.kind in TOLD else z.category,
            "source": "saarthi_v2", "city": None, "reasoning": "; ".join(z.reasons or []) or None,
            "created_at": z.created_at.isoformat() if z.created_at else None,
            "expires_at": z.valid_until.isoformat() if z.valid_until else None,
            "distance_km": round(dist / 1000.0, 2),
        })
    return out
