"""Several trips in one plan. The plan itself stays one: what is on now and all that is to come, as the chat, the alerts and older apps
read it. Here it is cut into trips each time somebody asks; only a trip that is over leaves it (store.py).

A new trip begins after more than two days without anything, unless they are still where the last ticket took them, or when they leave home
again after having come back."""
from __future__ import annotations

import hashlib
import re
from collections import Counter
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Optional

from ..cities import km
from .plan import _LONGEST, Item, Plan, Spot, arrives, at, day_of, has_time, sort_key

GAP_DAYS = 2                                                             # more than so many days without anything
AWAY_DAYS = 30                                                           # so long somebody may be away between two tickets
CLOSES = timedelta(hours=12)                                             # after its last thing a trip is put away
SAME_TOWN_KM = 35.0                                                      # its airport and its station are still the same town
_STOP = re.compile(r"\s+(?:junction|jn|city|central|terminus|railway station|station|airport|bus stand)\b.*$", re.I)


@dataclass
class Trip:
    items: list[Item] = field(default_factory=list)
    id: str = ""
    title: Optional[str] = None                                          # as they named it

    @property
    def dated(self) -> list[Item]:
        return [it for it in self.items if day_of(it.start) or day_of(it.end)]

    @property
    def start(self) -> Optional[date]:
        return min((day_of(it.start) or day_of(it.end) for it in self.dated), default=None)

    @property
    def end(self) -> Optional[date]:
        return max((t.date() for t in map(ends, self.dated) if t), default=None)

    def closes(self) -> Optional[datetime]:
        """When it is put away; never while nothing on it has a day."""
        last = max((t for t in map(ends, self.dated) if t), default=None)
        return last + CLOSES if last else None

    def state(self, now: datetime) -> str:
        """open (no day yet) | coming | now | over"""
        if self.start is None:
            return "open"
        return "coming" if self.start > now.date() else ("over" if now >= self.closes() else "now")


def ends(it: Item) -> Optional[datetime]:
    """When it is over, by the plan."""
    if it.end:
        return at(it.end) if has_time(it.end) else at(it.end, 0) + timedelta(hours=23, minutes=59)
    if not it.start:
        return None
    if has_time(it.start) and it.kind != "stay":
        return (it.kind == "travel" and arrives(it)) or at(it.start) + timedelta(hours=_LONGEST.get(it.mode or "", 4) if it.kind == "travel" else 2)
    return at(it.start[:10], 0) + timedelta(hours=23, minutes=59)


def _town(sp: Optional[Spot]) -> str:
    return re.sub(r"\W", "", _STOP.sub("", sp.city or sp.name)).lower() if sp else ""


def same_town(a: Optional[Spot], b: Optional[Spot]) -> bool:
    if a is None or b is None:
        return False
    if None not in (a.lat, a.lng, b.lat, b.lng):
        return km(a.lat, a.lng, b.lat, b.lng) <= SAME_TOWN_KM
    return bool(_town(a)) and _town(a) == _town(b)


def _home(items: list[Item]) -> Optional[Spot]:
    """Where they set out from, when nothing they see and no bed is there: nobody books a hotel at home."""
    first = items[0] if items else None
    if first is None or first.kind != "travel" or first.origin is None:
        return None
    return None if any(it.kind != "travel" and same_town(it.place, first.origin) for it in items) else first.origin


def _runs(items: list[Item]) -> list[list[Item]]:
    """Cut where nothing is planned for too long. With only a ticket there and one back they are away all the while."""
    out: list[list[Item]] = []
    until: Optional[date] = None
    away: Optional[Spot] = None                                          # where the last ticket took them, unless that is home
    for it in items:
        gap = ((day_of(it.start) or day_of(it.end)) - until).days if until else 0
        if until is None or gap > (AWAY_DAYS if same_town(away, it.origin if it.kind == "travel" else it.place) else GAP_DAYS):
            out.append([])
            until = away = None
        out[-1].append(it)
        if it.kind == "travel":
            set_out = next(o.origin for o in out[-1] if o.kind == "travel")
            away = None if same_town(it.to, set_out) else it.to
        last = ends(it).date()
        until = max(until or last, last)
    return out


def _homes(run: list[Item]) -> list[list[Item]]:
    """Cut where they set out from home once more."""
    home, back, out = _home(run), False, [[]]
    for it in run:
        if home is not None and it.kind == "travel":
            if back and same_town(it.origin, home):
                out.append([])
            back = same_town(it.to, home)
        out[-1].append(it)
    return out


def split(plan: Plan, now: datetime) -> list[Trip]:
    """Its trips in order, every item in exactly one. What has no day goes with the trip to its town, else with the one that is on, else
    with the next one."""
    live = sorted((it for it in plan.items if (day_of(it.start) or day_of(it.end)) and it.status != "cancelled"), key=sort_key)
    trips = [Trip(items=part) for run in _runs(live) for part in _homes(run)]
    here = next((t for t in trips if t.state(now) == "now"), None) or next((t for t in trips if t.state(now) == "coming"), None) or (trips[-1] if trips else None)
    for it in plan.items:
        day = day_of(it.start) or day_of(it.end)
        if day and it.status != "cancelled":
            continue
        dated = [t for t in trips if t.start]
        if day and dated:                                                # a cancelled ticket stays where it was
            to = min(dated, key=lambda t: 0 if t.start <= day <= t.end else min(abs((t.start - day).days), abs((t.end - day).days)))
        else:
            near = [t for t in trips if any(same_town(o.spot(), it.spot()) for o in t.items)]
            to = near[0] if len(near) == 1 else here
        if to is None:
            to = here = Trip()
            trips.append(to)
        to.items.append(it)
    return _named(plan, trips)


def _named(plan: Plan, trips: list[Trip]) -> list[Trip]:
    """Every trip has the id most of its items carry, so a name stays with it whatever is added, moved or taken away."""
    votes = sorted(((n, -i, tid) for i, t in enumerate(trips) for tid, n in Counter(it.trip for it in t.items if it.trip).items()), reverse=True)
    taken: set[str] = set()
    for _, i, tid in votes:
        if not trips[-i].id and tid not in taken:
            trips[-i].id = tid
            taken.add(tid)
    for t in trips:
        seed = min(t.items, key=lambda it: (sort_key(it), it.id)).id
        while not t.id:
            new, seed = "tr_" + hashlib.sha1(seed.encode()).hexdigest()[:12], seed + "+"
            if new not in taken:
                t.id = new
                taken.add(new)
        t.title = plan.names.get(t.id)
        t.items.sort(key=sort_key)
    return trips


def label(plan: Plan, now: datetime) -> Plan:
    """Writes down which trip each item belongs to, before the plan is kept."""
    trips = split(plan, now)
    for t in trips:
        for it in t.items:
            it.trip = t.id
    plan.names = {t.id: t.title for t in trips if t.title}
    return plan


def called(t: Trip) -> str:
    """Its name: theirs, else its towns, those with most nights first."""
    if t.title:
        return t.title
    home, nights, names = _home(t.items), Counter(), {}
    heads = any(it.town for it in t.items)                               # the towns they named, not every place a bus stops
    for it in t.items:
        sp = it.spot()
        if sp is None or it.status == "cancelled" or same_town(sp, home) or heads and not it.town:
            continue
        name = sp.city or (_STOP.sub("", sp.name) if it.kind == "travel" else None)
        if not name:
            continue
        key = re.sub(r"\W", "", name).lower()
        names.setdefault(key, name)
        a, b = day_of(it.start), day_of(it.end)
        nights[key] += max(1, (b - a).days) * 3 if (it.kind == "stay" or it.town) and a and b else 1
    top = [names[k] for k, _ in nights.most_common()]
    if not top:
        return f"Trip in {t.start:%B}" if t.start else "Your trip"
    if len(top) < 3:
        return " and ".join(top)
    # A name, not a count: it must not change with every place that comes in, and it has to fit into the bar.
    return f"{top[0]}, {top[1]} and more"


def line(t: Trip, now: datetime, state: Optional[str] = None) -> dict:
    """One trip as the phone lists it."""
    visits = [it for it in t.items if it.sight]
    return {"id": t.id, "title": called(t), "named": bool(t.title), "state": state or t.state(now),
            "from": t.start.isoformat() if t.start else None, "to": t.end.isoformat() if t.end else None,
            "days": (t.end - t.start).days + 1 if t.start else 0, "items": [it.id for it in t.items], "visits": len(visits),
            "done": sum(it.state == "done" for it in visits), "skipped": sum(it.state in ("skipped", "missed") for it in visits)}


def over(plan: Plan, now: datetime) -> list[Trip]:
    """What can be put away. What has no day and is not done stays on the plan, unless it was in a town of that trip."""
    return [whole(t) for t in split(plan, now) if t.state(now) == "over"]


def whole(t: Trip) -> Trip:
    """The trip without what only waited on it for a day."""
    return Trip(items=[it for it in t.items if _belongs(it, t)], id=t.id, title=t.title)


def _belongs(it: Item, t: Trip) -> bool:
    return bool(day_of(it.start) or day_of(it.end) or it.state) or any(o is not it and same_town(o.spot(), it.spot()) for o in t.dated)
