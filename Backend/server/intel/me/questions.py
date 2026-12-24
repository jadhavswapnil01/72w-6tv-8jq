"""One question at the right moment. The state (state.py) says what only they can tell; here it is decided which of it is asked, whether
that is worth a notification, in which words, and what an answer changes.

A question is known by its kind, the thing on the plan and the day, so the notification, Home, the trip and the chat show the same one,
and it is gone everywhere once the state no longer needs it. Written down is only what was asked in a notification, answered or put
away (`MeQuestion`)."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import date, datetime, time, timedelta
from typing import Any, Callable, Optional

from pydantic import BaseModel

from ..rail.rules import chart_times
from ..trips.plan import Item, Plan, Spot, at, day_of, has_time, new_id
from .state import State


@dataclass(frozen=True)
class Kind:
    worth: float                                # how much the answer helps, 0 to 1
    stands: timedelta = timedelta(hours=3)      # nobody answered for so long: passed over


CATALOGUE = {
    "ticket": Kind(1.0, timedelta(hours=6)),    # did the ticket confirm
    "stay": Kind(0.9),                          # where tonight
    "sleeps_here": Kind(0.9),                   # is it here
    "arrived": Kind(0.8),
    "aboard": Kind(0.8),
    "over": Kind(0.6, timedelta(hours=12)),
    "went": Kind(0.5),                          # did they go to a place of today
    "time": Kind(0.5),                          # when tomorrow's first visit is
}
A_DAY, LATE, LATE_MOST = 4, time(22, 0), 1      # so many notifications a day, and after ten
QUIET_FROM, QUIET_TO = time(22, 30), time(7, 0)
PAUSE, SOON = timedelta(minutes=45), timedelta(hours=3)          # never two so close; within three hours it has to matter more
DISTURBS, AGAIN_SOON, BUSY, AT_A_BREAK = 0.3, 0.3, 0.1, -0.15    # what a notification costs; people answer when they just stopped
SECOND = 18                                     # the hour at which the stay is asked a second time
OUT_AGAIN = timedelta(minutes=75)
AFTER_CHART = timedelta(minutes=10)
IGNORED = 2                                     # so often passed over: that kind rests for the trip
TIMES = (("09:30", "Morning, 9:30"), ("14:00", "After lunch, 2:00"), ("17:00", "Evening, 5:00"), ("any", "Any time"))


@dataclass
class Asked:
    """What was asked before."""
    kind: str
    item: str
    day: date
    state: str                                  # asked | answered | passed (they put it away)
    at: datetime                                # the wall clock in India, when it was asked last
    pushed: bool = False
    answer: Optional[str] = None
    times: int = 1

    def passed(self, now: datetime) -> bool:
        return self.state == "passed" or self.state == "asked" and now - self.at >= CATALOGUE[self.kind].stands


@dataclass(frozen=True)
class Choice:
    kind: str
    item: Optional[str]
    standing: bool = False                      # a notification for it went out already


class Answer(BaseModel):
    word: str
    label: str
    open: Optional[str] = None                  # not an answer yet: the app opens this (add_stay, chat, rail)
    ask: Optional[str] = None                   # for the chat


class Question(BaseModel):
    kind: str
    item: Optional[str] = None
    text: str
    line: Optional[str] = None
    answers: list[Answer]


# ------------------------------------------------------------------------------------------------ which one

def _again(kind: str, r: Asked, now: datetime) -> bool:
    """Whether something of today may be asked once more."""
    if kind == "stay":
        return r.times < 2 and now.hour >= SECOND and r.at.hour < SECOND and r.answer in (None, "undecided")
    return kind == "sleeps_here" and r.answer == "out" and now - r.at >= OUT_AGAIN


def _waiting(items: list[Item], now: datetime) -> list[str]:
    """Waitlisted trains whose chart is made and that have not left."""
    return [it.id for it in items if it.kind == "travel" and it.mode == "train" and it.status == "waitlist" and has_time(it.start)
            and chart_times(at(it.start)).first + AFTER_CHART <= now < at(it.start)]


def choose(st: State, plan: Optional[Plan], before: list[Asked]) -> Optional[Choice]:
    """The one question that is open now, the most useful first."""
    now, day = st.at, st.at.date()
    items = {it.id: it for it in plan.items} if plan else {}
    first = min((d for it in items.values() if (d := day_of(it.start))), default=day)
    trip = [r for r in before if r.day >= min(first, day)]
    today = {(r.kind, r.item): r for r in trip if r.day == day}
    settled = any(k in ("stay", "sleeps_here") and r.answer in ("friends", "travelling", "elsewhere", "yes") for (k, _), r in today.items())
    asks = [("ticket", i) for i in _waiting(list(items.values()), now)] + [(a.kind, a.item) for a in st.ask]
    if time(18) <= now.time() < time(21) and st.phase not in ("none", "before", "over", "home"):
        asks += [("time", it.id) for it in items.values() if it.kind == "visit" and day_of(it.start) == day + timedelta(days=1)
                 and not has_time(it.start) and it.status != "cancelled"][:1]
    for kind, item in asks:
        if kind not in CATALOGUE or item and item not in items or kind in ("stay", "sleeps_here") and settled:
            continue
        r = today.get((kind, item or ""))
        if r is not None and r.state == "asked" and not r.passed(now):
            return Choice(kind, item, standing=r.pushed)
        if sum(x.kind == kind and x.passed(now) for x in trip) >= IGNORED or r is not None and not _again(kind, r, now):
            continue
        return Choice(kind, item)
    return None


def may_interrupt(st: State, c: Optional[Choice], before: list[Asked], welcome: float = 0.0) -> bool:
    """Whether it is worth a notification now. On Home it stands in any case. [welcome]: how much they like questions, -1 to 1."""
    now = st.at
    if c is None or c.standing or now.time() >= QUIET_FROM or now.time() < QUIET_TO:
        return False
    if st.moving and st.moving.by not in ("walk", "run") or st.phase == "journey":
        return False                            # perhaps at the wheel
    sent = [r for r in before if r.pushed and r.day == now.date()]
    if sum(r.times for r in sent) >= A_DAY or now.time() >= LATE and sum(r.at.time() >= LATE for r in sent) >= LATE_MOST:
        return False
    since = min((now - r.at for r in sent), default=timedelta(days=1))
    if since < PAUSE:
        return False
    here = st.place.since if st.place else None
    stopped = st.phase == "arriving" or here is not None and timedelta(minutes=2) <= now - here <= timedelta(minutes=20)
    cost = DISTURBS + (AGAIN_SOON if since < SOON else 0) + (AT_A_BREAK if stopped else BUSY if st.phase == "place" else 0)
    return CATALOGUE[c.kind].worth > cost * (1 - 0.4 * welcome)


# ----------------------------------------------------------------------------------------------- in words

def _yes_no(*pairs: tuple[str, str]) -> list[Answer]:
    return [Answer(word=w, label=n) for w, n in pairs]


def _short(name: str, room: int) -> str:
    return name if len(name) <= room else name[:room - 1].rstrip(" ,-") + "\u2026"


def words(c: Choice, st: State, plan: Optional[Plan]) -> Question:
    it = next((i for i in plan.items if i.id == c.item), None) if plan and c.item else None
    town = st.town.name if st.town else None
    out = lambda text, answers, line=None: Question(kind=c.kind, item=c.item, text=text, line=line, answers=answers)  # noqa: E731
    name = lambda room: _short(it.label() if it.kind == "travel" else it.place.name if it.place else it.label(), room)  # noqa: E731
    match c.kind:
        case "stay":
            return out("Where are you staying tonight?", [
                Answer(word="map", label="Pick on map", open="add_stay"),
                Answer(word="find", label="Show good stays", open="chat", ask=f"Good places to stay {f'in {town}' if town else 'near me'} for tonight"),
                *_yes_no(("friends", "Friends or family"), ("undecided", "Not decided"))])
        case "sleeps_here":
            near = st.place.name if st.place else None
            return out("Is this where you are staying tonight?", [
                *_yes_no(("yes", "Yes")), Answer(word="map", label="It is elsewhere", open="add_stay"), *_yes_no(("out", "Still out"), ("travelling", "Travelling tonight"))],
                f"You are near {near}" if near else f"You are in {town}" if town else None)
        case "ticket":
            return out(f"Did your ticket for {name(28)} confirm?", [
                Answer(word="check", label="Check it", open="rail"), *_yes_no(("confirmed", "Confirmed"), ("waiting", "Not confirmed"), ("rac", "RAC"))],
                "The chart is made" if it.id in _waiting([it], st.at) else None)
        case "arrived":
            to = it.to.name if it.to else "there"
            return out(f"Have you reached {_short(to, 36)}?", _yes_no(("arrived", "Yes"), ("aboard", "Running late"), ("missed", "I did not take it")))
        case "aboard":
            return out(f"Are you on {name(40)}?", _yes_no(("aboard", "Yes"), ("missed", "No")))
        case "went":
            return out(f"Did you go to {name(40)}?", _yes_no(("done", "Yes"), ("skipped", "Skipped it"), ("later", "Later today")))
        case "time":
            return out(f"When tomorrow: {name(40)}?", _yes_no(*TIMES), "So Saarthi can tell you when to leave")
        case _:
            return out("Is your trip over?", _yes_no(("over", "Yes"), ("going", "Still travelling")))


# ------------------------------------------------------------------------------------- what an answer changes

SAID = {"arrived": ("arrived", "aboard", "missed"), "aboard": ("aboard", "missed"), "went": ("done", "skipped", "later"), "over": ("over", "going")}
ANSWERS = SAID | {"ticket": ("confirmed", "rac", "waiting"), "stay": ("friends", "undecided", "travelling"),
                  "sleeps_here": ("yes", "out", "travelling", "elsewhere"), "time": tuple(w for w, _ in TIMES)}


@dataclass
class Change:
    """[do] changes the plan, or gives None when what it is about is gone; [back] is what `undo` needs."""
    text: str
    do: Callable[[Plan], Optional[Plan]]
    back: dict[str, Any]


def _set(item: Optional[str], field: str, value: Any, back: Optional[dict] = None) -> Callable[[Plan], Optional[Plan]]:
    def do(p: Plan) -> Optional[Plan]:
        it: Optional[Item] = next((i for i in p.items if i.id == item), None)
        if it is None:
            return None
        if back is not None:
            back["value"] = getattr(it, field)
        setattr(it, field, value(it) if callable(value) else value)
        return p
    return do


def change(kind: str, item: Optional[str], answer: str, st: State) -> Optional[Change]:
    """What the answer does to the plan, if anything."""
    if kind == "ticket" and answer in ("confirmed", "rac"):
        back = {"item": item, "field": "status", "value": None}
        return Change("Ticket confirmed" if answer == "confirmed" else "Marked as RAC: you may board", _set(item, "status", answer, back), back)
    if kind == "time" and answer != "any":
        back = {"item": item, "field": "start", "value": None}
        t = at(f"2000-01-01T{answer}")
        return Change(f"Set to {t.hour % 12 or 12}:{t:%M} {'am' if t.hour < 12 else 'pm'}", _set(item, "start", lambda it: f"{day_of(it.start)}T{answer}", back), back)
    if kind == "sleeps_here" and answer == "yes" and st.position:
        town, near = st.town.name if st.town else None, st.place.name if st.place else None
        name = _short(f"Stay near {near}" if near else f"Stay in {town}" if town else "Your stay", 80)
        night = st.at.date() - timedelta(days=st.at.hour < 5)
        new = Item(id=new_id(), kind="stay", place=Spot(name=name, lat=st.position.lat, lng=st.position.lng, city=town), start=night.isoformat(),
                   end=(night + timedelta(days=1)).isoformat(), source="saarthi")

        def do(p: Plan) -> Plan:
            p.items.append(new)
            return p
        return Change(f"{name} is on your plan for tonight", do, {"item": new.id, "remove": True})
    return None


def undo(back: dict[str, Any]) -> Callable[[Plan], Optional[Plan]]:
    def without(p: Plan) -> Optional[Plan]:
        left = [i for i in p.items if i.id != back["item"]]
        if len(left) == len(p.items):
            return None
        p.items = left
        return p
    return without if back.get("remove") else _set(back["item"], back["field"], back["value"])
