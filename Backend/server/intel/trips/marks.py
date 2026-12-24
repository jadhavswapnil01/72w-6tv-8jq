"""What became of the things on a plan: done, skipped or missed, and when they really were.

"Now" is no mark: the clock and the state (intel/me/state.py) say that. What the traveller marks counts, also when they take a mark
away: Saarthi sets its own only where they said nothing."""
from __future__ import annotations

from datetime import datetime
from typing import Callable, NamedTuple, Optional

from .plan import MARKS, Item, Plan, day_of, norm_when

Change = Callable[[Plan], Optional[Plan]]
SAID = ("done", "skipped", "later")                                     # what they can say about a sight


class Been(NamedTuple):
    """Somebody was at a place of their plan."""
    item: str
    start: datetime
    end: datetime


def wipe(it: Item) -> None:
    it.state = it.actual_start = it.actual_end = it.by = None


def carry(old: Plan, new: Plan) -> Plan:
    """A plan that comes back from a phone keeps the marks it has here, the prices of its tickets, and which trip is which: an older app
    does not know them and would lose them. What was moved to another day is open again."""
    was = {it.id: it for it in old.items}
    new.names = old.names
    for it in new.items:
        o = was.get(it.id)
        if o is None:
            continue                                                     # new, or put back with Undo: as the phone says
        it.trip = o.trip
        if it.price is None:
            it.price = o.price
        if day_of(o.start) != day_of(it.start):
            wipe(it)
        else:
            it.state, it.actual_start, it.actual_end, it.by = o.state, o.actual_start, o.actual_end, o.by
    return new


def mark(item: str, state: Optional[str], *, start: Optional[str] = None, end: Optional[str] = None, by: Optional[str] = "you") -> Change:
    """Sets the mark of one item; without [state] it is open again. Leaves the plan alone (None) when that changes nothing. Open with
    [by] "you" stays open: they took a mark away. Open without it is as if nothing had been."""
    start, end = norm_when(start), norm_when(end)

    def do(plan: Plan) -> Optional[Plan]:
        it = next((i for i in plan.items if i.id == item), None)
        if it is None:
            return None
        new = (state, start, end, by) if state in MARKS else (None, None, None, by)
        if (it.state, it.actual_start, it.actual_end, it.by) == new:
            return None
        it.state, it.actual_start, it.actual_end, it.by = new
        return plan
    return do


def said(item: str, what: str) -> Change:
    """What they said about a sight. "Later" takes a mark away, and is none itself: they may still go."""
    def later(plan: Plan) -> Optional[Plan]:
        return mark(item, None)(plan) if any(it.id == item and it.state for it in plan.items) else None
    return later if what == "later" else mark(item, what)


def ticks(been: list[Been]) -> Change:
    """The sights they were at, on the day they were planned for or without one, ticked by Saarthi."""
    def do(plan: Plan) -> Optional[Plan]:
        at_ = {}
        for b in been:
            first = at_.get(b.item)
            at_[b.item] = Been(b.item, min(first.start, b.start), max(first.end, b.end)) if first else b
        changed = False
        for it in plan.items:
            b = at_.get(it.id)
            if b is None or it.kind != "visit" or it.state or it.by == "you" or it.start and day_of(it.start) != b.start.date():
                continue
            it.state, it.by = "done", "saarthi"
            it.actual_start, it.actual_end = (t.isoformat(timespec="minutes") for t in (b.start, b.end))
            changed = True
        return plan if changed else None
    return do
