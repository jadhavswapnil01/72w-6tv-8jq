"""Suggestions for a trip plan: what to sort out and what to know, item by item.

Checks are worked out from the plan and the data (no model): clashes, connections too tight for the distance and
the way of travel, nights without a stay, arrivals at night, waitlisted tickets, places closed that weekday (with
a Plan B), risk zones on the next days, places not found on the map. Tips come from the city guide's facts (rules
for own vehicles, getting around after dark, scams at stations, a sight's best time): a model picks and words them,
and each one must cite the facts it rests on, so a tip never comes from the model's memory.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import re
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from pydantic import BaseModel, Field
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km
from ..common import cache
from ..models import City, Fact, Place
from ..rail.rules import chart_times
from .plan import (MODES, OWN, SPEED, Item, Plan, arrives, at, day_of, gap_hours, has_time, when_text)
from .split import ends, split
from .towns import open_nights, sleeps

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
EARLY_MIN = {"flight": 90, "train": 25, "bus": 15}
VEHICLE_WORDS = ("e-pass", "epass", "permit", "parking", "ghat", "hairpin", "toll", "check post", "checkpost",
                 "entry fee", "green tax", "fuel", "petrol", "vehicle", "self-drive", "self drive", "two-wheeler",
                 "bike")
TIP_TOPICS = ("getting_around", "getting_there", "safety", "scams", "transport", "practical", "weather", "health")


def _sug(item: str, kind: str, icon: str, title: str, line: str = "", level: str = "info",
         action: Optional[dict] = None, facts: Optional[list[int]] = None) -> dict:
    return {"item": item, "kind": kind, "icon": icon, "title": title[:70], "line": line[:160], "level": level,
            **({"action": action} if action else {}), **({"facts": facts} if facts else {})}


def _hm(hours: float) -> str:
    m = max(5, int(round(hours * 60 / 5.0)) * 5)
    return f"{m // 60} h {m % 60} min" if m >= 60 and m % 60 else (f"{m // 60} h" if m >= 60 else f"{m} min")


def _clock(v: str) -> str:
    t = at(v)
    return t.strftime("%I:%M %p").lstrip("0").lower() if t else ""


# ------------------------------------------------------------------------------------------------- checks

def _on_the_way(items: list[Item]) -> tuple[list[dict], set[str]]:
    """What is planned while they sit in a train or a bus. Several things of one journey are one matter; also where the ticket does not say
    when it arrives. Returns the rows and which journeys they are about."""
    out, told = [], set()
    for leg in items:
        if leg.kind != "travel" or leg.status == "cancelled" or not has_time(leg.start) or (there := arrives(leg)) is None:
            continue
        a, b = at(leg.start), there - timedelta(minutes=0 if has_time(leg.end) else 30)
        hit = [it for it in items if it.sight and not it.state and it.status != "cancelled" and has_time(it.start) and a < at(it.start) < b]
        if not hit or len(hit) == 1 and has_time(leg.end) and has_time(hit[0].end):
            continue
        told.add(leg.id)
        till = f"{_clock_at(there) if has_time(leg.end) else 'about ' + _clock_at(_half(there))}{f' on {there:%a} {there.day} {there:%b}' if there.date() != a.date() else ''}"
        what = hit[0].label() if len(hit) == 1 else f"{len(hit)} places"
        out.append(_sug(leg.id, "clash", "event_busy", f"{what} while you are on the {MODES[leg.mode or 'other'][0].lower()}",
                        f"{leg.label()} arrives {till}", "warn",
                        {"kind": "ask", "text": f"On {a:%a} {a.day} {a:%b} I am on the way until {till} ({leg.label()}). Move what is planned meanwhile "
                                                "to a time when I am there, or take it out"}))
    return out, told


def _clashes(items: list[Item]) -> list[dict]:
    out, told = _on_the_way(items)
    timed = [it for it in items if has_time(it.start) and has_time(it.end)]
    for i, a in enumerate(timed):
        for b in timed[i + 1:]:
            if a.kind == "stay" or b.kind == "stay" or a.id in told or b.id in told:
                continue
            if at(a.start) < at(b.end) and at(b.start) < at(a.end):
                late = b if at(b.start) >= at(a.start) else a
                other = a if late is b else b
                out.append(_sug(late.id, "clash", "event_busy", f"Clashes with {other.label()}",
                                f"{when_text(other.start)} to {_clock(other.end)}", "warn",
                                {"kind": "edit", "item": late.id}))
    return out


def _connections(items: list[Item]) -> list[dict]:
    """Between one thing and the next: is there time to get from here to there, the way the traveller goes?"""
    out = []
    seq = [it for it in items if it.kind != "stay" and not it.town]
    for a, b in zip(seq, seq[1:]):
        end_a = a.end if a.kind != "travel" else a.end
        start_b = b.start
        here = (a.to if a.kind == "travel" else a.place)
        there = (b.origin if b.kind == "travel" else b.place)
        h = gap_hours(end_a, start_b)
        if h is None or here is None or there is None or None in (here.lat, there.lat):
            continue
        if day_of(end_a) != day_of(start_b) and h > 10:
            continue
        dist = km(here.lat, here.lng, there.lat, there.lng) * 1.35
        mode = b.mode if b.kind == "travel" and b.mode in OWN else "cab"
        need = dist / SPEED.get(mode, 30) + (EARLY_MIN.get(b.mode or "", 0) / 60.0 if b.kind == "travel" else 0)
        if dist < 0.8:
            need = max(need, 0.1)
        if h < 0:
            continue                       # a clash, reported above
        if need > h + 0.05:
            early = EARLY_MIN.get(b.mode or "", 0) if b.kind == "travel" else 0
            line = f"About {_hm(need)} needed for {dist:.0f} km" + (f" (be there {early} min early)" if early else "")
            out.append(_sug(b.id, "tight", "schedule", f"Tight: {_hm(max(h, 0))} after {a.label()}",
                            line + f", you have {_hm(max(h, 0))}", "warn", {"kind": "edit", "item": b.id}))
        elif b.kind == "travel" and b.mode == "flight" and h < need + 0.75:
            out.append(_sug(b.id, "tip", "flight", f"Leave for the airport by {_clock_at(at(start_b) - timedelta(hours=need))}",
                            f"{dist:.0f} km to the airport and 90 min before the flight"))
    return out


def _half(t: datetime) -> datetime:
    """To the half hour: what is only reckoned is not said to the minute."""
    return t.replace(minute=0) + timedelta(minutes=30 * round(t.minute / 30))


def _clock_at(t: datetime) -> str:
    return t.strftime("%I:%M %p").lstrip("0").lower()


def _nights(items: list[Item], since: Optional[date] = None) -> list[dict]:
    """Nights in the middle of the trip with no stay and not spent on the way. [since]: from this night on; nobody books last week's bed."""
    if not any(it.kind != "travel" for it in items):
        return []
    gaps = [(night, *where) for night in open_nights(items) if (since is None or night >= since) and (where := sleeps(items, night))]
    out, i = [], 0
    while i < len(gaps):
        j = i
        while j + 1 < len(gaps) and gaps[j + 1][1] == gaps[i][1] and gaps[j + 1][0] == gaps[j][0] + timedelta(days=1):
            j += 1
        first, last, city = gaps[i][0], gaps[j][0], gaps[i][1]
        span = f"{first.day} {first:%b}" if first == last else f"{first.day}–{last.day} {last:%b}" if first.month == last.month else \
            f"{first.day} {first:%b} – {last.day} {last:%b}"
        out.append(_sug(gaps[i][2] or "trip", "gap", "hotel", f"No stay booked in {city}",
                        f"Night{'s' if j > i else ''} of {span}", "warn",
                        {"kind": "add_stay", "city": city, "start": first.isoformat(),
                         "end": (last + timedelta(days=1)).isoformat()}))
        i = j + 1
    return out


def _backwards(items: list[Item]) -> list[dict]:
    """A journey that ends before it begins: a slip of the date nearly always."""
    return [_sug(it.id, "clash", "event_busy", "Arrives before it leaves", f"Leaves {when_text(it.start)}, arrives {when_text(it.end)}", "warn",
                 {"kind": "edit", "item": it.id})
            for it in items if it.kind == "travel" and it.start and it.end
            and (at(it.end) < at(it.start) if has_time(it.start) and has_time(it.end) else day_of(it.end) < day_of(it.start))]


def _night_arrivals(items: list[Item]) -> list[dict]:
    out = []
    for it in items:
        if it.kind != "travel" or not has_time(it.end):
            continue
        t = at(it.end)
        if t.hour >= 22 or t.hour < 5:
            where = it.to.name if it.to else "there"
            out.append(_sug(it.id, "night", "nights_stay", f"Arriving {_clock(it.end)} at {where}",
                            "Take the prepaid or app cab, not touts; share your live location on the way", "warn"))
    return out


def _tickets(items: list[Item]) -> list[dict]:
    out = []
    for it in items:
        if it.kind != "travel":
            continue
        if it.status in ("waitlist", "rac"):
            word = "waitlisted" if it.status == "waitlist" else "RAC (a shared berth)"
            chart = chart_times(at(it.start)).first if it.mode == "train" and has_time(it.start) else None
            out.append(_sug(it.id, "ticket", "confirmation_number", f"Ticket is {word}",
                            f"The chart is made {chart:%a} by {_clock(chart.isoformat())}. Check it then, and keep a backup" if chart
                            else "Check it the day before, and keep a backup",
                            "warn", {"kind": "rail", "item": it.id} if it.mode == "train" else None))
        elif it.status == "cancelled":
            out.append(_sug(it.id, "ticket", "event_busy", "This ticket is cancelled", "Remove it or book again",
                            "warn", {"kind": "edit", "item": it.id}))
    return out


def _unplaced(items: list[Item]) -> list[dict]:
    out = []
    for it in items:
        for sp in (it.origin, it.to, it.place):
            if sp is not None and sp.lat is None:
                out.append(_sug(it.id, "unplaced", "location_off", f"{sp.name} is not on the map",
                                "Pick it on the map so alerts and the guide can follow", "info",
                                {"kind": "edit", "item": it.id}))
                break
    return out


async def _closures(s: AsyncSession, items: list[Item], today: date) -> list[dict]:
    from .. import now as now_mod

    out = []
    for it in items:
        sp = it.place
        d = day_of(it.start)
        if it.kind != "visit" or sp is None or sp.place_id is None or d is None or d < today:
            continue
        p = await s.get(Place, sp.place_id)
        if p is None:
            continue
        facts = (await now_mod._facts(s, [p.id])).get(p.id, [])
        reason = now_mod.closed_today(p, facts, d)
        if not reason:
            continue
        alt = await now_mod.alternative(s, p, d, [], datetime.now(timezone.utc))
        out.append(_sug(it.id, "plan_b", "alt_route" if alt else "event_busy", f"{reason}: {p.name}",
                        f"Try {alt.name}, {km(p.lat, p.lng, alt.lat, alt.lng):.1f} km away" if alt
                        else "Move it to another day", "warn",
                        {"kind": "swap", "item": it.id, "place_id": alt.id, "city_id": alt.city_id, "name": alt.name,
                         "lat": alt.lat, "lng": alt.lng} if alt else {"kind": "edit", "item": it.id}))
    return out


async def _zones(s: AsyncSession, items: list[Item], now: datetime) -> list[dict]:
    from .. import now as now_mod
    from ..alerts import LEVEL_LABEL, _peak

    out = []
    soon = now + timedelta(days=3)
    for it in items:
        sp = it.spot()
        t = at(it.start or it.end, 12)
        if sp is None or sp.lat is None or t is None:
            continue
        when = t.replace(tzinfo=IST)
        if not (now - timedelta(hours=6) <= when <= soon):
            continue
        zones = await now_mod._zones_near(s, [(sp.lat, sp.lng, 1.0)], now)
        z = now_mod._bad_zone(sp.lat, sp.lng, zones, when)
        if z is not None:
            out.append(_sug(it.id, "zone", "warning", f"{LEVEL_LABEL[_peak(z, when, hours=10)[0]]}: {z.title}",
                            f"Near {sp.name}", "warn", {"kind": "zone", "zone_id": z.id}))
    return out


def _wall(now: Optional[datetime] = None) -> datetime:
    return (now or datetime.now(timezone.utc)).astimezone(IST).replace(tzinfo=None)


def _behind(plan: Plan, now: datetime) -> set[str]:
    """What is over: no hint helps there any more."""
    return {it.id for it in plan.items if (t := ends(it)) and t <= now}


def _living(plan: Plan, now: datetime) -> Plan:
    """Without the trips that are over. Of the one they are on all stays, so what was said about it stays too."""
    return Plan(items=[it for t in split(plan, now) if t.state(now) != "over" for it in t.items])


async def checks(s: AsyncSession, plan: Plan, now: Optional[datetime] = None) -> list[dict]:
    now = now or datetime.now(timezone.utc)
    wall = _wall(now)
    behind = _behind(plan, wall)
    items = [it for it in plan.items if it.id not in behind]
    out = _backwards(plan.items) + _clashes(items) + _night_arrivals(items) + _tickets(items) + _unplaced(items)
    for t in split(plan, wall):                                                   # between two trips they are at home
        out += [x for x in _connections(t.items) if x["item"] not in behind]
        out += _nights(t.items, (wall - timedelta(hours=4)).date())
    try:
        out += await _closures(s, items, now.astimezone(IST).date())
        out += await _zones(s, items, now)
    except Exception as exc:  # noqa: BLE001 - the plan's own checks stand without the data ones
        logger.info("trip checks: %s", exc)
        await s.rollback()
    seen, uniq = set(), []
    for x in out:
        k = (x["item"], x["kind"], x["title"])
        if k not in seen:
            seen.add(k)
            uniq.append(x)
    return uniq


# ---------------------------------------------------------------------------------------------- guide tips

class Tip(BaseModel):
    item: str = Field(..., description="the item id, or 'trip' for the whole trip")
    icon: str = Field("lightbulb", max_length=30)
    title: str = Field(..., max_length=70)
    line: str = Field("", max_length=160)
    fact_ids: list[int] = Field(default_factory=list)


class TipsOut(BaseModel):
    tips: list[Tip] = Field(default_factory=list, max_length=16)


TIPS_SYSTEM = """You help an Indian traveller with their trip plan. From the facts given (each with an id), choose
the few that change what this traveller should do for a specific item of their plan, and write each as a tip:
- a title of at most 8 words that says what to do ("Get the Nilgiris e-pass before you drive up"),
- one line of at most 20 words with the detail (numbers, times, where), no greetings, no filler,
- the item id it belongs to (or "trip" for the whole trip), an icon name, and the ids of the facts it rests on.
Prefer: rules and permits for their own vehicle, how to get from the station or airport at their arrival time,
scams at their arrival point, a sight's best time or closing day, tickets to book ahead. The trip has dates: a fair,
a festival, a season or a rule of other months is no tip. Skip what the checks already say and anything generic. At most 2 tips per item and 10 in all. Only use the facts given.
Icons: directions_car, two_wheeler, train, flight, directions_bus, local_taxi, confirmation_number, schedule,
payments, warning, gpp_maybe, nights_stay, landscape, museum, temple_hindu, checkroom, lightbulb."""


async def _city_ids(s: AsyncSession, plan: Plan) -> list[int]:
    ids: list[int] = []
    for it in plan.items:
        for sp in (it.to, it.place):
            if sp and sp.city_id and sp.city_id not in ids:
                ids.append(sp.city_id)
    if not ids:
        from .places import city_named
        for it in plan.items:
            sp = it.spot()
            c = await city_named(s, sp.city) if sp else None
            if c and c.id not in ids:
                ids.append(c.id)
    return ids[:5]


async def _tip_facts(s: AsyncSession, plan: Plan) -> list[Fact]:
    ids = await _city_ids(s, plan)
    if not ids:
        return []
    cities = (await s.execute(select(City).where(City.id.in_(ids), City.kb_version > 0))).scalars().all()
    ready = [c.id for c in cities]
    if not ready:
        return []
    facts: list[Fact] = []
    own = any(it.kind == "travel" and it.mode in OWN for it in plan.items)
    if own:
        cond = or_(*[Fact.text.ilike(f"%{w}%") for w in VEHICLE_WORDS])
        facts += (await s.execute(select(Fact).where(Fact.city_id.in_(ready), Fact.status == "active", cond)
                                  .order_by(Fact.confidence.desc()).limit(14))).scalars().all()
    facts += (await s.execute(select(Fact).where(Fact.city_id.in_(ready), Fact.status == "active",
                                                 Fact.place_id.is_(None), Fact.topic.in_(TIP_TOPICS))
                              .order_by(Fact.confidence.desc()).limit(40))).scalars().all()
    pids = [it.place.place_id for it in plan.items if it.kind == "visit" and it.place and it.place.place_id][:12]
    if pids:
        facts += (await s.execute(select(Fact).where(Fact.place_id.in_(pids), Fact.status == "active")
                                  .order_by(Fact.confidence.desc()).limit(36))).scalars().all()
    seen, out = set(), []
    for f in facts:
        if f.id not in seen:
            seen.add(f.id)
            out.append(f)
    return out[:80]


_MONTH = re.compile(r"\b(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may(?=\s*(?:\d|to\b|and\b|[-–,.]|$))|june?|july?|aug(?:ust)?|sept?(?:ember)?|"
                    r"oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b", re.I)
_MONTHS = ("jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec")


def _another_time(text: str, plan: Plan) -> bool:
    """It speaks of months in which this trip is not: a flower show in January is no help in December."""
    trip = {d.month for it in plan.items for d in (day_of(it.start), day_of(it.end)) if d}
    named = [(m, _MONTHS.index(m.group(1)[:3].lower()) + 1) for m in _MONTH.finditer(text)]
    if not trip or not named:
        return False
    told = {n for _, n in named}
    for (a, x), (b, y) in zip(named, named[1:]):
        if re.fullmatch(r"[\s\d]*(?:to|till|until|through|-|–)[\s\d]*", text[a.end():b.start()], re.I):
            told |= {(x - 1 + k) % 12 + 1 for k in range((y - x) % 12 + 1)}
    return not told & trip


_SAYS_NOTHING = re.compile(r"\b(?:during|within|in) (?:its |the |their )?(?:operating|opening|daily|visiting|working|open|business) hours\b", re.I)


async def tips(s: AsyncSession, plan: Plan, found: list[dict]) -> list[dict]:
    """Guide-backed tips per item (cached by plan and facts); empty without a guide or a model."""
    from ..llm import LLMError, run_json

    facts = await _tip_facts(s, plan)
    if not facts or not plan.items:
        return []
    from .plan import brief
    ids = {f.id for f in facts}
    items = {it.id for it in plan.items}
    lines = "\n".join(f"[{f.id}] ({f.topic}) {f.text[:260]}" for f in facts)
    said = "\n".join(f"- {x['item']}: {x['title']}" for x in found[:20]) or "(none)"
    modes = ", ".join(sorted({MODES.get(it.mode or 'other', MODES['other'])[0] for it in plan.items
                              if it.kind == "travel"})) or "not stated"
    prompt = (f"The plan (item ids in brackets):\n{brief(plan)}\n\nWays of travel: {modes}\n\n"
              f"Checks already shown:\n{said}\n\nFacts:\n{lines}")
    try:
        res = await run_json("trip_tips", prompt, TipsOut, system=TIPS_SYSTEM, priority="interactive",
                             cache_key_extra=sorted(ids))
    except LLMError as exc:
        logger.info("trip tips: %s", exc)
        return []
    out = []
    for t in res.data.tips:
        cited = [i for i in t.fact_ids if i in ids]
        if not cited or (t.item != "trip" and t.item not in items) or _another_time(f"{t.title}. {t.line}", plan) \
                or _SAYS_NOTHING.search(t.title) and not re.search(r"\d", t.title + t.line):
            continue
        out.append(_sug(t.item, "tip", t.icon if t.icon.replace("_", "").isalnum() else "lightbulb",
                        t.title.strip(), t.line.strip(), "info", facts=cited[:4]))
    return out[:12]


def plan_hash(plan: Plan) -> str:
    raw = json.dumps([it.model_dump(mode="json", by_alias=True, exclude={"notes", "price"}) for it in plan.items],
                     sort_keys=True, default=str)
    return hashlib.sha1(raw.encode()).hexdigest()[:20]


# What a traveller was told stays as they read it while that part of the trip is the same: a change on Tuesday words nothing anew that is about
# Friday, and the page does not jump. Only what is new in the plan is asked for.

KEPT_S = 4 * 86400


def _marks(plan: Plan) -> dict[str, str]:
    """What each part of the trip is about, so far as a tip may rest on it: the thing, its day, the way of travel; and the trip as a whole."""
    out = {it.id: "|".join(str(x or "") for x in (it.kind, it.mode, it.spot() and it.spot().name, it.spot() and it.spot().city, day_of(it.start)))
           for it in plan.items}
    days = [d for it in plan.items for d in (day_of(it.start), day_of(it.end)) if d]
    out["trip"] = "|".join([*sorted({it.spot().city for it in plan.items if it.spot() and it.spot().city}), *sorted({f"{d:%Y-%m}" for d in days})])
    return out


def _held(kept: Optional[dict], plan: Plan) -> tuple[list[dict], set[str]]:
    """The tips that still hold, and the parts of the trip ahead nothing has been looked up for yet."""
    now, before, behind = _marks(plan), (kept or {}).get("marks") or {}, _behind(plan, _wall())
    same = {k for k, v in now.items() if before.get(k) == v}
    return [t for t in (kept or {}).get("tips") or [] if t.get("item") in same - behind], set(now) - same - behind


async def ready_tips(plan: Plan, uid: Optional[str]) -> tuple[list[dict], bool]:
    """(the tips there are for [plan], whether that is all of them)."""
    plan = _living(plan, _wall())
    if not plan.items:
        return [], True
    hit = await cache.get_json(cache.key("triptips", plan_hash(plan)))
    if hit is not None:
        return hit, True
    kept = await cache.get_json(cache.key("triptips:kept", uid)) if uid else None
    held, new = _held(kept, plan)
    return held, bool(kept) and not new


async def forget_tips(uid: str) -> None:
    await cache.droppable().delete(cache.key("triptips:kept", uid))


async def make_tips(s: AsyncSession, plan: Plan, found: list[dict], uid: Optional[str]) -> list[dict]:
    """The tips for [plan]: what [uid] was told and still holds, and new ones for what is new."""
    plan = _living(plan, _wall())
    if not plan.items:
        return []
    kept = await cache.get_json(cache.key("triptips:kept", uid)) if uid else None
    held, new = _held(kept, plan)
    fresh = [t for t in await tips(s, plan, found) if t["item"] in new] if new else []
    out = (held + fresh)[:14]
    if uid and fresh:
        await cache.set_json(cache.key("triptips:kept", uid), {"marks": _marks(plan), "tips": out}, KEPT_S)
    # Nothing for what is new: no guide speaks of it, or no model had time. It is asked again in a while.
    await cache.set_json(cache.key("triptips", plan_hash(plan)), out, 86400 if fresh or out and not new else 1800)
    return out


async def advise(s: AsyncSession, plan: Plan, about: set[str], wait_s: float = 6.0) -> list[dict]:
    """The hints for a proposal: only what has to do with the things [about] and the days they are on; the rest of the trip was there before.
    Somebody looks at a bar meanwhile, so tips that take longer than [wait_s] are left for the Trip page."""
    days = {d for it in plan.items if it.id in about and not it.town for d in (day_of(it.start), day_of(it.end)) if d}
    near = [it for it in plan.items if it.id in about or not it.town and days & {day_of(it.start), day_of(it.end)}]
    ids = {it.id for it in near}

    def meant(x: dict) -> bool:
        do = x.get("action") or {}
        night = do.get("kind") == "add_stay" and any(do["start"] <= d.isoformat() < do["end"] for d in days)
        return night if do.get("kind") == "add_stay" else x["item"] in ids

    found = [x for x in await checks(s, plan) if meant(x)]

    async def look() -> list[dict]:
        from .. import db
        async with db.session() as own:
            return await make_tips(own, Plan(items=near), found, None)

    task = asyncio.create_task(look())
    done, _ = await asyncio.wait({task}, timeout=wait_s)
    if not done:
        task.cancel()
        return found
    try:
        return found + task.result()
    except Exception as exc:  # noqa: BLE001 - a proposal stands without them
        logger.info("trip tips: %s", type(exc).__name__)
        return found
