"""What Saarthi thinks somebody likes (`/v2/me/taste`, intel/me/likes.py): they see each of it with its reason, change it, pause the
learning and delete it. Every call answers with the whole page."""
from __future__ import annotations

from datetime import datetime, timezone
from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field, field_validator
from sqlalchemy.ext.asyncio import AsyncSession

from server.db import Tourist
from server.routers.auth import get_current_user

from .. import switches
from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.me import likes
from ..intel.me.taste import DIMENSIONS
from .intel_v2 import _uid

router = APIRouter(prefix="/v2/me/taste", tags=["Taste"])


async def theirs(user: Tourist = Depends(get_current_user)) -> Tourist:
    await switches.begin(user)
    if not intel_db.FEATURES["postgis"]:
        raise HTTPException(503, "This is not available right now. Try again in a while.")
    if await cache.incr_window(f"intel:taste:rl:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d%H}", 3700) > 600:
        raise HTTPException(429, "Too many changes for now; try again later.")
    return user


@router.get("")
async def page(user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    return await likes.page(s, user.id)


class SetIn(BaseModel):
    id: str = Field(..., max_length=24)
    value: Optional[float] = Field(None, ge=-1, le=1, description="without it, what they set is taken back and only what they do counts")

    @field_validator("id")
    @classmethod
    def _known(cls, v: str) -> str:
        if v not in DIMENSIONS:
            raise ValueError("unknown")
        return v


@router.put("")
async def set_one(body: SetIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    await likes.set_(user.id, body.id, body.value)
    return await likes.page(s, user.id)


class SaidIn(BaseModel):
    text: str = Field(..., min_length=2, max_length=300)


@router.put("/said")
async def said(body: SaidIn, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """The sentence at the top of the page, as they wrote it."""
    if not await likes.said(user.id, body.text):
        raise HTTPException(422, "I could not read a liking out of this. Try: I love forts and street food, no long walks")
    return await likes.page(s, user.id)


@router.put("/pause")
async def pause(yes: bool, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    await likes.pause(user.id, yes)
    return await likes.page(s, user.id)


@router.delete("")
async def forget(id: Optional[str] = None, user: Tourist = Depends(theirs), s: AsyncSession = Depends(intel_db.get_session)):
    """One of them, with everything they did that says something about it, or all."""
    if id is not None and id not in DIMENSIONS:
        raise HTTPException(422, "unknown")
    if id is None:
        await likes.forget(_uid(user))
    else:
        await likes.drop(user.id, id)
    return await likes.page(s, user.id)
