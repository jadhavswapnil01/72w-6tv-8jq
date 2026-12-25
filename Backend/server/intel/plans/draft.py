"""A day in a town as Saarthi proposes it: what the guide knows of its places, when they are open on that day, the weather, risk
zones, what the traveller likes and what their trip already holds, worked out by day.py into times and ways.

[draft] reads all that and asks the roads, [work_out] is the part without a database, [card] is what the phone draws and
[told] what the model hears of it. The model chooses words, never times. [rework] gives a day new times after they changed it."""
from __future__ import annotations

import asyncio
import logging
import re
import time
from collections import Counter
from dataclasses import dataclass, field, replace
from datetime import date, datetime, timedelta, timezone
from typing import Any, Iterable, Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km, norm
from ..geo import names
from ..kb import guide, pictures
from ..me import likes
from ..me.taste import hours_of
from ..models import City, Fact, Place
from ..now import OUTDOOR, _bad_zone, _zones_near
from ..trips.advice import EARLY_MIN
from ..trips.plan import Plan, Spot, arrives, day_of, has_time, moment
from ..trips.plan import at as time_of
from . import day as day_mod
from . import hours
from .day import Day, Point, Stop, Visit, Way, ride
from .when import When

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))

WHOLE = (9 * 60, 20 * 60 + 30)                          # a day, when they do not say from when to when
PACE = {"easy": (3, 1.25), "normal": (5, 1.0), "full": (7, 0.8)}        # places in a whole day, stays against the usual ones
AROUND_KM = 45.0                                        # further away belongs to another day
CHOICES = 24                                            # places the day is chosen from
NOT_SIGHTS = (*guide.SERVICE, "accommodation", "food", "nightlife")
STAY = {"museum": 90, "heritage": 75, "nature": 120, "zoo": 120, "activity": 120, "trek": 180, "beach": 90, "viewpoint": 45,
        "religious": 40, "waterfall": 60, "lake": 60, "park": 60, "market": 60, "shopping": 60}
# When places of a kind are usually open, where nobody says; outside it is the daylight.
USUAL = {"market": ((600, 1290),), "shopping": ((600, 1290),), "religious": ((360, 750), (960, 1230)), "museum": ((600, 1020),),
         "park": ((390, 1110),), "zoo": ((570, 1020),), "activity": ((600, 1080),)}
KINDS = {k: re.compile(rf"\b(?:{w})", re.I) for k, w in {
    "religious": "temple|mandir|church|mosque|masjid|dargah|gurudwara|gurdwara|shrine|spiritual|relig|pilgrim|monaster|मंदिर|मन्दिर|देवळ|दर्शन",
    "museum": "museum|galler|art\\b|science|संग्रहालय", "heritage": "fort|palace|histor|heritage|monument|ruin|architect|wada|kila|qila|किला|किल्ल|महल|इतिहास",
    "nature": "natur|hill|waterfall|forest|wildlife|bird|jungle|valley|पहाड़|झरन|धबधब", "viewpoint": "view|sunset|sunrise|scenic|panoram|सूर्यास्त",
    "park": "park|garden|picnic|बाग|उद्यान", "lake": "lake|boat|झील|तलाव", "beach": "beach|sea\\b|समुद्र", "trek": "trek|hik",
    "market": "market|bazaa?r|shop|souvenir|handicraft|saree|बाज़ार|बाजार", "shopping": "shop|mall|souvenir|handicraft|saree", "zoo": "zoo|animal|safari",
}.items()}
HIDDEN = re.compile(r"\b(?:hidden|off ?beat|unexplored|less (?:crowded|known|touristy)|quiet|secret|away from (?:the )?crowds?)\b", re.I)
_SUNSET = re.compile(r"sun ?set|evening|dusk|golden hour|twilight", re.I)
_EARLY = re.compile(r"sun ?rise|early (?:in the )?morning|dawn|before (?:7|8|9)", re.I)
_MORNING = re.compile(r"\bmornings?\b", re.I)
_VEG = re.compile(r"\b(?:veg(?:etarian|an)?|jain|satvik|shakahari)\b", re.I)
_OUTSIDE = re.compile(r"\b(?:beach|garden|park|walk|hill|point|view\w*|boat|lake|trek|hike|waterfall|zoo|safari|cycling|kayak\w*|sunset|sunrise)\b", re.I)
_CLIMB = re.compile(r"\b(?:trek\w*|hik\w*|climb\w*|steps|stairs|steep)\b", re.I)


@dataclass
class Ask:
    when: When
    wishes: str = ""                                    # what the day should be about
    likes: str = ""                                     # what they told Saarthi they are interested in
    pace: Optional[str] = None
    without: list[str] = field(default_factory=list)
    before: set[str] = field(default_factory=set)       # places of the plan on their screen, which this one changes
    diet: str = ""
    gentle: bool = False                                # small children, old parents, a bad knee: nothing to climb
    wet: bool = False                                   # they say it rains
    more: int = 0                                       # so many places more than their pace has
    only: Optional[set[str]] = None                     # nothing but these places, by key
    fits: dict[int, float] = field(default_factory=dict)        # how well places fit what the day is about, 0 to 1, where that is known already
    alike: bool = False                                 # a day of one kind on purpose: the third temple counts as much as the first
    order: Optional[list[str]] = None                   # and in this order
    stays: dict[str, int] = field(default_factory=dict)         # minutes they want somewhere, by key
    at: dict[str, int] = field(default_factory=dict)            # a time they set themselves, by key
    named_at: Optional[int] = None                      # when they want to be at the one place they named
    begun: Optional[dict] = None                        # today's plan as far as it has begun, {"stops", "from"}: it stays, only the rest is planned
    on_time: bool = False                               # the next step stays the next one: they are on their way since [when.start]
    fit: bool = False                                   # the day runs late: what no longer fits is left out, the least important first
    own: set[str] = field(default_factory=set)          # what they put there themselves, by key: it goes last
    taste: Any = None                                   # me/taste.py Taste: what they like, from what they did


@dataclass
class Town:
    city: Any
    places: list
    facts: dict[int, list] = field(default_factory=dict)
    eat: list = field(default_factory=list)
    zones: list = field(default_factory=list)
    weather: dict[str, dict] = field(default_factory=dict)
    fits: dict[int, float] = field(default_factory=dict)        # how well a place fits the wishes, 0 to 1
    liked: dict[int, float] = field(default_factory=dict)       # and what they like in general
    suits: dict[int, Any] = field(default_factory=dict)         # me/taste.py Fit: how well it suits them, and why
    named: set[int] = field(default_factory=set)
    others: list[Stop] = field(default_factory=list)            # places that only Google knows


@dataclass
class Made:
    """One day, and what has to be told with it."""
    day: date
    plan: Day
    here: Optional[Point] = None
    weather: Optional[dict] = None
    notes: list[dict] = field(default_factory=list)             # {"icon", "text"}
    replaces: list[str] = field(default_factory=list)           # trip items of an earlier plan from the chat
    instead: list[dict] = field(default_factory=list)           # their own plans that this day leaves out: {"item_id", "name"}
    about: dict[str, dict] = field(default_factory=dict)        # by stop key: the place, its hours, ticket, trip item
    begun: Optional[dict] = None                                # see Ask
    chosen: bool = False                                        # they chose its steps themselves
    fit: bool = False                                           # see Ask


# ------------------------------------------------------------------------------------------------- one place

def _said_hours(p: Any, facts: Iterable) -> list[str]:
    out = []
    for f in facts:
        if f.topic == "hours":
            out.append(f.text)
            v = f.value if isinstance(f.value, dict) else {}
            if v.get("open") and v.get("close"):
                out.append(f"{v['open']} to {v['close']}")
    d = p.details or {}
    return out + [str(x) for x in ((d.get("card") or {}).get("hours"), (d.get("wikivoyage") or {}).get("hours")) if x]


def open_that_day(p: Any, facts: Iterable, day: date, light: hours.Span) -> tuple[tuple[hours.Span, ...], bool]:
    """When it is open, and whether somebody says so (else it is what such places usually do)."""
    osm = (p.details or {}).get("opening_hours")
    found = hours.open_on(day, osm=osm if isinstance(osm, str) else "", texts=_said_hours(p, facts), light=light)
    daylight = (light[0], light[1] + 15)
    if found is None:
        return USUAL.get(p.category, (daylight,) if p.category in OUTDOOR else ((540, 1050),)), False
    if p.category in OUTDOOR:                            # open all night, and still nothing to see in the dark
        found = [(max(a, daylight[0]), min(b, daylight[1])) for a, b in found if min(b, daylight[1]) - max(a, daylight[0]) >= 30]
    return tuple(found), True


def stay_known(p: Any, facts: Iterable) -> Optional[int]:
    """Minutes people spend there, where the guide says so."""
    f = next((f for f in facts if f.topic == "duration" or f.key.startswith("duration")), None)
    v = f.value if f is not None else None
    if isinstance(v, dict):
        known = [float(v[k]) for k in ("min", "max", "value") if isinstance(v.get(k), (int, float))]
        v = sum(known) / len(known) if known else None
    minutes = int(v * 60) if isinstance(v, (int, float)) and 0 < v <= 12 else None
    return minutes or minutes_of(((p.details or {}).get("card") or {}).get("time_needed")) or minutes_of(f.text if f is not None else None)


def _stay(p: Any, facts: Iterable) -> int:
    return max(20, min(stay_known(p, facts) or STAY.get(p.category, 60), 240))


def minutes_of(said: Optional[str]) -> Optional[int]:
    """"1-2 hours" is an hour and a half, "45 minutes", "half a day"."""
    t = (said or "").lower()
    if m := re.search(r"(\d+(?:\.\d+)?)\s*(?:(?:-|–|to|or)\s*(\d+(?:\.\d+)?)\s*)?(hours?|hrs?|minutes?|mins?)\b", t):
        a, b = float(m.group(1)), float(m.group(2) or m.group(1))
        return int((a + b) / 2 * (60 if m.group(3)[0] == "h" else 1))
    return 240 if re.search(r"half[ -](?:a )?day", t) else 360 if re.search(r"(?:full|whole)[ -]day", t) else 60 if re.search(r"\ban hour\b", t) else None


def _ticket(facts: Iterable) -> Optional[int]:
    """What an Indian adult pays, in rupees; 0 is free, None not known."""
    f = next((f for f in facts if f.key == "entry_fee.indian_adult"), None)
    if f is None:
        return None
    v = f.value
    if isinstance(v, dict):
        v = next((v[k] for k in ("min", "value", "amount", "max") if isinstance(v.get(k), (int, float))), None)
    if not isinstance(v, (int, float)):
        m = re.search(r"(?:₹|rs\.?|inr)\s*(\d[\d,]*)|(\d[\d,]*)\s*(?:rupees|rs\b)", f.text or "", re.I)
        v = int((m.group(1) or m.group(2)).replace(",", "")) if m else 0 if re.search(r"\bfree\b", f.text or "", re.I) else None
    return int(v) if v is not None and 0 <= v < 20_000 else None


def _suits(p: Any, facts: Iterable, light: hours.Span, hot: bool, wet: bool) -> tuple[tuple[int, int, float], ...]:
    """The hours at which it is at its best, or too hot. Rain takes the sunset away."""
    if wet and p.category in OUTDOOR:
        return ()
    said = " ".join([*(f.text for f in facts if f.key == "best_time.of_day"), str(((p.details or {}).get("card") or {}).get("best_time") or "")])
    out = []
    if p.category in ("viewpoint", "beach", "lake") or _SUNSET.search(said):
        out.append((light[1] - 75, light[1] + 15, 0.45))
    if _EARLY.search(said):
        out.append((light[0], light[0] + 150, 0.3))
    elif _MORNING.search(said):
        out.append((light[0], 11 * 60, 0.2))
    if p.category in ("market", "shopping"):
        out.append((17 * 60, 20 * 60 + 30, 0.25))
    if hot and p.category in (*OUTDOOR, "heritage"):
        out.append((12 * 60, 16 * 60, -0.35))
    return tuple(out)


def _unnamed(wishes: str, known: Iterable[str]) -> str:
    """The wishes without the places they named: the River Palace is no wish for palaces."""
    words = {norm(w) for n in known for w in n.split()}
    return " ".join(w for w in wishes.split() if norm(w) not in words)


def _wished(text: str) -> set[str]:
    return {k for k, rx in KINDS.items() if text and rx.search(text)}


# -------------------------------------------------------------------------------------------- what the trip holds

@dataclass
class _Trip:
    start: Optional[int] = None
    end: Optional[int] = None
    here: Optional[Point] = None                                         # where they sleep
    on: Optional[Point] = None                                           # where the day goes on from: they arrive there, or are there now
    came: str = ""                                                       # "Train 12345 gets in at about 8:30 pm"
    fixed: list[tuple[Any, Stop]] = field(default_factory=list)          # their own items of the day
    begun: list[tuple[Any, Stop]] = field(default_factory=list)          # those that have begun by now, or are over
    others: list[Spot] = field(default_factory=list)                     # what they see on other days
    replaces: list[str] = field(default_factory=list)


def _point(sp: Optional[Spot]) -> Optional[Point]:
    return (sp.lat, sp.lng) if sp is not None and sp.lat is not None and sp.lng is not None else None


def _there(sp: Optional[Spot], city: Any) -> bool:
    """Whether a spot of the trip is in this town, as far as it says."""
    if sp is None:
        return True
    if p := _point(sp):
        return km(*p, city.lat, city.lng) <= AROUND_KM
    return not sp.city or norm(sp.city) in {norm(a) for a in [city.name, *(city.aliases or [])]}


def _passes(a: Optional[Spot], b: Optional[Spot], city: Any) -> bool:
    """A journey from [a] to [b] leaves this town, or reaches it: not one within it, and not one between its neighbours."""
    p, q = _point(a), _point(b)
    if not (_there(a, city) and _there(b, city)) or p is None or q is None:
        return True
    return km(*q, city.lat, city.lng) - km(*p, city.lat, city.lng) > 3


def _minute(v: str) -> int:
    t = time_of(v)
    return t.hour * 60 + t.minute


def _trip_on(plan: Optional[Plan], day: date, city: Any, now: int = -1, still: Iterable[str] = ()) -> _Trip:
    """What their trip holds on that day. [now]: the minute, when it is today; [still]: what the plan on their screen has ahead."""
    out = _Trip()
    if plan is None or not plan.items:
        return out
    morning = datetime.combine(day, datetime.min.time())
    night = moment(plan, morning - timedelta(hours=1)).stay or moment(plan, morning + timedelta(hours=10)).stay
    if night is not None and _there(night.place, city):
        out.here = _point(night.place)                  # where they slept, else where they will
    for it in plan.items:
        if it.status == "cancelled" or it.kind == "stay":
            continue
        today, sp = day_of(it.start) == day, it.spot()
        if it.id.startswith("day_") and today:           # an earlier plan from the chat makes way, but not what has begun of it
            if not has_time(it.start) or _minute(it.start) > now:
                out.replaces.append(it.id)
            elif sp is not None and it.id[15:] not in still:
                out.others.append(sp)
        elif it.sight and today and sp is not None and _there(sp, city):
            begins = _minute(it.start) if has_time(it.start) else None
            stay = max(15, _minute(it.end) - begins if begins is not None and has_time(it.end) and day_of(it.end) == day else 60)
            (out.fixed if begins is None or begins > now else out.begun).append(
                (it, Stop(f"t:{it.id}", it.title or sp.name, sp.lat, sp.lng, stay=stay, value=1.0, at=begins, must=True)))
        elif it.sight and sp is not None:
            out.others.append(sp)
        elif it.kind == "travel":
            if today and has_time(it.start) and _there(it.origin, city):
                early, leaves = EARLY_MIN.get(it.mode or "", 10), _minute(it.start)
                o = it.origin
                (out.fixed if leaves > now else out.begun).append(
                    (it, Stop(f"t:{it.id}", o.name if o else it.label(), o.lat if o else None, o.lng if o else None, stay=early,
                              at=leaves - early, kind="leave", must=True)))
                out.end = min(out.end or leaves, leaves) if leaves > now and _passes(it.origin, it.to, city) else out.end
            there = arrives(it) if it.to is not None and _there(it.to, city) and _passes(it.to, it.origin, city) else None          # reckoned when the ticket does not say
            if there and there.date() == day and (out_by := there.hour * 60 + there.minute + (45 if it.mode == "flight" else 30)) > now:
                if out_by > (out.start or 0):
                    in_at = _clock(there.hour * 60 + there.minute) if has_time(it.end) else f"about {_clock(round((there.hour * 60 + there.minute) / 30) * 30)}"
                    out.came = f"{it.label()} gets in at {in_at}"
                out.start, out.on = max(out.start or 0, out_by), _point(it.to) or out.on
    return out


# ---------------------------------------------------------------------------------------------------- the day

def _clock(m: int) -> str:
    h, mi = m // 60 % 24, m % 60
    return f"{h % 12 or 12}{f':{mi:02d}' if mi else ''} {'am' if h < 12 else 'pm'}"


def _hhmm(m: int) -> str:
    return f"{m // 60 % 24:02d}:{m % 60:02d}"


def _of_day(hhmm: str) -> int:
    return int(hhmm[:2]) * 60 + int(hhmm[3:5])


def _once(places: list, facts: dict[int, list], towns: Iterable[str] = ()) -> list:
    """Each place once: the map and the guide sometimes have it twice under one name, and a fort is also the hill it stands on."""
    keep: list = []
    drop = {w for t in towns for w in re.findall(r"[a-z]{3,}", t.lower())}
    for p in sorted(places, key=lambda p: (-len(facts.get(p.id, ())), -(p.popularity or 0))):
        n = names.plain(p.name)
        if not any((d := km(p.lat, p.lng, k.lat, k.lng)) < 1.5 and (n == names.plain(k.name) or (d < 0.3 and names.similar(p.name, k.name))
                                                                   or names.same_sight(p.name, k.name, d, drop))
                   for k in keep if abs(p.lat - k.lat) < 0.015):
            keep.append(p)
    return keep


def _is(sp: Spot, p: Any) -> bool:
    if sp.place_id:
        return sp.place_id == p.id
    return names.similar(sp.name, p.name) and (sp.lat is None or km(sp.lat, sp.lng, p.lat, p.lng) < 1.5)


def _value(p: Any, town: Town, ask: Ask, wished: set[str], wet: bool, climb: bool) -> float:
    v = 0.3 + 0.7 * min(1.0, p.popularity or 0) + (0.1 * (p.rating - 4) if p.rating else 0)
    if HIDDEN.search(ask.wishes):
        v = 0.95 - 0.5 * min(1.0, p.popularity or 0)
    elif ask.taste and ask.taste.theirs("hidden"):       # quiet places come closer to the famous ones, or fall further behind
        v -= 0.4 * ask.taste["hidden"] * min(1.0, p.popularity or 0)
    if wished or town.fits:
        v = 0.75 * v + 0.6 * max(town.fits.get(p.id, 0.0), 0.9 if p.category in wished else 0.0)
    v += 0.25 * town.liked.get(p.id, 0.0) + (0.35 * town.suits[p.id].score if p.id in town.suits else 0)
    if f"p{p.id}" in ask.before:
        v += 0.4
    if wet:
        v = v * 0.4 if p.category in OUTDOOR else v * 0.85 if p.category in ("heritage", "sight") else v + 0.1
    return round(v * 0.35 if climb else v, 4)


def _soon(now: datetime) -> int:
    """When somebody who hears a plan now can set out."""
    return -(-(now.hour * 60 + now.minute + 15) // 5) * 5


def _ends(rows: Iterable[dict]) -> int:
    """When the last of these steps ends."""
    return max((_of_day(r["end"]) for r in rows), default=0)


def _window(ask: Ask, trip: _Trip, day: date, now: datetime, over: int) -> tuple[int, int]:
    """From when to when the day is planned. [over]: when what has begun of it ends."""
    start, end = ask.when.start, ask.when.end
    begins, ends = hours_of(ask.taste) if ask.taste else (None, None)
    if start is None:
        start = begins or (9 * 60 + 30 if ask.pace == "easy" else WHOLE[0])
    if day == now.date():
        start = max(start, over, 0 if ask.on_time and ask.order else _soon(now))
    start = max(start, trip.start or 0)
    if end is None:                                      # who begins in the afternoon goes on into the evening
        end = max(WHOLE[1], min(22 * 60, start + 240)) if start >= 16 * 60 else ends or WHOLE[1]
    return start, min(end, trip.end or 24 * 60)


def _rainy(weather: Optional[dict]) -> bool:
    return ((weather or {}).get("rain_pct") or 0) >= 60


def _one_day(town: Town, ask: Ask, day: date, now: datetime, here: Optional[Point], plan: Optional[Plan], known: dict, used: set[str]) -> Made:
    city, light, today = town.city, hours.light_of(town.city.lat, town.city.lng, day), day == now.date()
    minute = now.hour * 60 + now.minute if today else -1
    trip, wx = _trip_on(plan, day, city, minute, ask.before | {*(ask.only or ())}), town.weather.get(day.isoformat())
    out = Made(day, Day(), None, wx, replaces=trip.replaces, chosen=ask.only is not None, fit=ask.fit)
    wet = _rainy(wx) or ask.wet and today
    hot = bool(wx and (wx.get("max_c") or 0) >= 35)
    wished = _wished(_unnamed(ask.wishes, [p.name for p in town.places if p.id in town.named]))
    most, longer = PACE.get(ask.pace or "normal", PACE["normal"])
    morning = datetime.combine(day, datetime.min.time(), tzinfo=IST).replace(hour=9)
    towns = [city.name, *(city.aliases or [])]
    places = _once(town.places, town.facts, towns)

    def stop_of(p: Any, **more) -> Stop:
        facts = town.facts.get(p.id, [])
        spans, sure = open_that_day(p, facts, day, light)
        climb = ask.gentle and (p.category == "trek" or bool(_CLIMB.search(f"{p.name} " + " ".join(f.text for f in facts if f.topic != "hours"))))
        out.about[f"p{p.id}"] = {"place": p, "open": spans, "sure": sure, "ticket": _ticket(facts)}
        return Stop(**{"key": f"p{p.id}", "name": p.name, "lat": p.lat, "lng": p.lng, "stay": round(_stay(p, facts) * longer / 5) * 5,
                       "value": _value(p, town, ask, wished, wet, climb), "kind": "" if ask.alike or p.category in wished else p.category, "open": spans,
                       "suits": _suits(p, facts, light, hot, wet), "must": p.id in town.named, **more})

    def theirs(it: Any, s: Stop) -> tuple[Any, Stop]:
        """One of their own plans of that day, with what the guide knows of the place."""
        p = next((p for p in places if it.sight and _is(it.place, p)), None)
        if p is not None:
            s = replace(stop_of(p), at=s.at, stay=s.stay if s.at is not None else stop_of(p).stay, must=True)
            s = replace(s, open=None) if s.at is not None else s
        out.about.setdefault(s.key, {}).update(item=it)
        return p, s

    rows = list((ask.begun or {}).get("stops", [])) if today else []
    for it, s in trip.begun:                             # what has begun of their own plans
        _, known_as = theirs(it, s)
        if known_as.key in (ask.order or ()):            # late for it, and by their own list still on the way there
            trip.fixed.append((it, s))
            continue
        if it.sight:
            trip.others.append(it.place)
        if s.kind != "leave" and s.at + s.stay > minute and known_as.key not in {r.get("key") for r in rows}:         # they are there now
            rows.append(_row(town, out, 0, Visit(known_as, s.at, s.at + s.stay, None, 0, None), ""))
            trip.on = _point(it.place) or trip.on
    if rows:
        rows.sort(key=lambda r: r["start"])
        out.begun = {**(ask.begun or {}), "stops": rows}
    over = {r.get("key") for r in rows}
    used = used | over
    begins_there = today or ask.only is not None         # their own day may say where it begins, also a later one
    here = here if begins_there and here is not None and km(*here, city.lat, city.lng) <= AROUND_KM else None
    here = out.here = trip.on or here or trip.here
    start, end = _window(ask, trip, day, now, _ends(rows))
    if end - start < 60 and ask.order is None:
        leaves = next((it for it, s in trip.fixed if s.kind == "leave"), None)
        out.notes.append({"icon": "schedule", "text": f"No time for a plan: {leaves.label()} leaves at {_clock(_minute(leaves.start))}" if leaves
                          else f"No time for a plan: {trip.came}" if trip.came and start == trip.start else "The day is nearly over: tomorrow is free to plan"})
        return out

    stops, own = [], set()
    for it, s in trip.fixed:
        name, (p, s) = s.name, theirs(it, s)
        if s.key in over:
            continue
        if ask.wet and wet and it.sight and ((p is not None and p.category in OUTDOOR) or p is None and _OUTSIDE.search(name)):
            out.instead.append({"item_id": it.id, "name": name})
            out.notes.append({"icon": "umbrella", "text": f"{name} is outdoors: left out while it rains"})
            continue
        if p is not None:
            own.add(p.id)
        stops.append(s)
    free = []
    for p in places:
        if p.id in own or f"p{p.id}" in used or any(_is(sp, p) for sp in trip.others) and p.id not in town.named:
            continue
        if ask.only is not None and f"p{p.id}" not in ask.only:
            continue
        if p.id not in town.named and any(names.same_place(w, p.name, *towns) for w in ask.without):
            continue
        if p.id not in town.named and (km(p.lat, p.lng, city.lat, city.lng) > AROUND_KM or p.id in town.suits and town.suits[p.id].never):
            continue
        if town.zones and (z := _bad_zone(p.lat, p.lng, town.zones, morning)) is not None:
            if p.id in town.named:
                out.notes.append({"icon": "warning", "text": f"{p.name} is left out: {z.title}"})
            continue
        free.append(stop_of(p))
    free += [s for s in town.others if s.key not in used and not any(norm(s.name) == norm(x.name) for x in free)]
    if not (free or stops) and ask.only is None and any(f"p{p.id}" in used or any(_is(sp, p) for sp in trip.others) for p in places):
        out.notes.append({"icon": "event_available", "text": f"All I know in {city.name} is on your other days already"})
    one = {f"p{next(iter(town.named))}": ask.named_at} if ask.named_at is not None and len(town.named) == 1 else {}
    free = [replace(s, stay=ask.stays.get(s.key, s.stay), firm=s.key in ask.stays, at=ask.at.get(s.key, one.get(s.key)),
                    value=s.value + (0.35 if s.key in ask.own else 0)) for s in free]

    def way(a: Point, b: Point) -> Way:
        return known.get((a, b)) or _guess(a, b, known.get("slower", 1.0))
    stops += [replace(m, at=ask.at[m.key], open=None) for m in (day_mod.LUNCH, day_mod.DINNER) if m.key in ask.at and ask.order is None]
    if ask.order is not None:
        steps = _ordered(ask, stops, free)
        if today and ask.on_time and steps and here and steps[0].lat is not None and \
                -(-(start + way(here, (steps[0].lat, steps[0].lng)).minutes) // 5) * 5 < now.hour * 60 + now.minute:
            start = max(start, _soon(now))               # they could have been there by now, so they are not on their way
        out.plan = (day_mod.fitted if ask.fit else day_mod.in_order)(steps, start, end, here=here, way=way)
    else:
        free.sort(key=lambda s: (not s.must, -s.value))
        most = max(1, round(most * min(1.0, (end - start) / (9 * 60))) + ask.more, sum(s.must for s in free))
        out.plan = day_mod.best(stops + free[:CHOICES + len(town.named)], start, end, here=here, most=most,
                                spare=0 if ask.pace == "easy" else 1, lie_in=90 if ask.pace == "easy" else 45, way=way,
                                meals=_meals(ask, over))
    out.notes += _notes(out, wet, hot, start, end)
    if trip.came and start == trip.start and not any(v.stop.kind != "meal" for v in out.plan.visits):
        out.notes.insert(0, {"icon": "schedule", "text": f"Too late for a plan: {trip.came}"})
    return out


def _ordered(ask: Ask, fixed: list[Stop], free: list[Stop]) -> list[Stop]:
    """The day in the order they gave it, with their meals; what their trip holds comes in at its time."""
    have = {s.key: s for s in [*fixed, *free, replace(day_mod.LUNCH, open=None), replace(day_mod.DINNER, open=None)]}
    out = [replace(have[k], stay=ask.stays.get(k, have[k].stay), firm=k in ask.stays, at=ask.at.get(k, have[k].at)) for k in ask.order if k in have]
    if out and out[-1].key == "dinner" and out[-1].at is None:      # nobody has dinner at five because the last place closed
        out[-1] = replace(out[-1], open=((day_mod.DINNER.open[0][0], 24 * 60),))
    for s in fixed:
        if s.key not in ask.order:
            out.insert(next((i for i, x in enumerate(out) if x.at is not None and s.at is not None and x.at > s.at), len(out)), s)
    return out


def _meals(ask: Ask, over: set) -> list[str]:
    """The meals a day may have: none they have had, took out or do not want."""
    no = " ".join(ask.without)
    return [m for m in ("lunch", "dinner") if m not in over and (ask.only is None or m in ask.only) and not re.search(rf"\b(?:{m}|meals?|food stops?)\b", no, re.I)]


def _guess(a: Point, b: Point, slower: float) -> Way:
    w = ride(a, b)
    return w if slower == 1.0 or w.mode == "walk" else w._replace(minutes=round(w.minutes * slower))


def _notes(m: Made, wet: bool, hot: bool, start: int, end: int) -> list[dict]:
    out = []
    for s, why in m.plan.left:
        if s.must:
            text = {"closed": f"{s.name} is closed on {m.day:%A}s", "hours": f"{s.name} is not open between {_clock(start)} and {_clock(end)}",
                    "clash": f"{s.name} overlaps with something else that day"}.get(why, f"No time is left for {s.name}")
            out.append({"icon": "event_busy", "text": text})
    for v in m.plan.visits:
        about = m.about.get(v.stop.key, {})
        it = about.get("item")
        if v.stop.at is not None and about.get("sure") and not any(a <= v.start and v.end <= b for a, b in about["open"]):
            out.append({"icon": "schedule", "text": f"{v.stop.name} is not open at {_clock(v.start)}" if not any(
                a <= v.start < b for a, b in about["open"]) else f"{v.stop.name} closes at {_clock(next(b for a, b in about['open'] if a <= v.start < b))}"})
        if v.stop.kind == "leave" and it is not None:
            out.append({"icon": it.icon(), "text": f"Be at {v.stop.name} by {_clock(v.start)}: {it.label()} leaves at {_clock(v.end)}"})
    if wet:
        likely = f"Rain is likely ({round(m.weather['rain_pct'])}%)" if (m.weather or {}).get("rain_pct") else "It is raining"
        out.append({"icon": "rainy", "text": f"{likely}: places under a roof come first"})
    elif hot:
        out.append({"icon": "partly_cloudy_day", "text": f"Up to {round(m.weather['max_c'])}°: shade between 12 and 4"})
    unsure = [v.stop.name for v in m.plan.visits if (a := m.about.get(v.stop.key)) and a.get("place") is not None and not a["sure"]
              and a["place"].category in ("museum", "heritage", "zoo", "activity")]
    if unsure:
        out.append({"icon": "schedule", "text": f"Check the hours of {' and '.join(unsure[:2])} before you go"})
    return out


def work_out(town: Town, ask: Ask, *, now: datetime, here: Optional[Point] = None, plan: Optional[Plan] = None,
             known: Optional[dict] = None) -> list[Made]:
    """The days they asked for. [now]: their wall clock. [here]: where they are. [known]: road times by pair of points, and
    "slower": how much longer the roads take here than guessed."""
    out, used = {}, set()
    for d in sorted(ask.when.days, key=lambda d: not _rainy(town.weather.get(d.isoformat()))):         # what is under a roof belongs to a rainy day
        out[d] = _one_day(town, ask, d, now.replace(tzinfo=None), here, plan, known or {}, used)
        used |= {v.stop.key for v in out[d].plan.visits}
    return [out[d] for d in ask.when.days]


# ----------------------------------------------------------------------------------------- reading what is needed

def _plain(text: str) -> str:
    return " ".join(re.findall(r"[^\W_]+", (text or "").lower()))


def named_in(said: str, places: Iterable, *towns: str) -> set[int]:
    """The places a message names, whole or by the one word that no other place of the town has."""
    low = f" {_plain(said)} "
    town_words = {w for t in towns for w in re.findall(r"[a-z]{3,}", t.lower())}
    places = list(places)
    own = {p.id: {w for w in names.telling(p.name, town_words) if len(w) >= 5 and w not in names.ANY_PLACE} for p in places}
    count = Counter(w for words in own.values() for w in words)
    said_words = names.telling(low, town_words)
    out = set()
    for p in places:
        for n in (p.name, *(p.aliases or [])):
            plain = _plain(n)
            if len(plain) >= 4 and f" {plain} " in low and norm(plain) not in {norm(t) for t in towns} and \
                    (" " in plain or plain not in names.ANY_PLACE):
                out.add(p.id)
        if any(count[w] == 1 and w in said_words for w in own[p.id]):
            out.add(p.id)
    return out


async def _fitting(s: AsyncSession, city: City, words: str, k: int = 14) -> dict[int, float]:
    """How well places fit some words, by meaning, from the guide."""
    if not words.strip():
        return {}
    try:
        async with s.begin_nested():                     # a failing search must not take the rest of the reading with it
            rows = await guide.search(s, city.id, words, k=k)
    except Exception as exc:  # noqa: BLE001 - a wish that cannot be looked up leaves an ordinary day
        logger.info("plan: wishes not looked up: %s", exc)
        return {}
    ids = list(dict.fromkeys(r["place_id"] for r in rows if r.get("place_id")))
    return {i: round(1 - 0.06 * n, 2) for n, i in enumerate(ids)}


async def read_town(s: AsyncSession, city: City, ask: Ask, *, said: str = "", named: Iterable = ()) -> Town:
    """What the town offers, from our own map and guide. [said]: their message; [named]: places somebody already found in it."""
    named = list(named)
    if city.id is None:                                  # a town without a guide: what Google knows has to do
        return Town(city, [])
    seen = select(Place).where(Place.city_id == city.id, Place.status == "active", Place.lat.isnot(None))
    places = list((await s.execute(seen.where(Place.category.notin_(NOT_SIGHTS)).order_by(Place.popularity.desc()).limit(110))).scalars())
    towns = [city.name, *(city.aliases or [])]
    in_words = [p.name for p in [*places, *named] if p.id in {x.id for x in named} | named_in(said, places, *towns)]
    fits, liked = (ask.fits, {}) if ask.only is not None else (await _fitting(s, city, _unnamed(ask.wishes, in_words)), await _fitting(s, city, ask.likes, 10))
    have = {p.id for p in places}
    more = [i for i in {*fits, *(int(k[1:]) for k in ask.before if k[1:].isdigit())} if i not in have]
    if more:                                             # a ready plan may hold sights of the next town (best.py)
        there = seen if not ask.fits else select(Place).where(Place.status == "active", Place.lat.isnot(None))
        places += list((await s.execute(there.where(Place.id.in_(more), Place.category.notin_((*guide.SERVICE, "accommodation"))))).scalars())
    places += [p for p in named if p.id not in {x.id for x in places}]
    town = Town(city, places, fits=fits, liked=liked, named={p.id for p in named} | named_in(said, places, *towns),
                suits={} if ask.only is not None else await likes.fits(s, ask.taste, places))
    topics = ("hours", "tickets", "duration", "best_time") + (("accessibility", "tips", "warnings") if ask.gentle else ())
    for f in (await s.execute(select(Fact).where(Fact.place_id.in_([p.id for p in places]), Fact.status.in_(("active", "conflicting")),
                                                 Fact.topic.in_(topics))
                              .order_by(Fact.confidence.desc()))).scalars():
        town.facts.setdefault(f.place_id, []).append(f)
    town.eat = list((await s.execute(seen.where(Place.category == "food").order_by(Place.popularity.desc()).limit(80))).scalars())
    morning = datetime.combine(ask.when.days[0], datetime.min.time(), tzinfo=IST).replace(hour=9)
    town.zones = await _zones_near(s, [(city.lat, city.lng, AROUND_KM)], morning)
    return town


async def _roads(legs: list[tuple[Point, Point]], limit_s: float) -> dict:
    """Real road times; what the phone draws later comes from the same answers, kept for a day."""
    from ..trips.roads import RoadLeg
    from ..trips.roads import legs as ask_roads
    try:
        got = await asyncio.wait_for(ask_roads([RoadLeg(a=a, b=b) for a, b in legs[:20]]), limit_s)
    except Exception as exc:  # noqa: BLE001 - guessed times are good enough
        logger.info("plan: no road times (%s)", type(exc).__name__)
        return {}
    return {legs[r["i"]]: Way(max(2, round(r["seconds"] / 60) + (1 if r["mode"] == "WALK" else 6)), round(r["metres"] / 1000, 1),
                              "walk" if r["mode"] == "WALK" else "drive") for r in got if r.get("seconds")}


async def draft(s: AsyncSession, city: City, ask: Ask, *, now: datetime, here: Optional[Point] = None, plan: Optional[Plan] = None,
                said: str = "", named: Iterable = (), others: Iterable[Stop] = (), limit_s: float = 4.0) -> tuple[Town, list[Made]]:
    """The town as it was read, and the days made of it."""
    from ..chat import live
    began = time.monotonic()
    soon = 0 <= (ask.when.days[0] - now.date()).days <= 9
    reading = asyncio.create_task(live.days(city.lat, city.lng)) if soon else None
    town = await read_town(s, city, ask, said=said, named=named)
    town.others = list(others)
    if len(town.places) < 6 and ask.only is None:
        town.others += [s for s in await _from_google(s, city) if s.key not in {x.key for x in town.others}]
    town.others = [replace(s, value=s.value + 0.4) if s.key in ask.before else s for s in town.others]
    if reading is not None:
        try:
            town.weather = await asyncio.wait_for(reading, max(0.5, limit_s - (time.monotonic() - began)))
        except Exception as exc:  # noqa: BLE001 - a plan without the weather is still a plan
            logger.info("plan: no forecast (%s)", type(exc).__name__)
    known: dict = {}
    for _ in range(3):
        made = await asyncio.to_thread(work_out, town, ask, now=now, here=here, plan=plan, known=known)
        ways = [w for m in made for w in _ways(m) if w not in known]
        left = limit_s - (time.monotonic() - began)
        if not ways or left < 0.5:
            break
        found = await _roads(ways, left)
        if not found:
            break
        known.update(found)
        longer = sorted(w.minutes / max(1, ride(*leg).minutes) for leg, w in known.items() if leg != "slower" and w.mode == "drive")
        known["slower"] = min(2.0, max(0.7, longer[len(longer) // 2])) if longer else 1.0
    logger.info("plan: %d day(s) from %d places in %.1f s", len(made), len(town.places), time.monotonic() - began)
    return town, made


async def rework(s: AsyncSession, city: City, ask: Ask, keys: list[str], *, now: datetime, here: Optional[Point] = None,
                 plan: Optional[Plan] = None, others: Iterable[Stop] = (), limit_s: float = 3.0) -> tuple[Town, list[Made]]:
    """A day of the places they chose themselves ([keys]): in their order when [Ask.order] is set, else in the best one. What
    their trip holds that day stays in it; nothing else is added."""
    return await draft(s, city, replace(ask, only={*keys}), now=now, here=here, plan=plan, named=await by_keys(s, keys), others=others,
                       limit_s=limit_s)


async def by_keys(s: AsyncSession, keys: Iterable[str]) -> list[Place]:
    """The places of our map among the steps of a card."""
    ids = [int(k[1:]) for k in keys if k[:1] == "p" and k[1:].isdigit()]
    return list((await s.execute(select(Place).where(Place.id.in_(ids), Place.lat.isnot(None)))).scalars()) if ids else []


def _ways(m: Made) -> list[tuple[Point, Point]]:
    spots = ([m.here] if m.here else []) + [(v.stop.lat, v.stop.lng) for v in m.plan.visits if v.stop.lat is not None]
    return [(a, b) for a, b in zip(spots, spots[1:]) if a != b]


async def _from_google(s: AsyncSession, city: City) -> list[Stop]:
    """Sights of a town our own map hardly knows."""
    from .. import near
    try:
        async with s.begin_nested():
            got = await near.find(s, city.lat, city.lng, "sight", limit=16, far_m=20_000, whole=True)
    except Exception as exc:  # noqa: BLE001
        logger.info("plan: no sights from Google (%s)", type(exc).__name__)
        return []
    return [Stop(f"g:{p.gid}", p.name, p.lat, p.lng, value=0.4 + 0.12 * ((p.rating or 4) - 3) + 0.1 * min(1.0, (p.ratings or 0) / 3000),
                 open=((540, 1050),)) for p in got.places if p.source == "google" and p.gid]


# -------------------------------------------------------------------------------------- for the phone and the model

def _eat_near(town: Town, spot: Optional[Point], diet: str) -> Optional[tuple[Any, float]]:
    """A place to eat within a kilometre; for vegetarians only one that says so."""
    if spot is None:
        return None
    veg = bool(_VEG.search(diet or ""))
    near = [(p, d) for p in town.eat if (d := km(*spot, p.lat, p.lng)) <= 1.0 and (not veg or _VEG.search(f"{p.name} {p.details}"))]
    return max(near, key=lambda x: (x[0].popularity or 0) - 0.4 * x[1], default=None)


# What is wrong with a step they put there themselves, in the words the card shows.
_TROUBLE = {"closed": "Closed that day", "hours": "Closed at that time", "time": "Ends after your day", "late": "You would arrive late"}


def _trouble(town: Town, day: date, v: Visit, about: dict) -> Optional[str]:
    if v.trouble != "hours" or about.get("sure"):
        return _TROUBLE.get(v.trouble or "")
    p = about.get("place")                               # hours that are only assumed: not said as if they were known
    dark = p is not None and p.category in OUTDOOR and v.end > hours.light_of(town.city.lat, town.city.lng, day)[1]
    return "Dark by then" if dark else "May be closed by then"


def _meal(minute: int) -> str:
    """What a meal is called at that hour, wherever they moved it."""
    return "Breakfast" if minute < 11 * 60 else "Lunch" if minute < 16 * 60 else "A snack" if minute < 18 * 60 + 30 else "Dinner"


def _row(town: Town, m: Made, i: int, v: Visit, diet: str) -> dict:
    from ..chat.blocks import CATEGORY_ICONS
    s, about = v.stop, m.about.get(v.stop.key, {})
    row: dict = {"key": s.key, "start": _hhmm(v.start), "end": _hhmm(v.end), "name": s.name}
    if v.way is not None and (v.way.km >= 0.05 or v.way.minutes > 1):
        row.update(travel_min=v.way.minutes, mode=v.way.mode, km=max(0.1, v.way.km))
    if v.wait >= 25:
        row["wait_min"] = v.wait
    if s.firm:                                          # a change by hand or in the chat keeps what they chose; the rest may give way
        row["stay"] = s.stay
    elif v.end - v.start > s.stay:
        row["usual"] = s.stay
    if warn := _trouble(town, m.day, v, about):
        row["warn"] = warn
    if s.kind == "meal":
        spot = next(((x.stop.lat, x.stop.lng) for x in [*reversed(m.plan.visits[:i]), *m.plan.visits[i:]] if x.stop.lat is not None), None)
        found = _eat_near(town, spot, diet)
        row.update(kind="break", name=_meal(v.start), icon="restaurant", note="Somewhere near here")
        if found:
            p, d = found
            row.update(note=f"For example {p.name}", eat={"name": p.name, "place_id": p.id, "lat": p.lat, "lng": p.lng, "distance_m": int(d * 1000)})
        return row
    if s.lat is not None:
        row.update(lat=s.lat, lng=s.lng)
    p, it = about.get("place"), about.get("item")
    if it is not None:
        row.update(fixed=True, item_id=it.id, icon=it.icon())
        if s.at is not None and v.start != s.at:
            row["at"] = _hhmm(s.at)                     # when it really begins: the next change counts from there
        if s.kind == "leave":
            row.update(kind="leave", note=f"{it.label()} at {_hhmm(v.end)}")
    if p is not None:
        closes = next((b for a, b in about["open"] if a <= v.start < b), None) if about["sure"] else None
        ticket = about.get("ticket")
        row.update(place_id=p.id, category=p.category, icon=CATEGORY_ICONS.get(p.category, "place"), picture=pictures.shown(p))
        if closes and closes < 23 * 60:
            row["closes"] = _hhmm(closes)
        if ticket is not None:
            row["ticket"] = f"₹{ticket}" if ticket else "Free"
        row["note"] = " · ".join(x for x in (f"Open until {row['closes']}" if "closes" in row else None, row.get("ticket")) if x)
        if it is None and p.id in town.suits:
            row["why"] = town.suits[p.id].reason
    elif it is None and s.lat is not None:
        row.update(icon="place", gplace=s.key[2:] if s.key.startswith("g:") else None)
    return {k: x for k, x in row.items() if x not in (None, "")}


def _why_left(m: Made, s: Stop, why: str) -> str:
    if why == "hours" and not m.about.get(s.key, {}).get("sure"):
        return "May be closed by then"
    return {"closed": "Closed that day", "hours": "Closed by then"}.get(why, "No time left")


def _day_card(town: Town, m: Made, diet: str) -> dict:
    stops, here = [_row(town, m, i, v, diet) for i, v in enumerate(m.plan.visits)], {"lat": m.here[0], "lng": m.here[1]} if m.here else None
    if m.begun:
        before, here = m.begun["stops"], m.begun.get("from")
        if stops and (free := m.plan.visits[0].start - stops[0].get("travel_min", 0) - _ends(before)) >= 25:
            stops[0]["wait_min"] = free
        stops = [*before, *stops]
    costs = [t for v in m.plan.visits if (t := m.about.get(v.stop.key, {}).get("ticket")) is not None]
    wx = {k: x for k, x in (m.weather or {}).items() if x is not None}
    more = [{"key": s.key, "name": s.name, "why": why, "lat": s.lat, "lng": s.lng,
             **({"place_id": p.id, "category": p.category, **({"picture": x} if (x := pictures.shown(p)) else {})}
                if (p := m.about.get(s.key, {}).get("place")) is not None else {})}
            for s, why in m.plan.left if why in ("time", "hours") and s.lat is not None][:6]
    left = [{"key": s.key, "name": s.name, "text": _why_left(m, s, why)} for s, why in m.plan.left if s.at is None] if m.fit else []
    out = {"date": m.day.isoformat(), "stops": stops, "left": left, "tips": m.notes, "weather": wx, "replaces": m.replaces, "instead": m.instead, "more": more,
           "from": here,
           "totals": {"places": sum("kind" not in r for r in stops), "km": round(sum(r.get("km", 0) for r in stops), 1),
                      "travel_min": sum(r.get("travel_min", 0) for r in stops), **({"cost": sum(costs)} if costs else {})}}
    return {k: v for k, v in out.items() if v not in (None, [], {})}


def card(town: Town, made: list[Made], *, title: Optional[str] = None, diet: str = "") -> dict:
    """The fields of the day card. The first day also stands on its own, for apps that draw only one."""
    days = [_day_card(town, m, diet) for m in made if m.begun or m.chosen and m.plan.visits or any(v.stop.kind != "meal" for v in m.plan.visits)]
    if not days:
        return {}
    first = days[0]
    return {**first, "title": title or (f"Day in {town.city.name}" if len(days) == 1 else f"{len(days)} days in {town.city.name}"),
            "city": town.city.name, "city_id": town.city.id, "notes": [n["text"] for n in first.get("tips", [])],
            **({"days": days} if len(days) > 1 else {}),
            **({"credit": "Google Maps"} if any("gplace" in r for d in days for r in d["stops"]) else {})}


def told(town: Town, made: list[Made]) -> dict:
    """What the model hears of it: enough for two or three sentences, and the times nobody may change."""
    lines, notes, left = [], [], []
    for m in made:
        if len(made) > 1 and m.plan.visits:
            lines.append(f"{m.day:%A %d %B}:")
        lines += [f"{r['start']}-{r['end']} {r['name']} (over, or they are there now)" for r in (m.begun or {}).get("stops", [])]
        for v in m.plan.visits:
            a = m.about.get(v.stop.key, {})
            extra = [f"{v.way.minutes} min {v.way.mode} before" if v.way and v.way.minutes > 2 else None,
                     "in their trip already" if a.get("item") is not None else None,
                     trouble.lower() if (trouble := _trouble(town, m.day, v, a)) else None,
                     ("free entry" if a["ticket"] == 0 else f"entry ₹{a['ticket']}") if a.get("ticket") is not None else None]
            lines.append(f"{_hhmm(v.start)}-{_hhmm(v.end)} {v.stop.name}" + (f" ({', '.join(x for x in extra if x)})" if any(extra) else ""))
        notes += [n["text"] for n in m.notes]
        left += [s.name for s, why in m.plan.left if why == "time"]
    wx = made[0].weather if made else None
    return {k: v for k, v in {
        "town": town.city.name, "day": f"{made[0].day:%A %d %B %Y}" if len(made) == 1 else None, "plan": lines, "notes": notes,
        "weather": f"{wx.get('text') or ''}, {round(wx['min_c'])} to {round(wx['max_c'])} °C, rain {wx.get('rain_pct') or 0}%".strip(", ")
        if wx and wx.get("min_c") is not None and wx.get("max_c") is not None else None,
        "also_possible": left[:6]}.items() if v}
