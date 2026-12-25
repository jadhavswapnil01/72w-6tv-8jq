"""A train ticket of the plan: what the phone shows of it, also without internet, what the chat knows, and what a check changes."""
from __future__ import annotations

import re
from datetime import datetime, timedelta
from typing import Callable, Optional

from ..trips.plan import Item, Plan, at, day_of, has_time
from .options import works_now
from .rules import back, chart_times, rules
from .status import PnrStatus, pnr_in

_CLASS = re.compile(r"(?<![A-Z0-9])(1A|2A|3A|3E|SL|CC|EC|EA|FC|2S)(?![A-Z0-9])")
NEAR = timedelta(days=3)                        # so long before it leaves the chat hears of its chart and what cancelling costs


def class_of(it: Item) -> Optional[str]:
    m = _CLASS.search((it.seat or "").upper())
    return m[1] if m else None


def _is(it: Item) -> bool:
    return it.kind == "travel" and it.mode == "train" and (it.locked or bool(it.ref) or it.status in ("confirmed", "waitlist", "rac", "cancelled"))


def _ahead(it: Item, now: datetime) -> bool:
    return at(it.start) > now if has_time(it.start) else (d := day_of(it.start)) is not None and d >= now.date()


def soon(it: Item, now: datetime) -> bool:
    """Whether another way is worth looking for now: it leaves within a day, or left without them today."""
    if has_time(it.start):
        return timedelta(hours=-12) <= at(it.start) - now <= timedelta(days=1)
    return day_of(it.start) == now.date()


def on(plan: Plan, now: datetime) -> dict[str, dict]:
    """Of each train ticket ahead: when the chart comes, what cancelling costs and until when, and the SMS that asks about it."""
    out = {}
    for it in plan.items:
        if not _is(it) or not _ahead(it, now):
            continue
        pnr = pnr_in(it.ref)
        one: dict = {"sms": f"PNR {pnr}"} if pnr else {}
        if has_time(it.start):
            dep = at(it.start)
            chart = chart_times(dep)
            one |= {"chart": chart.first.isoformat(timespec="minutes"), "final": chart.final.isoformat(timespec="minutes"),
                    "boarding": (dep - timedelta(minutes=rules().boarding_until_min)).isoformat(timespec="minutes"),
                    "back": [{"until": b.until.isoformat(timespec="minutes"), "share": b.share, "flat": b.flat}
                             for b in back(it.status, class_of(it), dep)] if it.status != "cancelled" else []}
        out[it.id] = one
    return out


def lines(plan: Plan, now: datetime) -> list[str]:
    """For the chat: the chart and the money of trains that leave soon, and what works when one does not confirm."""
    out = []
    for it in plan.items:
        if not _is(it) or not has_time(it.start) or it.status == "cancelled" or not now < at(it.start) <= now + NEAR:
            continue
        dep = at(it.start)
        first = chart_times(dep).first
        step = next((b for b in back(it.status, class_of(it), dep) if now < b.until), None)
        # "Cancelled now, 50 % comes back" was read as "the train is cancelled now": say who would cancel what
        out.append(f"{it.label()}: chart {'made since' if first <= now else 'by'} {first:%A %H:%M}. "
                   "If they give their ticket back themselves, " + (
            f"{step.share} % of the fare is refunded" + (f" less {step.flat} rupees a person" if step.flat else "") + f", until {step.until:%A %H:%M}."
            if step else "nothing is refunded."))
        if it.status in ("waitlist", "rac") and first <= now:
            out.append("That status is from before the chart and nobody has looked since: it may have confirmed or not, say neither. "
                       "\"Check for me\" on the Trip page, 139 or RailOne tells it now.")
        if it.status == "waitlist" and soon(it, now):
            out.append("If it does not confirm: " + "; ".join(f"{o.title} ({o.line})" for o in works_now(it, now)) + ".")
    return out[:4]


def find(plan: Plan, item: Optional[str], text: Optional[str] = None) -> Optional[Item]:
    """The ticket with this id; else the one whose PNR stands in [text]; else, of a text without a number, the only one that waits."""
    trains = [it for it in plan.items if it.kind == "travel" and it.mode == "train"]
    if item:
        return next((it for it in trains if it.id == item), None)
    if pnr := pnr_in(text):
        return next((it for it in trains if pnr_in(it.ref) == pnr), None)
    waiting = [it for it in trains if it.status in ("waitlist", "rac")]
    return waiting[0] if len(waiting) == 1 else None


def number(item: str, pnr: str) -> Callable[[Plan], Optional[Plan]]:
    def do(p: Plan) -> Optional[Plan]:
        it = next((i for i in p.items if i.id == item), None)
        if it is None:
            return None
        it.ref = pnr
        return p
    return do


def put(item: str, got: PnrStatus) -> Callable[[Plan], Optional[Plan]]:
    """Puts what was found on the plan. When only some have a place it still counts as waiting, and the seats say who."""
    def do(p: Plan) -> Optional[Plan]:
        it = next((i for i in p.items if i.id == item), None)
        if it is None:
            return None
        known = PnrStatus(passengers=[x for x in got.passengers if x.berth or x.number]).seats() if got.state != "cancelled" else ""
        it.seat = " · ".join(x for x in (class_of(it), known) if x)[:80] or None
        it.status = "waitlist" if got.state == "partly" else got.state
        return p
    return do
