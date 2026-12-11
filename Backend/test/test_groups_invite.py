"""Integration test for group invites (plan Task 2.1).

Runs inside the backend container against the live server:
    docker exec dtid_backend python -m pytest test/test_groups_invite.py -q
"""
import os
import time
import uuid
from datetime import datetime, timedelta

import httpx
import jwt
import pytest
from sqlalchemy import select

from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.db import Tourist

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
SECRET = os.getenv("JWT_SECRET_KEY", "your-super-secret-jwt-key-change-in-production")


def _token(tourist_id: str) -> str:
    now = datetime.utcnow()
    return jwt.encode({"sub": tourist_id, "iat": now, "exp": now + timedelta(minutes=10)},
                      SECRET, algorithm="HS256")


async def _two_tourists() -> list[str]:
    async with AsyncSessionLocal() as db:
        ids = (await db.execute(select(Tourist.id).limit(2))).scalars().all()
    await mysql_async_engine.dispose()
    assert len(ids) == 2, "needs two tourists in the database"
    return list(ids)


@pytest.mark.asyncio
async def test_admin_creates_invite_and_member_accepts():
    owner_id, joiner_id = await _two_tourists()
    owner = {"Authorization": f"Bearer {_token(owner_id)}"}
    joiner = {"Authorization": f"Bearer {_token(joiner_id)}"}
    name = f"invite-test-{uuid.uuid4().hex[:6]}"

    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        created = await http.post("/groups", json={"name": name}, headers=owner)
        assert created.status_code == 201, created.text
        group_id = created.json()["group_id"]
        try:
            invite = await http.post(f"/groups/{group_id}/invites", headers=owner)
            assert invite.status_code == 200, invite.text
            body = invite.json()
            assert body["group_name"] == name
            assert body["expires_at"] > int(time.time() * 1000)

            accepted = await http.post("/groups/invites/accept",
                                       json={"invite_token": body["invite_token"]}, headers=joiner)
            assert accepted.status_code == 200, accepted.text
            assert accepted.json()["group_name"] == name
        finally:
            await http.delete(f"/groups/{group_id}", headers=owner)


@pytest.mark.asyncio
async def test_admin_renames_group():
    owner_id, _ = await _two_tourists()
    owner = {"Authorization": f"Bearer {_token(owner_id)}"}
    name = f"rename-test-{uuid.uuid4().hex[:6]}"

    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        created = await http.post("/groups", json={"name": name}, headers=owner)
        assert created.status_code == 201, created.text
        group_id = created.json()["group_id"]
        try:
            renamed = await http.put(f"/groups/{group_id}", json={"name": name + "-x"}, headers=owner)
            assert renamed.status_code == 200, renamed.text
        finally:
            await http.delete(f"/groups/{group_id}", headers=owner)
