"""What Saarthi understands of the traveller's day (`/v2/me`, intel/me): the phone sends what it saw, every screen reads one state, and
the traveller sees, corrects, pauses and deletes it. Behind the switch `understanding`."""
from __future__ import annotations

import logging
from datetime import date, datetime, time, timedelta, timezone
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from server.async_db import AsyncSessionLocal
from server.db import Alert, AlertStatus, AlertType, Tourist
from server.routers.auth import get_current_user

from .. import switches
from ..dev_access import require_dev
from ..intel import alerts
from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.me import asked, keep, likes, observe, questions
from ..intel.trips import marks
from ..intel.trips.plan import Plan
from .intel_v2 import _uid
from .trip_v2 import change_for, load

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/me", tags=["Understanding"])
MOST = 200                                      # observations in one call
SETTLE_S = 3600                                 # older days are written down once an hour
FRESH = timedelta(minutes=20)                   # a position that says where they are
ASK_S = 240                                     # whether to ask something is looked at this often at most


class ObserveIn(BaseModel):
    items: list[dict[str, Any]] = Field(max_length=MOST, description="{kind, at, source, data}, see intel/me/observe.py")
    sent_at: Optional[datetime] = Field(None, description="the phone's clock when it sends this")
    state: bool = Field(False, description="answer with the state")


class SaidIn(BaseModel):
    """An answer to a question of Saarthi's, or a correction: "Not right"."""
    what: Literal["arrived", "left", "aboard", "missed", "done", "skipped", "later", "here", "not_here", "over", "going"]
    item: Optional[str] = Field(None, max_length=64)
    name: Optional[str] = Field(None, max_length=120)
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    at: Optional[datetime] = Field(None, description="when it was tapped, by the phone's clock: the phone notes it too, and it counts once")


async def theirs(user: Tourist = Depends(get_current_user)) -> Tourist:
    """Somebody who has it; for the others there is nothing here."""
    await switches.begin(user)
    if not switches.on("understanding"):
        raise HTTPException(status_code=404, detail="Not Found")
    return user


class AnswerIn(BaseModel):
    kind: str = Field(max_length=12)
    item: Optional[str] = Field(None, max_length=64)
    answer: Optional[str] = Field(None, max_length=16, description="one of its answers; without it the question is put away")
    at: Optional[datetime] = Field(None, description="as in /said")


async def _state(s: AsyncSession, user: Tourist, now: datetime) -> dict:
    """The state, and the one question that is open ("question", null for none)."""
    plan, *_ = await load(user)
    st = await keep.state(s, _uid(user), plan, now)
    q = await asked.open_(s, _uid(user), st, plan)
    return st.wire() | {"question": q.model_dump(exclude_none=True) if q else None}


async def _follow(user: Tourist, items: list[observe.Obs], now: datetime) -> None:
    """The alerts of the area go with the phone, also while the app is closed."""
    last = max((o for o in items if o.kind == "position" and now - o.at <= FRESH), key=lambda o: o.at, default=None)
    if last is None:
        return
    try:
        await alerts.move_watch(user.id, last.data["lat"], last.data["lng"])
    except Exception as exc:  # noqa: BLE001 - what the phone sent is kept, whatever happens here
        logger.warning("me: the alerts did not follow: %r", exc)


async def _tick(s: AsyncSession, user: Tourist, plan: Plan, first: datetime, now: datetime) -> None:
    """What they were at is ticked on the plan, with its real times."""
    try:
        if plan.items and (seen := await keep.been(s, _uid(user), first - timedelta(days=1), now)):
            change = marks.ticks(seen)
            if change(plan.model_copy(deep=True)) is not None:          # most of the time there is nothing new: no need to open the profile again
                await change_for(user.id, change, same_rev=True)
    except Exception as exc:  # noqa: BLE001 - what the phone sent is kept, whatever happens here
        logger.warning("me: the plan was not ticked: %r", exc)


async def heard(user: Tourist, what: str, item: str, at: Optional[datetime]) -> None:
    """A mark set on the trip, for whoever lets Saarthi understand their day."""
    await switches.begin(user)
    if not switches.on("understanding"):
        return
    try:
        now = datetime.now(timezone.utc)
        async with intel_db.session() as s:
            if not await keep.paused(s, _uid(user)):
                await keep.add(s, _uid(user), observe.read([{"kind": "answer", "at": _tapped(at, now), "source": "you", "data": {"what": what, "item": item}}], now), now)
    except Exception as exc:  # noqa: BLE001 - the mark itself is kept
        logger.warning("me: a mark was not heard: %r", exc)


async def _mark(user: Tourist, what: Optional[str], item: Optional[str]) -> None:
    """The other way round: what they said about a sight stands on the plan too."""
    if item and what in marks.SAID:
        await change_for(user.id, marks.said(item, what), same_rev=True)


async def _in_danger(user: Tourist) -> bool:
    async with AsyncSessionLocal() as db:
        return (await db.execute(select(Alert.id).where(Alert.tourist_id == user.id, Alert.alert_type == AlertType.SOS, Alert.status.in_(
            (AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE))).limit(1))).first() is not None


async def _perhaps_ask(s: AsyncSession, user: Tourist, now: datetime) -> None:
    try:
        plan, *_ = await load(user)
        await asked.perhaps_send(s, _uid(user), user.id, await keep.state(s, _uid(user), plan, now), plan, lambda: _in_danger(user),
                                 (await likes.of(s, user.id))["ask"])
    except Exception as exc:  # noqa: BLE001 - what the phone sent is kept, whatever happens here
        logger.warning("me: could not ask: %r", exc)


def _tapped(at: Optional[datetime], now: datetime) -> datetime:
    return now if at is None or at.tzinfo is None else min(now, at + observe.clock_off(at, now))


@router.post("/observe")
async def observe_(body: ObserveIn, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """{"kept": how many were new, "go_on": whether to send more, "state"?}. A phone that is told not to go on forgets what it holds."""
    await switches.begin(user)
    uid, now = _uid(user), datetime.now(timezone.utc)
    if not switches.on("understanding") or await keep.paused(s, uid):
        return {"kept": 0, "go_on": False}
    items = observe.read(body.items, now, observe.clock_off(body.sent_at, now))
    n = await keep.add(s, uid, items, now)
    if n:
        await _follow(user, items, now)
    if n and await cache.incr_window(f"intel:me:settle:{uid}", SETTLE_S) == 1:
        if (first := await keep.newest(s, uid, now - timedelta(seconds=2 * SETTLE_S))) is not None:
            plan, *_ = await load(user)
            await keep.settle(s, uid, plan, first, now)
            await _tick(s, user, plan, first, now)
    if n and not body.state and await cache.incr_window(f"intel:me:ask:{uid}", ASK_S) == 1:         # the app is not open: perhaps a notification
        await _perhaps_ask(s, user, now)
    return {"kept": n, "go_on": True, **({"state": await _state(s, user, now)} if body.state else {})}


@router.get("/state")
async def state(user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """Where they are, what they are doing, since when, how sure that is and why (intel/me/state.py)."""
    return await _state(s, user, datetime.now(timezone.utc))


@router.get("/replay", dependencies=[Depends(require_dev)])
async def replay(day: date, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """The developer's own [day] once more: the state wherever it changed."""
    now = datetime.now(timezone.utc)
    if not timedelta(0) <= keep.wall(now) - datetime.combine(day, time()) <= keep.RAW:
        raise HTTPException(status_code=422, detail="Positions are kept for 30 days")
    plan, *_ = await load(user)
    return {"day": day.isoformat(), "states": [st.wire() for st in await keep.replay(s, _uid(user), plan, datetime.combine(day, time()), now)]}


@router.post("/said")
async def said(body: SaidIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """What they tapped counts before what the phone thinks. The state after it."""
    now = datetime.now(timezone.utc)
    items = observe.read([{"kind": "answer", "at": _tapped(body.at, now), "source": "you", "data": body.model_dump(exclude_none=True, exclude={"at"})}], now)
    await keep.add(s, _uid(user), items, now)
    await _mark(user, body.what, body.item)
    return await _state(s, user, now)


@router.post("/question")
async def answer(body: AnswerIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """An answer to the open question, from any screen or the notification. {"state", "did": {"text", "undo"} when the plan changed}."""
    if body.kind not in questions.ANSWERS or body.answer is not None and body.answer not in questions.ANSWERS[body.kind]:
        raise HTTPException(status_code=422, detail="This cannot be the answer")
    uid, now, did, back = _uid(user), datetime.now(timezone.utc), None, None
    if body.answer in questions.SAID.get(body.kind, ()):
        data = {"what": body.answer, **({"item": body.item} if body.item else {})}
        await keep.add(s, uid, observe.read([{"kind": "answer", "at": _tapped(body.at, now), "source": "you", "data": data}], now), now)
        await _mark(user, body.answer, body.item)
    elif body.answer:
        plan, *_ = await load(user)
        if (c := questions.change(body.kind, body.item, body.answer, await keep.state(s, uid, plan, now))) is not None:
            if await change_for(user.id, c.do) is None:
                raise HTTPException(status_code=409, detail="Your plan changed meanwhile, so nothing was done")
            did, back = {"text": c.text, "undo": True}, c.back
    await asked.answered(s, uid, body.kind, body.item, body.answer, keep.wall(now), back)
    likes.behind(likes.heard(user.id, [("opened" if body.answer else "dismissed", {"ask": 1.0}, "", None)]))
    return {"state": await _state(s, user, now), "did": did}


@router.post("/question/undo")
async def undo(body: AnswerIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """Takes back what the last answer to it changed on the plan."""
    now = datetime.now(timezone.utc)
    back = await asked.take_back(s, _uid(user), body.kind, body.item, keep.wall(now))
    if back is None or await change_for(user.id, questions.undo(back)) is None:
        raise HTTPException(status_code=409, detail="That can no longer be undone")
    return {"state": await _state(s, user, now), "did": {"text": "As it was before", "undo": False}}


@router.get("/history")
async def history(before: Optional[datetime] = None, limit: int = Query(100, ge=1, le=300), user: Tourist = Depends(theirs),
                  s: AsyncSession = Depends(intel_db.get_session)):
    """{"paused", "items": stays and ways, the newest first}."""
    if before is not None and before.tzinfo is None:
        before = keep.utc(before)
    return {"paused": await keep.paused(s, _uid(user)), "items": await keep.history(s, _uid(user), before, limit)}


@router.delete("/history")
async def forget(id: Optional[int] = Query(None, description="one of them; without it everything"), user: Tourist = Depends(get_current_user),
                 s: AsyncSession = Depends(intel_db.get_session)):
    """Deleting works for everybody, also when the rest is switched off."""
    return {"gone": await keep.forget(s, _uid(user), id)}


@router.put("/pause")
async def pause(yes: bool, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    await keep.pause(s, _uid(user), yes, datetime.now(timezone.utc))
    return Response(status_code=204)
