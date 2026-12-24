"""What Saarthi keeps of a traveller's days (server/intel/me/{observe,keep}.py), against the database: an invented day in Ooty.

    docker exec -w /app dtid_backend python -m pytest test/test_me_keep.py -q
"""
import os
from datetime import datetime, timedelta, timezone

import pytest
import pytest_asyncio
from sqlalchemy import delete, select, update

from server.intel import db, trace
from server.intel.common import seal
from server.intel.geo import towns
from server.intel.me import keep, observe
from server.intel.me.state import DAY_FROM
from server.intel.models import Claim, MePause, MeQuestion, Observation
from server.intel.trips.plan import Plan

ASHA, RAVI = trace.who("test-me-asha"), trace.who("test-me-ravi")
HOTEL, GARDEN = (11.4070, 76.7120), (11.4180, 76.7110)
NOW = datetime.now(timezone.utc).replace(microsecond=0)
PLAN = Plan(items=[{"id": "h", "kind": "stay", "place": {"name": "Hill View", "lat": HOTEL[0], "lng": HOTEL[1]}, "locked": True,
                    "start": f"{keep.wall(NOW) - timedelta(days=3):%Y-%m-%d}", "end": f"{keep.wall(NOW) + timedelta(days=2):%Y-%m-%d}"},
                   {"id": "g", "kind": "visit", "place": {"name": "Botanical garden", "lat": GARDEN[0], "lng": GARDEN[1], "category": "park"},
                    "start": f"{keep.wall(NOW) - timedelta(hours=DAY_FROM):%Y-%m-%d}"}])      # after midnight it is still yesterday's day


def seen(place, hours_ago, until, every=10, **kw):
    """The phone lies at [place]."""
    n = int((hours_ago - until) * 60 / every)
    return [{"kind": "position", "at": (NOW - timedelta(hours=hours_ago) + timedelta(minutes=every * k)).isoformat(), "source": "gps",
             "data": {"lat": place[0], "lng": place[1], "acc": 20}, **kw} for k in range(n + 1)]


@pytest_asyncio.fixture
async def s(monkeypatch):
    if not os.getenv("MASTER_KEY"):
        monkeypatch.setenv("MASTER_KEY", "11" * 32)
        seal._cipher.cache_clear()

    async def clear(s):
        for m in (Observation, Claim, MePause, MeQuestion):
            await s.execute(delete(m).where(m.user_id.in_((ASHA, RAVI))))
        await s.commit()
    async with db.session() as s:
        await clear(s)
        yield s
        await s.rollback()
        await clear(s)
    seal._cipher.cache_clear()


async def put(s, items, uid=ASHA, **kw):
    return await keep.add(s, uid, observe.read(items, NOW, **kw), NOW)


@pytest.mark.asyncio
async def test_sent_twice_counts_once_and_nobody_else_can_read_it(s):
    items = seen(GARDEN, 2, 0)
    assert await put(s, items) == 13 and await put(s, items + seen(GARDEN, 0.5, 0, 6)) == 4
    row = (await s.execute(select(Observation).where(Observation.user_id == ASHA).limit(1))).scalar_one()
    assert b"11.4" not in row.body and b"lat" not in row.body
    with pytest.raises(Exception):
        seal.unseal_json(seal.ME, row.body, keep._where(RAVI, row.at, row.kind, row.source))
    assert (await keep.state(s, RAVI, None, NOW)).phase == "none"


def test_what_makes_no_sense_does_not_hold_up_the_rest():
    good = seen(GARDEN, 1, 0.9)
    bad = [{}, "x", {"kind": "mood", "at": NOW.isoformat(), "data": {}}, {**good[0], "data": {"lat": 200, "lng": 1, "acc": 1}}, {**good[0], "at": "now"},
           {**good[0], "at": (NOW + timedelta(hours=3)).isoformat()}, {**good[0], "at": (NOW - timedelta(days=31)).isoformat()},
           {"kind": "answer", "at": NOW.isoformat(), "data": {"what": "sing"}}]
    assert len(observe.read(bad + good, NOW)) == len(good)
    # A phone whose clock is five hours behind: what it says was at noon was at five.
    late = observe.clock_off(NOW - timedelta(hours=5, seconds=2), NOW)
    assert observe.read(good, NOW, late) == [] and observe.read([{**good[0], "at": (NOW - timedelta(hours=6)).isoformat()}], NOW, late)[0].at == NOW - timedelta(hours=1)


@pytest.mark.asyncio
async def test_the_state_comes_from_plan_and_positions_and_what_they_say_wins(s):
    await put(s, seen(HOTEL, 5, 2) + seen(GARDEN, 1.7, 0))
    st = await keep.state(s, ASHA, PLAN, NOW)
    assert st.place.item == "g" and st.place.since == keep.wall(NOW - timedelta(hours=1.7)) and st.tonight.item == "h"
    assert st.town.name == "Ooty" and st.because and len(str(st.wire())) < 3000
    await put(s, [{"kind": "answer", "at": NOW.isoformat(), "source": "you", "data": {"what": "not_here", "name": "Botanical garden"}}])
    st = await keep.state(s, ASHA, PLAN, NOW)
    assert st.place is None or st.place.name != "Botanical garden"


@pytest.mark.asyncio
async def test_older_days_become_stays_before_the_positions_go(s):
    await put(s, seen(HOTEL, 60, 30) + seen(GARDEN, 29.7, 27))
    assert await keep.settle(s, ASHA, PLAN, NOW - timedelta(hours=60), NOW - timedelta(hours=27)) == 3
    # The next batch goes on where the last stay began; nothing is there twice.
    await put(s, seen(GARDEN, 26.9, 26) + seen(HOTEL, 25.7, 0))
    await keep.settle(s, ASHA, PLAN, NOW - timedelta(hours=26.9), NOW)
    days = await keep.history(s, ASHA)
    assert [(d["what"], d.get("name")) for d in days] == [("stay", "Hill View"), ("way", None), ("stay", "Botanical garden"), ("way", None), ("stay", "Hill View")]
    assert days[2]["start"] == keep.wall(NOW - timedelta(hours=29.7)) and days[2]["end"] >= keep.wall(NOW - timedelta(hours=26))
    # The positions have gone; the stays have not, and a stay that goes on still begins when it began.
    await s.execute(update(Observation).where(Observation.user_id == ASHA, Observation.at < NOW - timedelta(hours=10)).values(expires_at=NOW))
    await s.commit()
    assert await keep.clean() > 0
    assert len(await keep.history(s, ASHA)) == 5
    assert (await keep.state(s, ASHA, PLAN, NOW)).place.since == days[0]["start"]
    await keep.settle(s, ASHA, PLAN, NOW - timedelta(hours=1), NOW)
    assert (await keep.history(s, ASHA))[0]["start"] == days[0]["start"]


@pytest.mark.asyncio
async def test_deleting_and_pausing(s):
    await put(s, seen(HOTEL, 8, 4) + seen(GARDEN, 3.7, 0))
    await put(s, seen(HOTEL, 2, 1), uid=RAVI)
    await keep.settle(s, ASHA, PLAN, NOW - timedelta(hours=8), NOW)
    garden = (await keep.history(s, ASHA))[0]
    assert await keep.forget(s, RAVI, garden["id"]) == 0                              # not theirs
    assert await keep.forget(s, ASHA, garden["id"]) == 1
    assert (await keep.state(s, ASHA, None, NOW)).position.lat == HOTEL[0]
    assert await keep.forget(s, ASHA) > 20 and await keep.history(s, ASHA) == []
    assert (await keep.state(s, RAVI, None, NOW)).position is not None
    await keep.pause(s, ASHA, True, NOW)
    await keep.pause(s, ASHA, True, NOW)
    assert await keep.paused(s, ASHA) and not await keep.paused(s, RAVI)
    await keep.pause(s, ASHA, False, NOW)
    assert not await keep.paused(s, ASHA)


def test_which_town_a_position_is_in():
    assert [getattr(towns.at(*p), "name", None) for p in ((11.41, 76.70), (18.515, 73.88), (10.09, 77.06), (9.99, 76.3), (12.6, 77.1), (15.335, 76.46))
            ] == ["Ooty", "Pune", "Munnar", "Kochi", None, "Hampi"]


@pytest.mark.asyncio
async def test_only_whoever_has_it_is_asked_for_more(s, monkeypatch):
    from types import SimpleNamespace

    import httpx
    from fastapi import FastAPI

    from server import switches
    from server.routers import me_v2
    from server.routers.auth import get_current_user

    app, user = FastAPI(), SimpleNamespace(id="test-me-asha", mobile_hash=None)
    app.include_router(me_v2.router)
    app.dependency_overrides[get_current_user] = lambda: user

    async def plan(_):
        return PLAN, {}, b"", b""
    held = {"plan": PLAN}

    async def change(_, do, **kw):
        new = do(held["plan"].model_copy(deep=True))
        held["plan"] = new or held["plan"]
        return new
    monkeypatch.setattr(me_v2, "load", plan)
    monkeypatch.setattr(me_v2, "change_for", change)
    monkeypatch.setattr(switches, "_chosen", {})
    monkeypatch.setenv("DEV_ACCOUNTS", "")
    batch = {"items": seen(GARDEN, 2, 0) + [{"kind": "new thing"}], "sent_at": datetime.now(timezone.utc).isoformat(), "state": True}
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as c:
        assert (await c.post("/v2/me/observe", json=batch)).json() == {"kept": 0, "go_on": False}
        assert (await c.get("/v2/me/state")).status_code == 404
        monkeypatch.setenv("DEV_ACCOUNTS", user.id)
        got = (await c.post("/v2/me/observe", json=batch)).json()
        assert got["kept"] == 13 and got["go_on"] and got["state"]["place"]["item"] == "g"
        got = (await c.post("/v2/me/said", json={"what": "done", "item": "g"})).json()
        assert got["today"] == [{**got["today"][0], "item": "g", "state": "done"}]
        tapped = (datetime.now(timezone.utc) + timedelta(minutes=1)).replace(microsecond=0).isoformat()      # a clock that is a little fast
        got = (await c.post("/v2/me/said", json={"what": "skipped", "item": "g", "at": tapped})).json()
        assert got["today"][0]["state"] == "skipped" and [i.state for i in held["plan"].items] == [None, "skipped"]
        assert (await c.put("/v2/me/pause", params={"yes": True})).status_code == 204
        assert not (await c.post("/v2/me/observe", json=batch)).json()["go_on"]
        assert (await c.get("/v2/me/history")).json()["paused"]
        assert (await c.delete("/v2/me/history")).json()["gone"] > 0


@pytest.mark.asyncio
async def test_the_chat_goes_by_it_and_hears_what_they_say(s, monkeypatch):
    from server import switches
    from server.intel.chat import agent, tools

    start = f"{keep.wall(NOW) - timedelta(minutes=50):%Y-%m-%dT%H:%M}"
    plan = Plan(items=[*PLAN.items, {"id": "b", "kind": "travel", "mode": "bus", "start": start, "locked": True, "from": {
        "name": "Ooty bus stand", "lat": 11.4050, "lng": 76.6960}, "to": {"name": "Mysuru", "lat": 12.31, "lng": 76.65}}])
    await put(s, seen(GARDEN, 2, 0))
    ctx = lambda **kw: tools.Ctx(s=s, user_id=ASHA, now=NOW, **{"lat": GARDEN[0], "lng": GARDEN[1], "pos_age_s": 7200, **kw})  # noqa: E731
    monkeypatch.setattr(switches, "on", lambda name: False)
    assert await agent._me(s, ctx(), plan, "hello") is None
    monkeypatch.setattr(switches, "on", lambda name: name == "understanding")
    assert await agent._me(s, ctx(use_trip=False), plan, "hello") is None                  # their trip stays out of the chat
    assert await agent._me(s, ctx(lat=None, lng=None), plan, "hello") is None              # and so does where they are
    c = ctx()
    st = await agent._me(s, c, plan, "hello")
    assert st.place.item == "g" and c.pos_age_s < 60                                       # newer than what the message brought
    st = await agent._me(s, ctx(), plan, "We missed the bus. What now?")
    assert (st.leg.item, st.leg.state) == ("b", "missed")
    assert (await agent._me(s, ctx(), plan, "hello")).leg.state == "missed"                # it is remembered


@pytest.mark.asyncio
async def test_a_question_goes_out_once_and_its_answer_changes_the_plan(s, monkeypatch):
    from types import SimpleNamespace

    import httpx
    from fastapi import FastAPI

    from server import switches
    from server.intel import alerts, decide
    from server.intel.me import asked, questions
    from server.routers import me_v2
    from server.routers.auth import get_current_user

    noon = keep.utc(keep.wall(NOW).replace(hour=14, minute=5, second=0)) - timedelta(days=1)      # yesterday, five past two
    held = {"plan": Plan(items=[{"id": "g", "kind": "visit", "place": {"name": "Botanical garden", "lat": GARDEN[0], "lng": GARDEN[1]},
                                 "start": f"{keep.wall(noon):%Y-%m-%d}"}])}
    sent = []

    async def push(account, title, body, data, tag):
        sent.append((title, data["kind"]))
    monkeypatch.setattr(alerts, "_fcm_token", lambda account: "token")
    monkeypatch.setattr(decide, "_push", push)
    quiet, danger = (lambda: _is(False)), (lambda: _is(True))
    await keep.add(s, ASHA, observe.read([{"kind": "position", "at": (noon - timedelta(minutes=10 * k)).isoformat(), "source": "gps", "data": {
        "lat": GARDEN[0], "lng": GARDEN[1], "acc": 20}} for k in range(8)], NOW), NOW)
    st = await keep.state(s, ASHA, held["plan"], noon)
    assert await asked.perhaps_send(s, ASHA, "asha", st, held["plan"], danger) is None and not sent         # never during an SOS
    for _ in range(2):
        await asked.perhaps_send(s, ASHA, "asha", st, held["plan"], quiet)
    assert sent == [("Where are you staying tonight?", "stay")]
    assert (await asked.open_(s, ASHA, st, held["plan"])).kind == "stay" and await asked.open_(s, RAVI, st, None) is not None

    app, user = FastAPI(), SimpleNamespace(id="test-me-asha", mobile_hash=None)
    app.include_router(me_v2.router)
    app.dependency_overrides[get_current_user] = lambda: user

    async def plan(_):
        return held["plan"], {}, b"", b""

    async def change(_, do, **kw):
        new = do(held["plan"].model_copy(deep=True))
        held["plan"] = new or held["plan"]
        return new
    monkeypatch.setattr(me_v2, "load", plan)
    monkeypatch.setattr(me_v2, "change_for", change)
    monkeypatch.setattr(switches, "_chosen", {})
    monkeypatch.setenv("DEV_ACCOUNTS", user.id)
    held["plan"].items[0].status = "waitlist"
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as c:
        assert "question" in (await c.get("/v2/me/state")).json()
        ask = {"kind": "ticket", "item": "g"}
        got = (await c.post("/v2/me/question", json=ask | {"answer": "confirmed"})).json()
        assert got["did"] == {"text": "Ticket confirmed", "undo": True} and held["plan"].items[0].status == "confirmed"
        assert (await c.post("/v2/me/question/undo", json=ask)).status_code == 200 and held["plan"].items[0].status == "waitlist"
        assert (await c.post("/v2/me/question/undo", json=ask)).status_code == 409                          # only once
        assert (await c.post("/v2/me/question", json={"kind": "went", "item": "g", "answer": "done"})).json()["did"] is None
        assert (await c.post("/v2/me/question", json={"kind": "stay", "answer": "sing"})).status_code == 422
        assert (await c.post("/v2/me/question", json={"kind": "stay"})).json()["did"] is None                # put away
        rows = {(r.kind, r.state) for r in await asked.before(s, ASHA, keep.wall(NOW))}
        assert {("stay", "passed"), ("ticket", "asked"), ("went", "answered")} <= rows
        assert questions.CATALOGUE.keys() == questions.ANSWERS.keys()


async def _is(yes):
    return yes


@pytest.mark.asyncio
async def test_saarthi_ticks_what_they_were_at_and_have_left(s):
    from server.intel.trips import marks
    morning = keep.wall(NOW - timedelta(hours=6))                                   # whatever the time of this test, the day of the visit
    plan = PLAN.model_copy(deep=True)
    plan.items[1].start = f"{morning:%Y-%m-%d}"
    await put(s, seen(GARDEN, 6, 4) + seen(HOTEL, 3.5, 0))
    first = await keep.newest(s, ASHA, NOW - timedelta(hours=2))
    await keep.settle(s, ASHA, plan, first, NOW)
    been = await keep.been(s, ASHA, first - timedelta(days=1), NOW)
    assert [b.item for b in been] == ["g"]                                          # they are still at the hotel
    ticked = marks.ticks(been)(plan.model_copy(deep=True)).items[1]
    assert (ticked.state, ticked.by) == ("done", "saarthi")
    assert abs(datetime.fromisoformat(ticked.actual_start) - morning) < timedelta(minutes=15)


@pytest.mark.asyncio
async def test_a_day_once_more(s):
    await put(s, seen(GARDEN, 9, 6) + seen(HOTEL, 5.5, 0))
    today = keep.wall(NOW).replace(hour=0, minute=0, second=0)
    days = [await keep.replay(s, ASHA, PLAN, day, NOW) for day in (today - timedelta(days=1), today)]
    states = [st for day in days for st in day]
    names = [st.place.name for st in states if st.place]
    assert "Botanical garden" in names and names[-1] == "Hill View" and [st.at for st in states] == sorted(st.at for st in states)
    assert all(keep._short(a) != keep._short(b) for day in days for a, b in zip(day, day[1:])) and states[-1].at <= keep.wall(NOW)


@pytest.mark.asyncio
async def test_alerts_follow_the_phone_only_for_whoever_has_them_on(monkeypatch):
    import json

    from server.intel import alerts

    class Store(dict):
        async def get(self, k):
            return dict.get(self, k)

        async def set(self, k, v, ex):
            self[k] = v

        async def geoadd(self, k, what):
            self[k] = what

        async def zadd(self, k, what):
            self[k] = what
    r = Store({"intel:watch:on": json.dumps({"at": "x", "lat": 1, "lng": 1, "trip": [{"name": "Ooty"}], "brief": False})})
    monkeypatch.setattr(alerts.cache, "redis", lambda: r)
    assert not await alerts.move_watch("off", *GARDEN) and len(r) == 1
    assert await alerts.move_watch("on", 11.41804, 76.71096)
    w = json.loads(r["intel:watch:on"])
    assert (w["lat"], w["lng"], w["brief"]) == (11.418, 76.711, False) and r["intel:watch:geo"] == (76.711, 11.418, "on") and "on" in r["intel:watch:trip"]
