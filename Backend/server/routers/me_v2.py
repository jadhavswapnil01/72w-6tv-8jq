"""What Saarthi understands of the traveller's day (`/v2/me`, intel/me): the phone sends what it saw, every screen reads one state, and
the traveller sees, corrects, pauses and deletes it. Behind the switch `understanding`."""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query, Response
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from server.db import Tourist
from server.routers.auth import get_current_user

from .. import switches
from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.me import keep, observe
from .intel_v2 import _uid
from .trip_v2 import load

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/me", tags=["Understanding"])
MOST = 200                                      # observations in one call
SETTLE_S = 3600                                 # older days are written down once an hour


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


async def _state(s: AsyncSession, user: Tourist, now: datetime) -> dict:
    plan, *_ = await load(user)
    return (await keep.state(s, _uid(user), plan, now)).wire()


@router.post("/observe")
async def observe_(body: ObserveIn, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """{"kept": how many were new, "go_on": whether to send more, "state"?}. A phone that is told not to go on forgets what it holds."""
    await switches.begin(user)
    uid, now = _uid(user), datetime.now(timezone.utc)
    if not switches.on("understanding") or await keep.paused(s, uid):
        return {"kept": 0, "go_on": False}
    items = observe.read(body.items, now, observe.clock_off(body.sent_at, now))
    n = await keep.add(s, uid, items, now)
    if n and await cache.incr_window(f"intel:me:settle:{uid}", SETTLE_S) == 1:
        if (first := await keep.newest(s, uid, now - timedelta(seconds=2 * SETTLE_S))) is not None:
            plan, *_ = await load(user)
            await keep.settle(s, uid, plan, first, now)
    return {"kept": n, "go_on": True, **({"state": await _state(s, user, now)} if body.state else {})}


@router.get("/state")
async def state(user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """Where they are, what they are doing, since when, how sure that is and why (intel/me/state.py)."""
    return await _state(s, user, datetime.now(timezone.utc))


@router.post("/said")
async def said(body: SaidIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """What they tapped counts before what the phone thinks. The state after it."""
    now = datetime.now(timezone.utc)
    at = now if body.at is None or body.at.tzinfo is None else min(now, body.at + observe.clock_off(body.at, now))
    items = observe.read([{"kind": "answer", "at": at, "source": "you", "data": body.model_dump(exclude_none=True, exclude={"at"})}], now)
    await keep.add(s, _uid(user), items, now)
    return await _state(s, user, now)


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
