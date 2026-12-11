"""Mesh identity / peers / relay endpoints (plan Task 2.4). Uses throwaway tourists.

    docker exec -w /app dtid_backend python -m pytest test/test_mesh_api.py -q
"""
import base64
import os
import time
import uuid

import httpx
import pytest
import pytest_asyncio
from sqlalchemy import select

from helpers import bearer, make_tourists, purge_tourists
from server.async_db import AsyncSessionLocal
from server.db import Alert, AlertStatus
from server.mesh import codec

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")


def b64(b: bytes) -> str:
    return base64.b64encode(b).decode()


def unb64(s: str) -> bytes:
    return base64.b64decode(s)


@pytest_asyncio.fixture
async def people():
    ids = await make_tourists(3)            # [SOS owner, stranger relay, group member]
    try:
        yield ids
    finally:
        await purge_tourists(ids)


@pytest_asyncio.fixture
async def http():
    async with httpx.AsyncClient(base_url=BASE, timeout=60) as client:
        yield client


async def identity(http, tid):
    r = await http.get("/mesh/identity", headers=bearer(tid))
    assert r.status_code == 200, r.text
    return r.json()


def sos_frame(ident, sid, hop=1):
    s1, s2, s3, c0 = codec.release_chain(unb64(ident["release_key"]), sid)
    frame = codec.encode_sos(unb64(ident["mesh_key"]), sid=sid, c0=c0, mesh_id=ident["mesh_id"],
                             minutes=int(time.time() // 60), lat=18.9219, lon=72.8346,
                             kind=codec.KIND_MEDICAL, battery_pct=50, hop=hop)
    return frame, (s1, s2, s3, c0)


async def relay(http, tid, frames):
    r = await http.post("/mesh/relay", headers=bearer(tid),
                        json={"packets": [b64(f) for f in frames], "relay_lat": 18.93, "relay_lon": 72.83})
    assert r.status_code == 200, r.text
    return r.json()["results"]


async def alert_statuses(tid):
    async with AsyncSessionLocal() as db:
        rows = (await db.execute(select(Alert.status).where(Alert.tourist_id == tid))).scalars().all()
    return [getattr(s, "value", s) for s in rows]


@pytest.mark.asyncio
async def test_identity_is_created_once_and_stable(people, http):
    first = await identity(http, people[0])
    second = await identity(http, people[0])
    assert first == second
    assert 0 < first["mesh_id"] < 2 ** 24
    assert len(unb64(first["mesh_key"])) == 16 and len(unb64(first["release_key"])) == 16


@pytest.mark.asyncio
async def test_peers_list_group_members_with_keys(people, http):
    owner, _, member = people
    r = await http.post("/groups", headers=bearer(owner),
                        json={"name": f"mesh-{uuid.uuid4().hex[:6]}", "settings": {"auto_share_sos": False}})
    assert r.status_code == 201, r.text
    gid = r.json()["group_id"]
    inv = (await http.post(f"/groups/{gid}/invites", headers=bearer(owner))).json()
    assert (await http.post("/groups/invites/accept", headers=bearer(member),
                            json={"invite_token": inv["invite_token"]})).status_code == 200
    member_ident = await identity(http, member)

    r = await http.get("/mesh/peers", headers=bearer(owner))
    assert r.status_code == 200, r.text
    group = next(g for g in r.json()["groups"] if g["group_id"] == gid)
    assert len(unb64(group["group_key"])) == 16 and group["key_version"] >= 1
    peer = next(m for m in group["members"] if m["tourist_id"] == member)
    assert peer["mesh_id"] == member_ident["mesh_id"]
    assert peer["mesh_key"] == member_ident["mesh_key"]
    assert "release_key" not in peer


@pytest.mark.asyncio
async def test_relay_sos_is_acked_then_cancel_spreads_and_is_confirmed(people, http):
    owner, stranger, _ = people
    ident = await identity(http, owner)
    sid = os.urandom(4)
    frame, (s1, s2, s3, c0) = sos_frame(ident, sid)

    first = (await relay(http, stranger, [frame]))[0]
    assert first["status"] == "accepted"
    ack = codec.decode_stop(unb64(first["stop"]))
    assert (ack.subtype, ack.sid, ack.secret) == (codec.STOP_ACK, sid, s1)
    assert codec.verify_stop(ack.subtype, ack.secret, c0)
    assert await alert_statuses(owner) == [AlertStatus.ACTIVE.value]

    again = (await relay(http, stranger, [sos_frame(ident, sid, hop=4)[0]]))[0]
    assert again["status"] == "duplicate"
    assert codec.decode_stop(unb64(again["stop"])).subtype == codec.STOP_ACK

    forged = (await relay(http, stranger, [codec.encode_stop(codec.STOP_CANCEL, sid, os.urandom(8))]))[0]
    assert forged["status"] == "invalid"
    assert await alert_statuses(owner) == [AlertStatus.ACTIVE.value]

    cancel = (await relay(http, stranger, [codec.encode_stop(codec.STOP_CANCEL, sid, s2, hop=2)]))[0]
    assert cancel["status"] == "cancelled"
    cack = codec.decode_stop(unb64(cancel["stop"]))
    assert (cack.subtype, cack.secret) == (codec.STOP_CANCEL_ACK, s3)
    assert AlertStatus.ACTIVE.value not in await alert_statuses(owner)

    late = (await relay(http, stranger, [frame]))[0]
    assert late["status"] == "cancelled"
    assert codec.decode_stop(unb64(late["stop"])).subtype == codec.STOP_CANCEL_ACK


@pytest.mark.asyncio
async def test_bundles_are_split_and_each_record_answered(people, http):
    owner, stranger, member = people
    a, b = await identity(http, owner), await identity(http, member)
    bundle = codec.encode_bundle([sos_frame(a, os.urandom(4))[0], sos_frame(b, os.urandom(4))[0]])
    results = await relay(http, stranger, [bundle])
    assert [r["status"] for r in results] == ["accepted", "accepted"]


@pytest.mark.asyncio
async def test_garbage_and_unknown_records_are_rejected(people, http):
    owner, stranger, _ = people
    ident = dict(await identity(http, owner))
    ident["mesh_id"] = (ident["mesh_id"] + 1) % (2 ** 24) or 1      # almost surely unassigned
    unknown, _ = sos_frame(ident, os.urandom(4))
    results = await relay(http, stranger, [b"\x00" * 27, b"\xa9" + b"\x01" * 10, unknown])
    assert [r["status"] for r in results][:2] == ["invalid", "invalid"]
    assert results[2]["status"] in ("unknown", "invalid")


@pytest.mark.asyncio
async def test_online_sos_with_mesh_sid_is_acked_and_revoke_spreads_cancel(people, http):
    owner, stranger, _ = people
    ident = await identity(http, owner)
    sid = os.urandom(4)
    r = await http.post("/alerts/sos", headers=bearer(owner),
                        json={"latitude": 18.9219, "longitude": 72.8346, "mesh_sid": sid.hex()})
    assert r.status_code == 200, r.text
    alert_id = r.json()["alert_id"]
    frame, (s1, s2, s3, c0) = sos_frame(ident, sid)

    seen = (await relay(http, stranger, [frame]))[0]
    assert seen["status"] == "duplicate"                 # backend already has this SOS: no second alert
    assert len(await alert_statuses(owner)) == 1

    r = await http.post(f"/alerts/{alert_id}/revoke-sos", headers=bearer(owner))
    assert r.status_code == 200, r.text
    after = (await relay(http, stranger, [frame]))[0]
    assert after["status"] == "cancelled"
    assert codec.decode_stop(unb64(after["stop"])).subtype == codec.STOP_CANCEL_ACK
