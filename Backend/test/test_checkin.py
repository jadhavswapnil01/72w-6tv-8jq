"""Check-in timer: nothing is shared before the deadline; after it the chosen group sees the traveller; "I'm safe"
hides them again (throwaway tourists).

    docker exec -w /app dtid_backend python -m pytest test/test_checkin.py -q
"""
import asyncio
import os
import time
import uuid

import httpx
import pytest
import pytest_asyncio

from helpers import bearer, make_tourists, purge_tourists
from server import checkin
from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.db import GroupMember, LiveShareSession, LocationSample
from server.intel.common import cache

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
pytestmark = pytest.mark.asyncio


@pytest_asyncio.fixture
async def people():
    ids = await make_tourists(3)            # [the walker, a group member, an outsider]
    try:
        yield ids
    finally:
        async with AsyncSessionLocal() as db:
            from sqlalchemy import delete
            await db.execute(delete(LocationSample).where(LocationSample.tourist_id.in_(ids)))
            await db.commit()
        await purge_tourists(ids)


@pytest_asyncio.fixture
async def http():
    async with httpx.AsyncClient(base_url=BASE, timeout=60) as client:
        yield client


async def group_of(http, owner: str, member: str | None) -> str:
    r = await http.post("/groups", headers=bearer(owner), json={"name": f"walk-{uuid.uuid4().hex[:6]}"})
    assert r.status_code == 201, r.text
    gid = r.json()["group_id"]
    if member:
        async with AsyncSessionLocal() as db:
            db.add(GroupMember(group_id=gid, tourist_id=member, joined_at=int(time.time() * 1000)))
            await db.commit()
        await mysql_async_engine.dispose()
    return gid


async def visible(http, gid: str, viewer: str, walker: str) -> dict | None:
    r = await http.get(f"/groups/{gid}/live", headers=bearer(viewer))
    assert r.status_code == 200, r.text
    return next((x for x in r.json()["sharing"] if x["tourist_id"] == walker), None)


async def test_the_group_sees_a_missed_check_in_and_nothing_before(people, http):
    me, friend, outsider = people
    gid = await group_of(http, me, friend)
    not_mine = await group_of(http, outsider, None)

    r = await http.post("/v2/checkin", headers=bearer(me), json={"minutes": 20, "note": "Back to the hotel",
                                                                  "groups": [not_mine]})
    assert r.status_code == 400, "a group the walker is not in cannot be told"

    r = await http.post("/v2/checkin", headers=bearer(me), json={"minutes": 20, "note": "Back to the hotel",
                                                                  "groups": [gid, not_mine]})
    assert r.status_code == 200, r.text
    started = r.json()
    assert started["state"] == "armed" and [g["id"] for g in started["groups"]] == [gid]
    sid = started["session_id"]

    async with AsyncSessionLocal() as db:   # the phone sends a position while walking
        db.add(LocationSample(tourist_id=me, live_session_id=sid, lat=11.4102, lon=76.6950,
                              timestamp=int(time.time() * 1000), created_at=int(time.time() * 1000)))
        await db.commit()
    await mysql_async_engine.dispose()
    assert await visible(http, gid, friend, me) is None, "nothing is shared before the deadline"

    # The walk took too long: move the deadline past the grace and let the tick run.
    async with AsyncSessionLocal() as db:
        s = await db.get(LiveShareSession, sid)
        c = {**s.shared_with["checkin"], "deadline": int(time.time() * 1000) - (checkin.GRACE_S + 60) * 1000}
        s.shared_with = {**s.shared_with, "checkin": c}
        await db.commit()
    await mysql_async_engine.dispose()
    await cache.redis().delete(checkin.DUE_KEY, checkin.RELIST_KEY)      # Redis was emptied: the deadline holds all the same
    for _ in range(40):
        await cache.redis().delete("checkin:tick")
        await checkin.tick()
        await mysql_async_engine.dispose()
        seen = await visible(http, gid, friend, me)
        if seen:
            break
        await asyncio.sleep(1)
    assert seen, "the group sees the walker once the check-in is missed"
    assert seen["lat"] == pytest.approx(11.4102) and seen["checkin"]["state"] == "escalated"
    assert await visible(http, not_mine, outsider, me) is None

    r = await http.post("/v2/checkin/safe", headers=bearer(me))
    assert r.status_code == 200 and r.json()["active"] is False
    assert await visible(http, gid, friend, me) is None, "I'm safe hides the walker again"
    assert (await http.get("/v2/checkin", headers=bearer(me))).json()["active"] is False


async def test_a_ride_the_group_may_follow_shows_at_once_with_its_plate(people, http):
    me, friend, _ = people
    gid = await group_of(http, me, friend)
    r = await http.post("/v2/checkin", headers=bearer(me), json={
        "minutes": 25, "groups": [gid], "live": True,
        "ride": {"kind": "auto", "plate": "ka01ab1234", "to": "Hotel Lakeview"}})
    assert r.status_code == 200, r.text
    ride = r.json()
    assert ride["live"] is True and ride["ride"] == {"kind": "auto", "plate": "KA 01 AB 1234", "to": "Hotel Lakeview"}

    async with AsyncSessionLocal() as db:
        db.add(LocationSample(tourist_id=me, live_session_id=ride["session_id"], lat=12.9716, lon=77.5946,
                              timestamp=int(time.time() * 1000), created_at=int(time.time() * 1000)))
        await db.commit()
    await mysql_async_engine.dispose()
    seen = await visible(http, gid, friend, me)
    assert seen and seen["checkin"]["state"] == "armed" and seen["checkin"]["ride"]["plate"] == "KA 01 AB 1234"

    # More time keeps the ride visible; arriving ends it.
    r = await http.post("/v2/checkin/more", headers=bearer(me), json={"minutes": 10})
    assert r.status_code == 200 and r.json()["live"] is True
    assert await visible(http, gid, friend, me)
    assert (await http.post("/v2/checkin/safe", headers=bearer(me))).status_code == 200
    assert await visible(http, gid, friend, me) is None
