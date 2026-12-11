"""An SOS sent from a group's page reaches that group (throwaway tourists).

    docker exec -w /app dtid_backend python -m pytest test/test_group_sos.py -q
"""
import os
import uuid

import httpx
import pytest
import pytest_asyncio

from helpers import bearer, make_tourists, purge_tourists
from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.db import LiveShareSession

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
pytestmark = pytest.mark.asyncio


@pytest_asyncio.fixture
async def people():
    ids = await make_tourists(3)            # [the one in trouble, a group member, an outsider]
    try:
        yield ids
    finally:
        await purge_tourists(ids)


@pytest_asyncio.fixture
async def http():
    async with httpx.AsyncClient(base_url=BASE, timeout=60) as client:
        yield client


async def new_group(http, owner, *, auto_share: bool) -> str:
    r = await http.post("/groups", headers=bearer(owner), json={
        "name": f"sos-test-{uuid.uuid4().hex[:6]}", "settings": {"auto_share_sos": auto_share}})
    assert r.status_code == 201, r.text
    return r.json()["group_id"]


async def shared_groups(session_id: str) -> list[str]:
    async with AsyncSessionLocal() as db:
        live = await db.get(LiveShareSession, session_id)
        groups = list((live.shared_with or {}).get("groups", []))
    await mysql_async_engine.dispose()
    return groups


async def test_an_sos_from_a_group_page_reaches_that_group_even_with_auto_share_off(people, http):
    me, _, outsider = people
    quiet = await new_group(http, me, auto_share=False)
    loud = await new_group(http, me, auto_share=True)
    not_mine = await new_group(http, outsider, auto_share=True)
    r = await http.post("/alerts/sos", headers=bearer(me), json={
        "latitude": 18.9219, "longitude": 72.8346, "group_ids": [quiet, not_mine]})
    assert r.status_code == 200, r.text
    body = r.json()
    try:
        assert sorted(await shared_groups(body["live_session_id"])) == sorted([quiet, loud]), \
            "the named group, the auto-share ones, and never a group the sender is not in"
    finally:
        await http.post(f"/alerts/{body['alert_id']}/revoke-sos", headers=bearer(me))


async def test_without_a_group_named_only_auto_share_groups_hear(people, http):
    me, _, _ = people
    quiet = await new_group(http, me, auto_share=False)
    loud = await new_group(http, me, auto_share=True)
    r = await http.post("/alerts/sos", headers=bearer(me), json={"latitude": 18.9219, "longitude": 72.8346})
    assert r.status_code == 200, r.text
    body = r.json()
    try:
        assert await shared_groups(body["live_session_id"]) == [loud]
        assert quiet not in await shared_groups(body["live_session_id"])
    finally:
        await http.post(f"/alerts/{body['alert_id']}/revoke-sos", headers=bearer(me))
