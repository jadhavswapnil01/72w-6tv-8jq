"""What matters now (plan section 16, features 7 and 8): the Home "Now" card, Plan B and the morning brief.

One ranking serves all three: a zone near the traveller or on today's stops, the weather turning in the next hours,
and today's trip places that are closed, rained on or inside a zone, each with a ready alternative nearby (Plan B).
Items are short and structured (icon, title, line, route) so the app draws them as rows; the morning brief is the
same items folded into one push at breakfast time.
"""
from __future__ import annotations

import logging
import re
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .alerts import (IST, LEVEL_LABEL, LEVEL_RANK, _clock, _day, _peak, _span, _watch, score)
from .cities import km
from .me import likes
from .me.taste import Taste
from .models import City, Fact, Place, Zone
from .signals.zones import TOLD

logger = logging.getLogger(__name__)

WEEKDAYS = ["monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday"]
OSM_DAYS = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"]
OUTDOOR = {"viewpoint", "park", "nature", "trek", "zoo", "beach", "waterfall", "lake"}
INDOOR = {"museum", "religious", "market", "shopping", "food"}
SERVICE = ("atm", "toilets", "fuel", "pharmacy", "clinic", "hospital", "police", "information", "transport")
STOP_PLACE_M = 400.0
ALT_KM = 6.0
RAIN_PCT = 60
MAX_ITEMS = 3


# ----------------------------------------------------------------------------------------------- opening days

def _osm_closed(oh: str, wd: int) -> Optional[bool]:
    """From an OpenStreetMap opening_hours value: True closed that weekday, False open, None cannot tell."""
    oh = (oh or "").strip()
    if not oh:
        return None
    if oh == "24/7":
        return False
    rules = [r.strip() for r in oh.split(";") if r.strip()]
    covered, any_days = False, False
    for rule in rules:
        m = re.match(r"^((?:Mo|Tu|We|Th|Fr|Sa|Su)(?:\s*[-,]\s*(?:Mo|Tu|We|Th|Fr|Sa|Su))*)\b(.*)$", rule)
        if not m:
            continue
        any_days = True
        spec, rest = m.group(1), m.group(2)
        days: set[int] = set()
        for part in re.split(r"\s*,\s*", spec):
            if "-" in part:
                a, b = (OSM_DAYS.index(x.strip()) for x in part.split("-", 1))
                i = a
                while True:
                    days.add(i)
                    if i == b:
                        break
                    i = (i + 1) % 7
            else:
                days.add(OSM_DAYS.index(part.strip()))
        if wd in days:
            covered = not re.search(r"\b(off|closed)\b", rest)
            if not covered:
                return True
    if not any_days:
        # Times without days ("09:00-17:00") mean every day.
        return False if any(re.match(r"^\d{1,2}:\d{2}", r) for r in rules) else None
    return not covered


def closed_today(p: Place, facts: list[Fact], day: date) -> Optional[str]:
    """Why the place is closed on [day], or None (open, or not known)."""
    wd = day.weekday()
    name = WEEKDAYS[wd]
    texts = [f.text for f in facts if f.key.startswith("hours.closed") or f.topic == "hours"]
    card = (p.details or {}).get("card") or {}
    if card.get("hours"):
        texts.append(str(card["hours"]))
    pat = re.compile(rf"(?:closed|except)\s+(?:on\s+)?(?:every\s+)?{name}s?|{name}s?\s*(?:[:\-]\s*)?closed|"
                     rf"{name}s?\s+off", re.IGNORECASE)
    if any(pat.search(t or "") for t in texts):
        return f"Closed on {name.capitalize()}s"
    oh = (p.details or {}).get("opening_hours")
    if isinstance(oh, str) and _osm_closed(oh, wd):
        return f"Closed on {name.capitalize()}s"
    return None


# ---------------------------------------------------------------------------------------------- the pieces

def _today_stops(w: dict, now: datetime) -> list[dict]:
    end_of_day = now.astimezone(IST).replace(hour=23, minute=59)
    out = []
    for st in w.get("trip") or []:
        a, b = _day(st.get("start")), _day(st.get("end")) or _day(st.get("start"))
        if a is None or b is None or a > end_of_day or b + timedelta(days=1) < now:
            continue
        out.append(st)
    return out[:6]


async def _zones_near(s: AsyncSession, points: list[tuple[float, float, float]], now: datetime) -> list[Zone]:
    found: dict[int, Zone] = {}
    for lat, lng, radius_km in points:
        pt = func.ST_SetSRID(func.ST_MakePoint(lng, lat), 4326)
        rows = (await s.execute(select(Zone).where(
            Zone.deleted.is_(False), Zone.valid_until > now, Zone.kind.notin_(TOLD),
            func.ST_DWithin(func.Geography(Zone.geom), func.Geography(pt), radius_km * 1000.0)).limit(200))).scalars()
        for z in rows:
            found[z.id] = z
    return list(found.values())


def _zone_item(z: Zone, sc: dict, now: datetime) -> dict:
    start, end = _span(z, now)
    if start and start > now + timedelta(minutes=5):
        when = f"from {_clock(start, now)}"
    elif end:
        when = f"until {_clock(end, now)}"
    else:
        when = "in force now"
    if sc["why"] == "near":
        where = "where you are" if (sc["km"] or 0) <= 0.3 else f"{sc['km']:.1f} km away"
    else:
        where = f"near {sc['stop']}" if sc.get("stop") else "on your trip"
    line = f"{where[:1].upper()}{where[1:]} · {when}" + (" · not confirmed yet" if z.kind == "checking" else "")
    return {"kind": "zone", "icon": "warning", "level": sc["peak"], "title": f"{LEVEL_LABEL[sc['peak']]}: {z.title}",
            "line": line, "route": f"/zones/{z.id}", "rank": 0.4 + sc["relevance"]}


def weather_item(w: Optional[dict], now: datetime) -> Optional[dict]:
    """One line when the weather turns in the next hours: rain first, then heat, then cold."""
    if not w:
        return None
    hours = w.get("hours") or []
    for i, h in enumerate(hours[:9]):
        if (h.get("rain_pct") or 0) >= RAIN_PCT:
            at = now + timedelta(hours=i)
            when = "now" if i == 0 else f"from {_clock(at.replace(minute=0), now)}"
            return {"kind": "weather", "icon": "rainy", "title": f"Rain likely {when}",
                    "line": "Carry an umbrella; hill roads and steps get slippery", "rank": 0.35, "rain_at": i}
    temps = [h.get("temp_c") for h in hours[:12] if h.get("temp_c") is not None]
    if temps and max(temps) >= 37:
        return {"kind": "weather", "icon": "partly_cloudy_day", "title": f"Hot today: up to {round(max(temps))}°",
                "line": "Water and shade between 12 and 4", "rank": 0.3}
    if temps and min(temps) <= 8:
        return {"kind": "weather", "icon": "ac_unit", "title": f"Cold later: down to {round(min(temps))}°",
                "line": "Carry a warm layer", "rank": 0.25}
    return None


async def _place_at(s: AsyncSession, lat: float, lng: float) -> Optional[Place]:
    d = STOP_PLACE_M / 111000.0
    rows = (await s.execute(select(Place).where(
        Place.status == "active", Place.category.notin_(SERVICE), Place.lat.between(lat - d, lat + d),
        Place.lng.between(lng - d * 1.1, lng + d * 1.1)).limit(30))).scalars().all()
    rows = [p for p in rows if km(lat, lng, p.lat, p.lng) * 1000.0 <= STOP_PLACE_M]
    return min(rows, key=lambda p: km(lat, lng, p.lat, p.lng)) if rows else None


async def _facts(s: AsyncSession, ids: list[int]) -> dict[int, list[Fact]]:
    out: dict[int, list[Fact]] = {}
    if ids:
        for f in (await s.execute(select(Fact).where(Fact.place_id.in_(ids), Fact.status == "active",
                                                     Fact.topic == "hours"))).scalars():
            out.setdefault(f.place_id, []).append(f)
    return out


def _bad_zone(lat: float, lng: float, zones: list[Zone], now: datetime) -> Optional[Zone]:
    """An avoid or danger zone over the point at some time today."""
    for z in zones:
        if km(lat, lng, z.center_lat, z.center_lng) * 1000.0 > z.radius_m + 150:
            continue
        peak, _ = _peak(z, now, hours=10)
        if LEVEL_RANK[peak] >= LEVEL_RANK["avoid"]:
            return z
    return None


async def alternative(s: AsyncSession, p: Place, day: date, zones: list[Zone], now: datetime,
                      rain: bool = False, taste: Optional[Taste] = None) -> Optional[Place]:
    """An open place of the same kind first, else the most visited (or what suits their [taste]), within 6 km in the same city, indoors
    when it rains and outside avoid and danger zones."""
    d = ALT_KM / 111.0
    cands = (await s.execute(select(Place).where(
        Place.city_id == p.city_id, Place.id != p.id, Place.status == "active",
        Place.category.notin_(SERVICE), Place.lat.between(p.lat - d, p.lat + d),
        Place.lng.between(p.lng - d * 1.1, p.lng + d * 1.1)).order_by(Place.popularity.desc())
        .limit(40))).scalars().all()
    alt_facts = await _facts(s, [c.id for c in cands])
    suits = await likes.fits(s, taste, cands)
    cands = [c for c in cands if c.id not in suits or not suits[c.id].never]
    cands.sort(key=lambda c: (c.category != p.category, -(c.popularity or 0) - 0.5 * (suits[c.id].score if c.id in suits else 0)))
    for c in cands:
        if km(p.lat, p.lng, c.lat, c.lng) > ALT_KM or closed_today(c, alt_facts.get(c.id, []), day):
            continue
        if rain and c.category not in INDOOR:
            continue
        if _bad_zone(c.lat, c.lng, zones, now):
            continue
        return c
    return None


async def plan_b(s: AsyncSession, stops: list[dict], zones: list[Zone], wx: Optional[dict],
                 now: datetime, taste: Optional[Taste] = None) -> list[dict]:
    """Today's trip places hit by a closure, rain or a zone, each with an alternative nearby when there is one."""
    today = now.astimezone(IST).date()
    rain = wx.get("rain_at") is not None if wx else False
    out = []
    for st in stops:
        p = await _place_at(s, st["lat"], st["lng"])
        if p is None:
            continue
        facts = (await _facts(s, [p.id])).get(p.id, [])
        reason = closed_today(p, facts, today)
        z = None if reason else _bad_zone(p.lat, p.lng, zones, now)
        if z is not None:
            reason = f"{LEVEL_LABEL[_peak(z, now, hours=10)[0]]}: {z.title}"
        if not reason and rain and p.category in OUTDOOR:
            reason = wx["title"]
        if not reason:
            continue
        alt = await alternative(s, p, today, zones, now, rain=rain, taste=taste)
        if alt:
            dist = km(p.lat, p.lng, alt.lat, alt.lng)
            out.append({"kind": "plan_b", "icon": "alt_route", "title": f"Plan B for {p.name}",
                        "line": f"{reason}. Try {alt.name}, {dist:.1f} km away",
                        "route": f"/guides/{alt.city_id}/places/{alt.id}", "rank": 0.6,
                        "place": p.name, "reason": reason, "alternative": alt.name})
        else:
            out.append({"kind": "plan_b", "icon": "event_busy", "title": f"{p.name}: {reason.lower()}"
                        if reason.startswith("Closed") else f"{p.name}: check before you go",
                        "line": reason if not reason.startswith("Closed") else "Pick another stop for today",
                        "route": f"/guides/{p.city_id}/places/{p.id}", "rank": 0.5,
                        "place": p.name, "reason": reason})
    return out


async def city_at(s: AsyncSession, lat: float, lng: float) -> Optional[City]:
    from .fences import _in_city
    cities = (await s.execute(select(City).where(
        City.lat.between(lat - 0.5, lat + 0.5), City.lng.between(lng - 0.5, lng + 0.5)))).scalars().all()
    inside = [c for c in cities if _in_city(c, lat, lng)]
    return min(inside, key=lambda c: km(lat, lng, c.lat, c.lng)) if inside else None


# -------------------------------------------------------------------------------------------------- items

async def items(s: AsyncSession, uid: str, lat: Optional[float], lng: Optional[float],
                now: Optional[datetime] = None, weather: bool = True) -> dict:
    """The few things worth the traveller's attention now, most important first."""
    from .chat import live

    now = now or datetime.now(timezone.utc)
    w = dict(await _watch(uid) or {})
    if lat is not None and lng is not None:
        w.update(lat=round(lat, 3), lng=round(lng, 3), pos_at=now.isoformat())
    stops = _today_stops(w, now)
    here = (w.get("lat"), w.get("lng")) if w.get("lat") is not None else None
    points = ([(here[0], here[1], 5.0)] if here else []) + [(st["lat"], st["lng"], 2.0) for st in stops]
    zones = await _zones_near(s, points, now) if points else []

    out: list[dict] = []
    scored = [(score(z, w, now), z) for z in zones]
    scored = [(sc, z) for sc, z in scored if sc and sc["relevance"] >= 0.12]
    scored.sort(key=lambda x: -x[0]["relevance"])
    out += [_zone_item(z, sc, now) for sc, z in scored[:1]]

    wx_raw, wx = None, None
    at = here or ((stops[0]["lat"], stops[0]["lng"]) if stops else None)
    if weather and at:
        try:
            wx_raw = await live.weather(at[0], at[1], hours=12)
        except Exception as exc:  # noqa: BLE001 - the rest stands without it
            logger.info("now: weather %s", exc)
        wx = weather_item(wx_raw, now)
        if wx:
            out.append(wx)
    out += await plan_b(s, stops, zones, wx, now, await likes.of(s, uid) if stops else None)

    out.sort(key=lambda x: -x["rank"])
    seen, items_ = set(), []
    for it in out:
        if it["title"] in seen:
            continue
        seen.add(it["title"])
        items_.append({k: v for k, v in it.items() if k not in ("rank", "rain_at")})
    temps = [h["temp_c"] for h in (wx_raw or {}).get("hours") or [] if h.get("temp_c") is not None]
    return {"items": items_[:MAX_ITEMS],
            "weather": {"now": wx_raw["now"], "min_c": min(temps) if temps else None,
                        "max_c": max(temps) if temps else None} if wx_raw else None,
            "stops_today": [st.get("name") for st in stops if st.get("name")],
            "zones_nearby": len(scored), "generated_at": now.isoformat()}


# ------------------------------------------------------------------------------------------- morning brief

BRIEF_FROM, BRIEF_TO = (7, 15), (9, 30)


def brief_text(city: Optional[str], data: dict) -> tuple[str, str]:
    title = f"Today in {city}" if city else "Your day"
    parts = []
    wx = data.get("weather")
    if wx and wx.get("min_c") is not None and wx.get("max_c") is not None:
        parts.append(f"{round(wx['min_c'])}° to {round(wx['max_c'])}°")
    for it in data["items"]:
        if it["kind"] == "weather":
            parts.append(it["title"].lower() if parts else it["title"])
    stops = data.get("stops_today") or []
    if stops:
        parts.append(f"{len(stops)} stop{'s' if len(stops) > 1 else ''} planned")
    for it in data["items"]:
        if it["kind"] == "plan_b":
            parts.append(f"Plan B for {it['place']}" if it.get("alternative") else f"{it['place']}: check first")
    n = data.get("zones_nearby") or 0
    if n:
        parts.append(f"{n} area{'s' if n > 1 else ''} to avoid")
    body = " · ".join(parts)
    return title, (body[:220] if body else "")


async def morning() -> dict:
    """Beat: between 7:15 and 9:30 in India, one brief a day for each traveller with a trip or a recent position
    who has not turned it off; only when there is something to say."""
    import asyncio

    from . import db
    from .alerts import GEO_KEY, TRIP_KEY, _fcm_token
    from .common import cache

    now = datetime.now(timezone.utc)
    t = now.astimezone(IST)
    if not (BRIEF_FROM <= (t.hour, t.minute) <= BRIEF_TO):
        return {"outside_hours": True}
    r = cache.redis()
    uids = set(await r.zrangebyscore(TRIP_KEY, now.timestamp(), "+inf")) | set(await r.zrange(GEO_KEY, 0, -1))
    stats = {"candidates": len(uids), "sent": 0, "skipped": 0}
    day = t.strftime("%Y%m%d")
    from server.notifications import send_push_notification
    for uid in uids:
        uid = uid.decode() if isinstance(uid, bytes) else uid
        w = await _watch(uid)
        if not w or w.get("brief") is False:
            stats["skipped"] += 1
            continue
        if not await r.set(f"intel:brief:{uid}:{day}", "1", nx=True, ex=2 * 86400):
            continue
        try:
            async with db.session() as s:
                data = await items(s, uid, None, None, now)
                stops = _today_stops(w, now)
                at = (w.get("lat"), w.get("lng")) if w.get("lat") is not None else \
                    ((stops[0]["lat"], stops[0]["lng"]) if stops else None)
                city = await city_at(s, *at) if at else None
            # A swap question about a closed stop went out already: the brief does not repeat it as Plan B.
            from .decide import asked_about
            iso = t.date().isoformat()
            data["items"] = [it for it in data["items"] if not (
                it.get("kind") == "plan_b" and it.get("place") and await asked_about(uid, iso, it["place"]))]
            if not data["items"] and not data["stops_today"]:
                stats["skipped"] += 1
                continue
            title, body = brief_text(city.name if city else None, data)
            if not body:
                stats["skipped"] += 1
                continue
            token = await asyncio.to_thread(_fcm_token, uid)
            if token and await asyncio.to_thread(send_push_notification, token, title, body,
                                                 {"type": "daily_brief", "route": "/home"}, None, "daily-brief"):
                stats["sent"] += 1
        except Exception as exc:  # noqa: BLE001 - one traveller's brief never stops the others
            logger.info("brief %s: %s", uid, exc)
    return stats
