"""Where somebody is on a day of their trip and where they sleep.

The towns they named at sign-up are the headings of its days, not things to do, and their dates are only a first guess. What is booked says
more: a journey puts them where it ends until the next one begins, a stay keeps them there for its nights."""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date, datetime, time, timedelta, timezone
from typing import Iterable, Optional

from ..cities import km, norm
from .plan import OWN, Item, Plan, Spot, arrives, at, change, day_of, has_time

NEAR_KM = 20.0                                                          # a station so far out still belongs to the town
LOCAL = OWN | {"cab", "auto", "metro", "walk"}                           # a day out with these ends where it began
OUTING_KM = 80.0
SAME_KM = 40.0                                                          # an airport and the station of one city
_STATION = re.compile(r"\b(junction|jn|railway station|railway|station|stn|terminus|cantt|cantonment|halt|airport|international|domestic|"
                      r"bus stand|bus station|bus stop|ksr|smvt|new|old)\b\.?", re.I)


def stem(name: str) -> str:
    """"Hassan Junction" -> "Hassan"."""
    return re.sub(r"\s+", " ", _STATION.sub(" ", name)).strip(" ,-") or name.strip()


def called(sp: Optional[Spot]) -> Optional[str]:
    return (sp.city or stem(sp.name)) if sp else None


def town_of(sp: Optional[Spot], towns: Iterable[Item]) -> Optional[Item]:
    """Which of the trip's towns a place is in: by its name, else the nearest one."""
    if sp is None:
        return None
    towns, said = [t for t in towns if t.place], {norm(x) for x in (sp.city, stem(sp.name), sp.name) if x}
    named = next((t for t in towns if norm(t.place.name) in said or t.place.city and norm(t.place.city) in said), None)
    if named or sp.lat is None:
        return named
    near = [(km(sp.lat, sp.lng, t.place.lat, t.place.lng), i) for i, t in enumerate(towns) if t.place.lat is not None]
    return towns[min(near)[1]] if near and min(near)[0] <= NEAR_KM else None


def _on(it: Item) -> bool:
    return it.status != "cancelled" and it.state not in ("skipped", "missed")


def legs(items: list[Item]) -> list[Item]:
    return sorted((it for it in items if it.kind == "travel" and _on(it) and it.start), key=lambda i: at(i.start, 8))


@dataclass
class Time:
    """So long they are in one place."""
    spot: Spot
    since: Optional[datetime]
    until: Optional[datetime]


def _same(a: Optional[Spot], b: Optional[Spot]) -> bool:
    """They leave from where they came to; else a journey in between is not known yet."""
    if a is None or b is None:
        return True
    if None not in (a.lat, a.lng, b.lat, b.lng):
        return km(a.lat, a.lng, b.lat, b.lng) <= SAME_KM
    return norm(called(a) or "") == norm(called(b) or "")


def times(items: list[Item]) -> list[Time]:
    """Between the journeys, and in their beds. An end that nothing tells stays open."""
    out, all_, towns = [], legs(items), [it for it in items if it.town and it.start]
    if all_ and all_[0].origin:
        out.append(Time(all_[0].origin, None, at(all_[0].start, 8)))
    for a, b in zip(all_, [*all_[1:], None]):
        whole = b is None or _same(a.to, b.origin)
        if whole and b and towns:                       # there and back known, the towns in between only by their dates
            x, y, own = (arrives(a) or at(a.end or a.start, 20)).date(), day_of(b.start), town_of(a.to, towns)
            whole = (y - x).days < 2 or not any(t is not own and x < day_of(t.start) and (day_of(t.end) or day_of(t.start)) <= y for t in towns)
        if a.to:
            out.append(Time(a.to, arrives(a) or at(a.end or a.start, 20), at(b.start, 8) if b and whole else None))
        if b and b.origin and not whole:
            out.append(Time(b.origin, None, at(b.start, 8)))
    out += [Time(it.place, at(it.start[:10], 14), at((it.end or it.start)[:10], 11)) for it in items
            if it.kind == "stay" and _on(it) and it.place and it.start]
    return out


def follow(plan: Plan) -> list[dict]:
    """The towns' dates as the journeys and stays have them, each town by those of its own trip: last week's train to the same town says nothing
    about this one. Returns what changed, as rows of a preview."""
    if not any(it.town and it.start for it in plan.items) or not any(it.kind != "visit" for it in plan.items):
        return []
    from .split import split
    now = datetime.now(timezone(timedelta(hours=5, minutes=30))).replace(tzinfo=None)
    trips, out = split(plan, now), []
    for t in trips:
        towns = [it for it in t.items if it.town and it.start]
        items = t.items
        if towns and not any(it.kind != "visit" for it in items):
            # Only guessed days so far: they go with the tickets that name no town of their own, unless those are of a trip that is over.
            free = [o for o in trips if o is not t and not any(it.town for it in o.items) and (o.state(now) != "over" or t.state(now) == "over")]
            items = [*items, *(it for o in free for it in o.items)]
        if towns:
            out += _follow(plan, towns, items)
    return out


def _follow(plan: Plan, towns: list[Item], items: list[Item]) -> list[dict]:
    best: dict[str, tuple[timedelta, date, date]] = {}
    ends: dict[str, tuple[date, date]] = {}             # where only the coming or only the going is known
    for t in times(items):
        town = town_of(t.spot, towns)
        if town is None:
            continue
        if t.since and t.until:
            if t.until >= t.since and (town.id not in best or t.until - t.since > best[town.id][0]):
                best[town.id] = (t.until - t.since, t.since.date(), t.until.date())
            continue
        first, last = ends.get(town.id) or (day_of(town.start), day_of(town.end) or day_of(town.start))
        if t.since:
            ends[town.id] = (t.since.date(), max(last, t.since.date()))
        elif t.until.date() >= first:
            ends[town.id] = (first, min(last, t.until.date()))
    best = {**{k: (timedelta(), *v) for k, v in ends.items()}, **best}
    out = []
    for town in towns:
        if town.id not in best:
            continue
        _, a, b = best[town.id]
        first, last = day_of(town.start), day_of(town.end) or day_of(town.start)
        if a <= first and last <= b:
            continue
        before = town.model_copy(deep=True)
        town.start, town.end = a.isoformat(), b.isoformat() if b > a else None
        _along(plan, town, before)
        out.append(change("update", before, town))
    return out


def _along(plan: Plan, town: Item, was: Item) -> None:
    """What was only meant for "while we are there" goes with the days of the town."""
    for it in plan.items:
        if it.sight and not has_time(it.start) and (it.start, it.end) == (was.start, was.end) and town_of(it.place, [town]):
            it.start, it.end = town.start, town.end


def day_towns(items: list[Item], since: date, most: int = 60) -> dict[date, str]:
    """The town each day from [since] on is spent in: where they are longest between eight and eight, three hours at least. A day on the
    way is not in it."""
    days = sorted({d for it in items if _on(it) for d in (day_of(it.start), day_of(it.end)) if d})
    towns, ways, out = [it for it in items if it.town], legs(items), {}
    if not days:
        return out
    for n in range(min(most, (days[-1] - max(since, days[0])).days + 1)):
        d = max(since, days[0]) + timedelta(days=n)
        a, b = datetime.combine(d, time(8)), datetime.combine(d, time(20))
        named = [t.place.name for t in towns if t.start and day_of(t.start) <= d <= (day_of(t.end) or day_of(t.start))]
        spent: dict[str, timedelta] = {}
        for t in times([*ways, *towns]):
            x, y = t.since or datetime.combine(d, time.min), t.until or datetime.combine(d, time.max)
            # An open end says nothing about the days after it: there the towns they named count.
            if t.since is None and y.date() != d or t.until is None and x.date() != d or x >= b or y <= a:
                continue
            town = town_of(t.spot, towns)
            name = town.place.name if town else called(t.spot)
            back_home = t.until is None and ways and _same(t.spot, ways[0].origin)
            if name and (town or t.since is not None and not back_home):
                spent[name] = spent.get(name, timedelta()) + min(y, b) - max(x, a)
        moving = any(day_of(w.start) <= d <= (arrives(w) or at(w.end or w.start, 20)).date() for w in ways)
        if spent and max(spent.values()) >= timedelta(hours=3):
            out[d] = max(spent, key=spent.__getitem__)
        elif not moving and named:                       # of two towns on one day the one that had fewer days so far
            out[d] = min(named, key=lambda t: list(out.values()).count(t))
        elif not moving and (beds := [it for it in items if it.kind == "stay" and _on(it) and it.place and it.start
                                      and day_of(it.start) <= d <= (day_of(it.end) or day_of(it.start))]):
            out[d] = called(beds[-1].place)
        elif not moving and (seen := [it for it in items if it.sight and _on(it) and it.place and day_of(it.start) == d and called(it.place)]):
            out[d] = called(seen[0].place)
    return out


def settle(old: Optional[Plan], new: Plan) -> list[dict]:
    """[follow], once a journey or a stay came in, moved or left. A town they date by hand stays as they say. The changes they kept on a
    preview name the towns only: what goes along with them moves here."""
    before = {it.id: it for it in old.items if it.town} if old else {}
    for town in [it for it in new.items if it.town and it.id in before]:
        if (town.start, town.end) != (before[town.id].start, before[town.id].end):
            _along(new, town, before[town.id])

    def booked(p: Optional[Plan]) -> set:
        return {(it.id, it.start, it.end, called(it.spot())) for it in (p.items if p else []) if it.kind != "visit"}
    return follow(new) if booked(new) - booked(old) else []


def aboard(it: Item, night: date) -> bool:
    """On the way that night, or up for a train at two."""
    leaves, early = at(it.start, 8), datetime.combine(night + timedelta(days=1), time(5))
    if not has_time(it.start):
        return bool(it.end and day_of(it.start) <= night < day_of(it.end))
    if not datetime.combine(night, time(12)) - timedelta(days=2) < leaves < early:
        return False
    if leaves > early - timedelta(hours=5):
        return True
    there = arrives(it)
    return there >= early - timedelta(hours=2) if there else it.mode in ("train", "bus") and leaves.date() == night and leaves.hour >= 20


def sleeps(items: list[Item], night: date) -> Optional[tuple[str, Optional[str]]]:
    """(town, item) of a night without a stay: where the evening ends, where the next morning sets out from, else the town of that day."""
    towns = [it for it in items if it.town]
    late, ways = datetime.combine(night + timedelta(days=1), time(3)), legs(items)

    def out(sp: Optional[Spot], it: Item) -> Optional[tuple[str, Optional[str]]]:
        town = town_of(sp, towns)
        name = town.place.name if town else called(sp)
        return (name, it.id) if name else None

    of_day = [t for t in towns if t.start and day_of(t.start) <= night and (night < day_of(t.end) if t.end else night == day_of(t.start))]
    came = [it for it in ways if (arrives(it) or at(it.end or it.start, 20)) <= late]
    seen = [it for it in items if it.sight and _on(it) and it.place and day_of(it.start) == night]
    if came and (arrives(came[-1]) or at(came[-1].start, 8)).date() >= night:
        it = came[-1]
        base = of_day[-1].place if of_day else None
        if not (it.mode in LOCAL and base and base.lat is not None and it.to and it.to.lat is not None
                and km(base.lat, base.lng, it.to.lat, it.to.lng) <= OUTING_KM):
            return out(it.to, it)
    leaves = next((it for it in ways if day_of(it.start) == night + timedelta(days=1) and it.origin), None)
    if leaves and (got := out(leaves.origin, leaves)):
        return got
    if of_day:
        return of_day[-1].place.name, of_day[-1].id
    if seen:
        return out(seen[-1].place, seen[-1])
    if came:
        return out(came[-1].to, came[-1])
    first = next((it for it in items if it.kind != "stay" and day_of(it.start) == night + timedelta(days=1)), None)
    return out(first.origin if first.kind == "travel" else first.place, first) if first else None


def open_nights(items: list[Item]) -> list[date]:
    """Nights within the trip without a bed, but for those on a train and those before a train at two."""
    days = sorted({d for it in items if _on(it) for d in (day_of(it.start), day_of(it.end)) if d})
    if len(days) < 2:
        return []
    beds = [(day_of(it.start), day_of(it.end) or day_of(it.start)) for it in items if it.kind == "stay" and _on(it) and it.start]
    ways = legs(items)
    out = []
    for n in range((days[-1] - days[0]).days):
        night = days[0] + timedelta(days=n)
        if any(a <= night < b or a == night for a, b in beds) or any(aboard(it, night) for it in ways):
            continue
        out.append(night)
    return out
