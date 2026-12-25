"""The traveller's state: one small summary that every screen, the chat and the alerts use (design 4.4).

`derive` is a plain function of the plan, what was seen, what was said, and the time. Nothing about the present is ever taken from
the plan alone when something seen or said knows better, and nothing seen counts for longer than it can: a position three hours old
says where they are half as surely as a fresh one, sooner when they were moving.

Times are the clock on the wall in India without a zone. The app works out the same state without a connection
(lib/features/me/derive.dart): a rule changed here is changed there."""
from __future__ import annotations

from dataclasses import dataclass, field
from datetime import datetime, time, timedelta
from typing import Any, Literal, Optional

from pydantic import BaseModel, Field

from ..trips.plan import MODES, SPEED, Item, Plan, at, day_of, has_time
from ..trips.towns import aboard
from . import naming
from .naming import Named, Spot
from .timeline import AGAIN, NEAR_M, ROUGH_M, Fix, Motion, Move, Part, Stay, _way, apart, metres, moving
from .timeline import read as read_parts

PHASES = ("none", "before", "to_station", "waiting", "journey", "arriving", "town", "place", "night", "over", "home", "unsure")
Phase = Literal["none", "before", "to_station", "waiting", "journey", "arriving", "town", "place", "night", "over", "home", "unsure"]
VERSION = 1

NIGHT_FROM, NIGHT_TO, DAY_FROM = time(21, 0), time(6, 0), 4                # until four in the morning it is still the day before
SOON = timedelta(hours=3)               # so long before it leaves a journey is what matters
SLOW = timedelta(minutes=45)            # so late anything may be before it is asked about
ARRIVING = timedelta(minutes=45)
MOVED_ON = {"flight": 12_000.0}         # so far from where they got off they have gone on, else 3 km
SETTLED = timedelta(minutes=45)         # still for so long in the evening: this is where they sleep
OVER = timedelta(hours=12)
EARLY = {"flight": 120, "train": 30, "bus": 20, "ferry": 30}               # minutes to be there before it leaves
FAST_KMH, HILL_KMH = 25.0, 18.0          # surely a vehicle; and still one on a hill road, when the way is long
SEEN = 0.35                             # from here on a position counts as where they are now


# ------------------------------------------------------------------------------------------------ what goes in

@dataclass(frozen=True)
class Word:
    """Something they said or tapped. [what]: arrived, left, aboard, missed, done, skipped, later, here, not_here, over, going."""
    at: datetime
    what: str
    item: Optional[str] = None
    name: Optional[str] = None
    lat: Optional[float] = None
    lng: Optional[float] = None


@dataclass(frozen=True)
class Town:
    name: str
    lat: float
    lng: float


@dataclass
class Seen:
    """What the phone saw, up to now, and what follows from it."""
    fixes: list[Fix]
    motions: list[Motion]
    parts: list[Part]
    now: datetime

    @classmethod
    def of(cls, fixes: list[Fix], motions: list[Motion], now: datetime) -> "Seen":
        fixes = sorted((f for f in fixes if f.at <= now), key=lambda f: f.at)
        motions = sorted((m for m in motions if m.at <= now), key=lambda m: m.at)
        return cls(fixes, motions, read_parts(fixes, motions, now), now)

    @property
    def last(self) -> Optional[Fix]:
        """The newest position; an exact one of the last minutes is better than a rough one after it."""
        if not self.fixes:
            return None
        end = self.fixes[-1]
        exact = next((f for f in reversed(self.fixes) if f.acc <= ROUGH_M), None)
        return exact if exact and end.acc > ROUGH_M and end.at - exact.at <= timedelta(minutes=20) and apart(end, exact) <= end.acc + 500 else end

    @property
    def stay(self) -> Optional[Stay]:
        p = self.parts[-1] if self.parts else None
        return p if isinstance(p, Stay) and p.open else None

    @property
    def move(self) -> Optional[Move]:
        p = self.parts[-1] if self.parts else None
        return p if isinstance(p, Move) else None

    @property
    def feels(self) -> str:
        return moving(self.motions, self.now)

    @property
    def fast(self) -> bool:
        m = self.move
        return m is not None and (m.top >= FAST_KMH and m.by != "walk") or self.stay is None and self.feels == "vehicle"

    def trust(self, f: Optional[Fix]) -> float:
        """How surely they are still where [f] says (design 4.3)."""
        if f is None:
            return 0.0
        start, half = (0.99, 180.0) if f.acc <= 50 else (0.9, 120.0) if f.acc <= ROUGH_M else (0.6, 60.0)
        if self.stay is None or self.feels in ("vehicle", "cycle"):
            half = 15.0
        return start * 0.5 ** (max(0.0, _minutes(self.now - self.lay_until(f))) / half)

    def lay_until(self, f: Fix) -> datetime:
        """Until when the phone surely lay where [f] saw it: it says so twice an hour while it lies still (one that is off does not)."""
        after = [m for m in self.motions if m.at > f.at]
        n = next((i for i, m in enumerate(after) if m.how != "still"), len(after))
        return after[n - 1].at if n and moving(self.motions, f.at) == "still" else f.at

    def town_trust(self, f: Optional[Fix]) -> float:
        """The same for the town: one stays longer in a town than at a corner of it."""
        if f is None:
            return 0.0
        return (0.98 if f.acc <= ROUGH_M else 0.85) * 0.5 ** (max(0.0, _minutes(self.now - f.at)) / (60.0 if self.fast else 720.0))


# ------------------------------------------------------------------------------------------------ what comes out

class Why(BaseModel):
    """A reason in plain words, with the time it is from."""
    text: str
    at: Optional[datetime] = None
    by: Literal["phone", "plan", "you", "clock"] = "phone"


class Where(BaseModel):
    name: str
    sure: float
    lat: Optional[float] = None
    lng: Optional[float] = None
    item: Optional[str] = None
    kind: Optional[str] = None
    since: Optional[datetime] = None
    near: bool = False                  # only "near" it: not sure enough to say "at"


class Position(BaseModel):
    lat: float
    lng: float
    acc: float
    at: datetime
    sure: float


class Moving(BaseModel):
    by: str
    kmh: int


class Leg(BaseModel):
    """The journey that matters now. [state]: ahead, heading, waiting, on, arrived, unclear, missed."""
    item: str
    label: str
    mode: str
    state: str
    sure: float
    start: Optional[datetime] = None
    end: Optional[datetime] = None
    origin: Optional[str] = None
    to: Optional[str] = None
    part: Optional[float] = None        # how much of the way is behind them
    since: Optional[datetime] = None


class Next(BaseModel):
    item: str
    name: str
    kind: str
    start: Optional[datetime] = None
    leave_by: Optional[datetime] = None
    km: Optional[float] = None


class Did(BaseModel):
    """What became of something on today's plan. [state]: open, now, done, missed, skipped, unclear."""
    item: str
    state: str
    sure: float = 1.0
    start: Optional[datetime] = None
    end: Optional[datetime] = None


class Ask(BaseModel):
    """What only they can tell (me/questions.py decides whether and when it is asked)."""
    kind: str
    item: Optional[str] = None


class State(BaseModel):
    v: int = VERSION
    at: datetime
    phase: Phase
    sure: float
    town: Optional[Where] = None
    place: Optional[Where] = None
    position: Optional[Position] = None
    moving: Optional[Moving] = None
    leg: Optional[Leg] = None
    tonight: Optional[Where] = None
    next: Optional[Next] = None
    today: list[Did] = Field(default_factory=list)
    because: list[Why] = Field(default_factory=list)
    ask: list[Ask] = Field(default_factory=list)

    def wire(self) -> dict:
        return self.model_dump(mode="json", exclude_none=True)


# ------------------------------------------------------------------------------------------------ small things

def _minutes(d: timedelta) -> float:
    return d.total_seconds() / 60


def clock(t: datetime) -> str:
    return f"{t:%H:%M}"


def _at_night(now: datetime) -> bool:
    return now.time() >= NIGHT_FROM or now.time() < NIGHT_TO


def _off(f, p) -> float:
    return metres(f.lat, f.lng, p.lat, p.lng)


def _placed(p) -> bool:
    return p is not None and p.lat is not None and p.lng is not None


def _lasts(it: Item) -> timedelta:
    """How long a journey takes when the plan does not say when it arrives."""
    if _placed(it.origin) and _placed(it.to):
        km = metres(it.origin.lat, it.origin.lng, it.to.lat, it.to.lng) / 1000
        return timedelta(hours=1.25 * km / SPEED.get(it.mode or "other", 30) + (0.75 if it.mode == "flight" else 0.25))
    return timedelta(hours={"flight": 2, "train": 8, "bus": 6}.get(it.mode or "", 2))


# ------------------------------------------------------------------------------------------------ journeys

@dataclass
class _Leg:
    item: Item
    state: str
    sure: float
    start: Optional[datetime]
    end: Optional[datetime]
    part: Optional[float] = None
    since: Optional[datetime] = None
    why: list[Why] = field(default_factory=list)
    ask: Optional[str] = None
    gone: bool = False                  # arrived, and already somewhere else

    def fresh(self, now: datetime) -> bool:
        """Just arrived there."""
        return self.state == "arrived" and not self.gone and self.since is not None and now - self.since <= ARRIVING

    def out(self) -> Leg:
        it = self.item
        return Leg(item=it.id, label=it.label(), mode=it.mode or "other", state=self.state, sure=round(self.sure, 2), start=self.start,
                   end=self.end, origin=it.origin.name if it.origin else None, to=it.to.name if it.to else None,
                   part=None if self.part is None else round(self.part, 2), since=self.since)


def _ticket(it: Item, a: Optional[datetime], b: Optional[datetime]) -> Why:
    times = f" {clock(a)}" + (f" to {clock(b)}" if b and has_time(it.end) else "") if a else ""
    state = {"waitlist": ", waitlisted", "rac": ", RAC"}.get(it.status or "", "")
    return Why(text=f"{'Ticket' if it.locked else 'Your plan'}: {it.label()}{times}{state}", at=a, by="plan")


def _leg(it: Item, seen: Seen, words: list[Word], now: datetime) -> Optional[_Leg]:
    """Where they are in one journey of the plan; None when it is not its time."""
    a = at(it.start) if has_time(it.start) else None
    day = day_of(it.start)
    if day is None:
        return None
    b = at(it.end) if has_time(it.end) else a + _lasts(it) if a else None
    if a and (now < a - SOON or now > max(b, a) + OVER) or not a and now.date() not in (day, day + timedelta(days=1)):
        return None
    from_ = a or datetime.combine(day, time(0, 0))
    leg = _Leg(it, "ahead", 0.9, a, b, why=[_ticket(it, a, b)])

    said = next((w for w in reversed(words) if w.item == it.id and w.what in ("arrived", "aboard", "missed", "left")), None)
    if said:
        leg.why.insert(0, Why(text={"arrived": "You said you arrived", "missed": "You said you are not on it"}.get(said.what, "You said you are on it"),
                              at=said.at, by="you"))
        if said.what in ("arrived", "missed"):
            leg.state, leg.sure, leg.since = said.what, 0.98, said.at
            return leg

    o, d = it.origin if _placed(it.origin) else None, it.to if _placed(it.to) else None
    way = metres(o.lat, o.lng, d.lat, d.lng) if o and d else 100_000.0
    after = [f for f in seen.fixes if f.at >= from_ + timedelta(minutes=5)]
    if d:
        close = min(1500.0, max(250.0, 0.1 * way))
        there = next((f for f in after if _off(f, d) <= close + min(f.acc, close) and (not o or _off(f, o) > 0.5 * way)), None)
        last = after[-1] if after else None
        if there is None and last and not seen.fast and _off(last, d) <= min(8000.0, 0.1 * way) + last.acc:
            there = last
        if there:
            leg.state, leg.sure, leg.since, leg.part = "arrived", 0.95, there.at, 1.0
            leg.why.insert(0, Why(text=f"Phone near {d.name}", at=there.at))
            leg.gone = _off(last, d) > MOVED_ON.get(it.mode or "", 3_000.0) + last.acc
            return leg

    f = after[-1] if after else None
    if f is not None and o:
        away = _off(f, o)
        if away > min(5000.0, max(300.0, 0.1 * way)) + f.acc:
            if d and away + _off(f, d) <= 1.4 * way + 15_000 + f.acc:
                leg.state, leg.part = "on", away / max(1.0, away + _off(f, d))
                kept = 1.0 if b is None or now <= b + SLOW else 0.6
                leg.sure = max(0.5, 0.96 * 0.5 ** (_minutes(now - f.at) / 480)) * kept
                leg.why.insert(0, Why(text="Phone on the way" + (f" to {d.city or d.name}" if d else ""), at=f.at))
                if b and now > b + SLOW:
                    leg.ask = "arrived"
                return leg
            if a and not said:                               # somewhere else altogether
                leg.state, leg.sure, leg.ask = "unclear", 0.6, "aboard"
                leg.why.insert(0, Why(text="Phone is not on the way of this journey", at=f.at))
                return leg
        elif a and not said:
            late = f.at - a
            if late < timedelta(minutes=20) or away <= 700 + f.acc and late < timedelta(hours=3):
                leg.state, leg.sure = "waiting", 0.7
                leg.why.insert(0, Why(text=f"Phone still near {o.name}", at=f.at))
            else:                                            # it has left, and they have not
                leg.state, leg.sure, leg.ask = "unclear", min(0.9, 0.5 + late / timedelta(hours=6)), "ticket" if it.status == "waitlist" else "aboard"
                leg.why.insert(0, Why(text=f"Phone still in {o.city or o.name} after it left", at=f.at))
            return leg

    last = seen.last
    if a is None or now < a:
        if a and o and last and seen.trust(last) > 0.3 and (a - now) <= SOON:
            away = _off(last, o)
            if away <= 400 + min(last.acc, 600):
                leg.state, leg.sure, leg.since = "waiting", 0.95 * seen.trust(last), seen.stay.start if seen.stay else last.at
                leg.why.insert(0, Why(text=f"Phone at {o.name}", at=last.at))
            elif seen.move and seen.move.path and _off(seen.move.path[0], o) > away + 500 and seen.move.km > 0.8:
                leg.state, leg.sure = "heading", 0.8
                leg.why.insert(0, Why(text=f"Moving towards {o.name}", at=last.at))
        return leg if a or leg.state != "ahead" else None

    # It has left by the clock and nothing was seen since.
    sure = {"waitlist": 0.3, "tentative": 0.4, "rac": 0.8}.get(it.status or "", 0.8 if it.locked else 0.55)
    before = next((f for f in reversed(seen.fixes) if f.at <= a), None)
    if o and before and a - before.at <= timedelta(minutes=90) and _off(before, o) <= 1000 + before.acc:
        sure = min(0.9, sure + 0.12)
        leg.why.insert(0, Why(text=f"Phone was at {o.name} before it left", at=before.at))
    if said:
        sure = 0.95
    if now <= b + SLOW:
        leg.state = "on" if sure >= 0.5 else "unclear"
        leg.sure = sure if now <= b else 0.7 * sure
        leg.part = min(1.0, max(0.0, (now - a) / max(b - a, timedelta(minutes=1))))
        if it.status == "waitlist" and not said:
            leg.ask = "ticket"
    else:
        leg.state, leg.sure, leg.since = "arrived" if sure >= 0.5 else "unclear", 0.65 * sure, b
        leg.ask = "arrived" if sure >= 0.5 else "ticket"
    return leg


def _which(legs: list[_Leg], now: datetime) -> Optional[_Leg]:
    """The journey that matters most now."""
    def rank(v: _Leg) -> tuple:
        fresh = v.fresh(now)
        order = {"on": 0, "waiting": 1, "heading": 1}.get(v.state, 2 if fresh else 3 if v.state == "unclear" else 4 if v.state == "ahead" else 5)
        return (order, -(v.start or now).timestamp() if v.state in ("on", "arrived") else (v.start or now).timestamp())
    return min(legs, key=rank) if legs else None


# ------------------------------------------------------------------------------------------------ today's plan

def _did(it: Item, stays: list[tuple[Stay, Optional[Named]]], seen: Seen, words: list[Word], now: datetime) -> Did:
    """What became of a sight on the plan."""
    said = next((w for w in reversed(words) if w.item == it.id and w.what in ("done", "skipped", "later", "arrived", "left")), None)
    mine = [(s, n) for s, n in stays if n and n.spot.item == it.id and n.sure >= naming.SURE]
    s = mine[-1][0] if mine else None
    if said and said.what in ("done", "skipped", "later"):
        return Did(item=it.id, state="open" if said.what == "later" else said.what, start=s and mine[0][0].start, end=s and s.end)
    if s is not None:
        now_there = s.open and seen.stay is s
        return Did(item=it.id, state="now" if now_there else "done", sure=round(mine[-1][1].sure, 2), start=mine[0][0].start, end=None if now_there else s.end)
    if said:
        return Did(item=it.id, state="now" if said.what == "arrived" and now - said.at <= timedelta(hours=2) else "done", start=said.at)
    if it.state:                                                 # as it was marked on the trip
        return Did(item=it.id, state=it.state, sure=0.95 if it.by == "you" else 0.8, start=at(it.actual_start), end=at(it.actual_end))
    if has_time(it.start) and _placed(it.place):
        a = at(it.start)
        b = at(it.end) if has_time(it.end) else a + timedelta(minutes=90)
        if now > b + timedelta(minutes=20):
            heard = [f for f in seen.fixes if a - timedelta(minutes=30) <= f.at <= b and f.acc <= 1000]
            size = naming.SIZE.get(it.place.category or "", 120)
            if len(heard) >= 2 and all(_off(f, it.place) > size + NEAR_M + f.acc for f in heard):
                return Did(item=it.id, state="missed", sure=0.8)
            return Did(item=it.id, state="unclear", sure=0.5)
    return Did(item=it.id, state="open")


def _next(plan: Plan, today: list[Did], legs: list[_Leg], seen: Seen, now: datetime, day) -> Optional[Next]:
    """What comes next, and when to leave for it."""
    past = {d.item for d in today if d.state not in ("open",)} | {v.item.id for v in legs if v.state not in ("ahead", "heading", "waiting")}
    best: Optional[tuple] = None
    for i, it in enumerate(plan.items):
        d0 = day_of(it.start)
        if it.status == "cancelled" or it.state or it.town or it.id in past or d0 is None or d0 < day:
            continue
        t = at(it.start) if has_time(it.start) else None
        if t:
            d0 = max(day, (t - timedelta(hours=DAY_FROM)).date())           # the train at two in the night is still today's
        if t and t < now - timedelta(minutes=20) and not it.sight or it.kind == "stay" and not t and d0 == day:
            continue
        # What has no time comes after what has one on the same day; a sight they are late for still comes.
        key = (d0, 0 if t else 1, t or datetime.max, i)
        if best is None or key < best[0]:
            best = (key, it, t)
    if best is None:
        return None
    _, it, t = best
    spot = it.origin if it.kind == "travel" else it.place
    out = Next(item=it.id, name=(spot.name if spot else None) or it.label(), kind=it.kind, start=t)
    last = seen.last
    if _placed(spot) and last and seen.town_trust(last) >= 0.4:
        m = _off(last, spot)
        out.km = round(m / 1000, 1)
        if t and t.date() == now.date() or t and t - now < timedelta(hours=12):
            out.leave_by = t - _way(1.3 * m) - timedelta(minutes=EARLY.get(it.mode or "", 10) if it.kind == "travel" else 0)
    return out


def _tonight(plan: Plan, day) -> Optional[Item]:
    for it in plan.items:
        d0 = day_of(it.start)
        if it.kind == "stay" and it.status != "cancelled" and d0 and d0 <= day < max(day_of(it.end) or d0, d0 + timedelta(days=1)):
            return it
    return None


# ------------------------------------------------------------------------------------------------ all of it

def _where(n: Named, sure: float, since: Optional[datetime]) -> Where:
    s = n.spot
    return Where(name=s.name, sure=round(sure, 2), lat=s.lat, lng=s.lng, item=s.item, kind=s.category or s.kind, since=since, near=n.sure < naming.SURE)


def derive(plan: Optional[Plan], seen: Seen, words: list[Word], *, known: list[Spot] = (), town: Optional[Town] = None,
           plan_town: Optional[str] = None) -> State:
    """[known]: places of the guide around their stays; [town]: the town of the newest position; [plan_town]: where the plan has them."""
    now, words = seen.now, sorted((w for w in words if w.at <= seen.now), key=lambda w: w.at)
    day = (now - timedelta(hours=DAY_FROM)).date()
    items = [it for it in plan.items if it.status != "cancelled"] if plan else []
    last, stay = seen.last, seen.stay
    trust = seen.trust(last)
    wrong = {w.name for w in words if w.what == "not_here" and now - w.at <= timedelta(hours=12)}
    spots = [v for v in (*naming.of_plan(plan), *known) if v.name not in wrong]
    stays = [(p, naming.name(p, spots)) for p in seen.parts if isinstance(p, Stay)]
    named = stays[-1][1] if stay and stays else None
    if stay and stay.young and not (named and named.spot.item and named.sure >= naming.SURE):
        stays, named = stays[:-1], None                      # a few minutes somewhere nobody expected them

    out = State(at=now, phase="unsure", sure=0.0)
    if last:
        out.position = Position(lat=round(last.lat, 5), lng=round(last.lng, 5), acc=round(last.acc), at=last.at, sure=round(trust, 2))
    if town and last:
        out.town = Where(name=town.name, lat=town.lat, lng=town.lng, sure=round(seen.town_trust(last), 2), since=_since(seen, town))
    if plan_town and (out.town is None or out.town.sure < 0.5):
        out.town = Where(name=plan_town, sure=0.5)
    if seen.move and seen.move.open:
        out.moving = Moving(by=seen.feels if seen.feels in ("walk", "run", "cycle") else seen.move.by, kmh=round(seen.move.kmh))

    # Told where they are: that counts before what the phone thinks, for two hours or until they are clearly elsewhere.
    here = next((w for w in reversed(words) if w.what == "here" and now - w.at <= timedelta(hours=2)), None)
    if here and not (last and last.at > here.at and here.lat is not None and metres(last.lat, last.lng, here.lat, here.lng) > 600 + last.acc):
        out.place = Where(name=here.name or "Here", sure=0.95, lat=here.lat, lng=here.lng, item=here.item, since=here.at)
        out.because.append(Why(text="You said so", at=here.at, by="you"))
    elif named and trust >= SEEN:
        since = stay.start
        for s, n in reversed(stays[:-1]):                    # from one end of the garden to the other
            if not n or n.spot.name != named.spot.name or since - s.end > AGAIN:
                break
            since = s.start
        out.place = _where(named, named.sure * trust, since)

    legs = [v for it in items if it.kind == "travel" and (v := _leg(it, seen, words, now))]
    leg = _which(legs, now)
    if leg and (leg.state != "arrived" or leg.ask or leg.fresh(now)):
        out.leg = leg.out()
    out.today = [_did(it, stays, seen, words, now) for it in items if it.sight and day_of(it.start) == day]
    # Rides they got off, or did not take.
    out.today += [Did(item=v.item.id, state="done" if v.state == "arrived" else "missed", sure=round(v.sure, 2), start=v.start, end=v.since)
                  for v in legs if not v.ask and v.state in ("arrived", "missed")]
    if plan:
        out.next = _next(plan, out.today, legs, seen, now, day)
    sleeps = _tonight(plan, day) if plan else None
    if sleeps and sleeps.place:
        p = sleeps.place
        out.tonight = Where(name=p.name, lat=p.lat, lng=p.lng, item=sleeps.id, sure=0.9 if sleeps.locked else 0.75)

    out.phase, out.sure, why = _phase(plan, items, seen, words, out, leg, named, trust)
    out.because = (out.because + why)[:4]
    out.sure = round(min(0.99, out.sure), 2)
    out.ask = _asks(out, leg, legs, items, seen, now, day)
    return out


def _since(seen: Seen, town: Town) -> Optional[datetime]:
    """Since when they are in the town."""
    first = None
    for f in reversed(seen.fixes):
        if metres(f.lat, f.lng, town.lat, town.lng) > 20_000 + f.acc:
            break
        first = f.at
    return first


def _phase(plan: Optional[Plan], items: list[Item], seen: Seen, words: list[Word], out: State, leg: Optional[_Leg], named: Optional[Named],
           trust: float) -> tuple[Phase, float, list[Why]]:
    now, stay, last = seen.now, seen.stay, seen.last
    starts = [t for it in items if (t := at(it.start, 0))]
    ends = [t for it in items if (t := at(it.end, 23) or (at(it.start, 23)))]
    over = next((w for w in reversed(words) if w.what in ("over", "going")), None)

    # A journey comes first: whoever is on a train is on a train, whatever the day's plan says.
    if leg and leg.sure >= 0.5:
        if leg.state == "on":
            return "journey", leg.sure, leg.why
        if leg.state in ("waiting", "heading"):
            return "waiting" if leg.state == "waiting" else "to_station", leg.sure, leg.why
    if leg and leg.fresh(now) and not (stay and named and named.spot.kind != "station"):
        return "arriving", leg.sure, leg.why
    if leg and leg.state == "arrived" and leg.ask and trust < SEEN and leg.since and now - leg.since <= SOON:
        return "arriving", leg.sure, leg.why                 # by the clock only: nothing was seen since it left

    if over and over.what == "over" and not any(over.at < t <= now + SOON for t in starts):
        return "over", 0.97, [Why(text="You said the trip is over", at=over.at, by="you")]
    first_leg = next((it for it in items if it.kind == "travel" and _placed(it.origin)), None)
    if starts and now < min(starts) - SOON:
        return "before", 0.95, [Why(text=f"Your trip begins on {min(starts):%d %B}".replace(" 0", " "), at=min(starts), by="plan")]
    if ends:
        end = max(ends)
        if now > end + OVER:
            return "over", 0.9, [Why(text=f"Your plan ended on {end:%d %B}".replace(" 0", " "), at=end, by="plan")]
        home = first_leg.origin if first_leg else None
        gone = first_leg and (at(first_leg.start) or now) < now - timedelta(hours=6)
        if home and gone and last and seen.town_trust(last) > 0.4 and _off(last, home) <= 15_000 + min(last.acc, 5000) and max(starts) <= now:
            return "over", 0.85, [Why(text=f"Back in {home.city or home.name}", at=last.at)]

    settled = stay is not None and now - stay.start >= SETTLED and seen.feels in ("still", "", "walk")
    if out.place and (trust >= SEEN or out.because):
        why = [] if out.because else [Why(text=f"Phone {'near' if out.place.near else 'at'} {out.place.name} since {clock(out.place.since)}" if out.place.since
                                          else f"Phone near {out.place.name}", at=last.at if last else None)]
        if out.place.item:
            why.append(Why(text="It is on your plan", by="plan"))
        sleeping = named is not None and named.spot.kind == "stay" or named is None or named.sure < naming.SURE
        if _at_night(now) and settled and sleeping:
            return "night", max(out.place.sure, 0.6 * trust), why
        if not out.place.near:
            return "place", out.place.sure, why
    if stay and _at_night(now) and settled and trust >= SEEN:
        return "night", 0.75 * trust, [Why(text=f"Phone still at one spot since {clock(stay.start)}", at=stay.end)]
    move = seen.move
    if move and move.open and move.by in ("road", "air") and trust >= 0.3 and move.km >= 10 and move.top >= HILL_KMH:
        return "journey", 0.8 * max(trust, 0.6), [Why(text=f"Moving at about {round(move.kmh)} km/h", at=move.end)]
    if last and seen.town_trust(last) >= 0.5 and (trust >= SEEN or not _on_by_plan(items, now)):
        where = out.town.name if out.town and out.town.sure >= 0.5 else None
        return ("town" if items else "none"), seen.town_trust(last), [Why(text=f"Phone in {where}" if where else "Your last position", at=last.at)]
    return _by_plan(plan, items, out, now)


def _on_by_plan(items: list[Item], now: datetime) -> Optional[Item]:
    """The sight the plan has them at now."""
    return next((it for it in items if it.sight and it.place and has_time(it.start) and at(it.start) <= now
                 <= (at(it.end) if has_time(it.end) else at(it.start) + timedelta(minutes=90))), None)


def _by_plan(plan: Optional[Plan], items: list[Item], out: State, now: datetime) -> tuple[Phase, float, list[Why]]:
    """Nothing seen lately: what the plan and the clock say, marked as no more than that."""
    if not items:
        return "none", 0.5, []
    on = _on_by_plan(items, now)
    if on:
        out.place = out.place or Where(name=on.place.name, lat=on.place.lat, lng=on.place.lng, item=on.id, sure=0.45)
        return "place", 0.45, [Why(text=f"Your plan has you at {on.place.name}", at=at(on.start), by="plan")]
    if out.tonight and (now.hour >= 22 or now.time() < NIGHT_TO):
        return "night", 0.55, [Why(text=f"You planned to sleep at {out.tonight.name}", by="plan")]
    return "town" if out.town else "unsure", 0.4 if out.town else 0.2, [Why(text="Only your plan says so: no position for a while", by="plan")]


def _asks(out: State, leg: Optional[_Leg], legs: list[_Leg], items: list[Item], seen: Seen, now: datetime, day) -> list[Ask]:
    """What is worth asking, the most useful first."""
    asks = [Ask(kind=v.ask, item=v.item.id) for v in legs if v.ask]
    begun = any((t := at(it.start, 0)) and t <= now for it in items)
    if out.phase in ("over", "before", "none") or not begun:
        return asks
    off = {v.item.id for v in legs if v.state in ("missed", "arrived")}
    travels = any(v.state in ("on", "ahead", "waiting", "heading") and v.end and v.end.date() > day for v in legs) \
        or any(it.kind == "travel" and it.id not in off and aboard(it, day) for it in items)
    if out.tonight is None and not travels and now.hour >= 13:
        settled = seen.stay is not None and now - seen.stay.start >= SETTLED
        asks.append(Ask(kind="sleeps_here" if settled and now.time() >= time(21, 30) else "stay"))
    asks += [Ask(kind="went", item=d.item) for d in out.today if d.state == "unclear"]
    if out.next is None and not legs and now.hour >= 18:
        asks.append(Ask(kind="over"))
    return asks[:6]
