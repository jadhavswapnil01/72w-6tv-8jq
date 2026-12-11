"""Push payloads carry an Android channel and an in-app deep-link route (plan Task 2.3).

    docker exec -w /app dtid_backend python -m pytest test/test_notifications.py -q
"""
import os
from datetime import datetime, timedelta

import httpx
import jwt
import pytest
from sqlalchemy import select

from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.db import Tourist
from firebase_admin import messaging

import server.notifications as notifications
from helpers import make_tourists, purge_tourists
from server.notifications import build_message, is_fid, route_for

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
SECRET = os.getenv("JWT_SECRET_KEY", "your-super-secret-jwt-key-change-in-production")

# A Firebase Installation ID: 22 base64url characters, the first one c, d, e or f.
FID = "cXv7-AbCdEfGhIjKlMnOpQ"
# A legacy FCM registration token: long, with a colon after the instance part.
LEGACY = "dGVzdA:APA91bHPRgkF3JUikC4ENAHEeMrd41Zxv3hVZjC9KtT8OvPVGJ-hQMRKRrZuJAEcl7B338qju59zJMjw2DELjzEvxwYv7hH5Ynpc1ODQ0aT4U4OFEeco8ohsN5PjL1iC2dNtk2BAokeMCg2ZXKqpc8FXKmhX94kIxQ"


def test_is_fid():
    assert is_fid(FID)
    assert not is_fid(LEGACY)
    assert not is_fid("short")
    assert not is_fid("")
    assert not is_fid("aXv7-AbCdEfGhIjKlMnOpQ"), "an FID starts with c, d, e or f"


def test_build_message_targets_fid():
    msg = build_message(FID, "t", "b")
    assert msg.fid == FID
    assert msg.token is None


def test_build_message_keeps_legacy_tokens():
    msg = build_message(LEGACY, "t", "b")
    assert msg.token == LEGACY
    assert msg.fid is None


def test_route_for_known_types():
    assert route_for({"type": "group_sos", "group_id": "g1", "live_session_id": "s1"}) == "/groups/g1/live/s1"
    assert route_for({"type": "sos_resolved", "group_id": "g1"}) == "/groups/g1"
    assert route_for({"type": "rendezvous", "group_id": "g1"}) == "/groups/g1"
    assert route_for({"type": "chat", "conversation_id": "c9"}) == "/chat/c9"
    assert route_for({"type": "geofence_alert", "alert_id": "a1"}) == "/alerts/a1"
    assert route_for({"type": "something_new"}) == "/home"


def test_message_has_channel_route_and_string_data():
    msg = build_message("tok", "SOS Alert: Trek", "Help", {"type": "group_sos", "group_id": "g1",
                                                             "live_session_id": "s1", "latitude": 18.9})
    assert msg.token == "tok"
    assert msg.data["route"] == "/groups/g1/live/s1"
    assert msg.data["latitude"] == "18.9"
    assert msg.android.priority == "high"
    assert msg.android.notification.channel_id == "saarthi_sos"


def test_explicit_route_and_channel_win():
    msg = build_message("tok", "t", "b", {"type": "chat", "route": "/chat/x"}, channel_id="saarthi_general", tag="chat-x")
    assert msg.data["route"] == "/chat/x"
    assert msg.android.notification.channel_id == "saarthi_general"
    assert msg.android.notification.tag == "chat-x"


@pytest.mark.asyncio
async def test_put_fcm_token_updates_current_user_and_restores():
    async with AsyncSessionLocal() as db:
        user = (await db.execute(select(Tourist).limit(1))).scalars().first()
        original = user.fcm_token
    now = datetime.utcnow()
    token = jwt.encode({"sub": user.id, "iat": now, "exp": now + timedelta(minutes=5)}, SECRET, algorithm="HS256")
    headers = {"Authorization": f"Bearer {token}"}
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            r = await http.put("/auth/fcm-token", json={"fcm_token": "test-fcm-token-123"}, headers=headers)
            assert r.status_code == 200, r.text
        async with AsyncSessionLocal() as db:
            stored = (await db.execute(select(Tourist.fcm_token).where(Tourist.id == user.id))).scalar()
        assert stored == "test-fcm-token-123"
    finally:
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(Tourist).where(Tourist.id == user.id))).scalars().first()
            row.fcm_token = original
            await db.commit()
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
@pytest.mark.parametrize("address", [FID, LEGACY], ids=["fid", "legacy-token"])
async def test_unregistered_address_is_cleared_for_both_kinds(address, monkeypatch):
    (tid,) = await make_tourists(1)
    sent_to = []

    def unregistered(message):
        sent_to.append(message.fid or message.token)
        raise messaging.UnregisteredError("Requested entity was not found.")

    monkeypatch.setattr(notifications, "FCM_ENABLED", True)
    monkeypatch.setattr(notifications.messaging, "send", unregistered)
    try:
        async with AsyncSessionLocal() as db:
            row = (await db.execute(select(Tourist).where(Tourist.id == tid))).scalars().first()
            row.fcm_token = address
            await db.commit()
        assert await notifications.send_notification_to_user(tid, "t", "b") is False
        assert sent_to == [address]
        async with AsyncSessionLocal() as db:
            stored = (await db.execute(select(Tourist.fcm_token).where(Tourist.id == tid))).scalar()
        assert stored is None, "an address FCM calls unregistered is forgotten"
    finally:
        await purge_tourists([tid])
        await mysql_async_engine.dispose()
