"""Reads and writes what Saarthi understands of one person: their observations, the state now, and what older days come to.

The state is worked out afresh every time somebody asks: from the observations of the last day and a half, the plan and the clock
(state.py). Nothing half true can stay behind in a table, and a changed rule holds for the running day at once. Raw positions go after
30 days, so before that the stays and ways of older days are written down as claims (`settle`)."""
from __future__ import annotations

import logging
from datetime import datetime, timedelta, timezone
from typing import Any, Optional
from zoneinfo import ZoneInfo

from sqlalchemy import and_, delete, func, or_, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..common.seal import ME, seal_json, unseal_json
from ..geo import towns
from ..models import Claim, MePause, MeQuestion, Observation, Place
from ..trips import plan as plans
from ..trips.marks import Been
from ..trips.plan import Plan
from . import naming
from .naming import Spot
from .observe import KEEP, KEEP_REST, Obs, split
from .state import Seen, State, Town, Word, derive
from .timeline import AGAIN, NEAR_M, Move, Part, Stay, metres, read

logger = logging.getLogger(__name__)
IST = ZoneInfo("Asia/Kolkata")
WINDOW = timedelta(hours=36)                    # what the state looks at
KEEP_ASKED = timedelta(days=60)                 # questions and their answers
RAW = timedelta(days=29)                        # positions older than that may be gone already
LEFT = timedelta(minutes=20)                    # nothing was heard from a place for so long: they are gone
STEP = timedelta(minutes=15)                    # of a replay
AROUND_M = 1200.0                               # so far from a stay places are looked for
SERVICE = ("atm", "toilets", "fuel", "information", "pharmacy")


def wall(t: datetime) -> datetime:
    """The clock on the wall in India, as the plan writes it."""
    return t.astimezone(IST).replace(tzinfo=None)


def utc(t: datetime) -> datetime:
    return t.replace(tzinfo=IST).astimezone(timezone.utc)


def _where(uid: str, at: datetime, kind: str, source: str) -> str:
    return f"{uid} {at.astimezone(timezone.utc):%Y%m%d%H%M%S} {kind} {source}"


# --------------------------------------------------------------------------------------------- what was observed

async def add(s: AsyncSession, uid: str, items: list[Obs], now: datetime) -> int:
    """Puts them down; how many of them are new."""
    rows = {(o.at, o.kind, o.source): dict(
        user_id=uid, at=o.at, kind=o.kind, source=o.source, body=seal_json(ME, o.data, _where(uid, o.at, o.kind, o.source)), learned_at=now,
        expires_at=o.at + KEEP.get(o.kind, KEEP_REST)) for o in items}
    if not rows:
        return 0
    new = (await s.execute(insert(Observation).values(list(rows.values())).on_conflict_do_nothing().returning(Observation.id))).scalars().all()
    await s.commit()
    return len(new)


async def _seen(s: AsyncSession, uid: str, since: datetime, now: datetime) -> tuple[Seen, list[Word]]:
    rows = (await s.execute(select(Observation.at, Observation.kind, Observation.source, Observation.body).where(
        Observation.user_id == uid, Observation.at >= since, Observation.at <= now).order_by(Observation.at))).all()
    fixes, motions, words = split([(wall(r.at), r.kind, unseal_json(ME, r.body, _where(uid, r.at, r.kind, r.source))) for r in rows])
    seen = Seen.of(fixes, motions, wall(now))
    first = seen.parts[0] if seen.parts else None
    if isinstance(first, Stay) and (before := await _begun(s, uid, first)) is not None:
        first.start = wall(before.start)                         # it began before the first row that was read
    return seen, words


async def paused(s: AsyncSession, uid: str) -> bool:
    return (await s.execute(select(MePause.user_id).where(MePause.user_id == uid))).scalar_one_or_none() is not None


async def pause(s: AsyncSession, uid: str, yes: bool, now: datetime) -> None:
    if yes:
        await s.execute(insert(MePause).values(user_id=uid, since=now).on_conflict_do_nothing())
    else:
        await s.execute(delete(MePause).where(MePause.user_id == uid))
    await s.commit()


# ------------------------------------------------------------------------------------------------ the state

async def _known(s: AsyncSession, stays: list[Stay]) -> list[Spot]:
    """Places of the guides around these stays."""
    if not stays:
        return []
    d = AROUND_M / 111_000
    boxes = {(round(p.lat, 3), round(p.lng, 3)) for p in stays}
    rows = (await s.execute(select(Place.name, Place.lat, Place.lng, Place.category, Place.popularity).where(
        Place.status == "active", Place.category.notin_(SERVICE),
        or_(*(and_(Place.lat.between(a - d, a + d), Place.lng.between(b - 1.1 * d, b + 1.1 * d)) for a, b in boxes))).limit(600))).all()
    top = max((r.popularity for r in rows), default=0) or 1.0
    return [Spot(r.name, r.lat, r.lng, "known", r.category, weight=0.7 + 0.8 * r.popularity / top) for r in rows]


async def town_of(s: AsyncSession, lat: float, lng: float) -> Optional[Town]:
    """The town of a position: one with a guide, else one of the table."""
    from ..now import city_at
    c = await city_at(s, lat, lng) or towns.at(lat, lng)
    return Town(c.name, c.lat, c.lng) if c else None


async def state(s: AsyncSession, uid: str, plan: Optional[Plan], now: datetime) -> State:
    """What is known of them now."""
    seen, words = await _seen(s, uid, now - WINDOW, now)
    last, here = seen.last, wall(now)
    known = await _known(s, [p for p in seen.parts if isinstance(p, Stay)])
    town = await town_of(s, last.lat, last.lng) if last else None
    planned = plans.town_at(plan, plans.moment(plan, here)) if plan and plan.items else None
    return derive(plan, seen, words, known=known, town=town, plan_town=planned)


async def riding(s: AsyncSession, uid: str, now: datetime) -> bool:
    """In a vehicle at this moment, by what the phone saw in the last half hour. False when nothing is known."""
    seen, _ = await _seen(s, uid, now - timedelta(minutes=30), now)
    return seen.fast


async def replay(s: AsyncSession, uid: str, plan: Optional[Plan], day: datetime, now: datetime) -> list[State]:
    """The state as it was all through [day] (its midnight in India), every quarter of an hour, by the rules of today and with the plan of
    today: what the developer looks at after a real day. Only where something changed."""
    out: list[State] = []
    t = utc(day) + STEP
    while t <= min(now, utc(day + timedelta(days=1))):
        st = await state(s, uid, plan, t)
        if not out or _short(st) != _short(out[-1]):
            out.append(st)
        t += STEP
    return out


def _short(st: State) -> tuple:
    leg = (st.leg.item, st.leg.state) if st.leg else None
    return (st.phase, st.place.name if st.place else None, st.town.name if st.town else None, leg, tuple((d.item, d.state) for d in st.today),
            tuple((a.kind, a.item) for a in st.ask))


# ---------------------------------------------------------------------------------------------- older days

def _claim(c: Claim) -> dict:
    return unseal_json(ME, c.body, f"{c.user_id} {c.what}")


async def _begun(s: AsyncSession, uid: str, first: Stay) -> Optional[Claim]:
    """The claim of the same stay from before."""
    c = (await s.execute(select(Claim).where(Claim.user_id == uid, Claim.what == "stay", Claim.start < utc(first.start), Claim.end >= utc(
        first.start - AGAIN)).order_by(Claim.start.desc()).limit(1))).scalar_one_or_none()
    d = _claim(c) if c else None
    return c if d and metres(d["lat"], d["lng"], first.lat, first.lng) <= NEAR_M + first.acc + d.get("acc", 0) else None


def _said(uid: str, p: Part, names: list[Spot], town: Optional[str]) -> dict[str, Any]:
    if isinstance(p, Move):
        what, sure, d = "way", 0.8, {"km": round(p.km, 1), "by": p.by}
    else:
        n = naming.name(p, names)
        what, sure, d = "stay", 0.5, {"lat": round(p.lat, 5), "lng": round(p.lng, 5), "acc": round(p.acc), "town": town}
        if n:
            sure = n.sure
            d |= {"name": n.spot.name, "item": n.spot.item, "category": n.spot.category or None, "near": n.sure < naming.SURE or None}
    return dict(user_id=uid, what=what, start=utc(p.start), end=utc(p.end), sure=round(sure, 2),
                body=seal_json(ME, {k: v for k, v in d.items() if v is not None}, f"{uid} {what}"))


async def settle(s: AsyncSession, uid: str, plan: Optional[Plan], first: datetime, now: datetime) -> int:
    """Writes down the stays and ways since [first], the oldest thing that is new; from the stay before it on they are read again."""
    since = (await s.execute(select(func.max(Claim.start)).where(Claim.user_id == uid, Claim.what == "stay", Claim.start <= first))).scalar_one_or_none()
    since = max(since or first - WINDOW, now - RAW)
    seen, _ = await _seen(s, uid, since, now)
    parts = [p for p in seen.parts if (isinstance(p, Stay) and not p.young) or isinstance(p, Move) and not p.open]
    if not parts:
        return 0
    stays = [p for p in parts if isinstance(p, Stay)]
    names = [*naming.of_plan(plan), *await _known(s, stays)]
    rows = []
    for p in parts:
        t = await town_of(s, p.lat, p.lng) if isinstance(p, Stay) else None
        rows.append(_said(uid, p, names, t and t.name))
    begin = min(utc(parts[0].start), since)
    await s.execute(delete(Claim).where(Claim.user_id == uid, Claim.start >= begin))
    await s.execute(insert(Claim).values(rows).on_conflict_do_nothing())
    await s.commit()
    return len(rows)


async def been(s: AsyncSession, uid: str, since: datetime, now: datetime) -> list[Been]:
    """The places of the plan they were at since [since] and have left again."""
    rows = (await s.execute(select(Claim).where(Claim.user_id == uid, Claim.what == "stay", Claim.start >= since, Claim.end <= now - LEFT)
                            .order_by(Claim.start))).scalars().all()
    return [Been(d["item"], wall(c.start), wall(c.end)) for c in rows if (d := _claim(c)).get("item") and not d.get("near")]


async def newest(s: AsyncSession, uid: str, since: datetime) -> Optional[datetime]:
    """The oldest position among those learned since [since]."""
    return (await s.execute(select(func.min(Observation.at)).where(
        Observation.user_id == uid, Observation.learned_at >= since, Observation.kind.in_(("position", "activity"))))).scalar_one_or_none()


async def history(s: AsyncSession, uid: str, before: Optional[datetime] = None, limit: int = 100) -> list[dict]:
    """The stays and ways that were written down, the newest first."""
    q = select(Claim).where(Claim.user_id == uid)
    if before is not None:
        q = q.where(Claim.start < before)
    rows = (await s.execute(q.order_by(Claim.start.desc()).limit(limit))).scalars().all()
    return [{"id": c.id, "what": c.what, "start": wall(c.start), "end": wall(c.end), "sure": c.sure, **_claim(c)} for c in rows]


async def forget(s: AsyncSession, uid: str, claim: Optional[int] = None) -> int:
    """One stay or way with the positions it was made from, or everything."""
    if claim is None:
        n = 0
        for m in (Observation, Claim):
            n += (await s.execute(delete(m).where(m.user_id == uid))).rowcount
        await s.execute(delete(MeQuestion).where(MeQuestion.user_id == uid))
    else:
        c = (await s.execute(select(Claim).where(Claim.user_id == uid, Claim.id == claim))).scalar_one_or_none()
        if c is None:
            return 0
        await s.execute(delete(Observation).where(Observation.user_id == uid, Observation.at.between(c.start, c.end)))
        await s.delete(c)
        n = 1
    await s.commit()
    return n


async def clean() -> int:
    """What was kept for its time goes."""
    async with db.session() as s:
        now = datetime.now(timezone.utc)
        n = (await s.execute(delete(Observation).where(Observation.expires_at <= now))).rowcount
        await s.execute(delete(MeQuestion).where(MeQuestion.at <= now - KEEP_ASKED))
        await s.commit()
    return n
