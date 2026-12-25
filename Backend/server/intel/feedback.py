"""Thumbs under everything smart (design 17): one tap says whether it helped.

The flow behind it goes along (trace.py), so "wrong place" can be looked into instead of guessed at. It is copied, because
flows go after 30 days and what somebody said about one is kept for a year. Where only the phone knows what it showed, the
phone sends that. Names and numbers are hidden as in a flow."""
from __future__ import annotations

from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from sqlalchemy import delete, select
from sqlalchemy.ext.asyncio import AsyncSession

from . import alerts, db as intel_db, trace
from .models import Feedback, Trace

KEEP = timedelta(days=365)
_FLOW = ("feature", "took_s", "input", "state", "steps", "models", "output", "model", "version", "app_version")
_FEWER = {"not_for_me", "too_strict"}      # about a zone: fewer like it; with any other reason it is looked into again


class NotYours(Exception):
    """The flow belongs to somebody else."""


@dataclass
class Said:
    id: str                                      # made by the phone: the same thumb again changes what was said
    place: str                                   # answer | near | zone | score | guide | directions | import | question | replan | plan | photo_idea | flex
    up: bool
    reason: Optional[str] = None                 # one of the reasons the app offers there
    text: Optional[str] = None                   # a line in their own words
    about: Optional[str] = None                  # what it stands under, where that has a number: a zone
    flow_id: Optional[str] = None
    shown: Any = None                            # what the phone showed, where no flow of the server stands behind it


def _copy(t: Trace) -> dict:
    return {"at": t.at.isoformat(), **{k: getattr(t, k) for k in _FLOW}}


async def give(s: AsyncSession, account: str, said: Said, app: Optional[str] = None) -> dict:
    """Keeps one thumb of [account] (the id itself, not its hash)."""
    uid, now, flow = trace.who(account), datetime.now(timezone.utc), None
    if said.flow_id and (t := await s.get(Trace, said.flow_id)) is not None:
        if t.user_id != uid:
            raise NotYours
        flow = _copy(t)
    kept = await trace.hidden(said.shown, said.text)
    if kept is None:                             # names cannot be hidden now: only the line that was written on purpose
        kept = [None, trace.masked(said.text)]
    if flow is None and kept[0]:
        flow = {"shown": kept[0]}
    row = await s.get(Feedback, (uid, said.id))
    new = row is None or (row.up, row.reason) != (said.up, said.reason)
    if row is None:
        row = Feedback(user_id=uid, id=said.id, state="open")
        s.add(row)
    row.place, row.up, row.reason, row.about, row.flow_id = said.place, said.up, said.reason, said.about, said.flow_id
    row.text, row.flow = kept[1] or None, flow or row.flow
    row.version, row.app_version = trace.version(), (app or "")[:24] or None
    row.at, row.kept_until = now, now + KEEP
    await s.commit()
    if new and (said.up or said.reason) and said.place == "zone" and (said.about or "").isdigit():
        # A thumb down alone changes no alert: nobody shall be warned less because of a tap that could mean anything.
        kind = "useful" if said.up else "not_relevant" if said.reason in _FEWER else "wrong"
        return await alerts.feedback(account, int(said.about), kind)
    return {"ok": True}


async def clean(now: Optional[datetime] = None) -> int:
    """Once a night: what is a year old goes; a flow that was not stored yet when the thumb came is copied now."""
    now = now or datetime.now(timezone.utc)
    async with intel_db.session() as s:
        for row, t in (await s.execute(select(Feedback, Trace).join(Trace, Trace.id == Feedback.flow_id)
                                       .where(Feedback.flow.is_(None), Trace.user_id == Feedback.user_id))).all():
            row.flow = _copy(t)
        gone = (await s.execute(delete(Feedback).where(Feedback.kept_until < now))).rowcount
        await s.commit()
    return gone


async def forget(uid: str) -> int:
    """Everything one person said, [uid] as in chat rows."""
    async with intel_db.session() as s:
        gone = (await s.execute(delete(Feedback).where(Feedback.user_id == uid))).rowcount
        await s.commit()
    return gone
