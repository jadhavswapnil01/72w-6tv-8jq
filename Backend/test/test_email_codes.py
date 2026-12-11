"""Sign-in by email code (spec §5.16, plan Task 6e).

    docker exec -w /app dtid_backend python -m pytest test/test_email_codes.py -q

Unit tests call server.email_codes and the auth handlers in this process (so the clock, the
environment and the mail sender can be faked); the rest go over HTTP to the running backend.
"""
import binascii
import hashlib
import json
import logging
import os
import re
import uuid

import httpx
import pytest
import pytest_asyncio
from fastapi import HTTPException
from sqlalchemy import delete, select

from helpers import bearer, make_tourists, purge_tourists
from server import email_codes
from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.crypto_utils import encrypt_json, generate_key, wrap_dek
from server.db import EmailCode, OTPPurpose, Tourist
from server.routers import auth

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")
LOGIN, REGISTRATION = OTPPurpose.LOGIN, OTPPurpose.REGISTRATION
T0 = 1_800_000_000_000  # a fixed "now", in ms


def _fresh_phone() -> str:
    return "+9199" + str(uuid.uuid4().int)[:8]


@pytest_asyncio.fixture
async def db():
    async with AsyncSessionLocal() as session:
        yield session
    await mysql_async_engine.dispose()


@pytest_asyncio.fixture
async def new_email():
    """Hands out unused addresses; removes their codes afterwards."""
    made = []

    def make() -> str:
        made.append(f"t-{uuid.uuid4().hex[:12]}@example.com")
        return made[-1]

    yield make
    async with AsyncSessionLocal() as session:
        await session.execute(delete(EmailCode).where(
            EmailCode.email_hash.in_([email_codes.email_hash(e) for e in made] or ["-"])))
        await session.commit()
    await mysql_async_engine.dispose()


async def _account(email: str | None, *, last_login: int | None = None, profile_email: str | None = None) -> str:
    """A tourist with a real encrypted profile; signs in with `email` when given."""
    (tid,) = await make_tourists(1)
    dek = generate_key()
    master = binascii.unhexlify(os.environ["MASTER_KEY"])
    async with AsyncSessionLocal() as session:
        row = await session.get(Tourist, tid)
        row.encrypted_profile = json.dumps(encrypt_json({"name": "Test", "email": profile_email or email}, dek))
        row.profile_dek_wrapped = json.dumps(wrap_dek(dek, master))
        row.email_hash = email_codes.email_hash(email) if email else None
        row.last_login = last_login
        await session.commit()
    return tid


# --- who is who ---

def test_email_is_matched_however_it_is_typed():
    assert email_codes.normalize_email(" Asha@Example.COM ") == "asha@example.com"
    assert email_codes.email_hash(" Asha@Example.COM ") == email_codes.email_hash("asha@example.com")
    assert re.fullmatch(r"[0-9a-f]{64}", email_codes.email_hash("asha@example.com"))
    assert email_codes.email_hash("asha@example.com") != hashlib.sha256(b"asha@example.com").hexdigest(), "peppered"


# --- codes ---

@pytest.mark.asyncio
async def test_a_code_works_once(db, new_email):
    email = new_email()
    code = await email_codes.issue_code(db, email, LOGIN)
    await db.commit()
    assert re.fullmatch(r"\d{6}", code)
    await email_codes.check_code(db, email, LOGIN, code)
    with pytest.raises(HTTPException) as again:
        await email_codes.check_code(db, email, LOGIN, code)
    assert again.value.status_code == 400


@pytest.mark.asyncio
async def test_a_code_works_only_for_its_purpose(db, new_email):
    email = new_email()
    code = await email_codes.issue_code(db, email, REGISTRATION)
    await db.commit()
    with pytest.raises(HTTPException) as wrong:
        await email_codes.check_code(db, email, LOGIN, code)
    assert wrong.value.status_code == 400
    await email_codes.check_code(db, email, REGISTRATION, code)


@pytest.mark.asyncio
async def test_five_wrong_tries_end_the_code(db, new_email):
    email = new_email()
    code = await email_codes.issue_code(db, email, LOGIN)
    await db.commit()
    wrong = "000000" if code != "000000" else "111111"
    for _ in range(5):
        with pytest.raises(HTTPException) as e:
            await email_codes.check_code(db, email, LOGIN, wrong)
        assert e.value.status_code == 400
    with pytest.raises(HTTPException) as e:
        await email_codes.check_code(db, email, LOGIN, code)
    assert e.value.status_code == 429


def test_codes_last_ten_minutes_unless_configured():
    assert email_codes.lifetime_minutes(None) == 10
    assert email_codes.lifetime_minutes("15") == 15
    assert email_codes.lifetime_minutes("soon") == 10
    assert email_codes.lifetime_minutes("0") == 10


@pytest.mark.asyncio
async def test_a_code_expires_after_its_lifetime(db, new_email, monkeypatch):
    monkeypatch.setattr(email_codes, "_now_ms", lambda: T0)
    minutes = await email_codes.code_lifetime(db)  # 10, or the otp_expiry_minutes setting
    fresh, stale = new_email(), new_email()
    fresh_code = await email_codes.issue_code(db, fresh, LOGIN)
    stale_code = await email_codes.issue_code(db, stale, LOGIN)
    await db.commit()
    monkeypatch.setattr(email_codes, "_now_ms", lambda: T0 + minutes * 60_000 - 1_000)
    await email_codes.check_code(db, fresh, LOGIN, fresh_code)
    monkeypatch.setattr(email_codes, "_now_ms", lambda: T0 + minutes * 60_000 + 1)
    with pytest.raises(HTTPException) as e:
        await email_codes.check_code(db, stale, LOGIN, stale_code)
    assert e.value.status_code == 400
    assert "expired" in e.value.detail


@pytest.mark.asyncio
async def test_a_second_code_within_60_s_is_refused(db, new_email, monkeypatch):
    email = new_email()
    monkeypatch.setattr(email_codes, "_now_ms", lambda: T0)
    first = await email_codes.issue_code(db, email, LOGIN)
    await db.commit()
    monkeypatch.setattr(email_codes, "_now_ms", lambda: T0 + 15_000)
    with pytest.raises(HTTPException) as e:
        await email_codes.issue_code(db, email, LOGIN)
    assert e.value.status_code == 429
    assert "45 s" in e.value.detail
    monkeypatch.setattr(email_codes, "_now_ms", lambda: T0 + 60_000)
    second = await email_codes.issue_code(db, email, LOGIN)
    await db.commit()
    if second != first:
        with pytest.raises(HTTPException):
            await email_codes.check_code(db, email, LOGIN, first)  # the new code replaces the old
    await email_codes.check_code(db, email, LOGIN, second)


# --- endpoints ---

@pytest.mark.asyncio
async def test_empty_code_never_signs_in(new_email):
    email = new_email()
    tid = await _account(email)
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            for body in ({"email": email, "otp": ""}, {"email": email, "otp": "   "}, {"email": email}):
                r = await http.post("/auth/login", json=body)
                assert r.status_code in (400, 422), (body, r.status_code, r.text)
    finally:
        await purge_tourists([tid])
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
async def test_login_with_the_emailed_code_signs_in(new_email):
    email = new_email()
    tid = await _account(email)
    try:
        async with AsyncSessionLocal() as session:
            code = await email_codes.issue_code(session, email, LOGIN)
            await session.commit()
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            r = await http.post("/auth/login", json={"email": email.upper(), "otp": code})
            assert r.status_code == 200, r.text
            assert r.json()["token_id"] == tid and r.json()["access_token"]
            again = await http.post("/auth/login", json={"email": email, "otp": code})
            assert again.status_code == 400, "a code works once"
    finally:
        await purge_tourists([tid])
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
async def test_login_for_an_unknown_email_says_so(new_email):
    async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
        r = await http.post("/auth/send-otp", json={"email": new_email(), "purpose": "LOGIN"})
    assert r.status_code == 400, r.text
    assert r.json()["detail"] == "No account uses this email yet. Create one first."


@pytest.mark.asyncio
async def test_registration_for_a_taken_email_says_so(new_email):
    email = new_email()
    tid = await _account(email)
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            r = await http.post("/auth/send-otp", json={"email": email.upper(), "purpose": "REGISTRATION"})
        assert r.status_code == 409, r.text
        assert r.json()["detail"] == "An account already uses this email. Sign in instead."
    finally:
        await purge_tourists([tid])
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
async def test_register_with_the_emailed_code_creates_the_account(new_email):
    email, phone = new_email(), _fresh_phone()
    async with AsyncSessionLocal() as session:
        code = await email_codes.issue_code(session, email, REGISTRATION)
        await session.commit()
    created = []
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=60) as http:
            r = await http.post("/auth/register", json={
                "email": f"  {email.upper()} ", "otp": code, "mobile_number": phone,
                "registration_data": {"name": "Test Person"},
            })
        assert r.status_code == 200, r.text
        created.append(r.json()["token_id"])
        assert r.json()["user_info"]["email"] == email
        async with AsyncSessionLocal() as session:
            row = await session.get(Tourist, created[0])
            assert row.email_hash == email_codes.email_hash(email)
            assert row.mobile_hash == auth.get_mobile_hash(phone)
    finally:
        await purge_tourists(created)
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
async def test_register_for_a_taken_phone_says_so(new_email):
    phone = _fresh_phone()
    owner = await _account(new_email())
    async with AsyncSessionLocal() as session:
        row = await session.get(Tourist, owner)
        row.mobile_hash = auth.get_mobile_hash(phone)
        await session.commit()
    email = new_email()
    async with AsyncSessionLocal() as session:
        code = await email_codes.issue_code(session, email, REGISTRATION)
        await session.commit()
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=60) as http:
            r = await http.post("/auth/register", json={
                "email": email, "otp": code, "mobile_number": phone, "registration_data": {"name": "Test"},
            })
        assert r.status_code == 409, r.text
        assert r.json()["detail"] == "This number is already on another account."
    finally:
        await purge_tourists([owner])
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
async def test_dev_without_smtp_logs_the_code(db, new_email, monkeypatch, caplog):
    monkeypatch.delenv("SMTP_HOST", raising=False)
    monkeypatch.setenv("ENVIRONMENT", "development")
    email = new_email()
    with caplog.at_level(logging.WARNING, logger="server.email_codes"):
        result = await auth.send_otp(auth.SendOTPRequest(email=email, purpose="REGISTRATION"), db=db)
    assert result["success"] is True
    warnings = [r.getMessage() for r in caplog.records if r.levelno == logging.WARNING]
    codes = [c for line in warnings for c in re.findall(r"\b\d{6}\b", line)]
    assert codes, warnings
    await email_codes.check_code(db, email, REGISTRATION, codes[-1])  # the logged code is the real one


@pytest.mark.asyncio
async def test_production_without_smtp_refuses(db, new_email, monkeypatch):
    monkeypatch.delenv("SMTP_HOST", raising=False)
    monkeypatch.setenv("ENVIRONMENT", "production")
    with pytest.raises(HTTPException) as e:
        await auth.send_otp(auth.SendOTPRequest(email=new_email(), purpose="REGISTRATION"), db=db)
    assert e.value.status_code == 503
    assert e.value.detail == "Email sign-in isn't set up yet."


@pytest.mark.asyncio
async def test_a_failed_send_can_be_retried_at_once(db, new_email, monkeypatch):
    monkeypatch.setenv("SMTP_HOST", "smtp.example.invalid")
    email = new_email()

    def refuse(to, code, minutes):
        raise email_codes.EmailSendFailed("connection refused")

    monkeypatch.setattr(email_codes, "send_code_mail", refuse)
    with pytest.raises(HTTPException) as e:
        await auth.send_otp(auth.SendOTPRequest(email=email, purpose="REGISTRATION"), db=db)
    assert e.value.status_code == 503
    stored = await db.execute(select(EmailCode).where(EmailCode.email_hash == email_codes.email_hash(email)))
    assert stored.first() is None, "no code is kept when the mail did not go"

    sent = []
    monkeypatch.setattr(email_codes, "send_code_mail", lambda to, code, minutes: sent.append((to, code, minutes)))
    result = await auth.send_otp(auth.SendOTPRequest(email=email, purpose="REGISTRATION"), db=db)
    assert result["success"] is True
    assert sent and sent[0][0] == email
    await email_codes.check_code(db, email, REGISTRATION, sent[0][1])


def test_the_mail_names_the_code_and_its_lifetime():
    message = email_codes.compose_code_mail("asha@example.com", "482913", 15, sender="Saarthi <no-reply@example.com>")
    assert message["Subject"] == "482913 is your Saarthi code"
    assert message["To"] == "asha@example.com"
    text = message.get_body(preferencelist=("plain",)).get_content()
    html = message.get_body(preferencelist=("html",)).get_content()
    for body in (text, html):
        assert "482913" in body
        assert "15 minutes" in body
        assert "ignore" in body.lower()


@pytest.mark.asyncio
async def test_backfill_keeps_the_newest_login(db, new_email):
    email = new_email()
    older = await _account(None, last_login=1_000, profile_email=email.upper())
    newer = await _account(None, last_login=2_000, profile_email=email)
    try:
        await email_codes.backfill_email_hashes(db)
        rows = dict((await db.execute(
            select(Tourist.id, Tourist.email_hash).where(Tourist.id.in_([older, newer])))).all())
        assert rows[newer] == email_codes.email_hash(email)
        assert rows[older] is None
    finally:
        await purge_tourists([older, newer])


@pytest.mark.asyncio
async def test_check_available_reports_both(new_email):
    email, phone = new_email(), _fresh_phone()
    tid = await _account(email)
    async with AsyncSessionLocal() as session:
        row = await session.get(Tourist, tid)
        row.mobile_hash = auth.get_mobile_hash(phone)
        await session.commit()
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            both = await http.post("/auth/check-available", json={"email": email.upper(), "mobile_number": phone})
            neither = await http.post("/auth/check-available", json={"email": new_email(), "mobile_number": _fresh_phone()})
        assert both.json() == {"email_taken": True, "phone_taken": True}, both.text
        assert neither.json() == {"email_taken": False, "phone_taken": False}, neither.text
    finally:
        await purge_tourists([tid])
        await mysql_async_engine.dispose()


# --- the sign-in email on the profile ---

@pytest.mark.asyncio
async def test_the_sign_in_email_cannot_be_changed_on_the_profile(new_email):
    email = new_email()
    tid = await _account(email)
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            same = await http.put("/auth/update-profile", json={"email": email.upper()}, headers=bearer(tid))
            other = await http.put("/auth/update-profile", json={"email": new_email()}, headers=bearer(tid))
        assert same.status_code == 200, same.text
        assert other.status_code == 400, other.text
        assert other.json()["detail"] == "Your email is how you sign in, so it can't be changed here."
    finally:
        await purge_tourists([tid])
        await mysql_async_engine.dispose()


@pytest.mark.asyncio
async def test_an_account_without_a_sign_in_email_can_add_one(new_email):
    taken = new_email()
    holder = await _account(taken)
    tid = await _account(None)
    email = new_email()
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            clash = await http.put("/auth/update-profile", json={"email": taken}, headers=bearer(tid))
            added = await http.put("/auth/update-profile", json={"email": email}, headers=bearer(tid))
        assert clash.status_code == 409, clash.text
        assert added.status_code == 200, added.text
        async with AsyncSessionLocal() as session:
            assert (await session.get(Tourist, tid)).email_hash == email_codes.email_hash(email)
    finally:
        await purge_tourists([holder, tid])
        await mysql_async_engine.dispose()
