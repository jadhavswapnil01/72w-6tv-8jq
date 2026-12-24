"""What a trip costs: the budget, what was spent, who paid and for whom. All amounts are whole paise.

It is kept apart from the plan: that one is shared with a group, read by models and written anew with every tick. One purse per trip,
encrypted, under the hash of the traveller. Who owes whom is worked out on the phone (lib/features/trips/money.dart), so it also shows
without internet; a phone that was offline sends its changes later, and one that is sent twice does nothing the second time."""
from __future__ import annotations

from collections import Counter
from datetime import datetime, timezone
from typing import Annotated, Iterable, Literal, Optional, Union

from pydantic import BaseModel, Field
from sqlalchemy import delete, func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..common.seal import MONEY, seal_json, unseal_json
from ..models import TripMoney as Row
from .plan import Plan

ME = "me"                                                                # the traveller among the people of a trip
MOST = 1000                                                              # things bought on one trip
Paise = Annotated[int, Field(ge=1, le=10**10)]
Id = Annotated[str, Field(min_length=1, max_length=40)]


class Person(BaseModel):
    id: Id
    name: str = Field(..., min_length=1, max_length=40)
    upi: Optional[str] = Field(None, max_length=80, description="where they are paid")


class Expense(BaseModel):
    id: Id
    what: str = Field("", max_length=80)
    paise: Paise
    day: str = Field(..., pattern=r"^\d{4}-\d{2}-\d{2}$")
    kind: Literal["food", "stay", "travel", "sights", "shopping", "other"] = "other"
    by: Id = ME
    among: list[Id] = Field(default_factory=list, max_length=40, description="who shares it; empty: everybody")
    item: Optional[str] = Field(None, max_length=64, description="the ticket or booking it is the price of")
    back: bool = Field(False, description="[by] paid it back to the one in [among]: nothing was bought")


class Purse(BaseModel):
    budget: Optional[Paise] = Field(None, description="the traveller's own")
    people: list[Person] = Field(default_factory=list, max_length=40)
    spent: list[Expense] = Field(default_factory=list, max_length=MOST)
    skip: list[str] = Field(default_factory=list, max_length=300, description="tickets whose price they do not want here")
    rev: int = Field(0, description="how often it was written: the phone lets an older one that arrives late go by")

    def wire(self) -> dict:
        return self.model_dump(mode="json", exclude_none=True)


class Put(BaseModel):
    do: Literal["put"]
    expense: Expense


class Drop(BaseModel):
    do: Literal["drop"]
    id: Id


class Budget(BaseModel):
    do: Literal["budget"]
    paise: Optional[Paise] = None


class People(BaseModel):
    do: Literal["people"]
    people: list[Person] = Field(..., max_length=40)


class Skip(BaseModel):
    do: Literal["skip"]
    item: str = Field(..., max_length=64)


Change = Annotated[Union[Put, Drop, Budget, People, Skip], Field(discriminator="do")]


def apply(p: Purse, changes: Iterable[Change]) -> Purse:
    for c in changes:
        if isinstance(c, Put):
            i = next((i for i, e in enumerate(p.spent) if e.id == c.expense.id), None)
            if i is not None:
                p.spent[i] = c.expense
            elif len(p.spent) < MOST:
                p.spent.append(c.expense)
        elif isinstance(c, Drop):
            p.spent = [e for e in p.spent if e.id != c.id]
        elif isinstance(c, Budget):
            p.budget = c.paise
        elif isinstance(c, People):
            stay, used = {x.id for x in c.people}, {who for e in p.spent for who in (e.by, *e.among)}
            p.people = c.people + [x for x in p.people if x.id in used and x.id not in stay]     # nobody who paid something is lost
        elif c.item not in p.skip:
            p.skip = [*p.skip, c.item][-300:]
    return p


# -------------------------------------------------------------------------------------------------- keeping it

def _where(uid: str, trip: str) -> str:
    return f"{uid} {trip}"


def _open(uid: str, row: Row) -> Purse:
    return Purse.model_validate(unseal_json(MONEY, row.body, _where(uid, row.trip)))


async def of(s: AsyncSession, uid: str, trips: Optional[Iterable[str]] = None) -> dict[str, Purse]:
    """The purses of these trips, or all they have."""
    q = select(Row).where(Row.user_id == uid)
    if trips is not None:
        if not (ids := list(trips)):
            return {}
        q = q.where(Row.trip.in_(ids))
    return {r.trip: _open(uid, r) for r in (await s.execute(q)).scalars()}


async def _hold(s: AsyncSession, uid: str) -> None:
    """Until the transaction ends nobody else changes this traveller's money."""
    await s.execute(select(func.pg_advisory_xact_lock(func.hashtextextended(f"trip money {uid}", 0))))


async def _write(s: AsyncSession, uid: str, trip: str, p: Purse) -> None:
    p.rev += 1
    body, now = seal_json(MONEY, p.wire(), _where(uid, trip)), datetime.now(timezone.utc)
    await s.execute(insert(Row).values(user_id=uid, trip=trip, at=now, body=body).on_conflict_do_update(
        index_elements=[Row.user_id, Row.trip], set_={"body": body, "at": now}))


async def change(s: AsyncSession, uid: str, trip: str, changes: Iterable[Change]) -> Purse:
    await _hold(s, uid)
    p = apply((await of(s, uid, [trip])).get(trip) or Purse(), changes)
    await _write(s, uid, trip, p)
    await s.commit()
    return p


async def drop(s: AsyncSession, uid: str, trip: str) -> None:
    await s.execute(delete(Row).where(Row.user_id == uid, Row.trip == trip))
    await s.commit()


# ------------------------------------------------------------------------------------- when two trips become one

def moves(old: Plan, new: Plan) -> dict[str, str]:
    """Trips that are no longer in the plan, and the trip where most of what was on them is now."""
    was = {it.id: it.trip for it in old.items if it.trip}
    out = {}
    for gone in set(was.values()) - {it.trip for it in new.items}:
        if there := Counter(it.trip for it in new.items if it.trip and was.get(it.id) == gone).most_common(1):
            out[gone] = there[0][0]
    return out


def joined(a: Purse, b: Purse) -> Purse:
    """[b] put into [a]. Somebody with the same name is the same person."""
    names = {x.name.casefold(): x.id for x in a.people}
    same = {x.id: names[x.name.casefold()] for x in b.people if x.name.casefold() in names}
    have = {e.id for e in a.spent}
    spent = [e.model_copy(update={"by": same.get(e.by, e.by), "among": [same.get(w, w) for w in e.among]}) for e in b.spent if e.id not in have]
    return Purse(budget=(a.budget or 0) + (b.budget or 0) or None, people=a.people + [x for x in b.people if x.id not in same],
                 spent=(a.spent + spent)[:MOST], skip=[*a.skip, *b.skip][-300:], rev=max(a.rev, b.rev))


async def move(s: AsyncSession, uid: str, where: dict[str, str]) -> None:
    await _hold(s, uid)
    have = await of(s, uid, {*where, *where.values()})
    for gone, to in where.items():
        if gone in have:
            have[to] = joined(have.get(to) or Purse(), have[gone])
            await _write(s, uid, to, have[to])
            await s.execute(delete(Row).where(Row.user_id == uid, Row.trip == gone))
    await s.commit()
