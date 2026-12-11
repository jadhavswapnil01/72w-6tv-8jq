"""Chat endpoints (plan Task 2.5, design D4/D8). Throwaway tourists; real server and Redis.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_api.py -q
"""
import asyncio
import json
import os
import time
import uuid
from unittest.mock import AsyncMock, patch

import httpx
import pytest
import pytest_asyncio
import redis.asyncio as aioredis
from sqlalchemy import text

from helpers import bearer, make_tourists, purge_tourists
from server.async_db import AsyncSessionLocal
from server.db import GroupMember, GroupRole, TouristGroup

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
REDIS_URL = os.getenv("REDIS_URL", "redis://redis:6379/0")


def now_ms() -> int:
    return int(time.time() * 1000)


def msg(body="hello", **extra):
    return {"id": str(uuid.uuid4()), "kind": "text", "body": body, "created_at": now_ms(), "origin": "online", **extra}


@pytest_asyncio.fixture
async def world():
    """A owns group G with member B; C is a stranger."""
    a, b, c = await make_tourists(3)
    gid = f"g-test-{uuid.uuid4().hex[:12]}"
    async with AsyncSessionLocal() as db:
        db.add(TouristGroup(id=gid, name="Chat test group", owner_id=a, settings={}, created_at=now_ms()))
        await db.flush()
        db.add_all([GroupMember(group_id=gid, tourist_id=a, role=GroupRole.ADMIN, joined_at=now_ms()),
                    GroupMember(group_id=gid, tourist_id=b, role=GroupRole.MEMBER, joined_at=now_ms())])
        await db.commit()
    try:
        yield {"a": a, "b": b, "c": c, "gid": gid}
    finally:
        async with AsyncSessionLocal() as db:
            convs = f"SELECT conversation_id FROM chat_participants WHERE tourist_id IN ('{a}','{b}','{c}')"
            for sql in (f"DELETE FROM chat_messages WHERE conversation_id = '{gid}' OR conversation_id IN ({convs})",
                        f"DELETE FROM chat_media WHERE owner_id IN ('{a}','{b}','{c}')",
                        f"DELETE FROM chat_conversations WHERE id = '{gid}' OR id IN ({convs})"):
                try:
                    await db.execute(text(sql))
                except Exception:
                    await db.rollback()
            await db.commit()
        await purge_tourists([a, b, c])


@pytest_asyncio.fixture
async def http():
    async with httpx.AsyncClient(base_url=BASE, timeout=60) as client:
        yield client


async def conversations(http, who):
    r = await http.get("/chat/conversations", headers=bearer(who))
    assert r.status_code == 200, r.text
    return {c["id"]: c for c in r.json()["conversations"]}


@pytest.mark.asyncio
async def test_each_group_has_a_conversation_for_its_members_only(world, http):
    convs = await conversations(http, world["b"])
    g = convs[world["gid"]]
    assert g["kind"] == "group" and g["title"] == "Chat test group" and g["unread"] == 0
    assert world["gid"] not in await conversations(http, world["c"])


@pytest.mark.asyncio
async def test_a_message_reaches_the_other_member_live_once(world, http):
    r = aioredis.from_url(REDIS_URL, decode_responses=True)
    ps = r.pubsub()
    await ps.subscribe(f"tourist:{world['b']}")
    try:
        m = msg("Meet at the gate at 6")
        sent = await http.post(f"/chat/conversations/{world['gid']}/messages", json=m, headers=bearer(world["a"]))
        assert sent.status_code == 200, sent.text
        again = await http.post(f"/chat/conversations/{world['gid']}/messages", json=m, headers=bearer(world["a"]))
        assert again.status_code == 200 and again.json()["id"] == m["id"]

        events = []
        deadline = time.monotonic() + 5
        while time.monotonic() < deadline:
            got = await ps.get_message(ignore_subscribe_messages=True, timeout=0.5)
            if got:
                events.append(json.loads(got["data"]))
        chat = [e for e in events if e.get("event") == "chat_message"]
        assert len(chat) == 1, events
        assert chat[0]["data"]["id"] == m["id"] and chat[0]["data"]["conversation_id"] == world["gid"]
        assert chat[0]["data"]["sender_id"] == world["a"] and chat[0]["data"]["body"] == "Meet at the gate at 6"
    finally:
        await ps.aclose()
        await r.aclose()

    page = (await http.get(f"/chat/conversations/{world['gid']}/messages", headers=bearer(world["b"]))).json()
    assert [x["id"] for x in page["messages"]] == [m["id"]]
    assert (await conversations(http, world["b"]))[world["gid"]]["unread"] == 1
    assert (await conversations(http, world["a"]))[world["gid"]]["unread"] == 0, "own messages are read"

    read = await http.post(f"/chat/conversations/{world['gid']}/read", json={"up_to": m["created_at"]},
                           headers=bearer(world["b"]))
    assert read.status_code == 200, read.text
    assert (await conversations(http, world["b"]))[world["gid"]]["unread"] == 0


@pytest.mark.asyncio
async def test_messages_page_backwards_oldest_first(world, http):
    base = now_ms() - 10_000
    ids = []
    for i in range(5):
        m = msg(f"m{i}", created_at=base + i)
        ids.append(m["id"])
        assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=m,
                                headers=bearer(world["a"]))).status_code == 200
    latest = (await http.get(f"/chat/conversations/{world['gid']}/messages?limit=2", headers=bearer(world["b"]))).json()
    assert [x["id"] for x in latest["messages"]] == ids[3:]
    older = (await http.get(f"/chat/conversations/{world['gid']}/messages?limit=2&before={base + 3}",
                            headers=bearer(world["b"]))).json()
    assert [x["id"] for x in older["messages"]] == ids[1:3]


@pytest.mark.asyncio
async def test_strangers_cannot_read_or_post(world, http):
    assert (await http.get(f"/chat/conversations/{world['gid']}/messages", headers=bearer(world["c"]))).status_code == 403
    assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=msg(),
                            headers=bearer(world["c"]))).status_code == 403


@pytest.mark.asyncio
async def test_direct_conversations_need_a_shared_group(world, http):
    first = await http.post("/chat/conversations/direct", json={"peer_id": world["b"]}, headers=bearer(world["a"]))
    assert first.status_code == 200, first.text
    dm = first.json()
    assert dm["kind"] == "direct" and dm["id"].startswith("dm-") and dm["peer_id"] == world["b"]
    back = await http.post("/chat/conversations/direct", json={"peer_id": world["a"]}, headers=bearer(world["b"]))
    assert back.json()["id"] == dm["id"], "same conversation from both sides"
    assert (await http.post("/chat/conversations/direct", json={"peer_id": world["c"]},
                            headers=bearer(world["a"]))).status_code == 403
    assert (await http.post(f"/chat/conversations/{dm['id']}/messages", json=msg(),
                            headers=bearer(world["c"]))).status_code == 403
    assert dm["id"] in await conversations(http, world["b"])


@pytest.mark.asyncio
async def test_voice_media_is_shared_with_members_only(world, http):
    audio = os.urandom(4000)
    up = await http.post("/chat/media", headers=bearer(world["a"]), data={"conversation_id": world["gid"]},
                         files={"file": ("v.m4a", audio, "audio/mp4")})
    assert up.status_code == 200, up.text
    media_id = up.json()["media_id"]
    got = await http.get(f"/chat/media/{media_id}", headers=bearer(world["b"]))
    assert got.status_code == 200 and got.content == audio
    assert (await http.get(f"/chat/media/{media_id}", headers=bearer(world["c"]))).status_code == 403
    big = await http.post("/chat/media", headers=bearer(world["a"]), data={"conversation_id": world["gid"]},
                          files={"file": ("v.m4a", b"0" * (5 * 1024 * 1024 + 1), "audio/mp4")})
    assert big.status_code == 413


# The app writes U+2060 after the @ of a mention chosen from its suggestions; typed by hand,
# "@saarthi" is plain text.
MARK = "⁠"


def test_mentions_saarthi():
    from server.chat.saarthi_responder import mentions_saarthi
    assert mentions_saarthi(f"@{MARK}saarthi where is the nearest pharmacy?")
    assert mentions_saarthi(f"ok @{MARK}Saarthi, thoughts")
    assert not mentions_saarthi("@saarthi where is the nearest pharmacy?"), "typed out, not chosen"
    assert not mentions_saarthi("saarthi is a nice app")
    assert not mentions_saarthi(f"mail me at a@{MARK}saarthi.com")
    assert not mentions_saarthi(f"@{MARK}saarthiX")


@pytest.mark.asyncio
async def test_saarthi_reads_the_chat_without_the_marks(world, http):
    from server.chat import saarthi_responder

    trigger = msg(f"hey @{MARK}Saarthi is the fort open?")
    with patch("server.routers.chat.respond", AsyncMock()):  # the live responder stays out of it
        assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=trigger,
                                headers=bearer(world["a"]))).status_code == 200
    prompts = []

    async def fake_llm(prompt: str) -> str:
        prompts.append(prompt)
        return "Yes, until 5 pm."

    await saarthi_responder.respond(world["gid"], trigger["id"], generate=fake_llm)
    assert "hey @Saarthi is the fort open?" in prompts[0]
    assert MARK not in prompts[0]


@pytest.mark.asyncio
async def test_saarthi_answers_a_mention_in_the_conversation(world, http):
    from server.chat import saarthi_responder

    # No @ here: posting a real mention starts the server's own responder (checked live, not in tests).
    trigger = msg("is the beach safe at night?")
    assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=trigger,
                            headers=bearer(world["a"]))).status_code == 200
    prompts = []

    async def fake_llm(prompt: str) -> str:
        prompts.append(prompt)
        return "Stay in lit areas and go with your group."

    r = aioredis.from_url(REDIS_URL, decode_responses=True)
    ps = r.pubsub()
    await ps.subscribe(f"tourist:{world['b']}")
    try:
        reply = await saarthi_responder.respond(world["gid"], trigger["id"], generate=fake_llm)
        statuses = []
        deadline = time.monotonic() + 3
        while time.monotonic() < deadline:
            got = await ps.get_message(ignore_subscribe_messages=True, timeout=0.3)
            if got:
                statuses.append(json.loads(got["data"]))
    finally:
        await ps.aclose()
        await r.aclose()

    assert "is the beach safe at night?" in prompts[0]
    assert reply["sender_id"] == "saarthi" and reply["kind"] == "ai" and reply["reply_to"] == trigger["id"]
    assert [s["data"]["status"] for s in statuses if s["event"] == "chat_ai_status"] == ["pending", "done"]
    assert any(s["event"] == "chat_message" and s["data"]["id"] == reply["id"] for s in statuses)
    page = (await http.get(f"/chat/conversations/{world['gid']}/messages", headers=bearer(world["b"]))).json()
    assert page["messages"][-1]["body"] == "Stay in lit areas and go with your group."


@pytest.mark.asyncio
async def test_saarthi_stays_quiet_when_the_phone_already_answered_offline(world, http):
    from server.chat import saarthi_responder

    async def post(body):
        assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=body,
                                headers=bearer(world["a"]))).status_code == 200

    # Uploaded after the trip back online: the question, then the phone's own answer to it.
    trigger = msg("which bus goes to the fort?", origin="mesh")
    await post(trigger)
    await post(msg("Bus 12 from the main square.", kind="ai", origin="local_ai", reply_to=trigger["id"]))
    calls = []

    async def fake_llm(prompt: str) -> str:
        calls.append(prompt)
        return "server answer"

    assert await saarthi_responder.respond(world["gid"], trigger["id"], generate=fake_llm) is None
    assert calls == [], "no second answer is written"

    # The phone's answer arriving while the server is still writing wins too.
    second = msg("is the fort open on monday?", origin="mesh")
    await post(second)

    async def slow_llm(prompt: str) -> str:
        await post(msg("Closed on Mondays.", kind="ai", origin="local_ai", reply_to=second["id"]))
        return "server answer"

    assert await saarthi_responder.respond(world["gid"], second["id"], generate=slow_llm) is None
    page = (await http.get(f"/chat/conversations/{world['gid']}/messages", headers=bearer(world["b"]))).json()
    assert "server answer" not in [m["body"] for m in page["messages"]]


@pytest.mark.asyncio
async def test_voice_notes_keep_their_length_and_waveform(world, http):
    up = await http.post("/chat/media", headers=bearer(world["a"]), data={"conversation_id": world["gid"]},
                         files={"file": ("v.m4a", os.urandom(2000), "audio/mp4")})
    note = msg(None, kind="voice", media_id=up.json()["media_id"], duration_ms=12_400, waveform="AAECAwQFBgcICQ")
    sent = await http.post(f"/chat/conversations/{world['gid']}/messages", json=note, headers=bearer(world["a"]))
    assert sent.status_code == 200, sent.text
    got = (await http.get(f"/chat/conversations/{world['gid']}/messages", headers=bearer(world["b"]))).json()["messages"][-1]
    assert (got["duration_ms"], got["waveform"]) == (12_400, "AAECAwQFBgcICQ")
    too_long = msg(None, kind="voice", media_id=up.json()["media_id"], duration_ms=10 * 60_000)
    assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=too_long,
                            headers=bearer(world["a"]))).status_code == 422


@pytest.mark.asyncio
async def test_schema_upgrade_runs_again_without_changes():
    from server.async_db import mysql_async_engine
    from server.schema_upgrade import add_missing_columns

    try:
        async with mysql_async_engine.begin() as conn:
            assert await add_missing_columns(conn) == [], "every startup runs it; the columns are already there"
    finally:
        await mysql_async_engine.dispose()  # its connections belong to this test's event loop


@pytest.mark.asyncio
async def test_a_chat_push_opens_its_conversation(world, http, monkeypatch):
    import asyncio
    from server.chat import service
    from server.db import ChatMessage as Row

    m = msg("meet at the gate")
    assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=m,
                            headers=bearer(world["a"]))).status_code == 200
    pushes = []

    async def capture(member, title, body, data, **kw):
        pushes.append((member, data, kw))

    monkeypatch.setattr(service, "send_notification_to_user", capture)
    async with AsyncSessionLocal() as db:
        await service.fan_out(db, await db.get(Row, m["id"]))
    for _ in range(20):
        if pushes:
            break
        await asyncio.sleep(0.05)
    member, data, kw = pushes[0]
    assert member == world["b"]
    assert data["route"] == f"/chat/{world['gid']}"
    assert kw["channel_id"] == "saarthi_chat" and kw["tag"] == world["gid"]


@pytest.mark.asyncio
async def test_saarthi_in_a_chat_gives_up_within_a_minute(monkeypatch):
    """A busy model chain fails the answer (the phones say so) instead of keeping the group
    waiting for minutes, and is never stored as if Saarthi had answered."""
    from server.chat import saarthi_responder
    from tourist_safety_chatbot.utils.gemini_router import LLMUnavailable

    seen = {}

    class Busy:
        def generate(self, prompt, system=None, deadline=None, **kw):
            seen.update(system=system, deadline=deadline, max_output_tokens=kw.get("max_output_tokens"))
            raise LLMUnavailable("all busy")

    monkeypatch.setattr(saarthi_responder, "get_router", lambda: Busy())
    with pytest.raises(LLMUnavailable):
        await saarthi_responder._default_generate("Conversation: ...")
    assert seen["deadline"] == saarthi_responder.ANSWER_DEADLINE_SECONDS == 60
    assert seen["system"] == saarthi_responder.SYSTEM
    # Thinking models spend output tokens on thoughts first: a small budget cuts the answer short.
    from tourist_safety_chatbot.config.settings import settings
    assert seen["max_output_tokens"] == settings.max_tokens


@pytest.mark.asyncio
async def test_when_saarthi_cannot_answer_the_chat_says_so_for_everyone(world, http, monkeypatch):
    """Stored like a message, so phones that were away see it too; no push for it."""
    from server.chat import saarthi_responder, service
    from tourist_safety_chatbot.utils.gemini_router import LLMUnavailable

    trigger = msg("is the fort open today?")  # respond() is called directly: no mention, no live answer
    assert (await http.post(f"/chat/conversations/{world['gid']}/messages", json=trigger,
                            headers=bearer(world["a"]))).status_code == 200
    pushes = []
    monkeypatch.setattr(service, "spawn", lambda coro: (pushes.append(coro), coro.close()))

    async def busy(prompt: str) -> str:
        raise LLMUnavailable("all busy")

    assert await saarthi_responder.respond(world["gid"], trigger["id"], generate=busy) is None
    page = (await http.get(f"/chat/conversations/{world['gid']}/messages", headers=bearer(world["b"]))).json()
    notes = [(m["body"], m["reply_to"], m["sender_id"]) for m in page["messages"] if m["kind"] == "system"]
    assert notes == [(saarthi_responder.BUSY_NOTE, trigger["id"], "saarthi")]
    assert pushes == []
    assert (await conversations(http, world["b"]))[world["gid"]]["unread"] == 1, "the question, not the note"
