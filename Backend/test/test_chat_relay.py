"""Gateway upload of Bluetooth-received chat (plan Task 27). Real server; throwaway tourists.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_relay.py -q
"""
import base64
import hashlib
import os
import time
import uuid

import httpx
import pytest
import pytest_asyncio
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
from cryptography.hazmat.primitives import serialization
from sqlalchemy import text

from helpers import bearer, make_tourists, purge_tourists
from server.async_db import AsyncSessionLocal
from server.db import GroupMember, GroupRole, MeshIdentity, TouristGroup

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")


def now_ms() -> int:
    return int(time.time() * 1000)


def signed(sk: Ed25519PrivateKey, mid, conv, sender, created, body, reply=""):
    h = hashlib.sha256(body.encode()).hexdigest()
    return base64.b64encode(sk.sign(f"saarthi-msg-v1|{mid}|{conv}|{sender}|{created}|text|{reply}|{h}|".encode())).decode()


def payload(sk, conv, sender, body="we are at the gate", **over):
    mid, created = str(uuid.uuid4()), now_ms()
    p = {"conversation_id": conv, "id": mid, "sender_id": sender, "kind": "text", "body": body, "created_at": created,
         "content_sha256": hashlib.sha256(body.encode()).hexdigest(), "signature": signed(sk, mid, conv, sender, created, body)}
    p.update(over)
    return p


@pytest_asyncio.fixture
async def world():
    """A owns group G with member B (A signs); C is a stranger."""
    a, b, c = await make_tourists(3)
    gid = f"g-test-{uuid.uuid4().hex[:12]}"
    sk = Ed25519PrivateKey.generate()
    pub = base64.b64encode(sk.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)).decode()
    async with AsyncSessionLocal() as db:
        db.add(TouristGroup(id=gid, name="Relay test group", owner_id=a, settings={}, created_at=now_ms()))
        await db.flush()
        db.add_all([GroupMember(group_id=gid, tourist_id=a, role=GroupRole.ADMIN, joined_at=now_ms()),
                    GroupMember(group_id=gid, tourist_id=b, role=GroupRole.MEMBER, joined_at=now_ms())])
        db.add(MeshIdentity(tourist_id=a, mesh_id=uuid.uuid4().int % (1 << 24), mesh_key=os.urandom(16),
                            release_key=os.urandom(16), ed25519_pub=pub, created_at=now_ms()))
        await db.commit()
    try:
        yield {"a": a, "b": b, "c": c, "gid": gid, "sk": sk}
    finally:
        async with AsyncSessionLocal() as db:
            convs = f"SELECT conversation_id FROM chat_participants WHERE tourist_id IN ('{a}','{b}','{c}')"
            for sql in (f"DELETE FROM chat_receipts WHERE message_id IN (SELECT id FROM chat_messages WHERE conversation_id = '{gid}')",
                        f"DELETE FROM chat_messages WHERE conversation_id = '{gid}' OR conversation_id IN ({convs})",
                        f"DELETE FROM chat_conversations WHERE id = '{gid}' OR id IN ({convs})"):
                try:
                    await db.execute(text(sql))
                except Exception:
                    await db.rollback()
            await db.commit()
        await purge_tourists([a, b, c])


async def post(who, body):
    async with httpx.AsyncClient(base_url=BASE, timeout=20) as client:
        return await client.post("/chat/relay", json=body, headers=bearer(who))


async def messages(who, gid):
    async with httpx.AsyncClient(base_url=BASE, timeout=20) as client:
        return (await client.get(f"/chat/conversations/{gid}/messages", headers=bearer(who))).json()["messages"]


@pytest.mark.asyncio
async def test_valid_relay_is_stored_as_sender(world):
    p = payload(world["sk"], world["gid"], world["a"])
    r = await post(world["b"], p)
    assert r.status_code == 200, r.text
    got = [m for m in await messages(world["b"], world["gid"]) if m["id"] == p["id"]]
    assert got and got[0]["sender_id"] == world["a"] and got[0]["origin"] == "mesh"


@pytest.mark.asyncio
async def test_bad_signature_403(world):
    p = payload(world["sk"], world["gid"], world["a"])
    p["body"] = "something else"
    p["content_sha256"] = hashlib.sha256(b"something else").hexdigest()
    assert (await post(world["b"], p)).status_code == 403


@pytest.mark.asyncio
async def test_non_member_uploader_403(world):
    p = payload(world["sk"], world["gid"], world["a"])
    assert (await post(world["c"], p)).status_code == 403


@pytest.mark.asyncio
async def test_duplicate_returns_existing(world):
    p = payload(world["sk"], world["gid"], world["a"])
    first = (await post(world["b"], p)).json()
    second = await post(world["b"], p)
    assert second.status_code == 200 and second.json()["message"]["id"] == first["message"]["id"]


@pytest.mark.asyncio
async def test_have_lists_members_with_receipts(world):
    p = payload(world["sk"], world["gid"], world["a"])
    assert (await post(world["b"], p)).json()["have"] == [world["a"]]
    async with httpx.AsyncClient(base_url=BASE, timeout=20) as client:
        await client.post("/chat/receipts", headers=bearer(world["b"]),
                          json={"conversation_id": world["gid"], "message_ids": [p["id"]], "state": "delivered"})
    assert sorted((await post(world["b"], p)).json()["have"]) == sorted([world["a"], world["b"]])


@pytest.mark.asyncio
async def test_missing_sender_key_422(world):
    async with AsyncSessionLocal() as db:
        await db.execute(text(f"UPDATE mesh_identities SET ed25519_pub = NULL WHERE tourist_id = '{world['a']}'"))
        await db.commit()
    assert (await post(world["b"], payload(world["sk"], world["gid"], world["a"]))).status_code == 422
