"""What a plan still lacks, as questions for the traveller. Most of a plan is worked out from what was shared; only
what is unclear or never mentioned is asked, as the quickest kind of answer there is:

  choice   tap one of a few options (the phone also offers "Something else" to type)
  yes_no   a plain yes or no
  text     longer: type it, or send a photo, a file or a voice note instead

Each question has a stable `id` so one that was asked is not asked again after the answers.
"""
from __future__ import annotations

from datetime import date, datetime, time, timedelta
from typing import Optional

from ..cities import km
from .plan import Item, Plan, at, day_of, has_time
from .split import split

MAX_GAPS = 6
HERE_NAMES = {"my location", "current location", "your location", "here", "my place", "where i am",
              "where i'm staying", "where i am staying", "my stay"}


def is_here(name: Optional[str]) -> bool:
    return bool(name) and name.strip().lower().rstrip(".") in HERE_NAMES


def _day_name(d: date) -> str:
    return d.strftime("%a %d %b").replace(" 0", " ")


def _q(key: str, text: str, kind: str, options: Optional[list[str]] = None, hint: Optional[str] = None) -> dict:
    return {"id": key, "text": text, "kind": kind, "options": options or [], "hint": hint}


def _located(sp) -> bool:
    return sp is not None and sp.lat is not None and sp.lng is not None


def _spot(it: Item):
    return it.place if it.kind != "travel" else (it.origin or it.to)


def _nights_without_stay(items: list[Item], today: date) -> list[date]:
    days = sorted({d for it in items for d in (day_of(it.start), day_of(it.end)) if d})
    if len(days) < 2:
        return []
    covered: set[date] = set()
    for it in items:
        a, b = day_of(it.start), day_of(it.end)
        if it.kind == "stay" and a:
            last = (b - timedelta(days=1)) if b and b > a else a
            d = a
            while d <= last:
                covered.add(d)
                d += timedelta(days=1)
        elif it.kind == "travel" and a and b and b > a:     # an overnight journey is the night
            d = a
            while d < b:
                covered.add(d)
                d += timedelta(days=1)
    first, last = days[0], days[-1]
    out, d = [], max(first, today)
    while d < last:
        if d not in covered:
            out.append(d)
        d += timedelta(days=1)
    return out


def questions_for(plan: Plan, here: Optional[dict], today: date, skip: tuple[str, ...] = ()) -> list[dict]:
    """Up to MAX_GAPS questions, the ones that change the plan most first."""
    items = [it for it in plan.items if (day_of(it.end) or day_of(it.start) or today) >= today]
    out: list[dict] = []

    def add(q: dict) -> None:
        if q["id"] not in skip and len(out) < MAX_GAPS and all(q["id"] != o["id"] for o in out):
            out.append(q)

    # 1. Where it starts: the first leg leaves from somewhere unknown.
    legs = sorted((it for it in items if it.kind == "travel"), key=lambda i: at(i.start) or at("2999-01-01"))
    if legs and not _located(legs[0].origin) and not here:
        add(_q("start", "Where does your trip start from?", "text", hint="A place or an address, or send a photo"))
    # 2. Where they sleep.
    trips = split(Plan(items=items), datetime.combine(today, time(12)))
    for d in sorted({d for t in trips for d in _nights_without_stay(t.items, today)})[:2]:
        add(_q(f"stay:{d.isoformat()}", f"Where do you stay on the night of {_day_name(d)}?", "text",
               hint="The hotel's name, or send the booking"))
    # 3. How they get between places far apart on the same day.
    by_day: dict[date, list[Item]] = {}
    for it in sorted(items, key=lambda i: (at(i.start) or at("2999-01-01"))):
        d = day_of(it.start)
        if d:
            by_day.setdefault(d, []).append(it)
    for d, day in by_day.items():
        stops = [it for it in day if it.kind != "travel" and _located(it.place)]
        for a, b in zip(stops, stops[1:]):
            if km(a.place.lat, a.place.lng, b.place.lat, b.place.lng) > 12 and not any(
                    it.kind == "travel" for it in day):
                add(_q(f"mode:{a.id}:{b.id}", f"How do you get from {a.place.name} to {b.place.name} on {_day_name(d)}?",
                       "choice", ["Own car or bike", "Cab", "Bus", "Train"]))
    for it in items:
        if it.kind == "travel" and it.mode == "other":
            add(_q(f"mode:{it.id}", f"How do you travel from {(it.origin.name if it.origin else 'there')} to "
                                    f"{(it.to.name if it.to else 'there')}?", "choice",
                   ["Own car or bike", "Cab", "Bus", "Train"]))
    # 4. Days with places but no times, and the order they go in.
    for d, day in by_day.items():
        visits = [it for it in day if it.kind == "visit"]
        if len(visits) >= 2 and not any(has_time(it.start) for it in visits):
            add(_q(f"start:{d.isoformat()}", f"When do you want to start on {_day_name(d)}?", "choice",
                   ["8:00 am", "9:00 am", "10:00 am", "Decide for me"]))
        if len(visits) >= 3 and not any(has_time(it.start) for it in visits):
            names = " then ".join(v.place.name for v in visits[:4] if v.place)
            add(_q(f"order:{d.isoformat()}", f"On {_day_name(d)}: {names}. Is that your order?", "choice",
                   ["Yes, that order", "Nearest place first"]))
    return out[:MAX_GAPS]
