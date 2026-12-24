"""Whether a day is right for a plan: is it open, dry and quiet, or is another day this week better? In one line, with its reason."""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Any, Iterable, Optional

from .. import holidays_in
from ..now import OUTDOOR, _bad_zone
from . import hours
from .draft import IST, open_that_day

AHEAD = 7                                               # days that are compared
LATE = 14 * 60                                          # from here on "today" is no day any more
FULL = 0.8                                              # so much of the best day's worth is as good as the best


@dataclass
class Look:
    """What a day gives and what it takes away, from a plan with these stops."""
    day: date
    score: float = 0.0
    closed: list[str] = field(default_factory=list)
    wet: Optional[int] = None                           # chance of rain, where it spoils something
    rain: Optional[int] = None                          # the chance itself, where a forecast reaches
    zone: Optional[str] = None                          # an area to avoid that takes half of the plan
    holiday: Optional[str] = None
    state: Optional[str] = None                         # of India, for its holidays


def look(stops: list[tuple[Any, list]], day: date, *, city: Any, weather: dict, zones: list, roof: bool = False) -> Look:
    """[stops]: the places and what the guide says of their hours."""
    out, light = Look(day, holiday=holidays_in.on(day, getattr(city, "state", None)), state=getattr(city, "state", None)), hours.light_of(city.lat, city.lng, day)
    out.rain = ((weather or {}).get(day.isoformat()) or {}).get("rain_pct")
    rain = out.rain or 0
    morning = datetime.combine(day, datetime.min.time(), tzinfo=IST).replace(hour=9)
    worth = total = bad = 0.0
    for p, facts in stops:
        v = 0.4 + 0.6 * min(1.0, p.popularity or 0)
        total += v
        spans, sure = open_that_day(p, facts, day, light)
        if zones and (z := _bad_zone(p.lat, p.lng, zones, morning)) is not None:
            bad += v
            out.zone = out.zone or z.title
        elif sure and not spans:
            out.closed.append(p.name)
        elif p.category in OUTDOOR and rain >= 60:
            worth += 0.35 * v
        else:
            worth += v * (0.85 if p.category in OUTDOOR and rain >= 40 else 1.0)
    if bad < total / 2:
        out.zone = None
    if rain >= 60 and any(p.category in OUTDOOR for p, _ in stops):
        out.wet = round(rain)
    out.score = worth / total if total else 0.0
    if roof and rain >= 60:                             # what it was made for
        out.score, out.wet = max(out.score, 0.95), None
    return out


def _and(items: list[str]) -> str:
    return items[0] if len(items) == 1 else f"{items[0]} and {len(items) - 1} more" if len(items) > 2 else " and ".join(items)


def _name(day: date, today: date) -> str:
    return "today" if day == today else "tomorrow" if day == today + timedelta(days=1) else f"{day:%A}" if (day - today).days < 7 else f"{day.day} {day:%B}"


def _when(day: date, today: date) -> str:
    n = _name(day, today)
    return n if n[0].islower() else f"on {n}"


def _against(x: Look, today: date) -> tuple[str, str]:
    """The icon and the words for what speaks against a day."""
    when = _when(x.day, today)
    if x.zone:
        return "warning", f"{x.zone}: better not {when}"
    if x.closed:
        return "event_busy", f"{_and(x.closed)} closed {when}"
    if x.wet:
        return "rainy", f"Rain is likely {when} ({x.wet}%)"
    return "schedule", f"Less is open {when}"


def of_holiday(day: date, state: Optional[str]) -> Optional[dict]:
    """What a holiday means for a day out."""
    if not (name := holidays_in.on(day, state)):
        return None
    if holidays_in.shut(day):
        return {"date": day.isoformat(), "icon": "event_busy", "text": f"{name}: museums and offices are often shut"}
    return {"date": day.isoformat(), "icon": "groups", "text": f"{name}: open, and full. Start early"}


def said(looks: list[Look], now: datetime, asked: Optional[date] = None, roof: bool = False, holiday: bool = True) -> Optional[dict]:
    """{"verdict": good | better_on | avoid, "date", "icon", "text"} for the day asked, else for today or, late in the day, tomorrow.
    [holiday]: whether it speaks of one; a list says it once for all."""
    today, by_day = now.date(), {x.day: x for x in looks}
    day = asked or (today if now.hour * 60 + now.minute < LATE else today + timedelta(days=1))
    x = by_day.get(day)
    if x is None:
        return None
    best = max((y for y in looks if asked or y.day >= day), key=lambda y: (round(y.score, 2), -abs((y.day - day).days)), default=x)
    if x.zone:
        icon, text = _against(x, today)
        return {"verdict": "avoid", "date": day.isoformat(), "icon": icon, "text": text}
    if x.score < FULL * best.score or best.score - x.score >= 0.25:
        icon, text = _against(x, today)
        return {"verdict": "better_on", "date": best.day.isoformat(), "icon": icon, "text": f"{text}; {_name(best.day, today)} is better"}
    if holiday and x.holiday:
        return {"verdict": "good", **of_holiday(day, x.state)}
    if x.wet:
        return {"verdict": "good", "date": day.isoformat(), "icon": "umbrella", "text": f"Rain is likely {_when(day, today)} ({x.wet}%), as on the days around it"}
    if x.closed:
        return {"verdict": "good", "date": day.isoformat(), "icon": "event_busy", "text": f"{_and(x.closed)} closed {_when(day, today)}, the rest is open"}
    why = ": all under a roof" if roof and (x.rain or 0) >= 60 else ": dry" if x.rain is not None and x.rain < 30 else ""
    return {"verdict": "good", "date": day.isoformat(), "icon": "check_circle", "text": f"Good {_when(day, today)}{why}"}


def week(stops: list[tuple[Any, list]], *, city: Any, weather: dict, zones: Iterable, now: datetime, asked: Optional[date] = None, roof: bool = False) -> list[Look]:
    """The days around the one asked, or from today on."""
    first, zones = max(now.date(), asked - timedelta(days=3)) if asked else now.date(), list(zones)
    return [look(stops, first + timedelta(days=i), city=city, weather=weather, zones=zones, roof=roof) for i in range(AHEAD)]
