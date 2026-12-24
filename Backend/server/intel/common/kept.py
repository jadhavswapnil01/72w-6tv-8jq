"""What must not be lost when the server restarts or a cache is emptied: Saarthi's open questions (decide.py) and a trip that is being
read (trips/extract.py).

It stands in one Postgres table (models.Kept). Whose it is, is the same hash as in chat rows. What it says is encrypted under a key
made from MASTER_KEY for nothing but this, and tied to its row: neither the database nor a backup of it shows anybody's plan. A row
goes when its time is over or with the account; until the nightly cleaning it is treated as gone.
"""
from __future__ import annotations

import binascii
import json
import logging
import os
import secrets
import time
import zlib
from contextlib import asynccontextmanager
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from functools import lru_cache
from typing import Any, AsyncIterator, Optional

from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.kdf.hkdf import HKDF
from sqlalchemy import delete, select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.orm import undefer

from .. import db, trace
from ..models import Kept
from . import cache

logger = logging.getLogger(__name__)


# ------------------------------------------------------------------------------------------------- what it says

@lru_cache(maxsize=1)
def _cipher() -> AESGCM:
    master = binascii.unhexlify(os.environ["MASTER_KEY"])
    return AESGCM(HKDF(algorithm=hashes.SHA256(), length=32, salt=None, info=b"saarthi kept 1").derive(master))


def _seal(said: bytes, where: str) -> bytes:
    nonce = os.urandom(12)
    return nonce + _cipher().encrypt(nonce, said, where.encode())


def _open(sealed: bytes, where: str) -> bytes:
    return _cipher().decrypt(sealed[:12], sealed[12:], where.encode())


def _written(data: dict) -> bytes:
    return json.dumps(data, ensure_ascii=False, default=str).encode()


def _body(written: bytes, id: str) -> bytes:
    return _seal(zlib.compress(written), id)


@dataclass
class Row:
    """One of them, opened. [due]: when somebody has to look at it again, in seconds since 1970."""
    id: str
    kind: str
    state: str
    tries: int
    data: dict
    due: Optional[float] = None
    files: Optional[bytes] = None


def _row(k: Kept, files: bool = False) -> Row:
    return Row(id=k.id, kind=k.kind, state=k.state, tries=k.tries, data=json.loads(zlib.decompress(_open(k.body, k.id))),
               due=k.due_at and k.due_at.timestamp(), files=_open(k.files, f"{k.id} files") if files and k.files else None)


def _now(plus_s: float = 0) -> datetime:
    return datetime.now(timezone.utc) + timedelta(seconds=plus_s)


def _when(due: Optional[float]) -> Optional[datetime]:
    return None if due is None else datetime.fromtimestamp(due, timezone.utc)


# --------------------------------------------------------------------------------------------- keeping and reading

async def put(id: str, kind: str, state: str, data: dict, *, keep_s: float, due: Optional[float] = None, once: Optional[str] = None,
              files: Optional[bytes] = None) -> bool:
    """Puts it down for the person of data["uid"]; False when the same thing ([once]) is there already."""
    row = insert(Kept).values(id=id, user_id=trace.who(data["uid"]), kind=kind, state=state, once=once and once[:120], at=_now(),
                              due_at=_when(due), tries=1, body=_body(_written(data), id),
                              files=None if files is None else _seal(files, f"{id} files"), expires_at=_now(keep_s))
    async with db.session() as s:
        new = (await s.execute(row.on_conflict_do_nothing().returning(Kept.id))).scalar_one_or_none()
        await s.commit()
    return new is not None


async def get(id: str, files: bool = False) -> Optional[Row]:
    async with db.session() as s:
        k = (await s.execute(select(Kept).where(Kept.id == id, Kept.expires_at > _now()).options(
            *([undefer(Kept.files)] if files else [])))).scalar_one_or_none()
    return k and _row(k, files)


async def of(uid: str, kind: str, limit: int = 20) -> list[Row]:
    """Theirs, the newest first."""
    async with db.session() as s:
        rows = (await s.execute(select(Kept).where(Kept.user_id == trace.who(uid), Kept.kind == kind, Kept.expires_at > _now()).order_by(
            Kept.at.desc()).limit(limit))).scalars().all()
    return [_row(k) for k in rows]


@asynccontextmanager
async def alone(id: str) -> AsyncIterator[Optional[Row]]:
    """It, for nobody else at the same time; whoever comes second waits and finds what the first one did. What was changed in it is
    written at the end, nothing when something went wrong. None when it is not there."""
    async with db.session() as s:
        k = (await s.execute(select(Kept).where(Kept.id == id, Kept.expires_at > _now()).with_for_update())).scalar_one_or_none()
        if k is None:
            yield None
            return
        it = _row(k)
        before = _written(it.data)
        yield it
        if (after := _written(it.data)) != before:
            k.body = _body(after, id)
        k.state, k.due_at = it.state, _when(it.due)
        await s.commit()


async def change(id: str, state: str, data: dict, due: Optional[float] = None) -> None:
    """What it says now. Once nothing is due any more, the files it was made from go."""
    async with db.session() as s:
        await s.execute(update(Kept).where(Kept.id == id).values(state=state, body=_body(_written(data), id), due_at=_when(due),
                                                                 **({"files": None} if due is None else {})))
        await s.commit()


# ------------------------------------------------------------------------------------------------- what is due

def _due(kind: str, state: str) -> Any:
    return (Kept.kind == kind, Kept.state == state, Kept.due_at <= _now(), Kept.expires_at > _now())


async def due(kind: str, state: str, limit: int = 50) -> list[str]:
    async with db.session() as s:
        return list((await s.execute(select(Kept.id).where(*_due(kind, state)).order_by(Kept.due_at).limit(limit))).scalars())


async def later(id: str, seconds: float) -> int:
    """It did not work now: again in a while. How often it was tried."""
    async with db.session() as s:
        n = (await s.execute(update(Kept).where(Kept.id == id).values(due_at=_now(seconds), tries=Kept.tries + 1).returning(
            Kept.tries))).scalar_one_or_none()
        await s.commit()
    return n or 0


async def take(kind: str, state: str, lease_s: float, limit: int = 2) -> list[Row]:
    """Those whose time has come, with their files, each for one taker only: it is his for [lease_s], and longer while he says so
    (`alive`)."""
    async with db.session() as s:
        rows = (await s.execute(select(Kept).where(*_due(kind, state)).options(undefer(Kept.files)).order_by(Kept.due_at).limit(
            limit).with_for_update(skip_locked=True))).scalars().all()
        for k in rows:
            k.due_at, k.tries = _now(lease_s), k.tries + 1
        await s.commit()
    return [_row(k, files=True) for k in rows]


async def alive(id: str, state: str, lease_s: float) -> None:
    async with db.session() as s:
        await s.execute(update(Kept).where(Kept.id == id, Kept.state == state).values(due_at=_now(lease_s)))
        await s.commit()


# ------------------------------------------------------------------------------------------------- the end of it

async def clean() -> int:
    """Whose time is over goes."""
    async with db.session() as s:
        gone = (await s.execute(delete(Kept).where(Kept.expires_at <= _now()))).rowcount
        await s.commit()
    return gone


async def from_redis() -> int:
    """Until 3.3.9 all this stood in Redis: what still waits there comes along at the first start. (Can go in spring 2027.)"""
    r, n = cache.redis(), 0
    for pattern in ("intel:decision:*", "intel:tripjob:*"):
        async for k in r.scan_iter(match=pattern, count=500):
            what, left = k.split(":", 2)[2], await r.ttl(k)
            keep_s = left if left > 0 else 86400
            if what.startswith("once:"):
                _, uid, once = what.split(":", 2)
                n += await put(secrets.token_urlsafe(9), "mark", "asked", {"uid": uid}, keep_s=keep_s, once=once)
            elif ":" not in what:
                d = json.loads(await r.get(k) or "{}")
                if pattern.startswith("intel:decision") and d.get("uid"):
                    n += await put(what, "decision", d["state"], d, keep_s=keep_s, due=d["deadline"] if d["state"] == "asked" else None)
                elif d.get("uid"):
                    if d.get("status") == "running":                     # what it was read from was never kept
                        d |= {"status": "failed", "error": "The server was restarted while Saarthi read these."}
                    n += await put(what, "import", d["status"], d, keep_s=keep_s)
            await r.delete(k)
    if n:
        logger.info("kept: %d taken over from redis", n)
    return n
