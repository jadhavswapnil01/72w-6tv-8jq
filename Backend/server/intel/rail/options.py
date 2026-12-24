"""What works now when a ticket does not confirm: only what can still be done at this hour and over this distance."""
from __future__ import annotations

import re
from datetime import datetime, time, timedelta
from typing import Optional
from urllib.parse import quote

from pydantic import BaseModel

from ..cities import km
from ..trips.plan import Item, at, has_time
from .rules import rules

ROAD = 1.25                                     # a road is that much longer than the straight line
BUS_KM, CAB_KM, FLIGHT_KM = 700, 300, 500
BUS_LAST, BUS_FIRST = time(22, 0), time(4, 0)   # night buses leave until about eleven
IRCTC = "https://www.irctc.co.in/nget/train-search"


class Option(BaseModel):
    kind: str                                   # bus | train | cab | flight | tatkal | stay
    icon: str
    title: str
    line: str
    url: Optional[str] = None                   # a booking page
    ask: Optional[str] = None                   # or a question for the chat


def town(sp) -> Optional[str]:
    if sp is None:
        return None
    return sp.city or re.sub(r"\s+(?:junction|jn|city|central|cantt|terminus|railway station|station|airport|bus stand)\b.*$", "", sp.name, flags=re.I)


def _slug(name: str) -> str:
    return re.sub(r"[^a-z]+", "-", name.lower()).strip("-")


def _hm(t: datetime) -> str:
    return f"{t.hour % 12 or 12}:{t:%M} {'am' if t.hour < 12 else 'pm'}"


def _hours(h: float) -> str:
    return f"about {max(1, round(h))} h"


def distance(leg: Item) -> Optional[float]:
    a, b = leg.origin, leg.to
    if a is None or b is None or None in (a.lat, a.lng, b.lat, b.lng):
        return None
    return km(a.lat, a.lng, b.lat, b.lng)


def works_now(leg: Item, now: datetime, km_: Optional[float] = None) -> list[Option]:
    """The best first."""
    r = rules()
    a, b = town(leg.origin), town(leg.to)
    if not a or not b:
        return []
    far = km_ if km_ is not None else distance(leg)
    road = None if far is None else far * ROAD
    dep = at(leg.start) if has_time(leg.start) else None
    out: list[Option] = []

    evening = now.time() >= time(12, 0)
    if road is not None and road <= BUS_KM and BUS_FIRST <= now.time() <= BUS_LAST:
        hours = road / 50
        out.append(Option(kind="bus", icon="directions_bus", title="Bus tonight" if evening and hours >= 5 else "Bus today",
                          line=f"{_hours(hours)}, many leave in the evening" if hours >= 5 else f"{_hours(hours)} by road",
                          url=f"https://www.redbus.in/bus-tickets/{_slug(a)}-to-{_slug(b)}"))
    if dep is None or now < dep - timedelta(minutes=r.sold_until_min):
        out.append(Option(kind="train", icon="train", title="Free seats, also on other trains",
                          line=f"Sold until {r.sold_until_min} min before a train leaves", url=IRCTC))
    if road is not None and road <= CAB_KM:
        cab = Option(kind="cab", icon="local_taxi", title="Cab, shared or your own", line=f"{_hours(road / 50)}, {round(road)} km by road",
                     ask=f"Cab from {a} to {b} today: what is a fair fare, and how do I share one?")
        out.insert(0 if not evening or road < 150 else len(out), cab)
    if far is not None and far >= FLIGHT_KM:
        day = now.date() if now.time() < time(17, 0) else now.date() + timedelta(days=1)
        out.append(Option(kind="flight", icon="flight", title="Flight today" if day == now.date() else "Flight tomorrow",
                          line="Be at the airport 2 h before",
                          url="https://www.google.com/travel/flights?q=" + quote(f"Flights from {a} to {b} on {day}")))
    ac, other = (datetime.combine(now.date(), time.fromisoformat(t)) for t in (r.tatkal_ac, r.tatkal))
    if now <= other + timedelta(minutes=30):
        line = f"For tomorrow: AC opens at {_hm(ac)}, sleeper at {_hm(other)}" if now < ac else f"For tomorrow: sleeper opens at {_hm(other)}"
    else:
        line = f"For the day after: AC opens tomorrow at {_hm(ac)}, sleeper at {_hm(other)}"
    out.append(Option(kind="tatkal", icon="bolt", title="Tatkal", line=line + ("" if now < other or now > other + timedelta(minutes=30) else ", already open"), url=IRCTC))
    out.append(Option(kind="stay", icon="hotel", title="Stay one more night", line="Saarthi moves the rest of the plan and shows it first",
                      ask=f"My ticket to {b} did not confirm. Move my journey to tomorrow and keep me in {a} one more night"))
    return out
