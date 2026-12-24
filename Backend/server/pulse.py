"""How the server is doing, for the developer section: what went wrong, whether alerts leave, whether every part answers.

Each process (server, worker, clock) writes its errors and its count of pushes to Redis, from a thread of its own: nobody waits
for it, and without Redis it is let go. An error is one line, kept for a week, with numbers and keys hidden."""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import queue
import shutil
import threading
import time
import traceback
from contextlib import suppress
from datetime import datetime, timezone
from typing import Any, Awaitable, Callable, Optional

from .intel import trace
from .intel.common import cache

logger = logging.getLogger(__name__)
BEGAN = time.time()
WEEK, MOST = 7 * 86400, 200
BACKUP_NOTE, BACKUP_S = "storage/backup.json", 30 * 3600         # one a night, and time for a late one
HOW = ("sent", "failed", "gone")                # gone: the app is no longer on that phone
_process = "server"                             # who this is; [listen] says so


# ---- written by every process ------------------------------------------------------------------------------------------

_todo: "queue.Queue[Callable]" = queue.Queue(maxsize=500)
_writer: Optional[threading.Thread] = None


def _fresh() -> None:
    """A process that was forked off has no thread yet, and perhaps a lock that nobody opens."""
    global _todo, _writer
    _todo, _writer = queue.Queue(maxsize=500), None


if hasattr(os, "register_at_fork"):
    os.register_at_fork(after_in_child=_fresh)


def _write(todo: "queue.Queue[Callable]") -> None:
    import redis
    client = redis.Redis.from_url(cache.REDIS_URL, decode_responses=True, socket_timeout=3, socket_connect_timeout=3)
    while True:
        write = todo.get()
        with suppress(Exception):
            pipe = client.pipeline()
            write(pipe)
            pipe.execute()


def _later(write: Callable) -> None:
    global _writer
    if _writer is None or not _writer.is_alive():
        _writer = threading.Thread(target=_write, args=(_todo,), daemon=True, name="pulse")
        _writer.start()
    with suppress(queue.Full):
        _todo.put_nowait(write)


def pushed(how: str) -> None:
    """One push: sent | failed | gone."""
    key = f"pulse:push:{datetime.now(timezone.utc):%Y-%m-%d}"

    def write(pipe) -> None:
        pipe.hincrby(key, f"{_process}|{how}", 1)
        pipe.expire(key, WEEK)
    _later(write)


class Keeper(logging.Handler):
    """Keeps what is logged as an error. The same mistake at the same place is one line with a count."""

    def __init__(self, who: str):
        super().__init__(logging.ERROR)
        self.who = who

    def told(self, record: logging.LogRecord) -> dict[str, str]:
        text, where, kind = record.getMessage().strip().split("\n")[0], f"{record.filename}:{record.lineno} {record.funcName}", ""
        if record.exc_info and record.exc_info[0]:
            cls, exc, tb = record.exc_info
            kind, first = cls.__name__, str(exc).strip().split("\n")[0]
            text = f"{text}: {kind}" + (f": {first}" if first and first not in text else "")
            frames = traceback.extract_tb(tb)
            if ours := [f for f in frames if "/server/" in f.filename.replace("\\", "/")] or frames:
                where = f"{os.path.basename(ours[-1].filename)}:{ours[-1].lineno} {ours[-1].name}"
        return {"id": hashlib.sha1(f"{self.who}|{where}|{kind}".encode()).hexdigest()[:12],
                "text": trace.masked(text[:400])[:300], "where": where[:120], "process": self.who}

    def emit(self, record: logging.LogRecord) -> None:
        try:
            one, now = self.told(record), time.time()
        except Exception:  # noqa: BLE001 - an error about an error helps nobody
            return
        key = f"pulse:error:{one['id']}"

        def write(pipe) -> None:
            pipe.hset(key, mapping={**one, "last": int(now)})
            pipe.hsetnx(key, "first", int(now))
            pipe.hincrby(key, "times", 1)
            pipe.expire(key, WEEK)
            pipe.zadd("pulse:errors", {one["id"]: now})
            pipe.zremrangebyscore("pulse:errors", 0, now - WEEK)
            pipe.zremrangebyrank("pulse:errors", 0, -MOST - 1)
        _later(write)


def listen(who: str, *loggers: str) -> None:
    """From here on this process, [who], keeps what goes wrong in it. [loggers]: those that do not tell the root one."""
    global _process
    _process = who
    for name in ("", *loggers):
        one = logging.getLogger(name)
        if not any(isinstance(h, Keeper) for h in one.handlers):
            one.addHandler(Keeper(who))


# ---- read by the developer section -------------------------------------------------------------------------------------

def _iso(seconds: Any) -> Optional[str]:
    return datetime.fromtimestamp(int(seconds), timezone.utc).isoformat() if seconds else None


async def errors(limit: int = 60) -> list[dict]:
    """What went wrong in the last week, the newest first."""
    r = cache.redis()
    ids = await r.zrevrange("pulse:errors", 0, limit - 1)
    pipe = r.pipeline()
    for i in ids:
        pipe.hgetall(f"pulse:error:{i}")
    rows = await pipe.execute() if ids else []
    return [{"id": x["id"], "text": x["text"], "where": x["where"], "process": x["process"], "times": int(x.get("times", 1)),
             "first": _iso(x.get("first")), "last": _iso(x.get("last"))} for x in rows if x.get("id")]


async def errors_since(seconds: float) -> int:
    """How many kinds of errors came up in the last [seconds]."""
    return await cache.redis().zcount("pulse:errors", time.time() - seconds, "+inf")


async def forget_errors() -> int:
    r = cache.redis()
    ids = await r.zrange("pulse:errors", 0, -1)
    if ids:
        await r.delete("pulse:errors", *(f"pulse:error:{i}" for i in ids))
    return len(ids)


async def pushes() -> dict[str, dict[str, int]]:
    """Today's pushes: {"worker": {"sent": 12, "failed": 0, "gone": 1}}."""
    out: dict[str, dict[str, int]] = {}
    for field, n in (await cache.redis().hgetall(f"pulse:push:{datetime.now(timezone.utc):%Y-%m-%d}")).items():
        who, how = field.split("|")
        out.setdefault(who, dict.fromkeys(HOW, 0))[how] = int(n)
    return out


def machine() -> dict:
    """What the computer has left."""
    out: dict[str, Any] = {"cpus": os.cpu_count()}
    with suppress(OSError, KeyError):
        with open("/proc/meminfo") as f:
            mem = {k: int(v.split()[0]) // 1024 for k, v in (line.split(":") for line in f)}
        out |= {"memory_mb": mem["MemTotal"], "memory_free_mb": mem["MemAvailable"]}
    with suppress(OSError):
        disk = shutil.disk_usage("/app/storage" if os.path.isdir("/app/storage") else ".")
        out |= {"disk_gb": round(disk.total / 1e9, 1), "disk_free_gb": round(disk.free / 1e9, 1)}
    with suppress(OSError, AttributeError):
        out["load"] = round(os.getloadavg()[0], 2)
    return out


class Down(Exception):
    """A part answers, but it is not well."""


async def _asked(name: str, ask: Callable[[], Awaitable[Any]], limit_s: float = 4) -> dict:
    """Whether one part answers, and how fast. What it says besides goes along."""
    began = time.monotonic()
    try:
        more = await asyncio.wait_for(ask(), limit_s)
        out = {"name": name, "ok": True, **(more if isinstance(more, dict) else {})}
    except asyncio.TimeoutError:
        out = {"name": name, "ok": False, "why": f"No answer in {limit_s:g} s"}
    except Exception as exc:  # noqa: BLE001
        why = str(exc) if isinstance(exc, Down) else f"{type(exc).__name__}: {str(exc).strip()}".split("\n")[0]
        out = {"name": name, "ok": False, "why": trace.masked(why[:160])}
    return {**out, "ms": int((time.monotonic() - began) * 1000)}


async def _accounts() -> None:
    from sqlalchemy import text
    from .async_db import get_db_session
    async with get_db_session() as s:
        await s.execute(text("SELECT 1"))


async def _knowledge() -> None:
    from sqlalchemy import text
    from .intel import db
    async with db.session() as s:
        await s.execute(text("SELECT 1"))


async def _memory() -> dict:
    """The store that keeps drops nothing to make room, so once it is full it takes nothing more: that is said long before."""
    m = await cache.redis().info("memory")
    used, most = round(m["used_memory"] / 2**20), round(m["maxmemory"] / 2**20)
    if used > 0.8 * most > 0:
        raise Down(f"{used} of {most} MB are in use")
    if cache.CACHE_URL != cache.REDIS_URL:
        try:
            await cache.droppable().ping()
        except Exception:  # noqa: BLE001
            raise Down("The cache is away, so everything is fetched anew") from None
    return {"used_mb": used, "of_mb": most}


async def _backup() -> dict:
    """The nightly copy of both databases, as ops/deploy/backup.sh wrote it down."""
    try:
        with open(BACKUP_NOTE) as f:
            said = json.load(f)
    except (OSError, ValueError):
        said = {}
    last, failed = said.get("at"), said.get("failed_at", 0)
    if last is None:
        if failed or time.time() - BEGAN > BACKUP_S:
            raise Down("There is none yet")
        return {}
    ago = time.time() - last
    if failed > last or ago > BACKUP_S:
        raise Down(f"The last good one is {round(ago / 3600)} hours old")
    if not said["whole"]:
        raise Down("The guides and chats are missing in it")
    if said["copied"] == "no":
        raise Down("It did not reach the bucket")
    return {"ago_s": int(ago), "mb": said["mb"], "copied": said["copied"]}


async def _clock() -> dict:
    from .intel import clock
    at = await cache.redis().get(clock.BEAT_KEY)
    ago = (datetime.now(timezone.utc) - datetime.fromisoformat(at)).total_seconds() if at else None
    if ago is None or ago > 4 * clock.TICK_S:
        raise Down("It has not looked at the timetable " + ("for an hour" if ago is None else f"for {int(ago)} s"))
    return {"ago_s": int(ago)}


async def _worker() -> dict:
    from .worker import CELERY_BROKER_URL, celery_app
    r = cache.redis_of(CELERY_BROKER_URL)
    try:
        waiting = sum([await r.llen(q) for q in ("celery", "face_tasks", "intel")])
    finally:
        await r.aclose()
    if not await asyncio.to_thread(celery_app.control.ping, timeout=1.5):
        raise Down(f"It does not answer, {waiting} waiting")
    return {"waiting": waiting}


async def _push() -> dict:
    from .notifications import FCM_ENABLED
    if not FCM_ENABLED:
        raise Down("The key for pushes is not here")
    by = await pushes()
    if silent := [who for who, n in by.items() if n["failed"] and not n["sent"]]:
        raise Down(f"None went out from the {silent[0]} today")
    return {how: sum(n[how] for n in by.values()) for how in HOW}


async def checks() -> list[dict]:
    """Every part the app cannot do without, all asked at the same time. Backups are only made of the real server."""
    asked = [_asked("accounts", _accounts), _asked("knowledge", _knowledge), _asked("memory", _memory), _asked("clock", _clock),
             _asked("worker", _worker), _asked("push", _push)]
    if os.getenv("ENVIRONMENT") == "production":
        asked.append(_asked("backup", _backup))
    return list(await asyncio.gather(*asked))
