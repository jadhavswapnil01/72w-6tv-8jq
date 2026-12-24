"""What became of the things on a plan (server/intel/trips/marks.py): marks survive an older app, and what the traveller says counts."""
from datetime import datetime
from types import SimpleNamespace

import pytest

from server.intel.trips import marks
from server.intel.trips import plan as plans
from server.intel.trips.marks import Been
from server.intel.trips.plan import Plan

LAKE = {"name": "Boat house", "lat": 11.4064, "lng": 76.6890, "city": "Ooty"}


def trip():
    return Plan(rev=7, items=[
        {"id": "a", "kind": "visit", "place": LAKE, "start": "2027-01-10T09:00", "end": "2027-01-10T10:30"},
        {"id": "b", "kind": "visit", "place": LAKE, "start": "2027-01-10T17:00"},
        {"id": "c", "kind": "visit", "place": {"name": "Tea factory", "lat": 11.42, "lng": 76.71}}])


def states(p):
    return {it.id: it.state for it in p.items}


def been(item, day, start, end):
    return Been(item, datetime(2027, 1, day, start), datetime(2027, 1, day, end))


def test_ticking_one_of_two_visits_to_the_same_place_changes_one():
    p = marks.mark("a", "done", start="2027-01-10T09:10", end="2027-01-10T10:20")(trip())
    assert states(p) == {"a": "done", "b": None, "c": None} and p.items[0].actual_end == "2027-01-10T10:20"
    m = plans.moment(p, datetime(2027, 1, 10, 9, 30))
    assert not m.on and [it.id for it in m.today] == ["b"]                          # over is over, whatever the clock says
    assert "done, there from 2027-01-10T09:10" in plans.brief(p) and plans.summary(p)["done"] == 1
    assert marks.mark("a", "done", start="2027-01-10T09:10", end="2027-01-10T10:20")(p) is None and marks.mark("z", "done")(p) is None
    copy = plans.shareable(p)
    assert states(copy)["a"] is None and "actual" not in str(plans.dump(copy)) and states(p)["a"] == "done"


def test_an_older_app_does_not_lose_them():
    was = marks.mark("a", "done", end="2027-01-10T10:20")(trip())
    sent = trip()                                                                   # it knows nothing of marks
    sent.items[0].notes, sent.items[1].start = "Take the pedal boat", "2027-01-11T17:00"
    assert states(marks.carry(was, sent)) == {"a": "done", "b": None, "c": None} and sent.items[0].actual_end == "2027-01-10T10:20"
    moved = trip()
    moved.items[0].start, moved.items[0].end = "2027-01-12T09:00", "2027-01-12T10:30"
    assert states(marks.carry(was, moved))["a"] is None                             # on another day it is open again
    without = Plan(items=was.items[1:])
    assert states(marks.carry(without, was.model_copy(deep=True)))["a"] == "done"   # put back with Undo


def test_saarthi_ticks_only_where_they_said_nothing():
    p = marks.ticks([been("a", 10, 9, 10), been("a", 10, 11, 12), been("b", 11, 17, 18), been("c", 12, 9, 10), been("x", 10, 9, 10)])(trip())
    assert states(p) == {"a": "done", "b": None, "c": "done"}                       # b was planned for another day
    assert (p.items[0].by, p.items[0].actual_start, p.items[0].actual_end) == ("saarthi", "2027-01-10T09:00", "2027-01-10T12:00")
    assert marks.ticks([been("a", 10, 9, 10)])(p) is None
    away = marks.mark("a", None)(p)                                                 # they take it away: it stays away
    assert states(away)["a"] is None and marks.ticks([been("a", 10, 9, 10)])(away) is None
    later = marks.said("b", "later")(trip())                                        # "later today" is no mark, they may still go
    assert later is None and states(marks.ticks([been("b", 10, 18, 19)])(trip()))["b"] == "done"


@pytest.mark.asyncio
async def test_the_phone_marks_and_takes_back(monkeypatch):
    import httpx
    from fastapi import FastAPI

    from server.routers import me_v2, trip_v2
    from server.routers.auth import get_current_user

    app, user = FastAPI(), SimpleNamespace(id="asha")
    app.include_router(trip_v2.router)
    app.dependency_overrides[get_current_user] = lambda: user
    held, said = {"plan": marks.ticks([been("a", 10, 9, 10)])(trip())}, []

    async def load(_):
        return held["plan"], {}, b"", b""

    async def change(_, do, *, same_rev=False):
        assert same_rev                                                             # an edit begun before still fits
        new = do(held["plan"].model_copy(deep=True))
        held["plan"] = new or held["plan"]
        return new

    async def heard(_, what, item, at):
        said.append((what, item))

    async def free(*_):
        return None

    async def view(p, *_):
        return {"plan": plans.dump(p)}
    for name, f in (("load", load), ("change_for", change), ("_limit", free), ("_view", view)):
        monkeypatch.setattr(trip_v2, name, f)
    monkeypatch.setattr(me_v2, "heard", heard)
    async with httpx.AsyncClient(transport=httpx.ASGITransport(app), base_url="http://test") as c:
        async def send(item, **body):
            r = await c.post(f"/v2/trip/items/{item}/state", json=body)
            return r.status_code, next((i for i in (r.json().get("plan") or {}).get("items", []) if i["id"] == item), None)
        assert (await send("a", state="skipped"))[1]["state"] == "skipped"
        code, it = await send("a", state="done", start="2027-01-10T09:00", end="2027-01-10T10:00", by="saarthi")     # Undo: as it was
        assert (it["state"], it["by"], it["actual_end"]) == ("done", "saarthi", "2027-01-10T10:00")
        assert (await send("b", state="open", by=None)) == (200, plans.dump(trip())["items"][1])
        assert (await send("z", state="done"))[0] == 404 and (await send("a", state="lost"))[0] == 422
    assert said == [("skipped", "a"), ("done", "a"), ("later", "b")]
