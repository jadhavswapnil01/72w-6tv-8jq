"""Positions and movement become stays and moves.

A stay is ten minutes or more at one spot: somebody strolling through a garden stays there, a car in a jam does not. Positions come
from a phone that spares its battery: every few minutes at best, between 5 m and 2 km exact, now and then far off. So each one counts
by how exact it is, a rough one never ends a stay by itself, and one that jumps away and is back with the next does not either.

Times are the clock on the wall in India without a zone, like the times of a plan. The app reads a day the same way when it has no
connection (lib/features/me/timeline.dart): a rule changed here is changed there."""
from __future__ import annotations

import math
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Optional, Union

ROUGH_M = 300.0                         # from here on a position tells the part of town, not the place
NEAR_M = 120.0                          # around the middle of a stay; to it comes how inexact the position is
STROLL_M = 200.0                        # two short stops so close to each other are one stay: a garden, a market
STAY = timedelta(minutes=10)
STOP = timedelta(minutes=3)
AGAIN = timedelta(minutes=12)           # back at the same spot within this: they never really left
BACK = timedelta(minutes=30)            # and seen elsewhere only once in between
UNSEEN = timedelta(minutes=45)          # so much of a gap may count as time spent where they were seen before it
JUMP_KMH, JUMP_M = 40.0, 300.0          # away and back faster than this: the position was wrong, not the traveller elsewhere
JAM = timedelta(minutes=45)             # so long a vehicle may stand without anybody staying there
VEHICLE_KMH, WALK_KMH, AIR_KMH = 12.0, 7.0, 250.0


@dataclass(frozen=True)
class Fix:
    at: datetime
    lat: float
    lng: float
    acc: float = 30.0                   # metres


@dataclass(frozen=True)
class Motion:
    """From [at] on the phone felt this: still, walk, run, cycle, vehicle; "" when it does not know."""
    at: datetime
    how: str


@dataclass
class Stay:
    start: datetime
    end: datetime                       # the last time they were seen there
    until: datetime                     # the last time a position, also a rough one, fitted to it
    lat: float
    lng: float
    acc: float                          # how exact the middle is
    seen: int = 1
    open: bool = False                  # nothing says that they left
    young: bool = False                 # only a few minutes so far: a stay if it is where the plan has them, else perhaps a red light

    @property
    def minutes(self) -> float:
        return (self.end - self.start).total_seconds() / 60


@dataclass
class Move:
    start: datetime
    end: datetime
    km: float
    kmh: float                          # while it lasted, stops included
    top: float                          # the fastest stretch
    by: str                             # walk | cycle | road | air
    path: list[Fix] = field(default_factory=list)
    open: bool = False


Part = Union[Stay, Move]


def metres(a_lat: float, a_lng: float, b_lat: float, b_lng: float) -> float:
    la, lb = math.radians(a_lat), math.radians(b_lat)
    h = math.sin((lb - la) / 2) ** 2 + math.cos(la) * math.cos(lb) * math.sin(math.radians(b_lng - a_lng) / 2) ** 2
    return 12_742_000.0 * math.asin(min(1.0, math.sqrt(h)))


def apart(a, b) -> float:
    return metres(a.lat, a.lng, b.lat, b.lng)


class _Spot:
    """Positions around one middle; an exact one pulls it more than a rough one."""

    def __init__(self, f: Fix, fast: bool = False):
        self.fast = fast                                     # they came there at the speed of a vehicle
        self.start = self.end = self.until = self.seen_at = f.at
        self.lat, self.lng, self.acc, self.seen = f.lat, f.lng, max(f.acc, 10.0), 1
        self._w = 1 / self.acc ** 2

    def holds(self, f: Fix, near: float = NEAR_M) -> bool:
        return apart(self, f) <= near + f.acc + self.acc

    def add(self, f: Fix) -> None:
        w = 1 / max(f.acc, 10.0) ** 2
        self.lat += (f.lat - self.lat) * w / (self._w + w)
        self.lng += (f.lng - self.lng) * w / (self._w + w)
        self._w += w
        if f.acc <= max(ROUGH_M, 2 * self.acc):              # "within two kilometres" does not say that they are still there
            self.end = self.seen_at = f.at
        self.acc, self.until, self.seen = min(self.acc, max(f.acc, 10.0)), f.at, self.seen + 1

    def join(self, other: "_Spot") -> None:
        share = other._w / (self._w + other._w)
        self.lat += (other.lat - self.lat) * share
        self.lng += (other.lng - self.lng) * share
        self._w += other._w
        self.acc, self.end, self.until, self.seen = min(self.acc, other.acc), other.end, other.until, self.seen + other.seen


def feeling(motions: list[Motion], a: datetime, b: datetime) -> dict[str, float]:
    """How many minutes of [a, b] the phone felt what."""
    out: dict[str, float] = {}
    for i, m in enumerate(motions):
        end = motions[i + 1].at if i + 1 < len(motions) else b
        minutes = (min(end, b) - max(m.at, a)).total_seconds() / 60
        if minutes > 0 and m.how:
            out[m.how] = out.get(m.how, 0.0) + minutes
    return out


def moving(motions: list[Motion], now: datetime) -> str:
    """What the phone feels now; "" when that is not known."""
    last = next((m for m in reversed(motions) if m.at <= now), None)
    return last.how if last else ""


def _kmh(a: Fix, b: Fix) -> float:
    return apart(a, b) / 1000 / max((b.at - a.at).total_seconds() / 3600, 1 / 3600)


def _clean(fixes: list[Fix]) -> list[Fix]:
    """Without the positions that jump far off and are back with the next one."""
    out: list[Fix] = []
    for i, f in enumerate(fixes):
        if out and i + 1 < len(fixes):
            a, b = out[-1], fixes[i + 1]
            round_trip = apart(a, f) + apart(f, b) - apart(a, b)
            if round_trip > 2 * JUMP_M + f.acc + a.acc + b.acc and max(_kmh(a, f), _kmh(f, b)) > max(JUMP_KMH, 3 * _kmh(a, b)):
                continue
        out.append(f)
    return out


def _way(m: float) -> timedelta:
    """How long [m] metres usually take: on foot when it is near, else by road."""
    return timedelta(hours=m / 1000 / (4.5 if m < 1200 else 22.0 if m < 30_000 else 50.0))


def _left(p: _Spot, f: Fix, motions: list[Motion]) -> datetime:
    """When they left [p], seen elsewhere at [f] next: when the phone felt it, else so long before [f] as the way there takes."""
    felt, how = [m for m in motions if p.end < m.at < f.at and m.how in ("walk", "run", "cycle", "vehicle")], moving(motions, p.end)
    if felt and how == "still":
        return felt[0].at
    if how == "vehicle" or p.seen == 1 and p.fast and not how:
        return p.end                                         # on the way when it was seen: nobody stayed there
    way = _way(max(0.0, apart(p, f) - NEAR_M))
    return max(p.end, min(f.at - way, p.end + UNSEEN))


def _spots(fixes: list[Fix], motions: list[Motion]) -> list[_Spot]:
    out: list[_Spot] = []
    for before, f in zip([None, *fixes], fixes):
        if out and out[-1].holds(f):
            out[-1].add(f)
            continue
        if len(out) > 1 and out[-1].seen == 1 and out[-2].holds(f) and f.at - out[-2].seen_at <= BACK:
            out.pop()                                        # seen elsewhere once, and back: they never left
            out[-1].add(f)
            continue
        if out:
            out[-1].end = _left(out[-1], f, motions)
        out.append(_Spot(f, fast=before is not None and _kmh(before, f) >= WALK_KMH))
    return out


def _stands(p: _Spot, motions: list[Motion]) -> bool:
    """Whether they stay there and do not only stand in a vehicle."""
    lasted = p.end - p.start
    felt = feeling(motions, p.start, p.end)
    return lasted >= JAM or felt.get("vehicle", 0.0) < 0.6 * max(1.0, lasted.total_seconds() / 60)


def _stays(fixes: list[Fix], motions: list[Motion]) -> list[_Spot]:
    out: list[_Spot] = []
    for p in _spots(fixes, motions):
        last = out[-1] if out else None
        # Strolling: one short stop after the other, close together. The same spot again after a short round is one stay too.
        if last and p.end - p.start >= STOP and apart(last, p) <= STROLL_M + min(p.acc, 200.0) and p.start - last.end <= AGAIN:
            last.join(p)
        elif p.end - p.start >= STOP:
            out.append(p)
    return [p for p in out if (p.end - p.start >= STAY or p is out[-1]) and _stands(p, motions)]


def _by(path: list[Fix], motions: list[Motion], kmh: float, top: float) -> str:
    if top >= AIR_KMH and apart(path[0], path[-1]) > 80_000:
        return "air"
    felt = feeling(motions, path[0].at, path[-1].at)
    known = sum(v for k, v in felt.items() if k != "still")
    if known >= 0.3 * (path[-1].at - path[0].at).total_seconds() / 60 and top < 45:
        how = max((k for k in felt if k != "still"), key=lambda k: felt[k])
        if how != "vehicle" and top <= VEHICLE_KMH * 2:
            return "cycle" if how == "cycle" else "walk"
        return "road"
    return "walk" if top <= WALK_KMH and kmh <= WALK_KMH else "road"


def _move(path: list[Fix], motions: list[Motion], open: bool) -> Optional[Move]:
    """What was between two stays; None when the positions are too rough to say that they moved at all."""
    if len(path) < 2:
        return None
    km, top, last = 0.0, 0.0, path[0]
    for f in path[1:]:
        d, hours = apart(last, f), (f.at - last.at).total_seconds() / 3600
        if d <= last.acc + f.acc and f is not path[-1]:
            continue                                         # within what they may be wrong by: no way yet
        if d > last.acc + f.acc:
            km += d / 1000
            if hours >= 1 / 120:                             # half a minute: less says nothing about a speed
                top = max(top, (d - last.acc - f.acc) / 1000 / hours)
        last = f
    hours = (path[-1].at - path[0].at).total_seconds() / 3600
    if km < 0.15 or hours <= 0:
        return None
    kmh = km / hours
    return Move(path[0].at, path[-1].at, km, kmh, max(top, kmh), _by(path, motions, kmh, max(top, kmh)), path, open)


def read(fixes: list[Fix], motions: list[Motion], now: datetime) -> list[Part]:
    """The stays and moves of a stretch of time, in order."""
    seen: dict[datetime, Fix] = {}
    for f in fixes:                                          # two at the same moment: the more exact one
        if f.at <= now and (f.at not in seen or f.acc < seen[f.at].acc):
            seen[f.at] = f
    fixes, motions = [seen[t] for t in sorted(seen)], sorted((m for m in motions if m.at <= now), key=lambda m: m.at)
    fixes = _clean(fixes)
    if not fixes:
        return []
    out: list[Part] = []
    left: list[Fix] = []                                     # where the last stay was, at the time they left it
    for p in _stays(fixes, motions):
        young = p.end - p.start < STAY
        if young and fixes[-1].at > p.until:
            break                                            # a short stop, and they have moved on
        before = left + [f for f in fixes if (not left or f.at > left[0].at) and f.at <= p.start]
        if (m := _move(before, motions, False)) is not None:
            out.append(m)
        out.append(Stay(p.start, p.end, p.until, p.lat, p.lng, p.acc, p.seen, young=young))
        left = [Fix(p.end, p.lat, p.lng, p.acc)]
    rest = left + [f for f in fixes if not left or f.at > left[0].at]
    if (m := _move(rest, motions, True)) is not None:
        out.append(m)
    elif left:
        out[-1].open = True                                  # nothing after it says that they left
    return out
