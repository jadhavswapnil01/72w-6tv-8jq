"""The clock (server/intel/clock.py): when a job is due, that nobody in trouble waits for a table or a worker, that a job
which hangs is ended, and that a round is handed out once."""
import asyncio
from datetime import datetime, timedelta, timezone

import pytest
from sqlalchemy import delete

from server.intel import clock, db
from server.intel.models import Job, JobRun


def at(*when) -> datetime:
    return datetime(2026, 12, *when, tzinfo=timezone.utc)


def test_when_a_job_is_due_next():
    assert clock.next_run(900, None, at(24, 1)) == at(24, 1, 15)
    assert clock.next_run(None, "02:17", at(24, 1)) == at(24, 20, 47)           # at night in India
    assert clock.next_run(None, "02:17", at(24, 20, 47)) == at(25, 20, 47)
    assert clock.next_run(None, ":07,:37", at(24, 1, 8)) == at(24, 1, 37)
    for wrong in ((None, None), (30, None), (60, "02:17"), (None, "24:00"), (None, "2:17"), (None, "")):
        with pytest.raises(ValueError):
            clock.checked(*wrong)


@pytest.mark.asyncio
async def test_what_somebody_in_trouble_waits_for_goes_on_without_table_and_worker(monkeypatch):
    done, looks = [], []

    def job(name: str, **how) -> clock.Spec:
        async def work():
            done.append(name)
        return clock.Spec(name, name, "", work, every=60, always=True, **how)

    async def no_table(**_):
        looks.append(1)
        raise ConnectionError("no database")

    async def nothing(*_):
        return None
    monkeypatch.setattr(clock, "JOBS", {"sos": job("sos", lane=clock.HERE), "news": job("news")})
    monkeypatch.setattr(clock, "load", lambda: clock.JOBS)
    monkeypatch.setattr(clock, "TICK_S", 0)
    monkeypatch.setattr(clock, "due", no_table)
    monkeypatch.setattr(clock, "_ready", nothing)
    monkeypatch.setattr(clock, "_beat", nothing)
    stop = asyncio.Event()
    running = asyncio.create_task(clock.run_clock(stop))
    while len(looks) < 2:
        await asyncio.sleep(0.05)
    stop.set()
    await running
    assert done == ["sos"]                      # once: its minute was not over at the second look


@pytest.mark.asyncio
async def test_a_job_that_hangs_is_ended_and_says_so(monkeypatch):
    noted = []

    async def write(spec, run_id, **values):
        noted.append(values)

    async def ready():
        return True

    async def hangs():
        await asyncio.sleep(60)
    monkeypatch.setattr(clock, "_write", write)
    monkeypatch.setattr(clock, "_ready", ready)
    with pytest.raises(TimeoutError):
        await clock.record(clock.Spec("news", "", "", hangs, every=60, timeout_s=0.05), "run-1")
    assert [n["state"] for n in noted] == ["running", "failed"]
    assert noted[-1]["note"] == "Took longer than 0.05 s"


@pytest.mark.asyncio
async def test_a_round_is_handed_out_once_and_the_developer_decides(monkeypatch):
    async def towns():
        return {"towns": 2, "new": 0}
    night, sos = (clock.Spec(name, name, "", towns, lane=lane, **when) for name, lane, when in (
        ("test-night", "intel", {"at": "02:17"}), ("test-sos", clock.HERE, {"every": 60})))
    monkeypatch.setattr(clock, "JOBS", {j.name: j for j in (night, sos)})
    now = datetime.now(timezone.utc).replace(hour=6, minute=0)                  # far from 2:17 in India

    async def due(later: timedelta, **how) -> dict[str, str]:
        return {spec.name: run for spec, run, _ in await clock.due(now + later, **how)}

    async def last(name: str) -> dict:
        return next(j for j in await clock.overview() if j["name"] == name)
    try:
        assert await due(timedelta()) == {}                                     # new in the code: their first time comes
        first = await due(timedelta(days=3))
        assert set(first) == {"test-night", "test-sos"}                         # three nights missed, one round
        assert await due(timedelta(days=3, seconds=20)) == {}
        assert await due(timedelta(days=3, seconds=61)) == {}                   # its next minute, but it is still at the last

        await clock.record(night, first["test-night"])
        assert (await last("test-night"))["last"]["state"] == "done"
        assert (await last("test-night"))["last"]["note"] == "towns 2"

        # Whoever starts the clock again finds a round its former self was at: that one is over, the next one comes.
        assert set(await due(timedelta(days=3, seconds=125), fresh=True)) == {"test-sos"}
        assert [r["state"] for r in await clock.history("test-sos")] == ["waiting", "lost"]

        await clock.set_job("test-night", enabled=False)
        assert "test-night" not in await due(timedelta(days=9))
        by_hand = await clock.start("test-night")
        assert await clock.start("test-night") == by_hand                       # twice pressed is once
        assert (await due(timedelta(days=9, seconds=20)))["test-night"] == by_hand

        await clock.set_job("test-night", enabled=True, every=600)
        assert (await last("test-night"))["own_times"] and (await last("test-night"))["every_s"] == 600
        await clock.set_job("test-night", usual=True)
        assert ((await last("test-night"))["own_times"], (await last("test-night"))["at"]) == (False, "02:17")
    finally:
        async with db.session() as s:
            await s.execute(delete(JobRun).where(JobRun.job.in_(["test-night", "test-sos"])))
            await s.execute(delete(Job).where(Job.name.in_(["test-night", "test-sos"])))
            await s.commit()
