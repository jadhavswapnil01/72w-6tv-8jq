"""Backend side of the Saarthi mesh: identities, group keys and relayed SOS handling."""
from __future__ import annotations

import asyncio
import base64
import hmac
import logging
import os
import secrets
import time
from typing import Optional

from sqlalchemy import and_, select
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from ..db import (Alert, AlertSeverity, AlertStatus, AlertType, GroupKey, GroupMember, LiveShareSession,
                  MeshIdentity, MeshSosSession, SessionStatus, Tourist, TouristGroup)
from ..notifications import send_notification_to_user
from ..redis_client import redis_pubsub
from . import codec

logger = logging.getLogger(__name__)

STALE_MINUTES = 24 * 60
_background: set = set()


def now_ms() -> int:
    return int(time.time() * 1000)


def b64(data: bytes) -> str:
    return base64.b64encode(data).decode()


def _spawn(coro) -> None:
    task = asyncio.create_task(coro)
    _background.add(task)
    task.add_done_callback(_background.discard)


# ---------------------------------------------------------------- identities / keys

async def ensure_identity(db: AsyncSession, tourist_id: str) -> MeshIdentity:
    ident = await db.get(MeshIdentity, tourist_id)
    if ident:
        return ident
    for _ in range(32):
        mesh_id = secrets.randbelow(2 ** 24 - 1) + 1
        taken = (await db.execute(select(MeshIdentity.tourist_id).where(MeshIdentity.mesh_id == mesh_id))).first()
        if not taken:
            break
    ident = MeshIdentity(tourist_id=tourist_id, mesh_id=mesh_id, mesh_key=os.urandom(16),
                         release_key=os.urandom(16), created_at=now_ms())
    db.add(ident)
    try:
        await db.commit()
    except IntegrityError:            # concurrent first request created it
        await db.rollback()
        ident = await db.get(MeshIdentity, tourist_id)
    return ident


async def ensure_group_key(db: AsyncSession, group_id: str) -> GroupKey:
    key = await db.get(GroupKey, group_id)
    if key:
        return key
    key = GroupKey(group_id=group_id, key=os.urandom(16), version=1, rotated_at=now_ms())
    db.add(key)
    try:
        await db.commit()
    except IntegrityError:
        await db.rollback()
        key = await db.get(GroupKey, group_id)
    return key


async def rotate_group_key(db: AsyncSession, group_id: str) -> GroupKey:
    """Rotate a group's symmetric mesh key so removed/left members can no longer decode traffic."""
    key = await db.get(GroupKey, group_id)
    if key is None:
        return await ensure_group_key(db, group_id)
    # Members offline during the rotation still send under the old key for a while: keep the last few.
    old = list(key.history or [])
    old.insert(0, {"v": key.version or 1, "key": key.key.hex(), "at": key.rotated_at})
    key.history = old[:3]
    key.key = os.urandom(16)
    key.version = (key.version or 1) + 1
    key.rotated_at = now_ms()
    await db.commit()
    return key


async def display_name(tourist: Optional[Tourist]) -> str:
    from ..routers.groups import get_decrypted_user_name
    try:
        return await get_decrypted_user_name(tourist)
    except Exception:
        return "A traveller"


# ---------------------------------------------------------------- SOS sessions

async def _owner_groups_members(db: AsyncSession, owner_id: str) -> list[tuple[TouristGroup, list[str]]]:
    groups = (await db.execute(
        select(TouristGroup).join(GroupMember, GroupMember.group_id == TouristGroup.id)
        .where(GroupMember.tourist_id == owner_id))).scalars().all()
    out = []
    for g in groups:
        if not (g.settings or {}).get("auto_share_sos", True):
            continue
        members = (await db.execute(select(GroupMember.tourist_id).where(
            and_(GroupMember.group_id == g.id, GroupMember.tourist_id != owner_id)))).scalars().all()
        out.append((g, list(members)))
    return out


async def _notify_groups(owner_id: str, title_fmt: str, body: str, data: dict) -> None:
    from ..async_db import AsyncSessionLocal
    try:
        async with AsyncSessionLocal() as db:
            targets = await _owner_groups_members(db, owner_id)
        notified = set()
        for group, members in targets:
            for member in members:
                if member in notified:
                    continue
                notified.add(member)
                await send_notification_to_user(member, title_fmt.format(group=group.name), body,
                                                {**data, "group_id": group.id})
    except Exception as e:
        logger.error(f"[MESH] group notification failed: {e}")


async def _create_alert(db: AsyncSession, owner: Tourist, rec: codec.SosRecord, relay_user_id: str,
                        relay_lat: Optional[float], relay_lon: Optional[float]) -> Alert:
    from ..routers.alerts import generate_session_id
    existing = (await db.execute(select(Alert).where(and_(
        Alert.tourist_id == owner.id, Alert.alert_type == AlertType.SOS,
        Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]))))).scalars().first()
    if existing:
        existing.location_lat, existing.location_lon = rec.lat, rec.lon
        return existing
    ts = now_ms()
    live_session_id = generate_session_id()
    db.add(LiveShareSession(id=live_session_id, tourist_id=owner.id, sampling_rate_seconds=5,
                            shared_with={"authorities": ["POLICE", "RESCUE", "MEDICAL"], "groups": [],
                                         "emergency_contacts": True},
                            status=SessionStatus.ACTIVE, start_ts=ts))
    alert = Alert(
        tourist_id=owner.id, alert_type=AlertType.SOS, severity=AlertSeverity.CRITICAL,
        title=f"Mesh SOS - {await display_name(owner)}",
        description=f"{codec.KIND_NAMES.get(rec.kind, 'GENERAL').title()} emergency relayed over the Saarthi Bluetooth mesh.",
        status=AlertStatus.ACTIVE, location_lat=rec.lat, location_lon=rec.lon,
        live_session_id=live_session_id, created_at=ts,
        extra_data={"relay_source": "SAARTHI_MESH", "is_relayed_emergency": True, "kind": codec.KIND_NAMES.get(rec.kind),
                    "battery_pct": rec.battery_pct, "hop": rec.hop, "relay_user_id": relay_user_id,
                    "relay_lat": relay_lat, "relay_lon": relay_lon, "sid": rec.sid.hex(),
                    "owner_time_ms": rec.minutes * 60_000},
    )
    db.add(alert)
    await db.flush()
    return alert


async def _handle_sos(db: AsyncSession, frame: bytes, relay_user_id: str, relay_lat, relay_lon) -> dict:
    if len(frame) != codec.SOS_LEN:
        return {"status": "invalid"}
    ident = (await db.execute(select(MeshIdentity).where(
        MeshIdentity.mesh_id == codec.sos_mesh_id(frame)))).scalars().first()
    if not ident:
        return {"status": "unknown"}
    now_min = int(time.time() // 60)
    try:
        rec = codec.decode_sos(frame, ident.mesh_key, now_min)
    except codec.MeshError:
        return {"status": "invalid"}
    s1, _, s3, c0 = codec.release_chain(ident.release_key, rec.sid)
    if not hmac.compare_digest(c0, rec.c0):
        return {"status": "invalid"}
    if rec.minutes < now_min - STALE_MINUTES:
        return {"status": "stale"}

    session = (await db.execute(select(MeshSosSession).where(and_(
        MeshSosSession.tourist_id == ident.tourist_id, MeshSosSession.sid == rec.sid)))).scalars().first()
    if session and session.status != "ACTIVE":
        return {"status": "cancelled", "stop": b64(codec.encode_stop(codec.STOP_CANCEL_ACK, rec.sid, s3))}

    ts = now_ms()
    if session:
        session.relay_count += 1
        session.updated_at = ts
        if session.last_minutes is None or rec.minutes >= session.last_minutes:
            session.last_lat, session.last_lon, session.last_minutes = rec.lat, rec.lon, rec.minutes
            if session.alert_id:
                alert = await db.get(Alert, session.alert_id)
                if alert and alert.status == AlertStatus.ACTIVE:
                    alert.location_lat, alert.location_lon = rec.lat, rec.lon
        await db.commit()
        return {"status": "duplicate", "stop": b64(codec.encode_stop(codec.STOP_ACK, rec.sid, s1))}

    owner = await db.get(Tourist, ident.tourist_id)
    alert = await _create_alert(db, owner, rec, relay_user_id, relay_lat, relay_lon)
    db.add(MeshSosSession(tourist_id=owner.id, sid=rec.sid, alert_id=alert.id, status="ACTIVE", kind=rec.kind,
                          last_lat=rec.lat, last_lon=rec.lon, last_minutes=rec.minutes, relay_count=1,
                          created_at=ts, updated_at=ts))
    await db.commit()
    logger.critical(f"[MESH] SOS {rec.sid.hex()} of {owner.id} relayed by {relay_user_id} -> alert {alert.id}")

    name = await display_name(owner)
    _spawn(_notify_groups(owner.id, "SOS Alert: {group}", f"{name} needs help (relayed over Bluetooth).",
                          {"type": "group_sos", "alert_id": alert.id, "live_session_id": alert.live_session_id,
                           "latitude": rec.lat, "longitude": rec.lon}))
    _spawn(redis_pubsub.publish_sos(tourist_id=owner.id, alert_id=alert.id, location={
        "latitude": rec.lat, "longitude": rec.lon,
        "relay_info": {"relayed_by": relay_user_id, "via": "saarthi_mesh", "hop": rec.hop}}))
    return {"status": "accepted", "stop": b64(codec.encode_stop(codec.STOP_ACK, rec.sid, s1))}


async def close_session(db: AsyncSession, session: MeshSosSession, status: str, reason: str) -> None:
    """Mark a session closed and resolve its alert (if still open)."""
    ts = now_ms()
    session.status, session.updated_at = status, ts
    if not session.alert_id:
        return
    alert = await db.get(Alert, session.alert_id)
    if not alert or alert.status not in (AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE):
        return
    alert.status, alert.resolved_at = AlertStatus.RESOLVED, ts
    alert.extra_data = {**(alert.extra_data or {}), "resolution": reason}
    if alert.live_session_id:
        live = await db.get(LiveShareSession, alert.live_session_id)
        if live and live.status == SessionStatus.ACTIVE:
            live.status, live.end_ts = SessionStatus.ENDED, ts


async def _handle_stop(db: AsyncSession, frame: bytes) -> dict:
    try:
        stop = codec.decode_stop(frame)
    except codec.MeshError:
        return {"status": "invalid"}
    if stop.subtype != codec.STOP_CANCEL:
        return {"status": "ignored"}
    sessions = (await db.execute(select(MeshSosSession).where(MeshSosSession.sid == stop.sid))).scalars().all()
    for session in sessions:
        ident = await db.get(MeshIdentity, session.tourist_id)
        if not ident:
            continue
        _, _, s3, c0 = codec.release_chain(ident.release_key, stop.sid)
        if not codec.verify_stop(codec.STOP_CANCEL, stop.secret, c0):
            continue
        if session.status == "ACTIVE":
            await close_session(db, session, "CANCELLED", "cancelled_by_owner_via_mesh")
            await db.commit()
            owner = await db.get(Tourist, session.tourist_id)
            name = await display_name(owner)
            _spawn(_notify_groups(session.tourist_id, "SOS cancelled: {group}", f"{name} cancelled their SOS.",
                                  {"type": "sos_resolved", "alert_id": session.alert_id}))
            if session.alert_id:
                _spawn(redis_pubsub.publish_alert_update(session.alert_id, "RESOLVED"))
        return {"status": "cancelled", "stop": b64(codec.encode_stop(codec.STOP_CANCEL_ACK, stop.sid, s3))}
    return {"status": "invalid" if sessions else "unknown"}


async def process_relay(db: AsyncSession, relay_user_id: str, packets: list[bytes],
                        relay_lat: Optional[float] = None, relay_lon: Optional[float] = None) -> list[dict]:
    results: list[dict] = []
    for packet in packets:
        try:
            frames = codec.split_frames(packet)
        except codec.MeshError:
            results.append({"status": "invalid"})
            continue
        for frame in frames:
            try:
                t = codec.frame_type(frame)
                if t == codec.TYPE_SOS:
                    results.append(await _handle_sos(db, frame, relay_user_id, relay_lat, relay_lon))
                elif t == codec.TYPE_STOP:
                    results.append(await _handle_stop(db, frame))
                else:
                    results.append({"status": "ignored"})
            except codec.MeshError:
                results.append({"status": "invalid"})
    return [{"index": i, "status": r["status"], "stop": r.get("stop")} for i, r in enumerate(results)]


async def link_online_sos(db: AsyncSession, tourist_id: str, sid_hex: str, alert_id: int,
                          lat: float, lon: float) -> None:
    """The owner's own device reported this SOS online: relays of the same sid get ACKs, not a new alert."""
    try:
        sid = bytes.fromhex(sid_hex)
    except ValueError:
        return
    if len(sid) != 4:
        return
    ts = now_ms()
    session = (await db.execute(select(MeshSosSession).where(and_(
        MeshSosSession.tourist_id == tourist_id, MeshSosSession.sid == sid)))).scalars().first()
    if session:
        session.alert_id, session.status, session.updated_at = alert_id, "ACTIVE", ts
    else:
        db.add(MeshSosSession(tourist_id=tourist_id, sid=sid, alert_id=alert_id, status="ACTIVE",
                              last_lat=lat, last_lon=lon, last_minutes=int(time.time() // 60),
                              relay_count=0, created_at=ts, updated_at=ts))


async def close_sessions_for_alert(db: AsyncSession, alert_id: int, status: str) -> None:
    sessions = (await db.execute(select(MeshSosSession).where(and_(
        MeshSosSession.alert_id == alert_id, MeshSosSession.status == "ACTIVE")))).scalars().all()
    for s in sessions:
        s.status, s.updated_at = status, now_ms()
