"""Trips that are over, put away one by one: encrypted, under the same hash of the traveller as everything here.

A trip is written here before it leaves the plan. If the second step fails it is in both for a moment, and the next time it is only
written again."""
from __future__ import annotations

from datetime import datetime
from typing import Optional

from sqlalchemy import delete, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..common.seal import TRIPS, seal_json, unseal_json
from ..models import Trip as Row
from .plan import Item, Plan, dump
from .split import Trip, line

MOST = 200                                                               # trips of one person that are listed


def _where(uid: str, trip: str) -> str:
    return f"{uid} {trip}"


def _open(uid: str, row: Row) -> Trip:
    body = unseal_json(TRIPS, row.body, _where(uid, row.trip))
    return Trip(items=[Item.model_validate(i) for i in body["items"]], id=row.trip, title=body.get("title"))


async def _write(s: AsyncSession, uid: str, t: Trip, now: datetime) -> None:
    body = seal_json(TRIPS, {"title": t.title, "items": dump(Plan(items=t.items))["items"]}, _where(uid, t.id))
    await s.execute(insert(Row).values(user_id=uid, trip=t.id, closed_at=now, body=body).on_conflict_do_update(
        index_elements=[Row.user_id, Row.trip], set_={"body": body}))


async def all_of(s: AsyncSession, uid: str) -> list[Trip]:
    """The newest first."""
    rows = (await s.execute(select(Row).where(Row.user_id == uid).order_by(Row.closed_at.desc()).limit(MOST))).scalars().all()
    return sorted((_open(uid, r) for r in rows), key=lambda t: str(t.end or ""), reverse=True)


async def get(s: AsyncSession, uid: str, trip: str) -> Optional[Trip]:
    row = (await s.execute(select(Row).where(Row.user_id == uid, Row.trip == trip))).scalar_one_or_none()
    return _open(uid, row) if row else None


async def put(s: AsyncSession, uid: str, trips: list[Trip], now: datetime) -> None:
    """Puts them away. Something of an old trip that an older app brought back joins what is here of it."""
    there = await all_of(s, uid) if trips else []
    for t in trips:
        ids = {it.id for it in t.items}
        same = next((o for o in there if o.id == t.id or any(it.id in ids for it in o.items)), None)
        if same is not None:
            have = {it.id for it in same.items}
            t = Trip(items=same.items + [it for it in t.items if it.id not in have], id=same.id, title=same.title or t.title)
        await _write(s, uid, t, now)
    await s.commit()


async def name(s: AsyncSession, uid: str, trip: str, title: Optional[str], now: datetime) -> bool:
    t = await get(s, uid, trip)
    if t is None:
        return False
    t.title = title
    await _write(s, uid, t, now)
    await s.commit()
    return True


async def drop(s: AsyncSession, uid: str, trip: str) -> bool:
    n = (await s.execute(delete(Row).where(Row.user_id == uid, Row.trip == trip))).rowcount
    await s.commit()
    return n > 0


def lines(trips: list[Trip], now: datetime) -> list[dict]:
    return [line(t, now, "closed") for t in trips]
