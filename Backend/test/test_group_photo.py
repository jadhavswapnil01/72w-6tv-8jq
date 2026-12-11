"""Integration tests for group photos.

Runs inside the backend container against the live server:
    docker exec -w /app dtid_backend python -m pytest test/test_group_photo.py -q
"""
import io
import os
import uuid
from datetime import datetime, timedelta

import httpx
import jwt
import pytest
from PIL import Image
from sqlalchemy import select

from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.db import Tourist

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
SECRET = os.getenv("JWT_SECRET_KEY", "your-super-secret-jwt-key-change-in-production")


def _auth(tourist_id: str) -> dict:
    now = datetime.utcnow()
    token = jwt.encode({"sub": tourist_id, "iat": now, "exp": now + timedelta(minutes=10)}, SECRET, algorithm="HS256")
    return {"Authorization": f"Bearer {token}"}


async def _three_tourists() -> list[str]:
    async with AsyncSessionLocal() as db:
        ids = (await db.execute(select(Tourist.id).limit(3))).scalars().all()
    await mysql_async_engine.dispose()
    assert len(ids) == 3, "needs three tourists in the database"
    return list(ids)


def _png(w=900, h=600, color=(20, 160, 140)) -> bytes:
    buf = io.BytesIO()
    Image.new("RGB", (w, h), color).save(buf, "PNG")
    return buf.getvalue()


async def _group_with_member(http, owner, member_id) -> str:
    created = await http.post("/groups", json={"name": f"photo-test-{uuid.uuid4().hex[:6]}"}, headers=owner)
    assert created.status_code == 201, created.text
    gid = created.json()["group_id"]
    invite = (await http.post(f"/groups/{gid}/invites", headers=owner)).json()["invite_token"]
    joined = await http.post("/groups/invites/accept", json={"invite_token": invite}, headers=_auth(member_id))
    assert joined.status_code == 200, joined.text
    return gid


async def _notes(http, gid, who) -> list[str]:
    r = await http.get(f"/chat/conversations/{gid}/messages", headers=who)
    assert r.status_code == 200, r.text
    body = r.json()
    msgs = body["messages"] if isinstance(body, dict) else body
    return [m["body"] for m in msgs if m["kind"] == "system"]


@pytest.mark.asyncio
async def test_admin_sets_photo_members_see_it_and_the_chat_says_who():
    owner_id, member_id, _ = await _three_tourists()
    owner, member = _auth(owner_id), _auth(member_id)
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        gid = await _group_with_member(http, owner, member_id)
        try:
            up = await http.post(f"/groups/{gid}/photo", files={"photo": ("g.png", _png(), "image/png")}, headers=owner)
            assert up.status_code == 200, up.text
            version = up.json()["photo_version"]
            assert version > 0

            got = await http.get(f"/groups/{gid}/photo", headers=member)
            assert got.status_code == 200, got.text
            assert got.headers["content-type"] == "image/jpeg"
            img = Image.open(io.BytesIO(got.content))
            assert img.format == "JPEG" and max(img.size) <= 512, "re-encoded and made small"
            assert got.headers["etag"] == f'"{version}"'

            same = await http.get(f"/groups/{gid}/photo", headers={**member, "If-None-Match": f'"{version}"'})
            assert same.status_code == 304, "unchanged: nothing sent again"

            mine = {g["group_id"]: g for g in (await http.get("/groups/me", headers=member)).json()}
            assert mine[gid]["photo_version"] == version
            convs = {c["id"]: c for c in (await http.get("/chat/conversations", headers=member)).json()["conversations"]}
            assert convs[gid]["photo_version"] == version

            notes = await _notes(http, gid, member)
            assert any(n.endswith("changed the group photo") for n in notes), notes
        finally:
            await http.delete(f"/groups/{gid}", headers=owner)


@pytest.mark.asyncio
async def test_only_admins_change_it_and_only_members_see_it():
    owner_id, member_id, outsider_id = await _three_tourists()
    owner, member = _auth(owner_id), _auth(member_id)
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        gid = await _group_with_member(http, owner, member_id)
        try:
            denied = await http.post(f"/groups/{gid}/photo", files={"photo": ("g.png", _png(), "image/png")}, headers=member)
            assert denied.status_code == 403, denied.text
            await http.post(f"/groups/{gid}/photo", files={"photo": ("g.png", _png(), "image/png")}, headers=owner)
            hidden = await http.get(f"/groups/{gid}/photo", headers=_auth(outsider_id))
            assert hidden.status_code == 403, hidden.text
        finally:
            await http.delete(f"/groups/{gid}", headers=owner)


@pytest.mark.asyncio
async def test_not_an_image_is_refused():
    owner_id, member_id, _ = await _three_tourists()
    owner = _auth(owner_id)
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        gid = await _group_with_member(http, owner, member_id)
        try:
            bad = await http.post(f"/groups/{gid}/photo", files={"photo": ("x.png", b"not an image", "image/png")}, headers=owner)
            assert bad.status_code == 400, bad.text
        finally:
            await http.delete(f"/groups/{gid}", headers=owner)


@pytest.mark.asyncio
async def test_removing_it_says_so_and_it_is_gone():
    owner_id, member_id, _ = await _three_tourists()
    owner, member = _auth(owner_id), _auth(member_id)
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        gid = await _group_with_member(http, owner, member_id)
        try:
            await http.post(f"/groups/{gid}/photo", files={"photo": ("g.png", _png(), "image/png")}, headers=owner)
            removed = await http.delete(f"/groups/{gid}/photo", headers=owner)
            assert removed.status_code == 200, removed.text
            assert (await http.get(f"/groups/{gid}/photo", headers=member)).status_code == 404
            mine = {g["group_id"]: g for g in (await http.get("/groups/me", headers=member)).json()}
            assert mine[gid]["photo_version"] is None
            notes = await _notes(http, gid, member)
            assert any(n.endswith("removed the group photo") for n in notes), notes
        finally:
            await http.delete(f"/groups/{gid}", headers=owner)


@pytest.mark.asyncio
async def test_a_rename_is_noted_in_the_chat():
    owner_id, member_id, _ = await _three_tourists()
    owner, member = _auth(owner_id), _auth(member_id)
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        gid = await _group_with_member(http, owner, member_id)
        try:
            new = f"renamed-{uuid.uuid4().hex[:4]}"
            assert (await http.put(f"/groups/{gid}", json={"name": new}, headers=owner)).status_code == 200
            notes = await _notes(http, gid, member)
            assert any(n.endswith(f'renamed the group to "{new}"') for n in notes), notes
        finally:
            await http.delete(f"/groups/{gid}", headers=owner)
