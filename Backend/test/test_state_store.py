"""What has to outlive a restart and an empty cache: Saarthi's questions with their deadline (decide.py) and a trip that is being
read (trips/extract.py), both in Postgres (common/kept.py). And the cache, which has a store of its own and may lose everything
(common/cache.py).

    docker exec -w /app dtid_backend python -m pytest test/test_state_store.py -q
"""
import asyncio
import json
import os
import time
from datetime import datetime, timedelta, timezone

import pytest
import pytest_asyncio
from sqlalchemy import delete, select, update

from server import pulse
from server.intel import db, decide, trace
from server.intel.common import cache, jobs, kept, seal
from server.intel.models import Kept
from server.intel.trips import advice, extract, places
from server.intel.trips.plan import Plan

ASHA, RAVI = "test-kept-asha", "test-kept-ravi"


class Store:
    """As much of Redis as is needed here."""

    def __init__(self, down=False):
        self.kv, self.left, self.down = {}, {}, down

    def _up(self):
        if self.down:
            raise ConnectionError("Redis is gone")

    async def get(self, k):
        self._up()
        return self.kv.get(k)

    async def set(self, k, v, nx=False, ex=None, **_):
        self._up()
        if nx and k in self.kv:
            return None
        self.kv[k], self.left[k] = v, ex or -1
        return True

    async def ttl(self, k):
        self._up()
        return self.left.get(k, -2)

    async def exists(self, k):
        self._up()
        return int(k in self.kv)

    async def delete(self, *ks):
        self._up()
        return sum(self.kv.pop(k, None) is not None for k in ks)

    async def zrangebyscore(self, *_, **__):
        self._up()
        return []

    async def scan_iter(self, match, count=None):
        self._up()
        for k in [k for k in self.kv if k.startswith(match.rstrip("*"))]:
            yield k


# ------------------------------------------------------------------------------------------------- the cache

def test_the_cache_has_a_store_of_its_own_and_takes_over_what_was_cached_before(monkeypatch):
    keeps, drops = Store(), Store()
    monkeypatch.setattr(cache, "CACHE_URL", "redis://cache:6379/0")
    monkeypatch.setattr(cache, "redis", lambda: keeps)
    monkeypatch.setattr(cache, "_client", lambda url: {"redis://cache:6379/0": drops}[url])

    async def go():
        await cache.set_json("intel:wiki:a", {"n": 1}, 600)
        assert (list(drops.kv), list(keeps.kv)) == (["intel:wiki:a"], [])
        await keeps.set("intel:wiki:b", json.dumps({"n": 2}), ex=900)                    # cached before there were two
        assert await cache.get_json("intel:wiki:b") == {"n": 2}
        assert drops.left["intel:wiki:b"] == 900 and "intel:wiki:b" not in keeps.kv      # with the time it had left
        assert await cache.get_json("intel:wiki:b") == {"n": 2} and await cache.get_json("intel:wiki:c") is None
        drops.down = True
        assert await cache.get_json("intel:wiki:a") is None                              # without the cache nothing breaks
        await cache.set_json("intel:wiki:a", {"n": 3}, 600)
    asyncio.run(go())


def test_the_overview_says_when_the_store_fills_up_and_how_old_the_backup_is(monkeypatch, tmp_path):
    full = {"used_memory": 100 * 2**20, "maxmemory": 512 * 2**20}

    class Known(Store):
        async def info(self, _):
            return full
    monkeypatch.setattr(cache, "redis", lambda r=Known(): r)
    monkeypatch.setattr(pulse, "BACKUP_NOTE", str(tmp_path / "backup.json"))

    def ask(part):
        return asyncio.run(pulse._asked("x", part))

    def note(**said):
        (tmp_path / "backup.json").write_text(json.dumps({"at": int(time.time()) - 7200, "mb": 12.5, "whole": True, "copied": "yes"} | said))
        return ask(pulse._backup)
    assert ask(pulse._memory)["used_mb"] == 100
    full["used_memory"] = 430 * 2**20
    assert ask(pulse._memory)["why"] == "430 of 512 MB are in use"
    assert ask(pulse._backup)["ok"]                                                   # the server is new, the first night is still to come
    good = note()
    assert good["ok"] and good["copied"] == "yes" and good["ago_s"] >= 7200
    assert note(copied="nowhere")["ok"] and note(copied="no")["why"] == "It did not reach the bucket"
    assert note(whole=False)["why"] == "The guides and chats are missing in it"
    assert note(failed_at=int(time.time()))["why"] == "The last good one is 2 hours old"
    assert note(at=int(time.time()) - 50 * 3600)["why"] == "The last good one is 50 hours old"


# ------------------------------------------------------------------------------------------- what waits for them

@pytest_asyncio.fixture
async def clean(monkeypatch):
    if not os.getenv("MASTER_KEY"):
        monkeypatch.setenv("MASTER_KEY", "11" * 32)
        seal._cipher.cache_clear()

    async def clear():
        async with db.session() as s:
            await s.execute(delete(Kept).where(Kept.user_id.in_([trace.who(ASHA), trace.who(RAVI)])))
            await s.commit()
    await clear()
    yield
    await clear()
    seal._cipher.cache_clear()


async def _ask(uid=ASHA, minutes=60, default="yes", once=None):
    return await decide.create(uid, "trip_swap", title="Swap the Old Fort for the City Museum?", line="Closed on Mondays: Old Fort",
                               icon="alt_route", yes="Swap", no="Keep", default=default, deadline=time.time() + minutes * 60, push=False,
                               action={"item": "i1", "from": {"name": "Old Fort"}, "to": {"name": "City Museum"}}, undo={"kind": "swap_back"}, once=once)


@pytest.fixture
def applied(monkeypatch):
    done, said = [], []

    async def apply(d):
        await asyncio.sleep(0.2)                                                      # long enough for a second answer to come in between
        done.append(("yes", d["id"]))
        return True, "City Museum instead of Old Fort"

    async def back(d):
        done.append(("undo", d["id"]))
        return True, "Back to Old Fort"

    async def push(uid, title, body, data, tag):
        said.append((uid, title))
    monkeypatch.setattr(decide, "_apply", apply)
    monkeypatch.setattr(decide, "_revert", back)
    monkeypatch.setattr(decide, "_push", push)
    return done, said


@pytest.mark.asyncio
async def test_a_question_is_there_with_redis_gone_and_answered_once(clean, applied, monkeypatch):
    monkeypatch.setattr(cache, "redis", lambda: Store(down=True))
    done, _ = applied
    d = await _ask()
    assert [(x["id"], x["state"], x["title"]) for x in await decide.mine(ASHA)] == [(d["id"], "asked", "Swap the Old Fort for the City Museum?")]
    assert await decide.mine(RAVI) == [] and await decide.answer(RAVI, d["id"], "yes") is None           # nobody else's
    both = await asyncio.gather(decide.answer(ASHA, d["id"], "yes"), decide.answer(ASHA, d["id"], "yes"))
    assert all(x["id"] == d["id"] for x in both) and done == [("yes", d["id"])]
    assert (await decide.answer(ASHA, d["id"], "no"))["answer"] == "yes"
    assert decide.view(await decide.get(d["id"]))["can_undo"]
    assert (await decide.undo(ASHA, d["id"]))["state"] == "undone" and done[-1] == ("undo", d["id"])


@pytest.mark.asyncio
async def test_the_default_comes_at_the_deadline_and_the_same_thing_is_asked_once(clean, applied, monkeypatch):
    monkeypatch.setattr(cache, "redis", lambda r=Store(): r)
    done, said = applied
    late, early = await _ask(minutes=-1, once="swap:1"), await _ask(minutes=30, once="swap:2")
    assert await _ask(once="swap:1") is None and await _ask(uid=RAVI, once="swap:1") is not None
    today = datetime.now(decide.IST).date().isoformat()
    assert await decide.asked_about(ASHA, today, "old fort") and not await decide.asked_about(ASHA, today, "City Museum")
    out = await decide.tick()
    assert out["applied"] == 1 and done == [("yes", late["id"])] and said == [(ASHA, "Done: City Museum instead of Old Fort")]
    assert (await decide.get(early["id"]))["state"] == "asked"
    assert await kept.due("decision", "asked") == []


@pytest.mark.asyncio
async def test_a_change_that_fails_is_tried_again_later_and_then_given_up(clean, applied, monkeypatch):
    r = Store()
    monkeypatch.setattr(cache, "redis", lambda: r)

    async def broken(d):
        raise RuntimeError("the database is away")
    monkeypatch.setattr(decide, "_apply", broken)
    bad, good = await _ask(minutes=-2), await _ask(minutes=-1, default="no")
    out = await decide.tick()
    assert out["kept"] == 1 and (await decide.get(good["id"]))["state"] == "kept"                         # one never stops the others
    assert (await decide.get(bad["id"]))["state"] == "asked" and await kept.due("decision", "asked") == []
    for _ in range(decide.TRIES):
        await _long_ago(bad["id"])
        r.kv.clear()
        await decide.tick()
    assert (await decide.get(bad["id"]))["state"] == "failed"


async def _long_ago(id):
    async with db.session() as s:
        await s.execute(update(Kept).where(Kept.id == id).values(due_at=datetime.now(timezone.utc) - timedelta(minutes=5)))
        await s.commit()


@pytest.mark.asyncio
async def test_nothing_of_their_plan_can_be_read_in_the_table(clean, applied):
    d = await _ask()
    async with db.session() as s:
        row = (await s.execute(select(Kept).where(Kept.id == d["id"]))).scalar_one()
    seen = " ".join(str(getattr(row, c.name)) for c in Kept.__table__.columns if c.name != "files").encode() + bytes(row.body)
    assert not any(word in seen for word in (b"Fort", b"Museum", ASHA.encode()))
    with pytest.raises(Exception):
        seal.unseal(seal.KEPT, bytes(row.body), "another row")                                    # nor put under another number


# --------------------------------------------------------------------------------------------- a trip being read

@pytest.fixture
def reading(monkeypatch):
    """Everything but the reading itself; [seen] holds what each reading was given."""
    seen, told = [], []

    async def nothing(*_, **__):
        return []

    async def advise(*_, **__):
        return {"suggestions": []}

    async def finished(uid, kind, job, **said):
        told.append((uid, said["title"]))
    monkeypatch.setattr(places, "resolve_plan", nothing)
    monkeypatch.setattr(advice, "advise", advise)
    monkeypatch.setattr(jobs, "finished", finished)
    return seen, told


def _restart():
    """Whatever this process was doing is cut off."""
    for t in list(extract._RUNNING.values()):
        t.cancel()


async def _until(job, state):
    for _ in range(200):
        if (await extract.job_get(job, ASHA) or {}).get("status") == state:
            return await extract.job_get(job, ASHA)
        await asyncio.sleep(0.02)
    raise AssertionError(f"never {state}")


@pytest.mark.asyncio
async def test_an_import_goes_on_after_a_restart(clean, reading, monkeypatch):
    seen, told = reading
    ticket = extract.Input(kind="pdf", data=b"%PDF \x00\xff ticket", mime="application/pdf", name="ticket.pdf")

    async def read(inputs, base, note=None, here=None, refine=False):
        seen.append((inputs, base.rev, here))
        if len(seen) == 1:
            await asyncio.sleep(60)                                                   # the server goes away in the middle
        item = extract.Item(id="a", kind="visit", start="2027-01-03", place=extract.Spot(name="Lake Palace", city="Udaipur"))
        return extract.Extracted(title="Udaipur"), [item]
    monkeypatch.setattr(extract, "read", read)

    job = await extract.start(ASHA, [ticket, extract.Input(kind="text", text="and the palace")], Plan(rev=4), {"label": "home"})
    while not seen:
        await asyncio.sleep(0.01)
    _restart()
    await asyncio.sleep(0.05)
    assert (await extract.job_get(job, ASHA))["status"] == "running" and await extract.job_get(job, RAVI) is None
    assert await extract.carry_on() == 0                                              # it said a moment ago that it goes on
    await _long_ago(job)
    assert await extract.carry_on() == 1 and await extract.carry_on() == 0            # one of them takes it, once
    done = await _until(job, "done")
    assert seen[1] == seen[0] and seen[1][0][0].data == ticket.data
    assert done["result"]["base_rev"] == 4 and len(done["result"]["changes"]) == 1
    await asyncio.sleep(0.05)
    assert told == [(ASHA, "Your trip is read")] and (await extract.latest(ASHA))[0] == job and await extract.latest(RAVI) is None
    assert (await kept.get(job, files=True)).files is None                            # what they sent is not kept longer than needed


@pytest.mark.asyncio
async def test_an_import_that_never_gets_through_is_given_up(clean, reading, monkeypatch):
    _, told = reading

    async def read(*_, **__):
        await asyncio.sleep(60)
    monkeypatch.setattr(extract, "read", read)
    job = await extract.start(ASHA, [extract.Input(kind="text", text="x")], Plan())
    for _ in range(extract.TRIES + 1):
        _restart()
        await asyncio.sleep(0.02)
        await _long_ago(job)
        await extract.carry_on()
    assert (await extract.job_get(job, ASHA))["status"] == "failed" and told == [(ASHA, "Could not read your trip")]


@pytest.mark.asyncio
async def test_what_waited_in_redis_before_comes_along(clean, applied, monkeypatch):
    r = Store()
    monkeypatch.setattr(cache, "redis", lambda: r)
    old = {"id": "oldquestion1", "uid": ASHA, "kind": "trip_swap", "title": "Swap it?", "state": "asked", "default": "yes", "deadline": int(time.time()) + 900,
           "created": int(time.time()), "action": {"from": {"name": "Old Fort"}}, "undo": {}}
    await r.set("intel:decision:oldquestion1", json.dumps(old), ex=5000)
    await r.set(f"intel:decision:once:{ASHA}:swap:9", "1", ex=5000)
    await r.set("intel:decision:lock:zzz", "1", ex=60)
    await r.set("intel:tripjob:oldjob123456", json.dumps({"uid": ASHA, "status": "done", "result": {"changes": [{}]}}), ex=5000)
    assert await kept.from_redis() == 3
    assert [x["id"] for x in await decide.mine(ASHA)] == ["oldquestion1"]
    assert await _ask(once="swap:9") is None                                          # that one was asked already
    assert (await extract.job_get("oldjob123456", ASHA))["status"] == "done"
    assert await kept.from_redis() == 0 and not [k for k in r.kv if k.startswith("intel:tripjob")]


@pytest.mark.asyncio
async def test_it_goes_when_its_time_is_over(clean, applied):
    a, b = await _ask(), await _ask(uid=RAVI)
    async with db.session() as s:
        await s.execute(update(Kept).where(Kept.id == a["id"]).values(expires_at=datetime.now(timezone.utc) - timedelta(minutes=1)))
        await s.commit()
    assert await decide.mine(ASHA) == [] and await decide.answer(ASHA, a["id"], "yes") is None
    assert await kept.clean() >= 1 and await kept.clean() == 0 and await decide.get(b["id"]) is not None
