"""More kinds of travellers than girl and boy, found in what people like: "history and viewpoints, slow days".

Once a week, and only when enough people have shown a taste of their own, those with like tastes are put together. A group large enough that
nobody can be recognised in it is proposed in the developer section. Nothing uses it before the owner has said yes; from then on somebody
whose first signs point the same way starts from it, by the same share as from girl or boy (taste.type_share).
"""
from __future__ import annotations

import asyncio
import logging
from datetime import datetime, timezone
from typing import Literal, Optional

import numpy as np
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..common import cache
from ..models import PersonaKind, TasteRow
from . import taste as T

logger = logging.getLogger(__name__)

PEOPLE, OWN, GROUP = 200, 20, 15        # so many people, each with so many signs; a smaller group is nobody's business
MOST_PEOPLE, MOST_KINDS, SHUFFLES = 4000, 10, 8
CLEAR, AGREE = 0.15, 0.6                # a taste belongs to a kind when it is so far from the average, for so many of the group
SAME, ONE, LIKE, ENOUGH = 0.8, 0.6, 0.5, 3   # a kind known already; two finds are one; somebody is of a kind; from so many own signs
KEYS = tuple(T.DIMENSIONS)
KEPT_S = 600
State = Literal["proposed", "used", "refused"]


def _numbers(start: dict[str, float]) -> np.ndarray:
    return np.array([start.get(k, 0.0) for k in KEYS])


def _alike(a: np.ndarray, b: np.ndarray) -> float:
    return float(a @ b / ((np.linalg.norm(a) * np.linalg.norm(b)) or 1.0))


def _parted(x: np.ndarray, k: int, rng: np.random.Generator) -> np.ndarray:
    """The rows of [x] (each of length one) in [k] groups by direction: whose group each is."""
    best, how_good = np.zeros(len(x), int), -np.inf
    for _ in range(6):
        middle = x[rng.choice(len(x), k, replace=False)]
        for _ in range(40):
            of = (x @ middle.T).argmax(1)
            new = np.stack([x[of == j].sum(0) if (of == j).any() else x[rng.integers(len(x))] for j in range(k)])
            new /= np.maximum(np.linalg.norm(new, axis=1, keepdims=True), 1e-9)
            if np.allclose(new, middle):
                break
            middle = new
        good = float((x @ middle.T).max(1).sum())
        if good > how_good:
            best, how_good = of, good
    return best


def _groups(people: np.ndarray, rng: np.random.Generator) -> list[tuple[float, int, dict[str, float]]]:
    """Every group that stands out in some split of [people]: how much, how many are in it, what is typical of them."""
    x = people - people.mean(0)
    length = np.linalg.norm(x, axis=1)
    who, x = people[length > 1e-6], x[length > 1e-6] / length[length > 1e-6, None]
    out = []
    for k in range(2, MOST_KINDS + 1):
        of = _parted(x, k, rng)
        for j in range(k):
            group = who[of == j]
            if len(group) < GROUP:
                continue
            more = group.mean(0) - who.mean(0)
            agree = ((group - who.mean(0)) * np.sign(more) > 0).mean(0)
            clear = [i for i in np.argsort(-np.abs(more)) if abs(more[i]) >= CLEAR and agree[i] >= AGREE][:8]
            if len(clear) >= 2:
                out.append((float(np.abs(more[clear]).sum() * len(group) ** 0.5), len(group),
                            {KEYS[i]: round(float(np.clip(group[:, i].mean(), -1, 1)), 2) for i in clear}))
    return out


def found(people: np.ndarray, seed: int = 7) -> list[tuple[int, dict[str, float]]]:
    """The kinds in [people] (one row each, a value for each of KEYS): how many are of it, and what is typical of them.

    Any crowd can be split into groups. A kind is only what stands out more than everything that is found when the same likes are dealt out
    to the same people at random, so that no two of them belong together any more."""
    if len(people) < PEOPLE:
        return []
    rng = np.random.default_rng(seed)
    chance = max((g[0] for _ in range(SHUFFLES) for g in _groups(np.stack([rng.permutation(c) for c in people.T], 1), rng)), default=0.0)
    out: list[tuple[int, dict[str, float]]] = []
    for much, n, start in sorted(_groups(people, rng), key=lambda g: -g[0]):
        if much > chance * 1.1 and all(_alike(_numbers(start), _numbers(o)) < ONE for _, o in out):
            out.append((n, start))
    return sorted(out, key=lambda k: -k[0])


def named(start: dict[str, float]) -> str:
    """"Forts, palaces and history, viewpoints and sunsets, slow days": the clearest three of a kind."""
    said = [T.DIMENSIONS[k].title if v > 0 else T.DIMENSIONS[k].other or f"no {T.DIMENSIONS[k].title.lower()}"
            for k, v in sorted(start.items(), key=lambda i: -abs(i[1]))[:3]]
    return ", ".join([said[0], *(x[0].lower() + x[1:] for x in said[1:])])[:120]


def _own(row: TasteRow, now: datetime) -> Optional[list[float]]:
    """What they like by their own doing, without what they started from."""
    from .likes import _open, _set, _signs
    try:
        d = _open(row)
        b = T.read(_signs(d), _set(d), [], now).beliefs
    except Exception as exc:  # noqa: BLE001 - one row that cannot be read is left out
        logger.warning("kinds: a row was left out: %s", type(exc).__name__)
        return None
    return [b[k].value if k in b else 0.0 for k in KEYS]


async def look(now: Optional[datetime] = None) -> dict:
    """Proposes the kinds that are new. What was proposed and not answered is looked for afresh."""
    now = now or datetime.now(timezone.utc)
    async with db.session() as s:
        ready = (TasteRow.own >= OWN) & ~TasteRow.paused
        n = (await s.execute(select(func.count()).select_from(TasteRow).where(ready))).scalar_one()
        if n < PEOPLE:
            return {"people": n, "needed": PEOPLE}
        rows = list((await s.execute(select(TasteRow).where(ready).order_by(TasteRow.at.desc()).limit(MOST_PEOPLE))).scalars())
        kinds = await asyncio.to_thread(lambda: found(np.array([v for r in rows if (v := _own(r, now)) is not None])))
        await s.execute(delete(PersonaKind).where(PersonaKind.state == "proposed"))
        known = [_numbers(k.start) for k in (await s.execute(select(PersonaKind))).scalars()]
        new = [(size, start) for size, start in kinds if all(_alike(_numbers(start), k) < SAME for k in known)]
        s.add_all(PersonaKind(at=now, name=named(start), state="proposed", people=size, start=start) for size, start in new)
        await s.commit()
    return {"people": len(rows), "kinds": len(kinds), "new": len(new)}


async def shown(s: AsyncSession) -> dict:
    """For the developer section."""
    n = (await s.execute(select(func.count()).select_from(TasteRow).where((TasteRow.own >= OWN) & ~TasteRow.paused))).scalar_one()
    kinds = (await s.execute(select(PersonaKind).order_by(PersonaKind.people.desc()))).scalars()
    return {"people": n, "needed": PEOPLE, "signs": OWN, "kinds": [
        {"id": k.id, "name": k.name, "state": k.state, "people": k.people, "at": k.at.isoformat(),
         "likes": [{"title": T.DIMENSIONS[d].title if v > 0 or not T.DIMENSIONS[d].other else T.DIMENSIONS[d].other, "icon": T.DIMENSIONS[d].icon, "value": v}
                   for d, v in sorted(k.start.items(), key=lambda i: -abs(i[1])) if d in T.DIMENSIONS]} for k in kinds]}


async def answer(s: AsyncSession, id_: int, state: State, name: Optional[str] = None) -> bool:
    """The owner's yes or no to a kind."""
    k = await s.get(PersonaKind, id_)
    if k is None:
        return False
    k.state, k.name = state, (name or "").strip()[:120] or k.name
    await s.commit()
    await cache.set_json(cache.key("taste:kinds"), {}, 1)
    return True


async def _used(s: AsyncSession) -> dict[str, dict[str, float]]:
    async def ask() -> dict:
        return {"kinds": {str(k.id): k.start for k in (await s.execute(select(PersonaKind).where(PersonaKind.state == "used"))).scalars()}}
    return (await cache.cached(cache.key("taste:kinds"), KEPT_S, ask) or {}).get("kinds") or {}


async def like(s: AsyncSession, own: T.Taste) -> Optional[T.PersonaType]:
    """The kind somebody is of, as far as their first signs tell. [own]: their taste without any kind."""
    if own.own < ENOUGH or own.own >= OWN or not (kinds := await _used(s)):
        return None
    me = _numbers({k: b.value for k, b in own.beliefs.items()})
    best = max(kinds.items(), key=lambda k: _alike(me, _numbers(k[1])))
    return T.PersonaType(best[0], best[1]) if _alike(me, _numbers(best[1])) >= LIKE else None
