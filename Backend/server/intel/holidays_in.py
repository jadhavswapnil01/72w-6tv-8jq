"""Public holidays in India by state (package `holidays`, MIT): what is closed, and what is full.

The dates of Eid and other feasts of the moon are worked out beforehand and may move by a day; the name says so ("estimated")."""
from __future__ import annotations

import logging
import re
from datetime import date
from functools import lru_cache
from typing import Optional

logger = logging.getLogger(__name__)
_OLD = {"orissa": "OD", "uttaranchal": "UK", "pondicherry": "PY", "delhi": "DL", "nctofdelhi": "DL", "andamanandnicobar": "AN",
        "dadraandnagarhavelianddamananddiu": "DH", "damananddiu": "DH"}
# Nearly everything run by the state is shut on these three; on the others sights are open and full.
NATIONAL = {(1, 26): "Republic Day", (8, 15): "Independence Day", (10, 2): "Gandhi Jayanti"}


def _plain(name: str) -> str:
    return re.sub(r"[^a-z]", "", name.lower().replace("&", "and"))


@lru_cache(maxsize=1)
def _codes() -> dict[str, str]:
    from holidays.countries.india import India
    names = {_plain(k): v for k, v in getattr(India, "subdivisions_aliases", {}).items()}
    return {**names, **{c.lower(): c for c in India.subdivisions}, **_OLD}


@lru_cache(maxsize=256)
def _year(code: Optional[str], year: int) -> dict[date, str]:
    from holidays.countries.india import India
    return dict(India(subdiv=code, years=year))


def on(day: date, state: Optional[str] = None) -> Optional[str]:
    """The holiday on a day in a state ("Christmas"), or None."""
    if (day.month, day.day) in NATIONAL:
        return NATIONAL[day.month, day.day]
    try:
        name = _year(_codes().get(_plain(state or "")), day.year).get(day)
    except Exception as exc:  # noqa: BLE001 - a day without its holiday is still a day
        logger.info("holidays: %s", type(exc).__name__)
        return None
    return name.split(";")[0].strip() if name else None


def shut(day: date) -> bool:
    """Whether what the state runs is usually closed that day."""
    return (day.month, day.day) in NATIONAL
