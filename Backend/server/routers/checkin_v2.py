"""Check-in timer (`/v2/checkin`): start, I'm safe, more time, and what is running. See server/checkin.py."""
from __future__ import annotations

from typing import Optional

from fastapi import APIRouter, Depends, HTTPException
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from server import checkin
from server.async_db import get_async_db
from server.db import Tourist
from server.routers.auth import get_current_user

router = APIRouter(prefix="/v2/checkin", tags=["checkin"])


class StartIn(BaseModel):
    minutes: int = Field(ge=checkin.MIN_MIN, le=checkin.MAX_MIN)
    note: Optional[str] = Field(default=None, max_length=140)
    groups: list[str] = Field(min_length=1, max_length=10)
    interval_s: int = Field(default=20, ge=5, le=60)


class MoreIn(BaseModel):
    minutes: int = Field(default=10, ge=5, le=120)


@router.get("")
async def now(user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    return await checkin.view(db, await checkin.current(db, user.id))


@router.post("")
async def start(body: StartIn, user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    try:
        s = await checkin.start(db, user.id, body.minutes, body.note or "", body.groups, body.interval_s)
    except ValueError as exc:
        raise HTTPException(400, str(exc)) from exc
    return await checkin.view(db, s)


@router.post("/safe")
async def safe(user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    await checkin.safe(db, user.id)
    return {"active": False}


@router.post("/more")
async def more(body: MoreIn, user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    s = await checkin.extend(db, user.id, body.minutes)
    if s is None:
        raise HTTPException(404, "No check-in is running")
    return await checkin.view(db, s)
