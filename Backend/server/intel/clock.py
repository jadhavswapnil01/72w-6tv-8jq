"""Scheduled work: what runs when, how it went, and the developer's hand on it.

A job declares itself in the code with @job and appears in the list by itself. The table `jobs` holds when it is due next and
what the developer changed, `job_runs` how each run went. The clock (`python -m server.intel.clock`, the scheduler's
container) looks every 20 seconds at what is due and hands it to the worker.

What somebody in trouble waits for (lane HERE: the follow-up to an SOS, check-in timers, alerts) the clock does itself. It
never waits behind an hour of news, and while the table cannot be read it goes on by the times in the code.
"""
from __future__ import annotations

import asyncio
import logging
import os
import re
import signal
import threading
import time
import uuid
from dataclasses import dataclass
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Awaitable, Callable, Optional
from zoneinfo import ZoneInfo

from sqlalchemy import and_, delete, func, or_, select

from . import db, trace
from .common import cache
from .models import Job, JobRun

logger = logging.getLogger(__name__)
IST = ZoneInfo("Asia/Kolkata")
HERE = "here"
TICK_S = 20
EARLY = timedelta(seconds=2)                    # a look that comes a blink too early counts, or a minute would become 80 seconds
STUCK_S = 300                                   # without a look at the timetable for so long, the process starts afresh
KEEP, KEEP_IDLE = timedelta(days=14), timedelta(days=1)
NOTHING, TAKEN = "Nothing to do", "Somebody else was at it"
SHORTEST_S, LONGEST_S = 60, 7 * 86400
OPEN = ("asked", "waiting", "running")
BEAT_KEY = "intel:clock"                        # when the clock last looked, for the developer section
BEAT_FILE = Path(os.getenv("CLOCK_FILE", "/tmp/clock"))   # the same, for the container's health check


@dataclass(frozen=True)
class Spec:
    name: str
    title: str
    about: str
    work: Callable[[], Awaitable[Any]]
    every: Optional[int] = None                 # seconds from one start to the next,
    at: Optional[str] = None                    # or hours in India: "02:17" once a day, ":07,:37" in every hour
    lane: str = "intel"                         # the worker's queue, or HERE
    timeout_s: int = 600
    always: bool = False                        # also without the tables of the intelligence layer
    off: str = ""                               # what stops while it is switched off
    task: str = ""                              # its name for Celery


JOBS: dict[str, Spec] = {}


def job(name: str, title: str, about: str, *, every: Optional[int] = None, at: Optional[str] = None, lane: str = "intel",
        timeout_s: int = 600, always: bool = False, off: str = "", task: Optional[str] = None):
    """Makes an async function a scheduled job. What comes back is its Celery task, so that it can be started by hand too."""
    from server.worker import celery_app
    checked(every, at)
    if lane == HERE and not every:
        raise ValueError("what the clock does itself needs a rhythm: it goes on by it without the table")

    def made(work: Callable[[], Awaitable[Any]]):
        spec = JOBS[name] = Spec(name, title, about, work, every, at, lane, timeout_s, always, off, task or f"intel.{name}")

        def body(self):
            from .runtime import run
            return run(record(spec, self.request.id))
        body.__doc__ = about
        return celery_app.task(name=spec.task, bind=True, ignore_result=True, soft_time_limit=timeout_s + 30,
                               time_limit=timeout_s + 60)(body)
    return made


def load() -> dict[str, Spec]:
    """All jobs: they declare themselves when their module is read."""
    from server.tasks import intel_tasks  # noqa: F401
    return JOBS


# ---- when ------------------------------------------------------------------------------------------------

def checked(every: Optional[int], at: Optional[str]) -> None:
    """Raises ValueError when these are no times a job can have."""
    if (every is None) == (at is None):
        raise ValueError("either every so many seconds or at fixed hours")
    if every is not None and not SHORTEST_S <= every <= LONGEST_S:
        raise ValueError(f"between {SHORTEST_S} seconds and {LONGEST_S // 86400} days")
    if at is not None:
        parts = [re.fullmatch(r"(\d\d)?:(\d\d)", p) for p in at.split(",")]
        if not all(parts) or len(parts) > 24 or any(int(p[1] or 0) > 23 or int(p[2]) > 59 for p in parts):
            raise ValueError('hours like "02:17" or ":07,:37"')


def next_run(every: Optional[int], at: Optional[str], after: datetime) -> datetime:
    """The first time after [after]. One that was missed comes once, not as often as it was missed."""
    if every:
        return after + timedelta(seconds=every)
    here, found = after.astimezone(IST), []
    for part in at.split(","):
        hour, minute = part.split(":")
        t = here.replace(minute=int(minute), second=0, microsecond=0, **({"hour": int(hour)} if hour else {}))
        found.append(t if t > here else t + (timedelta(days=1) if hour else timedelta(hours=1)))
    return min(found).astimezone(timezone.utc)


def rhythm(every: Optional[int], at: Optional[str]) -> float:
    """Seconds from one run to the next, in the middle."""
    return every or 86400 / sum(1 if p[0] != ":" else 24 for p in at.split(","))


def _times(spec: Spec, row: Optional[Job]) -> tuple[Optional[int], Optional[str]]:
    return (row.every_s, row.at) if row is not None and (row.every_s or row.at) else (spec.every, spec.at)


def _expires(spec: Spec, row: Optional[Job] = None) -> int:
    """One that had to wait longer than twice its rhythm is not run any more: after an hour without a worker there is one
    round, not twenty."""
    return max(120, int(2 * rhythm(*_times(spec, row))))


# ---- the timetable ---------------------------------------------------------------------------------------

_off: set[str] = set()                          # switched off when the table could be read last


async def due(now: Optional[datetime] = None, fresh: bool = False) -> list[tuple[Spec, str, int]]:
    """What has to start now: (job, number of its run, seconds it may wait). It is written down before anything starts.
    [fresh]: the first look of a new clock; what the one before it did itself ended with it."""
    now = now or datetime.now(timezone.utc)
    out = []
    async with db.session() as s:
        rows = {r.name: r for r in (await s.execute(select(Job).with_for_update())).scalars()}
        going: dict[str, JobRun] = {}
        for run in (await s.execute(select(JobRun).where(JobRun.state.in_(OPEN)).order_by(JobRun.at))).scalars():
            spec = JOBS.get(run.job)
            since = now - (run.started_at or run.at)
            if spec is None or run.state == "running" and since > timedelta(seconds=spec.timeout_s + 120) \
                    or fresh and spec.lane == HERE and run.state != "asked":
                run.state, run.ended_at, run.note = "lost", now, "It never came back: the process that did it is gone"
            elif run.state == "waiting" and since > timedelta(seconds=_expires(spec, rows.get(run.job)) + 60):
                run.state, run.ended_at, run.note = "dropped", now, "The worker had no time for it"
            elif run.state != "asked" or run.job not in going:
                going[run.job] = run
        for spec in JOBS.values():
            row, run = rows.get(spec.name), going.get(spec.name)
            if row is None:                     # new in the code
                row = rows[spec.name] = Job(name=spec.name, enabled=True, next_at=next_run(spec.every, spec.at, now))
                s.add(row)
            row.next_at = min(row.next_at, next_run(*_times(spec, row), now + EARLY))       # the code may have given it a shorter rhythm
            on_time = row.enabled and row.next_at <= now + EARLY
            if on_time or run is not None and run.state == "asked":
                row.next_at = next_run(*_times(spec, row), max(now, row.next_at) if on_time else now)
                if run is None:
                    run = JobRun(id=uuid.uuid4().hex, job=spec.name, why="time")
                    s.add(run)
                elif run.state != "asked":      # still at it: this round is left out
                    continue
                run.state, run.at = "waiting", now
                out.append((spec, run.id, _expires(spec, row)))
        _off.clear()
        _off.update(name for name, row in rows.items() if not row.enabled)
        await s.commit()
    return out


async def start(name: str) -> str:
    """Run it now, also while it is switched off: the clock takes it at its next look. Returns the number of the run; of the
    one that is at it when there is one."""
    async with db.session() as s:
        run = (await s.execute(select(JobRun).where(JobRun.job == name, JobRun.state.in_(OPEN))
                               .order_by(JobRun.at.desc()).limit(1))).scalars().first()
        if run is None:
            run = JobRun(id=uuid.uuid4().hex, job=name, why="asked", state="asked", at=datetime.now(timezone.utc))
            s.add(run)
            await s.commit()
        return run.id


async def set_job(name: str, *, enabled: Optional[bool] = None, every: Optional[int] = None, at: Optional[str] = None,
                  usual: bool = False) -> None:
    """The developer's hand: on or off, own times, or back to the [usual] ones of the code."""
    if every is not None or at is not None:
        checked(every, at)
    spec, now = JOBS[name], datetime.now(timezone.utc)
    async with db.session() as s:
        row = await s.get(Job, name)
        if row is None:
            row = Job(name=name, enabled=True, next_at=now)
            s.add(row)
        if usual or every is not None or at is not None:
            row.every_s, row.at = every, at
        if enabled is not None:
            row.enabled = enabled
        row.next_at, row.changed_at = next_run(*_times(spec, row), now), now
        await s.commit()


async def overview() -> list[dict]:
    """Every job of the code with its times, its next run and how the last ones went."""
    day = datetime.now(timezone.utc) - timedelta(days=1)
    async with db.session() as s:
        rows = {r.name: r for r in (await s.execute(select(Job))).scalars()}
        last = {r.job: r for r in (await s.execute(select(JobRun).distinct(JobRun.job).order_by(JobRun.job, JobRun.at.desc()))).scalars()}
        bad = ("failed", "lost", "dropped")
        count = {name: (n, wrong) for name, n, wrong in (await s.execute(
            select(JobRun.job, func.count(), func.count().filter(JobRun.state.in_(bad))).where(JobRun.at > day)
            .group_by(JobRun.job))).all()}
    out = []
    for spec in JOBS.values():
        row, run = rows.get(spec.name), last.get(spec.name)
        every, at = _times(spec, row)
        runs, wrong = count.get(spec.name, (0, 0))
        out.append({"name": spec.name, "title": spec.title, "about": spec.about, "off": spec.off, "urgent": spec.lane == HERE,
                    "enabled": row.enabled if row else True, "every_s": every, "at": at,
                    "own_times": bool(row and (row.every_s or row.at)), "usual": {"every_s": spec.every, "at": spec.at},
                    "next_at": row.next_at if row and row.enabled else None, "last": _shown(run) if run else None,
                    "runs_today": runs, "failed_today": wrong})
    return out


async def history(name: str, limit: int = 50) -> list[dict]:
    async with db.session() as s:
        return [_shown(r) for r in (await s.execute(select(JobRun).where(JobRun.job == name).order_by(JobRun.at.desc())
                                                    .limit(limit))).scalars()]


def _shown(run: JobRun) -> dict:
    return {"id": run.id, "state": run.state, "why": run.why, "at": run.started_at or run.at, "took_s": run.took_s, "note": run.note}


async def clean(now: Optional[datetime] = None) -> int:
    """Old runs go; those that found nothing to do, every minute one, after a day."""
    now = now or datetime.now(timezone.utc)
    async with db.session() as s:
        gone = (await s.execute(delete(JobRun).where(or_(JobRun.at < now - KEEP, and_(
            JobRun.at < now - KEEP_IDLE, JobRun.state == "done", JobRun.note.in_((NOTHING, TAKEN))))))).rowcount
        await s.commit()
    return gone


# ---- a run -----------------------------------------------------------------------------------------------

async def record(spec: Spec, run_id: Optional[str]) -> Any:
    """Does the work and writes down how it went. What cannot be written down is done all the same."""
    began, state, note, limit = time.monotonic(), "failed", "Stopped", None
    await _write(spec, run_id, state="running", started_at=datetime.now(timezone.utc))
    try:
        if not await _ready() and not spec.always:
            note = "The tables of the intelligence layer are not there"
            return None
        async with asyncio.timeout(spec.timeout_s) as limit:
            result = await spec.work()
        state, note = "done", in_short(result)
        return result
    except Exception as exc:
        note = f"Took longer than {spec.timeout_s} s" if limit is not None and limit.expired() else said(exc)
        raise
    finally:
        await asyncio.shield(_write(spec, run_id, state=state, note=note, ended_at=datetime.now(timezone.utc),
                                    took_s=round(time.monotonic() - began, 2)))


async def _ready() -> bool:
    try:
        if not db.FEATURES["postgis"]:
            await asyncio.wait_for(db.init_db(), 30)
    except Exception as exc:  # noqa: BLE001
        logger.info("clock: the tables are not ready: %s", said(exc))
    return db.FEATURES["postgis"]


async def _write(spec: Spec, run_id: Optional[str], **values) -> None:
    async def written() -> None:
        async with db.session() as s:
            run = await s.get(JobRun, run_id)
            if run is None:                     # started by hand, past the clock
                run = JobRun(id=run_id, job=spec.name, why="asked", at=datetime.now(timezone.utc))
                s.add(run)
            for k, v in values.items():
                setattr(run, k, v)
            await s.commit()
    if run_id is None:
        return
    try:
        await asyncio.wait_for(written(), 10)   # nobody in trouble waits for bookkeeping
    except Exception as exc:  # noqa: BLE001
        logger.info("clock: a run of %s was not written down: %s", spec.name, said(exc))


def said(exc: BaseException) -> str:
    """Its first line: the ones below it may hold what was asked of the database."""
    return trace.masked(f"{type(exc).__name__}: {str(exc).strip()}".splitlines()[0][:240])


def in_short(result: Any) -> Optional[str]:
    """{"sos": {"asked": 1, "closed": 0}} is "asked 1"; what holds only nothing is "Nothing to do"."""
    def parts(x: Any, name: str = "") -> list[str]:
        if isinstance(x, dict):
            return [p for k, v in x.items() for p in parts(v, str(k).replace("_", " "))]
        if isinstance(x, (list, tuple, set)):
            return parts(len(x), name) if name else [p for v in x for p in parts(v)]
        return [f"{name} {x}".strip() if x is not True else name] if x else []
    if result is None:
        return None
    if isinstance(result, dict) and result.get("skipped"):
        return TAKEN
    return ", ".join(parts(result))[:300] or NOTHING


# ---- the clock itself --------------------------------------------------------------------------------------

_busy: dict[str, asyncio.Task] = {}             # what was started and is not over; a job waits here for nobody


async def launch(spec: Spec, run_id: Optional[str], expires: int = 120) -> None:
    """Does it, or hands it to the worker."""
    if spec.lane == HERE:
        try:
            await record(spec, run_id)
        except Exception:  # noqa: BLE001 - the next round comes
            logger.exception("clock: %s failed", spec.name)
        return
    from server.worker import celery_app
    try:
        await asyncio.to_thread(celery_app.send_task, spec.task, task_id=run_id, queue=spec.lane, expires=expires)
    except Exception as exc:  # noqa: BLE001
        logger.warning("clock: %s could not be handed over: %s", spec.name, said(exc))
        await _write(spec, run_id, state="failed", note=f"Could not be handed to the worker. {said(exc)}",
                     ended_at=datetime.now(timezone.utc))


async def run_clock(stop: asyncio.Event) -> None:
    """Looks every 20 seconds, until [stop]."""
    load()
    last: dict[str, float] = {}                 # when what is done here was started, for the time without a table
    blind, fresh = False, True
    while not stop.is_set():
        began = time.monotonic()
        try:
            starts = await asyncio.wait_for(due(fresh=fresh), 30)
            if blind:
                logger.info("clock: the timetable can be read again")
            blind = fresh = False
        except Exception as exc:  # noqa: BLE001
            if not blind:
                logger.error("clock: the timetable cannot be read, the urgent jobs go on by the code: %s", said(exc))
            blind = True
            starts = [(spec, None, 0) for spec in JOBS.values() if spec.lane == HERE and spec.name not in _off
                      and began - last.get(spec.name, -LONGEST_S) >= spec.every - EARLY.seconds]
        for spec, run_id, expires in starts:
            if spec.name in _busy and not _busy[spec.name].done():
                continue                        # never twice at once
            last[spec.name] = began
            _busy[spec.name] = asyncio.create_task(launch(spec, run_id, expires))
        await _beat()
        try:
            await asyncio.wait_for(stop.wait(), max(1.0, TICK_S - (time.monotonic() - began)))
        except asyncio.TimeoutError:
            pass
    left = [t for t in _busy.values() if not t.done()]
    if left:
        await asyncio.wait(left, timeout=8)


_looked = time.monotonic()


async def _beat() -> None:
    global _looked
    _looked = time.monotonic()
    try:
        BEAT_FILE.touch()
        await cache.redis().set(BEAT_KEY, datetime.now(timezone.utc).isoformat(), ex=3600)
    except Exception as exc:  # noqa: BLE001
        logger.debug("clock: %s", exc)


def _watch() -> None:
    """A clock that hangs is worse than one that starts again: Docker brings it back at once."""
    while True:
        time.sleep(30)
        if time.monotonic() - _looked > STUCK_S:
            logger.critical("clock: no look at the timetable for %d s, starting afresh", STUCK_S)
            os._exit(1)


def main() -> None:
    logging.basicConfig(level=logging.INFO, format="[%(asctime)s: %(levelname)s/clock] %(message)s")
    logging.getLogger("httpx").setLevel(logging.WARNING)
    from server import pulse
    pulse.listen("clock")

    async def go() -> None:
        stop = asyncio.Event()
        for sig in (signal.SIGTERM, signal.SIGINT):
            asyncio.get_running_loop().add_signal_handler(sig, stop.set)
        logger.info("clock: %d jobs, %s here", len(load()), ", ".join(j.name for j in JOBS.values() if j.lane == HERE))
        await run_clock(stop)
    threading.Thread(target=_watch, daemon=True).start()
    asyncio.run(go())


if __name__ == "__main__":
    from server.intel import clock              # the module the jobs declare themselves in, not this second copy of it
    clock.main()
