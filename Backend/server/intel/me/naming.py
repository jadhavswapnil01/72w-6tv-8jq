"""Which place a stay was at.

Every place that comes into question gets points for how close it is, how large it is and whether it was to be expected: it is on the
plan for this hour, it is where they sleep and it is night, their train leaves there soon. The points become chances. A street or a
house nobody knows is always one of the possibilities, so a stay beside a single small shop is not called that shop. Below SURE the
place is only "near ..."."""
from __future__ import annotations

import math
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Optional

from ..trips.plan import Item, Plan, at, day_of, has_time
from .timeline import Stay, metres

SURE = 0.6
UNKNOWN = 1.2                           # points of "somewhere nobody knows"
# How far from its middle one is still in it, in metres. A garden or a beach is wide, and a plan's position may be its other end.
SIZE = {"nature": 350, "park": 300, "beach": 500, "lake": 400, "trek": 800, "wildlife": 1500, "viewpoint": 150, "heritage": 180, "museum": 100,
        "religious": 120, "market": 250, "shopping": 150, "food": 40, "hotel": 60, "station": 300, "airport": 1200}
EAT = {"food", "restaurant", "cafe"}


@dataclass(frozen=True)
class Spot:
    """A place that comes into question. [kind]: visit, stay or station from the plan, else known (from the guide)."""
    name: str
    lat: float
    lng: float
    kind: str = "known"
    category: str = ""
    city: Optional[str] = None
    item: Optional[str] = None
    start: Optional[datetime] = None    # when the plan has them there
    end: Optional[datetime] = None
    weight: float = 1.0                 # how well known it is

    @property
    def size(self) -> float:
        return SIZE.get(self.category, SIZE["station"] if self.kind == "station" else 120 if self.kind == "visit" else 60)


@dataclass(frozen=True)
class Named:
    spot: Spot
    sure: float
    metres: float


def _spot(p, kind: str, item: Item, start: Optional[str], end: Optional[str], category: str = "") -> Optional[Spot]:
    if p is None or p.lat is None or p.lng is None:
        return None
    return Spot(p.name, p.lat, p.lng, kind, category or p.category or "", p.city, item.id, at(start), at(end) if has_time(end) else None)


def of_plan(plan: Optional[Plan]) -> list[Spot]:
    """The places of a plan: sights, stays, and where each journey begins and ends."""
    out: list[Optional[Spot]] = []
    for it in plan.items if plan else []:
        if it.status == "cancelled" or it.town:
            continue
        if it.kind == "travel":
            hub = "airport" if it.mode == "flight" else "station"
            out += [_spot(it.origin, "station", it, it.start, it.start, hub), _spot(it.to, "station", it, it.end or it.start, it.end or it.start, hub)]
        else:
            out.append(_spot(it.place, it.kind, it, it.start, it.end, "hotel" if it.kind == "stay" else ""))
    return [s for s in out if s]


def _night(a: datetime, b: datetime) -> bool:
    """Whether [a, b] has at least an hour between ten in the evening and six in the morning."""
    first = a.replace(hour=22, minute=0, second=0, microsecond=0)
    return any(min(b, n + timedelta(hours=8)) - max(a, n) >= timedelta(hours=1) for n in (first - timedelta(days=1), first, first + timedelta(days=1)))


def _expected(s: Spot, a: datetime, b: datetime) -> float:
    """How much the plan and the hour speak for [s] during [a, b]."""
    if s.kind == "stay":
        here = s.start is None or s.start.date() <= b.date() and (s.end or s.start + timedelta(days=1)).date() >= a.date()
        return (12.0 if _night(a, b) else 5.0) if here else 1.0
    if s.kind == "station":
        return 10.0 if s.start and a - timedelta(hours=1) <= s.start <= b + timedelta(hours=4) else 1.0
    if s.kind == "visit":
        if s.start is None:
            return 6.0
        until = s.end or s.start + timedelta(minutes=90)
        near = a <= until + timedelta(minutes=60) and b >= s.start - timedelta(minutes=60)
        return 12.0 if near else 8.0 if s.start.date() in (a.date(), b.date()) else 3.0
    meal = s.category in EAT and any(h - 1 <= a.hour + a.minute / 60 <= h + 2 for h in (8.5, 13, 20))
    return s.weight * (1.4 if meal else 0.35 if _night(a, b) else 1.0)


def _points(stay: Stay, s: Spot) -> float:
    wide = max(60.0, 0.7 * stay.acc)
    off = metres(stay.lat, stay.lng, s.lat, s.lng)
    beyond = max(0.0, off - s.size) / wide
    if beyond > 3:
        return 0.0
    return _expected(s, stay.start, stay.end) * math.exp(-beyond * beyond / 2) * (1 - 0.3 * min(1.0, off / (s.size + wide)))


def name(stay: Stay, spots: list[Spot]) -> Optional[Named]:
    """The most likely place of [stay]; None when nothing is near."""
    points = [(p, s) for s in spots if (p := _points(stay, s)) > 0]
    if not points:
        return None
    top, best = max(points, key=lambda v: v[0])
    # The same place twice, on the plan and in the guide, does not make it less likely.
    same = sum(p for p, s in points if metres(s.lat, s.lng, best.lat, best.lng) < 60)
    return Named(best, min(0.98, same / (UNKNOWN + sum(p for p, _ in points))), metres(stay.lat, stay.lng, best.lat, best.lng))
