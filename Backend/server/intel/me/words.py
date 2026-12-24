"""The state as Saarthi's chat reads it: a few lines of facts, and the plan's "on now" put right by what the phone saw."""
from __future__ import annotations

from dataclasses import replace
from datetime import datetime
from typing import Optional

from ..trips.plan import Item, Moment, Plan
from .naming import SURE
from .state import State

SEEN = 0.5                                      # from here on the phone counts before the plan


def _t(v: Optional[datetime], now: datetime) -> str:
    """20:40, or with the day when it is another one."""
    if v is None:
        return ""
    return f"{v:%H:%M}" if v.date() == now.date() else f"{v:%a} {v.day} {v:%b}, {v:%H:%M}"


def _how(sure: float) -> str:
    return "" if sure >= 0.8 else " (fairly sure)" if sure >= SURE else " (not sure: say so, or ask)"


def where(st: State) -> Optional[str]:
    """Where they are and what they are doing, in one line. None when only the plan says so: that stands in the facts already."""
    leg, place, town = st.leg, st.place, st.town
    since = lambda v: f" since {_t(v, st.at)}" if v else ""  # noqa: E731
    if leg and leg.state == "on" and st.phase == "journey":
        part = f", about {round(100 * leg.part)} % of the way behind them" if leg.part is not None and 0.03 < leg.part < 0.97 else ""
        return f"on the way{f' to {leg.to}' if leg.to else ''} with {leg.label}{part}{_how(leg.sure)}"
    if st.phase == "waiting" and leg:
        return f"waiting at {leg.origin or 'the departure'} for {leg.label}{_how(leg.sure)}"
    if st.phase == "to_station" and leg:
        return f"on the way to {leg.origin or 'the departure'} for {leg.label}{_how(leg.sure)}"
    if st.phase == "arriving" and leg:
        return f"just arrived{f' in {leg.to}' if leg.to else ''} with {leg.label}{_how(st.sure)}"
    if st.phase == "journey" and st.moving:
        return f"moving at about {st.moving.kmh} km/h{f', near {town.name}' if town else ''}"
    if st.phase in ("place", "night") and place and place.since:
        rest = ", resting for the night" if st.phase == "night" else ""
        return f"{'near' if place.near else 'at'} {place.name}{since(place.since)}{rest}{_how(place.sure)}"
    if st.phase == "over":
        return "back from their trip, it is over"
    return None


def lines(st: State, plan: Optional[Plan]) -> list[str]:
    """What the phone saw and they said, for the answer. Never more than four lines."""
    out, by_id = [], {it.id: it for it in (plan.items if plan else [])}
    if (w := where(st)) is not None:
        told = next((y for y in st.because if y.by == "you"), None)
        out.append(f"Right now they are {w}." + (f" {told.text.replace('You', 'They', 1)}." if told else ""))
    leg = st.leg
    if leg and leg.state == "missed":
        out.append(f"They are not on {leg.label}: they said so. Help with what it changes.")
    elif leg and leg.state == "unclear":
        why = next((y.text for y in st.because if y.by == "phone"), "")
        out.append(f"Whether they are on {leg.label} is not clear{f' ({why})' if why else ''}: ask, do not assume it.")
    name = lambda i: (by_id[i].title or (by_id[i].place.name if by_id[i].place else "")) if i in by_id else ""  # noqa: E731
    did = {k: [n for d in st.today if d.state == k and (n := name(d.item))] for k in ("done", "skipped", "missed")}
    said = [f"been to {', '.join(did['done'])}"] if did["done"] else []
    said += [f"skipped {', '.join(did['skipped'])}"] if did["skipped"] else []
    said += [f"not been to {', '.join(did['missed'])} at the planned time"] if did["missed"] else []
    if said:
        out.append("Today they have " + "; ".join(said) + ".")
    n = st.next
    if n and n.leave_by and (n.leave_by - st.at).total_seconds() < 6 * 3600:
        late = n.leave_by <= st.at
        out.append(f"For {n.name} at {_t(n.start, st.at)} they should leave {'now' if late else f'by {_t(n.leave_by, st.at)}'}"
                   + (f" ({n.km:g} km)" if n.km else "") + ".")
    return out[:4]


def fits(m: Moment, st: State) -> Moment:
    """The plan's moment as it really is: what is on by the clock but not by what the phone saw is not on."""
    leg, did = st.leg, {d.item: d.state for d in st.today}

    def on(it: Item) -> bool:
        if it.kind == "travel":
            return not (leg and leg.item == it.id and leg.state != "on")
        if did.get(it.id) in ("done", "skipped", "missed"):
            return False
        seen = st.place.item if st.place and st.place.since and st.place.sure >= SURE and not st.place.near else None
        return seen in (None, it.id) and st.phase not in ("journey", "waiting", "to_station", "over")

    was = [it for it in m.on if on(it)]
    if leg and leg.state == "on" and all(it.id != leg.item for it in was):
        was = [it for it in m.today if it.id == leg.item] + was          # it left before its time
    was += [it for it in m.today if did.get(it.id) == "now"]             # they are there before its time
    late = [it for it in m.on if it.kind == "travel" and leg and leg.item == it.id and leg.state in ("ahead", "heading", "waiting")]
    gone = {it.id for it in was} | {i for i, s in did.items() if s in ("done", "skipped")}
    return replace(m, on=was, today=late + [it for it in m.today if it.id not in gone])
