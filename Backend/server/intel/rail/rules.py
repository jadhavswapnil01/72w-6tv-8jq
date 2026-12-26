"""The rules of Indian Railways that a plan needs, as data: they changed twice in a year. `RAIL_RULES` (JSON, the same names) corrects one
of them on the server without a new version. As of December 2026: charts since 30 December 2025, refunds since April 2026.

All times are the clock on the wall in India, as the plan writes them."""
from __future__ import annotations

import json
import logging
import os
from dataclasses import dataclass, fields, replace
from datetime import datetime, time, timedelta
from functools import lru_cache
from typing import Optional

logger = logging.getLogger(__name__)


@dataclass(frozen=True)
class Rules:
    morning_from: str = "05:01"                 # trains leaving between these have their chart the evening before
    morning_to: str = "14:00"
    evening_chart: str = "20:00"
    first_h: float = 10                         # the others so many hours before
    final_min: int = 30                         # the last chart
    sold_until_min: int = 15                    # free seats are sold until so long before it leaves
    boarding_until_min: int = 30                # the boarding station can be changed until then
    full_h: float = 72                          # cancelled earlier than that: only the flat charge
    quarter_h: float = 24                       # until then a quarter is kept, then half
    half_h: float = 8                           # after that nothing comes back
    waitlist_charge: int = 60                   # kept for a waitlisted or RAC passenger, plus tax in AC
    tatkal_ac: str = "10:00"                    # the day before
    tatkal: str = "11:00"


FLAT = {"1A": 240, "EC": 240, "EA": 240, "2A": 200, "FC": 200, "3A": 180, "3E": 180, "CC": 180, "SL": 120, "2S": 60}     # for each passenger


@lru_cache(maxsize=4)
def _corrected(raw: str) -> Rules:
    try:
        known = {f.name for f in fields(Rules)}
        return replace(Rules(), **{k: v for k, v in json.loads(raw).items() if k in known})
    except Exception as exc:  # noqa: BLE001 - a slip in the setting must not take the trip down
        logger.warning("RAIL_RULES cannot be read: %r", exc)
        return Rules()


def rules() -> Rules:
    raw = os.getenv("RAIL_RULES", "").strip()
    return _corrected(raw) if raw else Rules()


def _t(v: str) -> time:
    return time.fromisoformat(v)


@dataclass(frozen=True)
class Chart:
    first: datetime
    final: datetime


def chart_times(dep: datetime, r: Optional[Rules] = None) -> Chart:
    """When it is known who has a seat on the train leaving at [dep]."""
    r = r or rules()
    if _t(r.morning_from) <= dep.time() <= _t(r.morning_to):
        first = datetime.combine(dep.date() - timedelta(days=1), _t(r.evening_chart))
    else:
        first = dep - timedelta(hours=r.first_h)
    return Chart(first, dep - timedelta(minutes=r.final_min))


@dataclass(frozen=True)
class Back:
    """What comes back for a ticket cancelled before [until]: [share] percent of the fare, less [flat] rupees a person."""
    until: datetime
    share: int
    flat: int = 0


def back(status: Optional[str], cls: Optional[str], dep: datetime, r: Optional[Rules] = None) -> list[Back]:
    """The steps in order; after the last one nothing comes back."""
    r = r or rules()
    if status in ("waitlist", "rac"):
        return [Back(dep - timedelta(minutes=r.final_min), 100, r.waitlist_charge)]
    before = lambda h: dep - timedelta(hours=h)  # noqa: E731
    return [Back(before(r.full_h), 100, FLAT.get((cls or "").upper(), 0)), Back(before(r.quarter_h), 75), Back(before(r.half_h), 50)]


def said() -> str:
    """The rules for the chat, so that they are written down once."""
    r = rules()
    return f"""INDIAN RAILWAYS, rules as of December 2026 (up to date: do not search the web for them)
- Charts: for trains leaving {r.morning_from} to {r.morning_to} the first is made by {r.evening_chart} the evening before, for others about {r.first_h:g} hours
  before departure; the last about {r.final_min} minutes before.
- Waiting list: an e-ticket still fully waitlisted after the chart is void by itself (the ticket, never the train: that runs), the money
  comes back minus about {r.waitlist_charge} rupees a person, and it does not allow boarding. RAC allows boarding with a shared berth.
- Boarding at a later station: allowed once the boarding station is changed online (RailOne or IRCTC), once, until about
  {r.boarding_until_min} minutes before departure; after that they cannot board at the first one. Without the change the seat may be given away.
- Free seats are sold until {r.sold_until_min} minutes before departure. Tatkal opens the day before: AC {r.tatkal_ac}, sleeper {r.tatkal}.
- Cancelling a confirmed ticket: a flat charge more than {r.full_h:g} hours before, 25 % until {r.quarter_h:g} hours, 50 % until {r.half_h:g} hours, then
  nothing comes back. A train cancelled by Railways: full refund by itself.
- A missed train: nothing comes back for a confirmed ticket (never send them to file a TDR for it) and it is not valid on another
  reserved train. What helps: an unreserved ticket for the next one from the counter, or the bus.
- PNR status: a train ticket on their Trip page has "Check for me". Platform, coach position and live running: nobody can look them up
  here. Say what the plan knows, then where to check: the RailOne app, 139 (call, or SMS "PNR" and the number), the station's boards.
- A late train: first where to see its running, then what the delay does to what comes next in their plan (a late check in:
  tell the stay), then how to use the time."""
