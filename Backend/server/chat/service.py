"""Chat storage and fan-out shared by the router and the @saarthi responder."""
from __future__ import annotations

import asyncio
import hashlib
import logging
import os
import time
import uuid
from typing import Optional

from sqlalchemy import and_, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..db import ChatConversation, ChatMessage, ChatParticipant, GroupMember, Tourist, TouristGroup
from ..notifications import send_notification_to_user
from ..redis_client import redis_pubsub

logger = logging.getLogger(__name__)

SAARTHI = "saarthi"
_background: set = set()


def now_ms() -> int:
    return int(time.time() * 1000)


def uuid7() -> str:
    """Time-ordered UUID (v7), like the ids the app makes."""
    ms = now_ms()
    rand = int.from_bytes(os.urandom(10), "big")
    value = (ms << 80) | (0x7 << 76) | ((rand >> 64) & 0xFFF) << 64 | (0b10 << 62) | (rand & ((1 << 62) - 1))
    return str(uuid.UUID(int=value))


def spawn(coro) -> None:
    task = asyncio.create_task(coro)
    _background.add(task)
    task.add_done_callback(_background.discard)


def direct_id(a: str, b: str) -> str:
    return "dm-" + hashlib.sha256("|".join(sorted((a, b))).encode()).hexdigest()[:24]


async def share_a_group(db: AsyncSession, a: str, b: str) -> bool:
    mine = select(GroupMember.group_id).where(GroupMember.tourist_id == a)
    row = (await db.execute(select(GroupMember.id).where(
        and_(GroupMember.tourist_id == b, GroupMember.group_id.in_(mine))).limit(1))).first()
    return row is not None


async def members(db: AsyncSession, conversation_id: str) -> list[str]:
    """Who belongs to a conversation: the group's members, or the two people in a direct one."""
    if conversation_id.startswith("dm-"):
        rows = await db.execute(select(ChatParticipant.tourist_id).where(ChatParticipant.conversation_id == conversation_id))
    else:
        rows = await db.execute(select(GroupMember.tourist_id).where(GroupMember.group_id == conversation_id))
    return list(rows.scalars().all())


async def ensure_group_conversation(db: AsyncSession, group_id: str) -> ChatConversation:
    conv = await db.get(ChatConversation, group_id)
    if conv is None:
        conv = ChatConversation(id=group_id, kind="group", group_id=group_id, created_at=now_ms())
        db.add(conv)
        await db.flush()
    return conv


def message_json(m: ChatMessage, sender_name: Optional[str] = None) -> dict:
    return {
        "id": m.id, "conversation_id": m.conversation_id, "sender_id": m.sender_id,
        "sender_name": sender_name, "kind": m.kind, "body": m.body, "media_id": m.media_id,
        "duration_ms": m.duration_ms, "waveform": m.waveform,
        "reply_to": m.reply_to, "origin": m.origin, "created_at": m.created_at, "received_at": m.received_at,
    }


async def sender_names(db: AsyncSession, ids: set[str]) -> dict[str, str]:
    from ..mesh.service import display_name
    names = {SAARTHI: "Saarthi"}
    people = [i for i in ids if i != SAARTHI]
    if people:
        for t in (await db.execute(select(Tourist).where(Tourist.id.in_(people)))).scalars().all():
            names[t.id] = await display_name(t)
    return names


async def conversation_title(db: AsyncSession, conversation_id: str, viewer: str) -> tuple[str, Optional[str]]:
    """(title, peer id) as the viewer sees it."""
    if conversation_id.startswith("dm-"):
        peer = next((m for m in await members(db, conversation_id) if m != viewer), None)
        name = (await sender_names(db, {peer})).get(peer, "A traveller") if peer else "A traveller"
        return name, peer
    group = await db.get(TouristGroup, conversation_id)
    return (group.name if group else "Group"), None


async def unread(db: AsyncSession, conversation_id: str, viewer: str) -> int:
    last_read = (await db.execute(select(ChatParticipant.last_read_at).where(and_(
        ChatParticipant.conversation_id == conversation_id, ChatParticipant.tourist_id == viewer)))).scalar() or 0
    if not conversation_id.startswith("dm-"):
        joined = (await db.execute(select(GroupMember.joined_at).where(and_(
            GroupMember.group_id == conversation_id, GroupMember.tourist_id == viewer)))).scalar() or 0
        last_read = max(last_read, joined)
    return (await db.execute(select(func.count()).select_from(ChatMessage).where(and_(
        ChatMessage.conversation_id == conversation_id, ChatMessage.created_at > last_read,
        ChatMessage.sender_id != viewer, ChatMessage.kind != "system")))).scalar() or 0  # notes are not messages to read


async def mark_read(db: AsyncSession, conversation_id: str, viewer: str, up_to: int) -> None:
    row = (await db.execute(select(ChatParticipant).where(and_(
        ChatParticipant.conversation_id == conversation_id, ChatParticipant.tourist_id == viewer)))).scalars().first()
    if row is None:
        db.add(ChatParticipant(conversation_id=conversation_id, tourist_id=viewer, last_read_at=up_to))
    elif up_to > (row.last_read_at or 0):
        row.last_read_at = up_to
    await db.commit()


async def note(db: AsyncSession, group_id: str, actor_id: str, text: str) -> None:
    """A line in the group's chat saying what someone changed ("Asha changed the group photo").
    Every member's phone sees it at once, the actor's too; no push, it is not worth waking a phone."""
    await ensure_group_conversation(db, group_id)
    now = now_ms()
    m = ChatMessage(id=uuid7(), conversation_id=group_id, sender_id=actor_id, kind="system", body=text,
                    origin="online", created_at=now, received_at=now)
    db.add(m)
    await db.commit()
    await fan_out(db, m, notify_sender=True, push=False)


async def group_changed(db: AsyncSession, group: TouristGroup) -> None:
    """Tells members' phones the group's name or photo changed, so they refresh it."""
    data = {"group_id": group.id, "name": group.name, "photo_version": group.photo_version}
    for member in await members(db, group.id):
        await redis_pubsub.publish(f"tourist:{member}", {"event": "group_updated", "data": data})


async def fan_out(db: AsyncSession, message: ChatMessage, notify_sender: bool = False, push: bool = True) -> None:
    """Live event to every member's SSE stream, and (unless [push] is off) a push to the others."""
    names = await sender_names(db, {message.sender_id})
    payload = message_json(message, names.get(message.sender_id))
    title, _ = await conversation_title(db, message.conversation_id, viewer=message.sender_id)
    targets = await members(db, message.conversation_id)
    for member in targets:
        if member == message.sender_id and not notify_sender:
            continue
        await redis_pubsub.publish(f"tourist:{member}", {"event": "chat_message", "data": payload})
    sender = names.get(message.sender_id, "Someone")
    is_dm = message.conversation_id.startswith("dm-")
    push_title = sender if is_dm else title
    text = message.body if message.kind in ("text", "ai") else "Voice message"
    push_body = text if is_dm else f"{sender}: {text}"
    # Data only: the app draws the notification (the conversation's lines, the sender's name, Reply).
    data = {"type": "chat", "conversation_id": message.conversation_id, "message_id": message.id,
            "route": f"/chat/{message.conversation_id}", "sender_id": message.sender_id,
            "sender_name": sender, "kind": message.kind, "text": (text or "")[:500],
            "conversation_title": title or "", "direct": "1" if is_dm else "0",
            "created_at": message.created_at}
    for member in targets:
        if push and member != message.sender_id:
            spawn(send_notification_to_user(member, push_title, (push_body or "")[:200], data,
                                            channel_id="saarthi_chat", tag=message.conversation_id,
                                            data_only=True))
