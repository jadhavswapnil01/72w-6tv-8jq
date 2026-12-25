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
from .plan import MODES, Item, Plan, at, day_of, has_time
from .split import split
from .towns import open_nights, sleeps

MAX_GAPS = 3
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


def questions_for(plan: Plan, here: Optional[dict], today: date, skip: tuple[str, ...] = (), days: Optional[set[date]] = None) -> list[dict]:
    """Up to MAX_GAPS questions, the ones that change the plan most first. [days]: the ones just spoken of; the rest of the trip is no
    business of a ticket for one day."""
    items = [it for it in plan.items if (day_of(it.end) or day_of(it.start) or today) >= today]
    out: list[dict] = []

    def add(q: dict) -> None:
        if q["id"] not in skip and len(out) < MAX_GAPS and all(q["id"] != o["id"] for o in out):
            out.append(q)

    # 1. Where it starts: the first leg leaves from somewhere unknown.
    legs = sorted((it for it in items if it.kind == "travel"), key=lambda i: at(i.start) or at("2999-01-01"))
    if legs and not _located(legs[0].origin) and not here:
        add(_q("start", "Where does your trip start from?", "text", hint="A place or an address, or send a photo"))
    # 2. A journey of which only one end is known.
    for it in legs:
        if it.to is None and it.origin is not None and (days is None or not it.start or day_of(it.start) in days):
            day = f" on {_day_name(day_of(it.start))}" if it.start else ""
            add(_q(f"to:{it.id}", f"Where does the {MODES.get(it.mode or 'other', MODES['other'])[0].lower()} from {it.origin.name}{day} go to?", "text",
                   hint="The town or the station, or send the ticket"))
    # 3. Where they sleep.
    trips = split(Plan(items=items), datetime.combine(today, time(12)))
    for d, town in sorted({d: where[0] for t in trips for d in open_nights(t.items) if d >= today and (days is None or d in days) and (where := sleeps(t.items, d))}.items())[:2]:
        add(_q(f"stay:{d.isoformat()}", f"Where do you stay in {town} on the night of {_day_name(d)}?", "text",
               hint="The hotel's name, or send the booking"))
    # 4. How they get between places far apart on the same day.
    by_day: dict[date, list[Item]] = {}
    for it in sorted(items, key=lambda i: (at(i.start) or at("2999-01-01"))):
        d = day_of(it.start)
        if d and (days is None or d in days):
            by_day.setdefault(d, []).append(it)
    for d, day in by_day.items():
        stops = [it for it in day if it.kind != "travel" and not it.town and _located(it.place)]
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
    # 5. Days with places but no times, and the order they go in.
    for d, day in by_day.items():
        visits = [it for it in day if it.sight]
        if d > today and len(visits) >= 2 and not any(has_time(it.start) for it in visits):
            add(_q(f"start:{d.isoformat()}", f"When do you want to start on {_day_name(d)}?", "choice",
                   ["8:00 am", "9:00 am", "10:00 am", "Decide for me"]))
        if len(visits) >= 3 and not any(has_time(it.start) for it in visits):
            names = " then ".join(v.place.name for v in visits[:4] if v.place)
            add(_q(f"order:{d.isoformat()}", f"On {_day_name(d)}: {names}. Is that your order?", "choice",
                   ["Yes, that order", "Nearest place first"]))
    return out[:MAX_GAPS]
