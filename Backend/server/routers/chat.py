"""Group and direct chat (design D4/D8). Live delivery rides the tourist SSE stream (`chat_message`)."""
import base64
import hashlib
import os
from pathlib import Path
from typing import Literal, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, Response, UploadFile, status
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field
from sqlalchemy import and_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession
from cryptography.exceptions import InvalidSignature
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

from ..async_db import get_async_db
from ..chat import service
from ..chat.saarthi_responder import mentions_saarthi, respond
from ..db import (ChatConversation, ChatMedia, ChatMessage, ChatParticipant, ChatReceipt, GroupMember, MeshIdentity,
                  Tourist, TouristGroup)
from ..redis_client import redis_pubsub
from .auth import get_current_user

router = APIRouter(prefix="/chat", tags=["Chat"])

MEDIA_DIR = Path(os.getenv("CHAT_MEDIA_DIR", "/app/storage/chat_media"))
MAX_MEDIA_BYTES = 5 * 1024 * 1024


class DirectRequest(BaseModel):
    peer_id: str = Field(..., min_length=1, max_length=64)


class SendRequest(BaseModel):
    id: str = Field(..., min_length=8, max_length=36, description="client UUID; resending it is safe")
    kind: Literal["text", "voice", "ai"]
    body: Optional[str] = Field(None, max_length=4000)
    media_id: Optional[str] = Field(None, max_length=36)
    duration_ms: Optional[int] = Field(None, ge=0, le=180_000, description="voice note length (at most 3 min)")
    waveform: Optional[str] = Field(None, max_length=64, description="voice note levels, base64")
    reply_to: Optional[str] = Field(None, max_length=36)
    created_at: int = Field(..., gt=0, description="sender's clock, ms")
    origin: Literal["online", "mesh", "local_ai"] = "online"


class RelayRequest(BaseModel):
    """A message somebody else wrote and signed, uploaded by a phone that got it over Bluetooth and found internet."""
    conversation_id: str = Field(..., min_length=1, max_length=64)
    id: str = Field(..., min_length=8, max_length=36)
    sender_id: str = Field(..., min_length=1, max_length=64)
    kind: Literal["text"]
    body: str = Field(..., min_length=1, max_length=4000)
    reply_to: Optional[str] = Field(None, max_length=36)
    created_at: int = Field(..., gt=0)
    content_sha256: Optional[str] = Field(None, min_length=64, max_length=64, description="hex SHA-256 of body (checked when given)")
    signature: str = Field(..., min_length=80, max_length=100, description="base64 Ed25519 signature by the sender")


class ReadRequest(BaseModel):
    up_to: int = Field(..., ge=0, description="created_at of the newest message read")


class TypingRequest(BaseModel):
    state: Literal["typing", "stopped"] = "typing"


class ReceiptRequest(BaseModel):
    conversation_id: str = Field(..., min_length=1, max_length=64)
    message_ids: list[str] = Field(..., max_length=200)
    state: Literal["delivered", "read"]


class ReceiptQueryRequest(BaseModel):
    message_ids: list[str] = Field(..., max_length=200)


async def _member_or_403(db: AsyncSession, conversation_id: str, user_id: str) -> list[str]:
    people = await service.members(db, conversation_id)
    if user_id not in people:
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Not in this conversation")
    return people


async def _summary(db: AsyncSession, conversation_id: str, kind: str, viewer: str, created_at: int,
                   photo_version: Optional[int] = None) -> dict:
    title, peer = await service.conversation_title(db, conversation_id, viewer)
    last = (await db.execute(select(ChatMessage).where(ChatMessage.conversation_id == conversation_id)
                             .order_by(ChatMessage.created_at.desc()).limit(1))).scalars().first()
    last_json = None
    if last is not None:
        names = await service.sender_names(db, {last.sender_id})
        last_json = service.message_json(last, names.get(last.sender_id))
    return {
        "id": conversation_id, "kind": kind, "title": title, "peer_id": peer,
        "group_id": None if kind == "direct" else conversation_id,
        "photo_version": photo_version,
        "last_message": last_json, "unread": await service.unread(db, conversation_id, viewer),
        "updated_at": last.created_at if last is not None else created_at,
    }


@router.get("/conversations")
async def list_conversations(current_user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """Every group the user is in, plus their direct conversations; newest activity first."""
    me = current_user.id
    out = []
    groups = (await db.execute(select(TouristGroup).join(GroupMember, GroupMember.group_id == TouristGroup.id)
                               .where(GroupMember.tourist_id == me))).scalars().all()
    for g in groups:
        out.append(await _summary(db, g.id, "group", me, g.created_at, g.photo_version))
    direct = (await db.execute(select(ChatConversation).join(
        ChatParticipant, ChatParticipant.conversation_id == ChatConversation.id).where(and_(
            ChatParticipant.tourist_id == me, ChatConversation.kind == "direct")))).scalars().all()
    for c in direct:
        out.append(await _summary(db, c.id, "direct", me, c.created_at))
    out.sort(key=lambda c: c["updated_at"], reverse=True)
    return {"conversations": out}


@router.post("/conversations/direct")
async def open_direct(body: DirectRequest, current_user: Tourist = Depends(get_current_user),
                      db: AsyncSession = Depends(get_async_db)):
    """The direct conversation with someone who shares a group with the user (created on first open)."""
    me, peer = current_user.id, body.peer_id
    if peer == me:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Cannot message yourself")
    if not await service.share_a_group(db, me, peer):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "You can message people in your groups")
    cid = service.direct_id(me, peer)
    conv = await db.get(ChatConversation, cid)
    if conv is None:
        conv = ChatConversation(id=cid, kind="direct", created_at=service.now_ms())
        db.add(conv)
        db.add_all([ChatParticipant(conversation_id=cid, tourist_id=t, last_read_at=0) for t in (me, peer)])
        try:
            await db.commit()
        except IntegrityError:          # the other person opened it at the same moment
            await db.rollback()
            conv = await db.get(ChatConversation, cid)
    return await _summary(db, cid, "direct", me, conv.created_at)


@router.get("/conversations/{conversation_id}/messages")
async def list_messages(conversation_id: str, before: Optional[int] = Query(None, gt=0),
                        limit: int = Query(50, ge=1, le=100),
                        current_user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """A page of messages, oldest first; `before` (a created_at) pages back in time."""
    await _member_or_403(db, conversation_id, current_user.id)
    q = select(ChatMessage).where(ChatMessage.conversation_id == conversation_id)
    if before is not None:
        q = q.where(ChatMessage.created_at < before)
    rows = list(reversed((await db.execute(q.order_by(ChatMessage.created_at.desc()).limit(limit))).scalars().all()))
    names = await service.sender_names(db, {m.sender_id for m in rows})
    return {"messages": [service.message_json(m, names.get(m.sender_id)) for m in rows], "has_more": len(rows) == limit}


@router.post("/conversations/{conversation_id}/messages")
async def send_message(conversation_id: str, body: SendRequest, current_user: Tourist = Depends(get_current_user),
                       db: AsyncSession = Depends(get_async_db)):
    me = current_user.id
    await _member_or_403(db, conversation_id, me)
    existing = await db.get(ChatMessage, body.id)
    if existing is not None:
        if existing.conversation_id != conversation_id:
            raise HTTPException(status.HTTP_409_CONFLICT, "Message id already used")
        return service.message_json(existing)
    text = (body.body or "").strip()
    if body.kind in ("text", "ai") and not text:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Empty message")
    if body.kind == "ai" and body.origin != "local_ai":
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Only phone-made Saarthi answers can be posted")
    if body.kind == "voice":
        media = await db.get(ChatMedia, body.media_id) if body.media_id else None
        if media is None or media.conversation_id != conversation_id:
            raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "Upload the voice note first")
    now = service.now_ms()
    message = ChatMessage(id=body.id, conversation_id=conversation_id, sender_id=me, kind=body.kind,
                          body=text or None, media_id=body.media_id, reply_to=body.reply_to, origin=body.origin,
                          duration_ms=body.duration_ms if body.kind == "voice" else None,
                          waveform=body.waveform if body.kind == "voice" else None,
                          created_at=min(body.created_at, now), received_at=now)
    db.add(message)
    conv = await db.get(ChatConversation, conversation_id) or await service.ensure_group_conversation(db, conversation_id)
    conv.last_message_at = max(conv.last_message_at or 0, message.created_at)
    try:
        await db.commit()
    except IntegrityError:              # the same id arrived twice at once
        await db.rollback()
        return service.message_json(await db.get(ChatMessage, body.id))
    await service.mark_read(db, conversation_id, me, message.created_at)
    await service.fan_out(db, message)
    if body.kind == "text" and mentions_saarthi(text):
        service.spawn(respond(conversation_id, message.id))
    names = await service.sender_names(db, {me})
    return service.message_json(message, names.get(me))


def _relay_signed_bytes(r: RelayRequest) -> bytes:
    """What the app signs (lib/features/chat/crypto/chat_trust.dart signedMessageBytes), for a text message."""
    body_hash = hashlib.sha256(r.body.encode()).hexdigest()
    return f"saarthi-msg-v1|{r.id}|{r.conversation_id}|{r.sender_id}|{r.created_at}|{r.kind}|{r.reply_to or ''}|{body_hash}|".encode()


async def _have(db: AsyncSession, message: ChatMessage) -> list[str]:
    rows = (await db.execute(select(ChatReceipt.member_id).where(ChatReceipt.message_id == message.id))).scalars().all()
    return sorted({message.sender_id, *rows})


@router.post("/relay")
async def relay(body: RelayRequest, current_user: Tourist = Depends(get_current_user),
                db: AsyncSession = Depends(get_async_db)):
    """Gateway upload: a phone with internet posts a message it received over Bluetooth. It is stored as its
    sender's (origin `mesh`) once the sender's signature checks out, so the uploader cannot invent or alter it."""
    await _member_or_403(db, body.conversation_id, current_user.id)
    await _member_or_403(db, body.conversation_id, body.sender_id)
    existing = await db.get(ChatMessage, body.id)
    if existing is not None:
        if existing.conversation_id != body.conversation_id or existing.sender_id != body.sender_id:
            raise HTTPException(status.HTTP_409_CONFLICT, "Message id already used")
        return {"message": service.message_json(existing), "have": await _have(db, existing)}
    if body.content_sha256 and body.content_sha256.lower() != hashlib.sha256(body.body.encode()).hexdigest():
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Content does not match its hash")
    ident = await db.get(MeshIdentity, body.sender_id)
    if ident is None or not ident.ed25519_pub:
        raise HTTPException(status.HTTP_422_UNPROCESSABLE_ENTITY, "The sender has not published a signing key")
    try:
        sig = base64.b64decode(body.signature, validate=True)
        Ed25519PublicKey.from_public_bytes(base64.b64decode(ident.ed25519_pub)).verify(sig, _relay_signed_bytes(body))
    except (InvalidSignature, ValueError):
        raise HTTPException(status.HTTP_403_FORBIDDEN, "Bad signature")
    now = service.now_ms()
    message = ChatMessage(id=body.id, conversation_id=body.conversation_id, sender_id=body.sender_id, kind=body.kind,
                          body=body.body.strip(), reply_to=body.reply_to, origin="mesh",
                          created_at=min(body.created_at, now), received_at=now)
    db.add(message)
    conv = await db.get(ChatConversation, body.conversation_id) or await service.ensure_group_conversation(db, body.conversation_id)
    conv.last_message_at = max(conv.last_message_at or 0, message.created_at)
    try:
        await db.commit()
    except IntegrityError:              # the same message arrived twice at once
        await db.rollback()
        existing = await db.get(ChatMessage, body.id)
        return {"message": service.message_json(existing), "have": await _have(db, existing)}
    await service.mark_read(db, body.conversation_id, body.sender_id, message.created_at)
    await service.fan_out(db, message)
    if mentions_saarthi(message.body or ""):
        service.spawn(respond(body.conversation_id, message.id))
    names = await service.sender_names(db, {body.sender_id})
    return {"message": service.message_json(message, names.get(body.sender_id)), "have": await _have(db, message)}


@router.post("/conversations/{conversation_id}/read")
async def mark_read(conversation_id: str, body: ReadRequest, current_user: Tourist = Depends(get_current_user),
                    db: AsyncSession = Depends(get_async_db)):
    await _member_or_403(db, conversation_id, current_user.id)
    await service.mark_read(db, conversation_id, current_user.id, body.up_to)
    return {"ok": True}


@router.post("/conversations/{conversation_id}/typing", status_code=status.HTTP_204_NO_CONTENT)
async def typing(conversation_id: str, body: TypingRequest, current_user: Tourist = Depends(get_current_user),
                 db: AsyncSession = Depends(get_async_db)):
    """Tells the other members that this person is typing, or stopped (spec 5.21). Live only: nothing is
    stored and nobody gets a push; the phones show it for a few seconds after the last signal."""
    people = await _member_or_403(db, conversation_id, current_user.id)
    name = (await service.sender_names(db, {current_user.id})).get(current_user.id)
    for member in people:
        if member != current_user.id and member != "saarthi":
            await redis_pubsub.publish(f"tourist:{member}", {
                "event": "chat_typing",
                "data": {"conversation_id": conversation_id, "member_id": current_user.id, "name": name,
                         "state": body.state},
            })
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/receipts", status_code=status.HTTP_204_NO_CONTENT)
async def post_receipts(body: ReceiptRequest, current_user: Tourist = Depends(get_current_user),
                        db: AsyncSession = Depends(get_async_db)):
    """Record delivered/read receipts for received messages and notify senders via SSE."""
    await _member_or_403(db, body.conversation_id, current_user.id)
    if not body.message_ids:
        return Response(status_code=status.HTTP_204_NO_CONTENT)
    msgs = (await db.execute(
        select(ChatMessage).where(
            and_(ChatMessage.conversation_id == body.conversation_id, ChatMessage.id.in_(body.message_ids))
        )
    )).scalars().all()
    now = service.now_ms()
    notify: list[tuple[str, str]] = []
    for m in msgs:
        if m.sender_id == current_user.id or m.sender_id == "saarthi":
            continue
        existing = await db.get(ChatReceipt, (m.id, current_user.id))
        if existing is None:
            db.add(ChatReceipt(message_id=m.id, member_id=current_user.id, state=body.state, updated_at=now))
            notify.append((m.sender_id, m.id))
        elif existing.state != "read" and body.state == "read":
            existing.state = "read"
            existing.updated_at = now
            notify.append((m.sender_id, m.id))
    await db.commit()
    for sender_id, mid in notify:
        await redis_pubsub.publish(f"tourist:{sender_id}", {
            "event": "chat_receipt",
            "data": {
                "conversation_id": body.conversation_id,
                "message_id": mid,
                "member_id": current_user.id,
                "state": body.state,
            },
        })
    return Response(status_code=status.HTTP_204_NO_CONTENT)


@router.post("/receipts/query")
async def query_receipts(body: ReceiptQueryRequest, current_user: Tourist = Depends(get_current_user),
                         db: AsyncSession = Depends(get_async_db)):
    """Return recorded delivery/read receipts for the caller's own messages."""
    if not body.message_ids:
        return {"receipts": []}
    owned = (await db.execute(
        select(ChatMessage.id).where(
            and_(ChatMessage.sender_id == current_user.id, ChatMessage.id.in_(body.message_ids))
        )
    )).scalars().all()
    if not owned:
        return {"receipts": []}
    rows = (await db.execute(
        select(ChatReceipt).where(ChatReceipt.message_id.in_(owned))
    )).scalars().all()
    return {
        "receipts": [
            {"message_id": r.message_id, "member_id": r.member_id, "state": r.state}
            for r in rows
        ]
    }


@router.post("/media")
async def upload_media(conversation_id: str = Form(...), file: UploadFile = File(...),
                       current_user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """A voice note for a conversation (audio, at most 5 MB)."""
    await _member_or_403(db, conversation_id, current_user.id)
    mime = (file.content_type or "").lower()
    if not mime.startswith("audio/"):
        raise HTTPException(status.HTTP_415_UNSUPPORTED_MEDIA_TYPE, "Voice notes only")
    data = await file.read(MAX_MEDIA_BYTES + 1)
    if len(data) > MAX_MEDIA_BYTES:
        raise HTTPException(status.HTTP_413_REQUEST_ENTITY_TOO_LARGE, "Voice note is over 5 MB")
    media_id = service.uuid7()
    MEDIA_DIR.mkdir(parents=True, exist_ok=True)
    (MEDIA_DIR / media_id).write_bytes(data)
    db.add(ChatMedia(id=media_id, conversation_id=conversation_id, owner_id=current_user.id, mime=mime,
                     size=len(data), created_at=service.now_ms()))
    await db.commit()
    return {"media_id": media_id, "size": len(data), "mime": mime}


@router.get("/media/{media_id}")
async def download_media(media_id: str, current_user: Tourist = Depends(get_current_user),
                         db: AsyncSession = Depends(get_async_db)):
    media = await db.get(ChatMedia, media_id)
    if media is None:
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found")
    await _member_or_403(db, media.conversation_id, current_user.id)
    path = MEDIA_DIR / media.id
    if not path.exists():
        raise HTTPException(status.HTTP_404_NOT_FOUND, "Not found")
    return FileResponse(path, media_type=media.mime)
