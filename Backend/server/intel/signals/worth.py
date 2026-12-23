"""What a report is worth to a traveller: an area to mind, something to know about, or nothing (design 13, test 3).

A zone warns of what goes on, what comes back, and what an authority keeps people away from. A crime that happened once
is over by the time the papers write about it: good to know, no reason to keep away. The same kind of crime again and
again in one place is a reason.
"""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Literal, Optional

from geoalchemy2.shape import to_shape
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..geo import shapes
from ..models import Event

CRIME = {"violent_crime", "street_crime", "harassment"}
TOLD_FOR = timedelta(days=7)                    # how long something that is over is still told
FRESH, FRESH_GRAVE = timedelta(hours=6), timedelta(hours=24)      # right after violence the place may still be unsafe
GRAVE = 0.85
CLEARED = timedelta(hours=24)                   # a crash is off the road by then
PATTERN = 3                                     # this many different crimes of a kind ...
PATTERN_M, PATTERN_FOR = 500.0, timedelta(days=90)                # ... this close together, within this time
PATTERN_M2 = 2e6                                # a place known less exactly than this shows no pattern

_SERIES = re.compile(r"\b(every (day|night|evening|week|weekend)|daily(?! wage)|nightly|often|frequent|frequently|"
                     r"regularly|repeated (thefts?|robber|snatch|incidents?|cases?|attacks?)|(series|spate|string|wave) of|"
                     r"(rise|surge|spurt) in)\b", re.I)
_CRASH = re.compile(r"accident|crash|collision|collid|overturn|pile-?up|run over|\bhit by|rammed", re.I)
_STAYS = re.compile(r"pothole|repair|dug|cave[sd]?[ -]?in|sinkhole|black ?spot|blind (curve|turn)|unlit|broken|narrow|"
                    r"accident[- ]prone|frequent", re.I)


@dataclass(frozen=True)
class Worth:
    outcome: Literal["zone", "past", "nothing"]
    until: Optional[datetime] = None            # over by then, whatever the kind's usual timetable says


def judge(ev: Event, now: datetime, by_authority: bool = False, others: int = 0) -> Worth:
    """[by_authority]: an official alert, or the police say so. [others]: different crimes of this kind close by lately."""
    start = ev.time_start or now
    if by_authority or start > now:
        return Worth("zone")
    told = f"{(ev.recurrence or {}).get('recurring') or ''} {ev.subtype or ''} {ev.summary or ''}"
    if ev.category in CRIME:
        if others + 1 >= PATTERN or _SERIES.search(told):
            return Worth("zone")
        fresh = start + (FRESH_GRAVE if ev.severity >= GRAVE else FRESH)
        if ev.category == "violent_crime" and now < fresh:
            return Worth("zone", fresh)
        return Worth("past", start + TOLD_FOR) if now < start + TOLD_FOR else Worth("nothing")
    if ev.category == "road_hazard" and _CRASH.search(told) and not _STAYS.search(told):
        return Worth("zone", start + CLEARED) if now < start + CLEARED else Worth("nothing")
    return Worth("zone")


async def others_near(s: AsyncSession, ev: Event, now: datetime) -> int:
    """How many different crimes of the same kind were reported close to [ev] in the last months, over or not."""
    if ev.category not in CRIME or ev.geom is None:
        return 0
    place = to_shape(ev.geom)
    if shapes.area_m2(place) > PATTERN_M2:
        return 0
    return int((await s.execute(select(func.count(Event.id)).where(
        Event.id != ev.id, Event.category == ev.category, Event.status != "refuted",
        func.coalesce(Event.place_kind, "") != "city", Event.time_start > now - PATTERN_FOR,
        func.ST_DWithin(func.Geography(Event.geom), func.Geography(func.ST_GeomFromText(place.wkt, 4326)), PATTERN_M))
    )).scalar_one())
