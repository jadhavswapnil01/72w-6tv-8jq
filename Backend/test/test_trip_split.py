"""Several trips in one plan (server/intel/trips/split.py) and those that are over (store.py)."""
import os
from datetime import datetime, timezone

import pytest

from server.intel import db
from server.intel.trips import advice, marks, plan as plans, split, store
from server.intel.trips.plan import Plan

PUNE = {"name": "Pune Junction", "city": "Pune", "lat": 18.5286, "lng": 73.8743}
OOTY = {"name": "Lake view", "city": "Ooty", "lat": 11.41, "lng": 76.70}
GOA = {"name": "Beach house", "city": "Goa", "lat": 15.55, "lng": 73.75}
MADGAON = {"name": "Madgaon Junction", "city": "Goa", "lat": 15.27, "lng": 73.97}


def go(i, a, b, start, end, **kw):
    return {"id": i, "kind": "travel", "mode": "train", "from": a, "to": b, "start": start, "end": end, **kw}


def see(i, place, start=None, **kw):
    return {"id": i, "kind": "visit", "place": place, "start": start, **kw}


def cut(items, now=datetime(2027, 1, 11, 12), **kw):
    return split.split(Plan(items=items, **kw), now)


def ids(trips):
    return [[it.id for it in t.items] for t in trips]


OUT, STAY, HOME = go("out", PUNE, OOTY, "2027-01-10T20:00", "2027-01-11T09:00"), {"id": "bed", "kind": "stay", "place": OOTY, "start": "2027-01-11", "end": "2027-01-14"}, \
    go("home", OOTY, PUNE, "2027-01-14T18:00", "2027-01-15T07:00")


def test_one_plan_is_cut_where_nothing_is_planned_or_they_were_home_again():
    assert ids(cut([see("a", OOTY, "2027-01-11")])) == [["a"]] and cut([]) == []
    later = [see("far", GOA, "2027-01-18T10:00"), see("near", GOA, "2027-01-17T10:00")]                       # three days on, two days on
    assert ids(cut([OUT, STAY, HOME, later[0]])) == [["out", "bed", "home"], ["far"]] and len(cut([OUT, STAY, HOME, later[1]])) == 1
    assert len(cut([OUT, HOME])) == 1 and len(cut([OUT, see("a", OOTY, "2027-01-20"), HOME | {"start": "2027-01-25", "end": "2027-01-26"}])) == 1  # still there
    assert ids(cut([OUT, HOME, go("next", PUNE, MADGAON, "2027-01-20T19:00", None)])) == [["out", "home"], ["next"]]
    again = go("again", PUNE, MADGAON, "2027-01-15T19:00", "2027-01-16T06:00")                                # home in the morning, off in the evening
    two = cut([again, OUT, STAY, HOME, see("sea", GOA, "2027-01-16")])
    assert ids(two) == [["out", "bed", "home"], ["again", "sea"]] and [split.called(t) for t in two] == ["Ooty", "Goa"]
    assert len(cut([OUT, HOME, again, see("fort", PUNE, "2027-01-15T10:00")])) == 1                           # they look at the town: it is not home
    assert ids(cut([go("x", PUNE, OOTY, "2027-01-30", None, status="cancelled"), OUT, STAY])) == [["out", "bed", "x"]]
    assert ids(cut([go("x", PUNE, OOTY, "2027-01-30", None, status="cancelled"), see("some day", GOA)])) in ([["x", "some day"]], [["some day", "x"]])


def test_what_has_no_day_goes_with_its_town_or_the_trip_that_is_on():
    items = [OUT, STAY, HOME, see("sea", GOA, "2027-02-01"), see("goa too", GOA), see("somewhere", {"name": "Lost lake"})]
    assert [set(t) for t in ids(cut(items))] == [{"out", "bed", "home", "somewhere"}, {"sea", "goa too"}]
    after = split.over(Plan(items=items), datetime(2027, 1, 15, 19, 0))
    assert ids(after) == [["out", "bed", "home"]]                                                             # "somewhere" may still be seen
    assert not split.over(Plan(items=items), datetime(2027, 1, 15, 18, 59)) and not split.over(Plan(items=[see("a", OOTY)]), datetime(2030, 1, 1))


def test_a_trip_keeps_its_name_whatever_changes_on_it():
    now = datetime(2027, 1, 11, 12)
    p = split.label(Plan(items=[OUT, STAY, HOME, see("sea", GOA, "2027-02-01")]), now)
    first, second = split.split(p, now)
    p.names = {first.id: "Hills with Asha"}
    p.items = [it for it in p.items if it.id != "out"]                                                        # what named it is gone
    next(it for it in p.items if it.id == "home").start = "2027-02-02T18:00"                                  # and a part moved to the other one
    next(it for it in p.items if it.id == "home").end = "2027-02-03T07:00"
    a, b = split.split(split.label(p, now), now)
    assert (split.called(a), a.id, b.id) == ("Hills with Asha", first.id, second.id) and a.id != b.id
    old = Plan(items=[{k: v for k, v in it.items() if k != "trip"} for it in plans.dump(p)["items"]])         # saved by an app that knows no trips
    assert [t.id for t in split.split(marks.carry(p, old), now)] == [a.id, b.id] and split.split(old, now)[0].title == "Hills with Asha"
    assert not plans.shareable(p).names and "trip" not in str(plans.dump(plans.shareable(p)))


def test_nights_at_home_between_two_trips_need_no_bed():
    p = Plan(items=[OUT, STAY, HOME, {"id": "hut", "kind": "stay", "place": GOA, "start": "2027-01-20", "end": "2027-01-22"}, see("sea", GOA, "2027-01-21")])
    trips = split.split(p, datetime(2027, 1, 9, 12))
    assert advice._nights(p.items) and not any(advice._nights(t.items) for t in trips)
    from server.intel.trips import gaps
    assert not [q for q in gaps.questions_for(p, {"name": "x"}, datetime(2027, 1, 9).date()) if q["id"].startswith("stay:")]


@pytest.mark.asyncio
async def test_a_trip_that_is_over_is_kept_sealed_and_only_once(monkeypatch):
    if not os.getenv("MASTER_KEY"):
        monkeypatch.setenv("MASTER_KEY", "11" * 32)
    now, me = datetime(2027, 1, 16, tzinfo=timezone.utc), "u-split-1"
    done = split.over(Plan(items=[OUT, STAY, HOME, see("sea", GOA, "2027-02-01")]), datetime(2027, 1, 16))
    async with db.session() as s:
        for t in await store.all_of(s, me):
            await store.drop(s, me, t.id)
        await store.put(s, me, done, now)
        await store.name(s, me, done[0].id, "Hills", now)
        # an older app brings a part of it back, with something new
        await store.put(s, me, [split.Trip(items=[plans.Item(**HOME), plans.Item(**see("tea", OOTY, "2027-01-12"))], id="tr_other")], now)
        got = await store.all_of(s, me)
        assert len(got) == 1 and got[0].title == "Hills" and {it.id for it in got[0].items} == {"out", "bed", "home", "tea"}
        assert store.lines(got, datetime(2027, 1, 16))[0]["state"] == "closed"
        from sqlalchemy import text
        body = (await s.execute(text("SELECT body FROM trips WHERE user_id = :u"), {"u": me})).scalar_one()
        assert b"Ooty" not in bytes(body) and await store.get(s, "somebody else", got[0].id) is None
        assert await store.drop(s, me, got[0].id) and not await store.all_of(s, me)


@pytest.mark.asyncio
async def test_nothing_is_lost_when_a_trip_is_put_away_and_taken_back(monkeypatch):
    from types import SimpleNamespace
    from fastapi import HTTPException
    from server.routers import trip_v2 as r
    if not os.getenv("MASTER_KEY"):
        monkeypatch.setenv("MASTER_KEY", "11" * 32)
    long_ago = [{**it, **{k: it[k].replace("2027", "2020") for k in ("start", "end") if it.get(k)}} for it in (OUT, STAY, HOME)]
    me, kept = SimpleNamespace(id="split-2"), {"itinerary": {}}
    kept["plan"] = Plan(items=[*long_ago, see("sea", GOA, "2099-02-01"), see("wish", {"name": "Lost lake"})])

    async def load(user):
        return kept["plan"].model_copy(deep=True), kept, b"", b""

    async def save(user, db_, profile, dek, master, plan, **kw):
        kept["plan"] = split.label(plans.tidy(plan), datetime(2026, 12, 24))
        return kept["plan"]

    async def change_for(uid, change, **kw):
        new = change(kept["plan"].model_copy(deep=True))
        return None if new is None else await save(None, None, None, None, None, new)

    async def view(plan, *a):
        return [it.id for it in plan.items]

    async def free(*a):
        return None
    for name, fake in dict(load=load, save=save, change_for=change_for, _view=view, _limit=free).items():
        monkeypatch.setattr(r, name, fake)
    monkeypatch.setitem(db.FEATURES, "postgis", True)
    listed = lambda got: {t["id"]: (t["title"], t["state"]) for t in got["trips"]}  # noqa: E731
    for t in (await r.list_trips(me))["trips"]:
        if t["state"] == "closed":
            await r.delete_trip(t["id"], me)
    everything = {"out", "bed", "home", "sea", "wish"}
    assert set(await r.get_trip(False, me, None)) == everything                          # an older app: nothing goes
    kept["itinerary"] = {"follow": {"tourist_id": "x"}}
    assert set(await r.get_trip(True, me, None)) == everything                           # a groupmate's trip is only written down
    assert sorted(listed(await r.list_trips(me)).values()) == [("Goa", "coming"), ("Ooty", "closed")]
    kept["itinerary"] = {}
    assert await r.get_trip(True, me, None) == ["sea", "wish"] == await r.get_trip(True, me, None)
    lists = listed(await r.list_trips(me))
    old, coming = next(k for k, v in lists.items() if v[1] == "closed"), next(k for k, v in lists.items() if v[1] == "coming")
    assert [it["id"] for it in (await r.closed_trip(old, me))["plan"]["items"]] == ["out", "bed", "home"]
    await r.name_trip(old, r.NameIn(title="  Hills  with Asha "), me)
    await r.name_trip(coming, r.NameIn(title="Sea"), me)
    assert sorted(listed(await r.list_trips(me)).values()) == [("Hills with Asha", "closed"), ("Sea", "coming")]
    assert await r.close_trip(coming, me) == ["wish"]                                    # they say it is over, before it began
    assert set(await r.open_trip(coming, me)) == {"sea", "wish"} and listed(await r.list_trips(me))[coming] == ("Sea", "coming")
    assert set(await r.open_trip(old, me)) == everything and listed(await r.list_trips(me))[old] == ("Hills with Asha", "over")
    with pytest.raises(HTTPException):
        await r.closed_trip(old, me)
