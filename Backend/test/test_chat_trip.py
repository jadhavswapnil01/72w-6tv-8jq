"""Saarthi's chat reads and changes the trip of the person writing. Chat rows are kept under a hash of the account, the
trip under the account itself: the tools must be given both.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_trip.py -q
"""
import binascii
import json
import os

import pytest
import pytest_asyncio

from helpers import make_tourists, purge_tourists
from server.async_db import AsyncSessionLocal
from server.crypto_utils import encrypt_json, generate_key, wrap_dek
from server.db import Tourist
from server.intel import db as intel_db
from server.intel.chat import agent, tools
from server.routers import intel_v2

PLAN = {"v": 2, "rev": 3, "items": [
    {"id": "t1", "kind": "travel", "mode": "train", "from": {"name": "Jaipur Junction", "lat": 26.9208, "lng": 75.7867},
     "to": {"name": "Jodhpur Junction", "lat": 26.2837, "lng": 73.0235},
     "start": "2027-02-11T22:45", "end": "2027-02-12T04:30", "number": "14899", "seat": "B2, 34", "locked": True}]}


@pytest_asyncio.fixture
async def traveller():
    """A throwaway traveller with a real, encrypted profile that holds a plan."""
    (tid,) = await make_tourists(1)
    dek, master = generate_key(), binascii.unhexlify(os.environ["MASTER_KEY"])
    async with AsyncSessionLocal() as db:
        user = await db.get(Tourist, tid)
        user.encrypted_profile = json.dumps(encrypt_json({"itinerary": {"plan": PLAN, "destinations": []}}, dek))
        user.profile_dek_wrapped = json.dumps(wrap_dek(dek, master))
        await db.commit()
        await db.refresh(user)
        db.expunge(user)
    try:
        yield user
    finally:
        await purge_tourists([tid])


async def _in_chat(monkeypatch, user, body: dict, name: str, args: dict) -> dict:
    """What a tool gives when the model calls it in a message sent to the real chat address."""
    await intel_db.init_db()
    got = {}

    async def respond(s, user_id, *, ctx, **_):
        got.update(await tools.call(ctx, name, args))
        yield {"done": {}}
    monkeypatch.setattr(agent, "respond", respond)
    res = await intel_v2.chat_stream(intel_v2.ChatIn(message="when does my train leave?", **body), user)
    async for _ in res.body_iterator:
        pass
    return got


@pytest.mark.asyncio
async def test_the_chat_reads_and_changes_the_trip_of_the_person_writing(monkeypatch, traveller):
    got = await _in_chat(monkeypatch, traveller, {"use_trip": True}, "trip_read", {})
    assert "Jodhpur Junction" in got["plan"] and "seat B2, 34" in got["plan"]
    got = await _in_chat(monkeypatch, traveller, {"use_trip": True}, "trip_change", {
        "summary": "Leave later", "changes": [{"op": "update", "id": "t1", "start": "2027-02-11T23:45"}]})
    assert got["preview_shown"] and got["changes"] == ["update Train 14899 to Jodhpur Junction"]


@pytest.mark.asyncio
async def test_a_trip_kept_private_stays_out_of_the_chat(monkeypatch, traveller):
    for body in ({"use_trip": False}, {}):                # told so, or an older app that shared no stops
        for name, args in (("trip_read", {}), ("trip_change", {"summary": "x", "changes": [{"op": "remove", "id": "t1"}]})):
            got = await _in_chat(monkeypatch, traveller, body, name, args)
            assert "not let" in got["error"] and "Jodhpur" not in str(got)
