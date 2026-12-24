"""The best day from places, their opening hours, the ways between them, meals and what is booked. No database and no model:
the same places always make the same day, in a few milliseconds.

[best] lets days grow by one visit at a time and keeps the most promising ones (a beam search). A visit begins when the door
is open and everything booked is still reached in time; a day is worth what is seen, more at a good hour (a viewpoint at
sunset), less for the third temple, for time on the road and for waiting. [in_order] gives times to an order somebody made."""
from __future__ import annotations

from dataclasses import dataclass, field, replace
from typing import Callable, Iterable, NamedTuple, Optional

from ..cities import km

Span = tuple[int, int]
Point = tuple[float, float]


class Way(NamedTuple):
    minutes: int
    km: float
    mode: str                                           # walk or drive


@dataclass(frozen=True)
class Stop:
    key: str
    name: str
    lat: Optional[float] = None                         # None: wherever they are by then (a meal)
    lng: Optional[float] = None
    stay: int = 60                                      # minutes
    value: float = 0.5                                  # how much it is worth seeing, about 0 to 1.5
    kind: str = ""                                      # the same kind again counts less
    open: Optional[tuple[Span, ...]] = None             # on that day; () closed, None always
    suits: tuple[tuple[int, int, float], ...] = ()      # hours at which it is worth more (+) or less (-)
    at: Optional[int] = None                            # booked: it begins then, and the day is built around it
    must: bool = False                                  # they named it
    firm: bool = False                                  # they chose how long


@dataclass(frozen=True)
class Visit:
    stop: Stop
    start: int
    end: int
    way: Optional[Way] = None                           # from the place before
    wait: int = 0                                       # free minutes before it begins
    trouble: Optional[str] = None                       # in an order somebody made: closed, hours, time, late


@dataclass
class Day:
    visits: list[Visit] = field(default_factory=list)
    left: list[tuple[Stop, str]] = field(default_factory=list)          # not in the day, and why: closed, hours, clash, time
    score: float = 0.0


LUNCH = Stop("lunch", "Lunch", stay=45, value=0.6, kind="meal", open=((12 * 60, 15 * 60 + 15),))
DINNER = Stop("dinner", "Dinner", stay=60, value=0.45, kind="meal", open=((19 * 60, 22 * 60),))
AGAIN = 0.72                                            # what the next place of a kind they have seen is still worth
ROAD, NAMED = 0.004, 5.0                                # what a minute on the way costs, and what a place they named is worth
TIRED = 0.35                                            # what one place more than the pace asks for costs: worth it to fill a hole


def ride(a: Point, b: Point) -> Way:
    """The way between two points as it usually is in a town, until the roads are asked: on foot when close, else with the time
    it takes to find an auto or a place to park."""
    road = km(a[0], a[1], b[0], b[1]) * 1.35
    if road <= 1.3:
        return Way(max(2, round(road / 4.5 * 60) + 1), round(road, 1), "walk")
    slow, faster, far = min(road, 8), min(max(road - 8, 0), 12), max(road - 20, 0)
    return Way(round(8 + 60 * (slow / 18 + faster / 30 + far / 42)), round(road, 1), "drive")


def meals_of(start: int, end: int) -> list[Stop]:
    out = [LUNCH] if start <= 12 * 60 + 45 and end >= 14 * 60 else []
    return out + ([DINNER] if start <= 19 * 60 + 30 and end >= 20 * 60 + 15 else [])


def _five(t: int) -> int:
    return -(-t // 5) * 5


def _waiting(minutes: int) -> float:
    """What free time costs: the first hour and a half is a pause that breaks the day, after that it is a rest."""
    return 0.0022 * min(minutes, 90) + 0.001 * max(0, minutes - 90)


def _late(minutes: int) -> float:
    """What a late begin costs: nobody minds three quarters of an hour, an empty morning is half a day lost."""
    return 0.004 * max(0, minutes - 45)


def _fit(s: Stop, t: int) -> Optional[int]:
    """The first moment from [t] on at which the whole stay fits between opening and closing."""
    t = _five(t)
    if s.open is None:
        return t
    return next((max(t, a) for a, b in s.open if max(t, a) + s.stay <= b), None)


def _suits(s: Stop, begin: int) -> float:
    end = begin + s.stay
    return sum(g * max(0, min(b, end) - max(a, begin)) / s.stay for a, b, g in s.suits)


class _Days(NamedTuple):
    """A day that is still growing."""
    score: float
    t: int
    last: int                                           # index of the place they are at, -1: where the day begins
    seen: int                                           # one bit for each stop
    met: int                                            # how many of the booked ones
    free: int                                           # how many of the others
    trail: Optional[tuple]                              # (the day before this visit, index, begin, way, wait)


def best(stops: Iterable[Stop], start: int, end: int, *, here: Optional[Point] = None, way: Optional[Callable] = None,
         most: int = 5, spare: int = 1, meals: Iterable[str] = ("lunch", "dinner"), lie_in: int = 45, wide: int = 48) -> Day:
    """The best day between [start] and [end] (minutes) with about [most] places besides meals and booked things, [spare] more
    where the day would have a hole. [here]: where it begins. [way]: from a point to a point, a guess by default. [meals]: which
    ones it may have. [lie_in]: so much later it may begin instead of having a hole in the morning. [wide]: how many days are
    kept while they grow, 0 for all of them (only to prove that nothing is lost)."""
    way, left, free = way or ride, [], []
    booked: list[Stop] = []
    for s in sorted((s for s in stops if s.at is not None), key=lambda s: s.at):
        prev = booked[-1] if booked else None
        if prev is not None and prev.at + prev.stay + _minutes(way, prev, s) > s.at:
            left.append((s, "clash"))
        else:
            booked.append(s)
    for s in (s for s in stops if s.at is None):
        if s.open is not None and not s.open:
            left.append((s, "closed"))
        elif s.open is not None and not any(min(b, end) - max(a, start) >= s.stay for a, b in s.open):
            left.append((s, "hours"))
        else:
            free.append(s)
    items = free + booked + [m for m in meals_of(start, end) if m.key in meals and m.key not in {s.key for s in booked}]
    first, after = len(free), len(free) + len(booked)   # booked ones are items[first:after], meals follow
    spots = [(s.lat, s.lng) if s.lat is not None else None for s in items]
    ways: dict[tuple[int, int], Way] = {}

    def go(a: int, b: int) -> Optional[Way]:
        p, q = spots[a] if a >= 0 else here, spots[b]
        if p is None or q is None:
            return None
        if (a, b) not in ways:
            ways[a, b] = way(p, q)
        return ways[a, b]

    if booked:                                          # it is their booking: the day begins early enough for it
        start = min(start, booked[0].at - (w.minutes if (w := go(-1, first)) is not None else 0))
    same = [sum(1 << j for j, x in enumerate(items[:after]) if x.kind and x.kind == s.kind) for s in items[:after]] + [0] * 2

    def last_call(s: Stop) -> int:
        return min(end, max(b for _, b in s.open) if s.open else end) - s.stay
    ahead = sorted(((s.value + (NAMED if s.must else 0) + max([g for _, _, g in s.suits if g > 0] or [0]), 1 << i, s.stay + 12, last_call(s), i)
                    for i, s in enumerate(free)), reverse=True)
    pauses = [(s.value, 1 << after + i, s.stay, last_call(s)) for i, s in enumerate(items[after:])]
    # What is booked comes for sure: whoever has it still ahead is no worse off than who went there early and waits.
    owed = [(sum(s.value + (NAMED if s.must else 0) for s in booked[m:]), sum(s.stay for s in booked[m:])) for m in range(len(booked) + 1)]
    wide = wide * 5 // 2 if booked else wide            # the hours before and after it are two days in one

    def hope(score: float, t: int, seen: int, more: int, spot: int, met: int) -> float:
        """What the day can still become from [spot] on: what is booked, and the best places left that the rest of it has room for."""
        score, room = score + owed[met][0], end - t - owed[met][1]
        for value, bit, takes, latest in pauses:
            if not seen & bit and t <= latest:
                score += value
                room -= takes
        if more > 0:
            for value, bit, takes, latest, i in ahead:
                if seen & bit or t > latest or value > NAMED and (w := go(spot, i)) is not None and t + w.minutes > latest:
                    continue
                if more <= spare:
                    value -= TIRED
                    if value <= 0:
                        break
                if room < takes:
                    return score + value * max(0, room) / takes
                score += value
                room -= takes
                more -= 1
                if not more:
                    break
        return score

    top: Optional[_Days] = None
    days = [_Days(0.0, start, -1, 0, 0, 0, None)]
    while days:
        for d in days:
            if d.met == len(booked) and (top is None or d.score - d.t * 1e-5 > top.score - top.t * 1e-5):
                top = d
        grown: dict = {}
        for d in days:
            nxt = first + d.met if d.met < len(booked) else None
            for i, s in enumerate(items):
                if d.seen >> i & 1 or (first <= i < after and i != nxt) or (i < first and d.free >= most + spare):
                    continue
                w = go(d.last, i)
                there = d.t + (w.minutes if w else 0)
                if s.at is not None:
                    if there > s.at:
                        continue
                    begins = [s.at]
                else:
                    begin = _fit(s, there)
                    if begin is None:
                        continue
                    begins = [begin] + [x for a, _, g in s.suits if g > 0 and begin < a <= begin + 150
                                        and (x := _fit(s, a)) is not None]
                spot = d.last if spots[i] is None else i
                for begin in begins:
                    done = begin + s.stay
                    if s.at is None:
                        if done > end:
                            continue
                        if nxt is not None and done + ((back := go(spot, nxt)) and back.minutes or 0) > items[nxt].at:
                            continue
                    wait = begin - there if d.trail else 0              # before the first place they simply leave later
                    lost = _late(begin - there) if not d.trail else _waiting(wait) if wait and s.at is None else 0
                    score = (d.score + s.value * AGAIN ** (d.seen & same[i]).bit_count() + (_suits(s, begin) if s.suits else 0)
                             + (NAMED if s.must else 0) - (TIRED if i < first and d.free >= most else 0) - (ROAD * w.minutes if w else 0)
                             - lost - 1e-4 * (begin - start))
                    seen, met = d.seen | 1 << i, d.free + (i < first)
                    key = (seen, spot, done // 30) if wide else len(grown)
                    had = d.met + (first <= i < after)
                    h = hope(score, done, seen, most + spare - met, spot, had)
                    if key not in grown or h > grown[key][0]:
                        grown[key] = (h, _Days(score, done, spot, seen, had, met, (d, i, begin, w, wait)))
        days = [d for _, d in sorted(grown.values(), key=lambda x: -x[0])[:wide or None]]

    out, d = Day(left=left, score=top.score if top else 0.0), top
    while d is not None and d.trail:
        d, i, begin, w, wait = d.trail
        out.visits.insert(0, Visit(items[i], begin, begin + items[i].stay, w, wait))
    seen = top.seen if top else 0
    out.left += sorted(((s, "time") for i, s in enumerate(items[:after]) if not seen >> i & 1), key=lambda x: (not x[0].must, -x[0].value))
    out.visits = _sleep_in(_ease(out.visits), start + lie_in)
    return out


def _minutes(way: Callable, a: Stop, b: Stop) -> int:
    return way((a.lat, a.lng), (b.lat, b.lng)).minutes if a.lat is not None and b.lat is not None else 0


def _ease(visits: list[Visit]) -> list[Visit]:
    """Waiting becomes time at the place before it, up to half as long again as people usually stay, never past closing and not
    where they chose how long."""
    out = list(visits)
    for i in range(1, len(out)):
        v, before = out[i], out[i - 1]
        if v.wait < 10 or before.stop.at is not None or before.stop.firm or before.stop.kind == "meal" or before.trouble:
            continue
        closes = next((b for a, b in before.stop.open or () if a <= before.start < b), 24 * 60)
        more = min(v.wait, before.stop.stay // 2, closes - before.end) // 5 * 5
        if more > 0:
            out[i - 1] = replace(before, end=before.end + more)
            out[i] = replace(v, wait=v.wait - more)
    return out


def _sleep_in(visits: list[Visit], latest: int) -> list[Visit]:
    """A hole before the day's first long pause becomes a later beginning, at [latest], where every place still works out."""
    hole = next((i for i, v in enumerate(visits) if i and v.wait >= 15), None)
    if hole is None or visits[hole].start > 14 * 60 or any(v.stop.at is not None for v in visits[:hole]):
        return visits
    for later in range(min(visits[hole].wait, latest - visits[0].start) // 5 * 5, 9, -5):
        if all((v.stop.open is None or any(a <= v.start + later and v.end + later <= b for a, b in v.stop.open))
               and _suits(v.stop, v.start + later) >= _suits(v.stop, v.start) - 0.02 for v in visits[:hole]):
            moved = [replace(v, start=v.start + later, end=v.end + later) for v in visits[:hole]]
            return moved + [replace(visits[hole], wait=visits[hole].wait - later), *visits[hole + 1:]]
    return visits


def in_order(stops: Iterable[Stop], start: int, end: int, *, here: Optional[Point] = None, way: Optional[Callable] = None) -> Day:
    """The same order with times: each begins when they can be there and it is open. What does not fit stays in the day, with
    the trouble told."""
    way, out, t, pos = way or ride, Day(), start, here
    for s in stops:
        spot = (s.lat, s.lng) if s.lat is not None else None
        w = way(pos, spot) if pos and spot else None
        there = t + (w.minutes if w else 0)
        begin, trouble = _five(there), None
        if s.at is not None:
            begin, trouble = max(there, s.at), "late" if there > s.at else None
        elif s.open is not None and not s.open:
            trouble = "closed"
        elif (fits := _fit(s, there)) is None:
            trouble = "hours"
        else:
            begin = fits
        if trouble is None and begin + s.stay > end and s.at is None and s.kind != "meal":
            trouble = "time"
        out.visits.append(Visit(s, begin, begin + s.stay, w, begin - there if out.visits else 0, trouble))
        t, pos = begin + s.stay, spot or pos
    out.visits = _ease(out.visits)
    return out


def fitted(stops: Iterable[Stop], start: int, end: int, *, here: Optional[Point] = None, way: Optional[Callable] = None) -> Day:
    """A day that has become shorter than it was planned: in the same order while everything still works out, else in the one that
    keeps the most, without what is worth least; [Day.left] says what that is. What is booked stays, also when they are late for it."""
    stops = list(stops)
    same = in_order(stops, start, end, here=here, way=way)
    if not any(v.trouble for v in same.visits):
        return same
    out = best(stops, start, end, here=here, way=way, most=len(stops), spare=0, meals=(), lie_in=0)
    first = out.visits[0] if out.visits else None
    if first is not None and first.stop.at is not None and start + (first.way.minutes if first.way else 0) > first.start:
        out.visits[0] = replace(first, trouble="late")
    return out
