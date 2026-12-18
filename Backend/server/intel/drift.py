"""Plan drift: the day stops going the way the plan says, and Saarthi offers the fix (the traveller confirms).

Two signs, from the position the phone already sends for area alerts (rounded to about 500 m, at most every 15
minutes) and today's plan:

  running late  the next visit starts soon (or just started) and the traveller is still far away: move it and the
                rest of today's own visits later by the delay, rounded to 15 minutes. Booked items never move, and
                nothing is moved into a booked leg or past late evening.
  missed        a visit's time has passed, the phone was heard from during it, and never near the place: move it
                to the same time tomorrow when tomorrow is in the same area.

Each is one decision (intel/decide.py): a notification with Move / Keep and a card on Home. Nothing changes
without a Yes (the default is Keep); a change can be undone for a day.
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Optional

from .trips.plan import Item, Plan, at, day_of, has_time

LATE_FROM_MIN = 30            # only ask when the delay is at least this
SHIFT_CAP_MIN = 180
NEAR_KM = 1.2                 # "at the place" with the rounded position
FAR_KM = 2.0                  # closer than this they will make it
CITY_SPEED_KMH = 26.0
LAST_END = (22, 30)           # nothing is moved past this
SAME_AREA_KM = 40.0


def km(a: tuple[float, float], b: tuple[float, float]) -> float:
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(h)))


def _pt(it: Item) -> Optional[tuple[float, float]]:
    p = it.place
    return (p.lat, p.lng) if p and p.lat is not None and p.lng is not None else None


def _fmt(t: datetime) -> str:
    return t.strftime("%Y-%m-%dT%H:%M")


def clock(t: datetime) -> str:
    return t.strftime("%I:%M %p").lstrip("0").lower()


def timed_visits(plan: Plan, day: date) -> list[Item]:
    out = [it for it in plan.items if it.kind == "visit" and has_time(it.start) and day_of(it.start) == day
           and _pt(it) is not None]
    return sorted(out, key=lambda it: at(it.start))


def window(it: Item) -> tuple[datetime, datetime]:
    s = at(it.start)
    e = at(it.end) if has_time(it.end) else None
    return s, (e if e and e > s else s + timedelta(minutes=90))


@dataclass
class Late:
    item: Item
    minutes: int
    km: float
    edits: list[dict]


def running_late(plan: Plan, pos: tuple[float, float], now: datetime) -> Optional[Late]:
    """[now] is local wall time (naive, like the plan's times)."""
    today = timed_visits(plan, now.date())
    nxt = next((it for it in today if -20 <= (at(it.start) - now).total_seconds() / 60 <= 60), None)
    if nxt is None or nxt.locked:
        return None
    dist = km(pos, _pt(nxt)) * 1.3
    if dist < FAR_KM:
        return None
    eta = now + timedelta(minutes=dist / CITY_SPEED_KMH * 60 + 10)
    late = (eta - at(nxt.start)).total_seconds() / 60
    if late < LATE_FROM_MIN:
        return None
    shift = min(SHIFT_CAP_MIN, int(math.ceil(late / 15.0)) * 15)
    start0 = at(nxt.start)
    # Booked items later today stay where they are; nothing is moved into one of them.
    fixed = sorted(at(it.start) for it in plan.items
                   if it.locked and has_time(it.start) and day_of(it.start) == now.date() and at(it.start) > start0)
    stop_at = fixed[0] if fixed else None
    last_end = datetime.combine(now.date(), datetime.min.time()).replace(hour=LAST_END[0], minute=LAST_END[1])
    edits = []
    for it in today:
        s, e = window(it)
        if s < start0 or it.locked or (stop_at and s >= stop_at):
            continue
        ns, ne = s + timedelta(minutes=shift), e + timedelta(minutes=shift)
        if ne > last_end or (stop_at and ne > stop_at):
            return None
        edits.append({"id": it.id, "from": {"start": it.start, "end": it.end},
                      "to": {"start": _fmt(ns), "end": _fmt(ne) if has_time(it.end) else it.end}})
    if not edits:
        return None
    return Late(nxt, shift, round(dist / 1.3, 1), edits)


def missed(plan: Plan, item_id: str, now: datetime) -> Optional[dict]:
    """The edit that moves a missed visit to the same time tomorrow, when tomorrow is in the same area."""
    it = next((i for i in plan.items if i.id == item_id), None)
    if it is None or it.locked or not has_time(it.start) or _pt(it) is None:
        return None
    tomorrow = now.date() + timedelta(days=1)
    there = [i for i in plan.items if (day_of(i.start) == tomorrow) and (i.spot() and i.spot().lat is not None)]
    if not there:
        return None
    if min(km(_pt(it), (i.spot().lat, i.spot().lng)) for i in there) > SAME_AREA_KM:
        return None
    s, e = window(it)
    return {"id": it.id, "from": {"start": it.start, "end": it.end},
            "to": {"start": _fmt(s + timedelta(days=1)),
                   "end": _fmt(e + timedelta(days=1)) if has_time(it.end) else it.end}}


def retime(plan: Plan, edits: list[dict], back: bool = False) -> Optional[Plan]:
    """Applies (or reverts) time edits; None when any item changed meanwhile, so nothing is overwritten."""
    a, b = ("to", "from") if back else ("from", "to")
    by_id = {i.id: i for i in plan.items}
    for ed in edits:
        it = by_id.get(ed["id"])
        if it is None or it.start != ed[a]["start"] or it.end != ed[a]["end"]:
            return None
    for ed in edits:
        it = by_id[ed["id"]]
        it.start, it.end = ed[b]["start"], ed[b]["end"]
    return plan


# ------------------------------------------------------------------------------------------------ the check

CHECK_EVERY_S = 600
POS_FRESH_S = 25 * 60


async def check(uid: str, now_utc: datetime) -> int:
    """One look at a traveller's day (every 10 minutes at most): remembers where they were seen, then asks."""
    from . import decide
    from .alerts import IST, _watch
    from .common import cache
    from ..routers.trip_v2 import load_for

    r = cache.redis()
    if not await r.set(f"intel:drift:last:{uid}", "1", nx=True, ex=CHECK_EVERY_S - 30):
        return 0
    w = await _watch(uid)
    if not w or "lat" not in w or not w.get("pos_at"):
        return 0
    if (now_utc - datetime.fromisoformat(w["pos_at"])).total_seconds() > POS_FRESH_S:
        return 0
    plan = await load_for(uid)
    if plan is None:
        return 0
    local = now_utc.astimezone(IST).replace(tzinfo=None)
    day = local.date().isoformat()
    pos = (float(w["lat"]), float(w["lng"]))
    today = timed_visits(plan, local.date())
    if not today:
        return 0

    # Where they were seen during each visit's time (kept two days).
    seen_key, heard_key = f"intel:drift:seen:{uid}:{day}", f"intel:drift:heard:{uid}:{day}"
    for it in today:
        s, e = window(it)
        if s - timedelta(minutes=30) <= local <= e:
            await r.hincrby(heard_key, it.id, 1)
            if km(pos, _pt(it)) <= NEAR_KM:
                await r.sadd(seen_key, it.id)
    await r.expire(seen_key, 2 * 86400)
    await r.expire(heard_key, 2 * 86400)

    asked = 0
    late = running_late(plan, pos, local)
    if late is not None:
        start = at(late.item.start)
        deadline = max(now_utc + timedelta(minutes=20),
                       (start + timedelta(minutes=30)).replace(tzinfo=IST).astimezone(now_utc.tzinfo))
        rest = len(late.edits) - 1
        more = f" and {rest} more stop{'s' if rest != 1 else ''}" if rest else ""
        d = await decide.create(
            uid, "trip_retime", title=f"Running late for {late.item.place.name}?",
            line=f"About {late.km:g} km away, due at {clock(start)}. Move it{more} {late.minutes} min later",
            icon="schedule", yes="Move", no="Keep", default="no", deadline=deadline.timestamp(),
            action={"edits": late.edits, "what": f"Today moved {late.minutes} min later"},
            undo={"kind": "retime_back"}, once=f"late:{day}:{late.item.id}")
        asked += bool(d)

    seen = {x.decode() if isinstance(x, bytes) else x for x in await r.smembers(seen_key)}
    heard = {(k.decode() if isinstance(k, bytes) else k): int(v) for k, v in (await r.hgetall(heard_key)).items()}
    for it in today:
        s, e = window(it)
        gone = (local - e).total_seconds() / 60
        if not 20 <= gone <= 240 or it.id in seen or heard.get(it.id, 0) < 2:
            continue
        ed = missed(plan, it.id, local)
        if ed is None:
            continue
        deadline = now_utc + timedelta(hours=3)
        d = await decide.create(
            uid, "trip_retime", title=f"Missed {it.place.name} today?",
            line=f"Move it to tomorrow at {clock(s)}", icon="event_busy", yes="Move", no="Keep", default="no",
            deadline=deadline.timestamp(), action={"edits": [ed], "what": f"{it.place.name} moved to tomorrow"},
            undo={"kind": "retime_back"}, once=f"missed:{day}:{it.id}")
        asked += bool(d)
    return asked
