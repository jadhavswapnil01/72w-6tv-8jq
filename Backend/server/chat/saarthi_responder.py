"""@saarthi in a chat: the backend answers as sender "saarthi" with the Gemini router (design D4)."""
from __future__ import annotations

import asyncio
import logging
import re
from typing import Awaitable, Callable, Optional

from sqlalchemy import and_, select

from tourist_safety_chatbot.config.settings import settings
from tourist_safety_chatbot.utils.gemini_router import get_router

from ..async_db import AsyncSessionLocal
from ..db import ChatConversation, ChatMessage
from ..redis_client import redis_pubsub
from . import service

logger = logging.getLogger(__name__)

# The app writes U+2060 (word joiner, invisible) after the @ of a mention chosen from its
# suggestions; "@saarthi" typed out by hand is plain text, not a question for Saarthi.
MENTION_MARK = "⁠"
_MENTION = re.compile(r"(?<![\w.])@" + MENTION_MARK + r"saarthi(?!\w)", re.IGNORECASE)
CONTEXT_MESSAGES = 10

# A group waiting on Saarthi hears back within this; after it the chat says it could not answer.
ANSWER_DEADLINE_SECONDS = 60
# Each model gets at most this, so slow refusals leave time for the next one.
ATTEMPT_SECONDS = 20
BUSY_NOTE = "Saarthi could not answer just now. Ask again in a minute."

SYSTEM = (
    "You are Saarthi, a travel safety assistant taking part in a chat between travellers in India. "
    "Answer the latest message that mentions you, using the conversation for context. "
    "Be brief (under 120 words), practical and calm. Plain text: no emojis, no markdown headings. "
    "For an emergency, tell them to call 112."
)


def mentions_saarthi(text: Optional[str]) -> bool:
    return bool(text) and _MENTION.search(text) is not None


async def _default_generate(prompt: str) -> str:
    """Raises when no model answers in time (the chatbot's "busy" text is no answer to post)."""
    router = get_router()
    # The chatbot's output budget: thinking models spend output tokens on thoughts before the answer.
    return await asyncio.to_thread(router.generate, prompt, SYSTEM, max_output_tokens=settings.max_tokens,
                                   deadline=ANSWER_DEADLINE_SECONDS, attempt_timeout=ATTEMPT_SECONDS)


async def _status(targets: list[str], conversation_id: str, trigger_id: str, status: str) -> None:
    for member in targets:
        await redis_pubsub.publish(f"tourist:{member}", {"event": "chat_ai_status", "data": {
            "conversation_id": conversation_id, "trigger_id": trigger_id, "status": status}})


async def _answered(db, trigger_id: str) -> bool:
    """A phone answered offline with its own model (uploaded with reply_to the mention)."""
    found = await db.execute(select(ChatMessage.id).where(and_(
        ChatMessage.reply_to == trigger_id, ChatMessage.kind == "ai")).limit(1))
    return found.first() is not None


async def respond(conversation_id: str, trigger_message_id: str,
                  generate: Optional[Callable[[str], Awaitable[str]]] = None) -> Optional[dict]:
    """Posts Saarthi's answer to the mention and returns it; None when the model could not answer."""
    generate = generate or _default_generate
    async with AsyncSessionLocal() as db:
        targets = await service.members(db, conversation_id)
        trigger = await db.get(ChatMessage, trigger_message_id)
        if trigger is None or trigger.conversation_id != conversation_id or await _answered(db, trigger.id):
            return None
        # Plain values: a rollback expires the row, and an expired row cannot be read in async code.
        trigger_id, trigger_at = trigger.id, trigger.created_at
        await _status(targets, conversation_id, trigger_id, "pending")
        try:
            recent = (await db.execute(select(ChatMessage).where(and_(
                ChatMessage.conversation_id == conversation_id,
                ChatMessage.created_at <= trigger.created_at,
                ChatMessage.kind.in_(("text", "ai")),
            )).order_by(ChatMessage.created_at.desc()).limit(CONTEXT_MESSAGES))).scalars().all()
            names = await service.sender_names(db, {m.sender_id for m in recent})
            transcript = "\n".join(f"{names.get(m.sender_id, 'Someone')}: {(m.body or '').replace(MENTION_MARK, '')}"
                                   for m in reversed(recent))
            answer = (await generate(f"Conversation:\n{transcript}\n\nReply to the last message as Saarthi.")).strip()
            if not answer:
                raise ValueError("empty answer")
            async with AsyncSessionLocal() as fresh:  # this session's snapshot predates the answer
                late = await _answered(fresh, trigger.id)
            if late:  # the phone's own answer arrived while this one was being written
                await _status(targets, conversation_id, trigger.id, "done")
                return None
            now = service.now_ms()
            reply = ChatMessage(id=service.uuid7(), conversation_id=conversation_id, sender_id=service.SAARTHI,
                                kind="ai", body=answer, reply_to=trigger.id, origin="online",
                                created_at=max(now, trigger.created_at + 1), received_at=now)
            db.add(reply)
            conv = await db.get(ChatConversation, conversation_id)
            if conv is not None:
                conv.last_message_at = reply.created_at
            await db.commit()
            await service.fan_out(db, reply)
            await _status(targets, conversation_id, trigger.id, "done")
            return service.message_json(reply, "Saarthi")
        except Exception as e:
            logger.error(f"[CHAT] @saarthi answer failed: {e}")
            await db.rollback()
            await _note_failure(db, conversation_id, trigger_id, trigger_at)
            await _status(targets, conversation_id, trigger_id, "failed")
            return None


async def _note_failure(db, conversation_id: str, trigger_id: str, trigger_at: int) -> None:
    """A note in the conversation where the answer would be: phones that were away see it too.
    No push: it is not news worth waking a phone for."""
    try:
        now = service.now_ms()
        note = ChatMessage(id=service.uuid7(), conversation_id=conversation_id, sender_id=service.SAARTHI,
                           kind="system", body=BUSY_NOTE, reply_to=trigger_id, origin="online",
                           created_at=max(now, trigger_at + 1), received_at=now)
        db.add(note)
        await db.commit()
        await service.fan_out(db, note, push=False)
    except Exception as e:
        logger.error(f"[CHAT] could not note the failed answer: {e}")
        await db.rollback()
