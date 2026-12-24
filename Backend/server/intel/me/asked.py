"""What was asked, answered and put away, and the notification a question comes in (questions.py decides which and when)."""
from __future__ import annotations

import asyncio
import json
import logging
from datetime import datetime, timedelta
from typing import Any, Optional

from sqlalchemy import select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..common.seal import ME, seal_json, unseal_json
from ..models import MeQuestion
from ..trips.plan import Plan
from . import questions
from .keep import KEEP_ASKED, utc, wall
from .questions import Asked, Question
from .state import State

logger = logging.getLogger(__name__)


async def before(s: AsyncSession, uid: str, now: datetime) -> list[Asked]:
    """[now]: the wall clock in India, as in the state."""
    rows = (await s.execute(select(MeQuestion).where(MeQuestion.user_id == uid, MeQuestion.day >= now.date() - KEEP_ASKED).order_by(MeQuestion.at))).scalars()
    return [Asked(kind=r.kind, item=r.item, day=r.day, state=r.state, at=wall(r.at), pushed=r.pushed, answer=r.answer, times=r.times)
            for r in rows if r.kind in questions.CATALOGUE]


async def open_(s: AsyncSession, uid: str, st: State, plan: Optional[Plan]) -> Optional[Question]:
    """The question that stands on every screen now."""
    c = questions.choose(st, plan, await before(s, uid, st.at)) if st.ask or plan and plan.items else None
    return questions.words(c, st, plan) if c else None


def _sealed_as(uid: str, kind: str, item: str) -> str:
    return f"{uid} question {kind} {item}"


async def _write(s: AsyncSession, uid: str, kind: str, item: Optional[str], now: datetime, *, times: int = 0, **values: Any) -> None:
    new = dict(user_id=uid, kind=kind, item=item or "", day=now.date(), at=utc(now), **values)
    await s.execute(insert(MeQuestion).values(**new).on_conflict_do_update(
        index_elements=["user_id", "kind", "item", "day"], set_={"at": new["at"], "times": MeQuestion.times + times, **values}))
    await s.commit()


async def answered(s: AsyncSession, uid: str, kind: str, item: Optional[str], answer: Optional[str], now: datetime, back: Optional[dict] = None) -> None:
    """[answer] None: they put it away. [back]: how to undo what it changed."""
    body = seal_json(ME, back, _sealed_as(uid, kind, item or "")) if back else None
    await _write(s, uid, kind, item, now, state="answered" if answer else "passed", answer=answer, body=body)


async def take_back(s: AsyncSession, uid: str, kind: str, item: Optional[str], now: datetime) -> Optional[dict]:
    """What undoes the last answer to it; after this it is open again. Only once."""
    r = (await s.execute(select(MeQuestion).where(MeQuestion.user_id == uid, MeQuestion.kind == kind, MeQuestion.item == (item or ""),
                                                  MeQuestion.day >= now.date() - timedelta(days=1)).order_by(MeQuestion.day.desc()).limit(1))).scalar_one_or_none()
    if r is None or r.body is None:
        return None
    back = unseal_json(ME, r.body, _sealed_as(uid, r.kind, r.item))
    await s.execute(update(MeQuestion).where(MeQuestion.id == r.id).values(state="asked", answer=None, body=None))
    await s.commit()
    return back


async def perhaps_send(s: AsyncSession, uid: str, account: str, st: State, plan: Optional[Plan], in_danger, welcome: float = 0.0) -> Optional[Question]:
    """Asks in a notification when it is worth one. [in_danger]: whether they have an SOS open, looked up last."""
    from ..alerts import _fcm_token
    from ..decide import _push

    old = await before(s, uid, st.at)
    c = questions.choose(st, plan, old)
    if not questions.may_interrupt(st, c, old, welcome) or await in_danger() or not await asyncio.to_thread(_fcm_token, account):
        return None
    q = questions.words(c, st, plan)
    again = any(r.kind == c.kind and r.item == (c.item or "") and r.day == st.at.date() and r.pushed for r in old)
    await _write(s, uid, c.kind, c.item, st.at, times=int(again), state="asked", pushed=True, answer=None, body=None)     # first: never asked twice
    await _push(account, q.text, q.line or "One tap, and Saarthi plans with it", {
        "type": "question", "kind": q.kind, "item": q.item or "", "answers": json.dumps([a.model_dump(exclude_none=True) for a in q.answers]),
        "route": "/home"}, tag=f"q-{q.kind}")
    logger.info("me: asked %s", q.kind)
    return q
