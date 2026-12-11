"""Throwaway tourists for integration tests, so tests never notify real users."""
import hashlib
import os
import time
import uuid
from datetime import datetime, timedelta

import jwt
from sqlalchemy import text

from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.db import Tourist

SECRET = os.getenv("JWT_SECRET_KEY", "your-super-secret-jwt-key-change-in-production")


def bearer(tourist_id: str) -> dict:
    now = datetime.utcnow()
    token = jwt.encode({"sub": tourist_id, "iat": now, "exp": now + timedelta(minutes=15)}, SECRET, algorithm="HS256")
    return {"Authorization": f"Bearer {token}"}


async def make_tourists(n: int) -> list[str]:
    now = int(time.time() * 1000)
    ids = []
    async with AsyncSessionLocal() as db:
        for _ in range(n):
            tid = f"test-{uuid.uuid4().hex[:20]}"
            db.add(Tourist(
                id=tid, ble_hash=tid[-6:], mobile_hash=hashlib.sha256(tid.encode()).hexdigest(),
                encrypted_profile="{}", profile_dek_wrapped="{}", profile_hash="0" * 64,
                pointer=f"local:{tid}", valid_from=now, valid_till=now + 86_400_000, created_at=now,
            ))
            ids.append(tid)
        await db.commit()
    return ids


async def purge_tourists(ids: list[str]) -> None:
    if not ids:
        return
    params = {f"t{i}": t for i, t in enumerate(ids)}
    in_clause = "(" + ",".join(f":t{i}" for i in range(len(ids))) + ")"
    statements = [
        f"DELETE FROM chat_messages WHERE sender_id IN {in_clause}",
        f"DELETE FROM chat_participants WHERE tourist_id IN {in_clause}",
        f"DELETE FROM mesh_sos_sessions WHERE tourist_id IN {in_clause}",
        f"DELETE FROM mesh_identities WHERE tourist_id IN {in_clause}",
        f"DELETE FROM group_invites WHERE issued_by_id IN {in_clause} OR used_by_id IN {in_clause}",
        f"DELETE FROM group_members WHERE group_id IN (SELECT id FROM tourist_groups WHERE owner_id IN {in_clause})",
        f"DELETE FROM group_keys WHERE group_id IN (SELECT id FROM tourist_groups WHERE owner_id IN {in_clause})",
        f"DELETE FROM group_members WHERE tourist_id IN {in_clause}",
        f"DELETE FROM tourist_groups WHERE owner_id IN {in_clause}",
        f"DELETE FROM alerts WHERE tourist_id IN {in_clause}",
        f"DELETE FROM live_share_sessions WHERE tourist_id IN {in_clause}",
        f"DELETE FROM tourists WHERE id IN {in_clause}",
    ]
    async with AsyncSessionLocal() as db:
        for sql in statements:
            try:
                await db.execute(text(sql), params)
                await db.commit()
            except Exception:
                await db.rollback()
    await mysql_async_engine.dispose()
