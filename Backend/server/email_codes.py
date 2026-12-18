"""Sign-in codes sent to the account's email (spec §5.16).

The email address is who you are: `tourists.email_hash` holds its peppered SHA-256 (the scheme
`mobile_hash` uses). A code is 6 digits from `secrets`, kept as a SHA-256 and compared in
constant time. There is one live code per email and purpose; it lasts 10 minutes (the
`otp_expiry_minutes` setting overrides), five wrong tries end it, a new one can be asked for at
most once every 60 s, and it works once.

Mail goes out over SMTP (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD`, `SMTP_FROM`,
`SMTP_SECURITY` = starttls | ssl). Without `SMTP_HOST` outside production the code is written to
the log at WARNING instead: the development path. In production that is a 503.
"""
import asyncio
import binascii
import hashlib
import hmac
import json
import logging
import math
import os
import secrets
import smtplib
import ssl
import time
from email.message import EmailMessage
from typing import Optional

from fastapi import HTTPException, status
from fastapi.concurrency import run_in_threadpool
from sqlalchemy import select, update
from sqlalchemy.exc import IntegrityError
from sqlalchemy.ext.asyncio import AsyncSession

from .crypto_utils import decrypt_json, unwrap_dek
from .db import EmailCode, OTPPurpose, SystemConfig, Tourist

logger = logging.getLogger(__name__)

DEFAULT_LIFETIME_MINUTES = 10
MAX_WRONG_TRIES = 5
RESEND_GAP_MS = 60_000
SEND_TIMEOUT_S = 15


class EmailNotConfigured(Exception):
    """No mail server is configured (SMTP_HOST unset, or the settings are incomplete)."""


class EmailSendFailed(Exception):
    """The mail server could not be reached or refused the mail."""


def _now_ms() -> int:
    return int(time.time() * 1000)


# --- who is who ---

def normalize_email(raw: str) -> str:
    """Trimmed and lower-case: the form an address is matched in."""
    return (raw or "").strip().lower()


def email_hash(email: str) -> str:
    """Peppered SHA-256 of the normalized email (the scheme mobile_hash uses)."""
    pepper = os.getenv("MOBILE_HASH_PEPPER", "CHANGE_IN_PRODUCTION_VERY_SECRET")
    return hashlib.sha256(normalize_email(email).encode("utf-8") + pepper.encode("utf-8")).hexdigest()


async def email_has_account(db: AsyncSession, email: str) -> bool:
    row = await db.execute(select(Tourist.id).where(Tourist.email_hash == email_hash(email)).limit(1))
    return row.first() is not None


# --- codes ---

def _code_hash(code: str) -> str:
    return hashlib.sha256(code.encode("utf-8")).hexdigest()


def lifetime_minutes(setting: Optional[str]) -> int:
    """Minutes a code lasts: the setting when it is a positive whole number, else 10."""
    try:
        minutes = int(str(setting).strip())
    except (TypeError, ValueError):
        return DEFAULT_LIFETIME_MINUTES
    return minutes if minutes > 0 else DEFAULT_LIFETIME_MINUTES


async def code_lifetime(db: AsyncSession) -> int:
    row = (await db.execute(
        select(SystemConfig.config_value).where(SystemConfig.config_key == "otp_expiry_minutes"))).first()
    return lifetime_minutes(row[0] if row else None)


async def issue_code(db: AsyncSession, email: str, purpose: OTPPurpose) -> str:
    """A new code for (email, purpose), replacing any older one; 429 within 60 s of the last.

    Not committed: the caller commits once the mail has gone, so a failed send leaves nothing
    behind and can be retried at once.
    """
    key = email_hash(email)
    now = _now_ms()
    row = (await db.execute(
        select(EmailCode).where(EmailCode.email_hash == key, EmailCode.purpose == purpose))).scalars().first()
    if row is not None and now - row.created_at < RESEND_GAP_MS:
        wait = math.ceil((RESEND_GAP_MS - (now - row.created_at)) / 1000)
        raise HTTPException(status.HTTP_429_TOO_MANY_REQUESTS, f"Please wait {wait} s before asking for another code.")
    code = f"{secrets.randbelow(1_000_000):06d}"
    expires_at = now + await code_lifetime(db) * 60_000
    if row is None:
        db.add(EmailCode(email_hash=key, purpose=purpose, code_hash=_code_hash(code), attempts=0,
                         created_at=now, expires_at=expires_at))
    else:
        row.code_hash, row.attempts, row.created_at, row.expires_at = _code_hash(code), 0, now, expires_at
    try:
        await db.flush()
    except IntegrityError:  # another request for the same address won the race
        await db.rollback()
        raise HTTPException(status.HTTP_429_TOO_MANY_REQUESTS, "Please wait 60 s before asking for another code.")
    return code


async def check_code(db: AsyncSession, email: str, purpose: OTPPurpose, code: str) -> None:
    """Passes once for the right live code. Raises 400 (wrong, expired, none waiting) or 429
    (five wrong tries). Commits: a wrong try must count, and a right code is spent."""
    given = (code or "").strip()
    row = (await db.execute(
        select(EmailCode)
        .where(EmailCode.email_hash == email_hash(email), EmailCode.purpose == purpose)
        .with_for_update())).scalars().first()
    refusal = None
    if row is None:
        refusal = (status.HTTP_400_BAD_REQUEST, "No code is waiting for this email. Ask for a new one.")
    elif row.attempts >= MAX_WRONG_TRIES:
        refusal = (status.HTTP_429_TOO_MANY_REQUESTS, "Too many wrong codes. Ask for a new one.")
    elif _now_ms() > row.expires_at:
        refusal = (status.HTTP_400_BAD_REQUEST, "This code has expired. Ask for a new one.")
    if refusal:
        await db.rollback()  # let go of the row lock before answering
        raise HTTPException(*refusal)
    if not given or not hmac.compare_digest(_code_hash(given), row.code_hash):
        row.attempts += 1
        await db.commit()
        raise HTTPException(status.HTTP_400_BAD_REQUEST, "That code isn't right. Check the email and try again.")
    await db.delete(row)
    await db.commit()


# --- mail ---

def compose_code_mail(to: str, code: str, minutes: int, *, sender: str) -> EmailMessage:
    message = EmailMessage()
    message["Subject"] = f"{code} is your Saarthi code"
    message["From"] = sender
    message["To"] = to
    message.set_content(
        f"Your Saarthi code is {code}\n\n"
        f"It lasts {minutes} minutes and works once.\n\n"
        "If you didn't ask for this code, you can ignore this email. "
        "No one can sign in without it.\n"
    )
    message.add_alternative(f"""\
<!doctype html>
<html lang="en">
  <body style="margin:0;padding:24px;background:#f4f6f8;font-family:Arial,Helvetica,sans-serif;color:#1b1f24;">
    <table role="presentation" width="100%" cellspacing="0" cellpadding="0">
      <tr><td align="center">
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0"
               style="max-width:440px;background:#ffffff;border-radius:16px;padding:32px;">
          <tr><td style="font-size:16px;line-height:24px;">Your Saarthi code is</td></tr>
          <tr><td style="padding:12px 0 16px;font-size:36px;line-height:44px;font-weight:bold;letter-spacing:8px;">{code}</td></tr>
          <tr><td style="font-size:15px;line-height:22px;">It lasts {minutes} minutes and works once.</td></tr>
          <tr><td style="padding-top:24px;font-size:13px;line-height:20px;color:#5b6570;">
            If you didn't ask for this code, you can ignore this email. No one can sign in without it.
          </td></tr>
        </table>
      </td></tr>
    </table>
  </body>
</html>
""", subtype="html")
    return message


def _mail_settings() -> tuple:
    host = os.getenv("SMTP_HOST", "").strip()
    if not host:
        raise EmailNotConfigured("SMTP_HOST is not set")
    security = os.getenv("SMTP_SECURITY", "starttls").strip().lower()
    if security not in ("starttls", "ssl"):
        raise EmailNotConfigured("SMTP_SECURITY must be starttls or ssl")
    port = int(os.getenv("SMTP_PORT") or (465 if security == "ssl" else 587))
    user = os.getenv("SMTP_USER", "").strip()
    sender = os.getenv("SMTP_FROM", "").strip() or user
    if not sender:
        raise EmailNotConfigured("SMTP_FROM is not set")
    return host, security, port, user, sender


def _send(message: EmailMessage, host: str, security: str, port: int, user: str) -> None:
    context = ssl.create_default_context()
    try:
        if security == "ssl":
            smtp = smtplib.SMTP_SSL(host, port, timeout=SEND_TIMEOUT_S, context=context)
        else:
            smtp = smtplib.SMTP(host, port, timeout=SEND_TIMEOUT_S)
        with smtp:
            if security == "starttls":
                smtp.starttls(context=context)
            if user:
                smtp.login(user, os.getenv("SMTP_PASSWORD", ""))
            smtp.send_message(message)
    except (smtplib.SMTPException, OSError) as e:
        raise EmailSendFailed(f"{type(e).__name__}: {e}") from e


def send_code_mail(to: str, code: str, minutes: int = DEFAULT_LIFETIME_MINUTES) -> None:
    """Sends the code over SMTP. Blocking: run it in the thread pool."""
    host, security, port, user, sender = _mail_settings()
    _send(compose_code_mail(to, code, minutes, sender=sender), host, security, port, user)


def send_plain_mail(to: str, subject: str, text: str) -> None:
    """A short plain-text mail (the authority desk's "needs a person" notes). Blocking: run it in the thread pool."""
    host, security, port, user, sender = _mail_settings()
    message = EmailMessage()
    message["Subject"] = subject
    message["From"] = sender
    message["To"] = to
    message.set_content(text)
    _send(message, host, security, port, user)


def _masked(email: str) -> str:
    name, _, domain = email.partition("@")
    return f"{name[:1]}***@{domain}" if domain else "***"


async def deliver_code(email: str, code: str, minutes: int) -> None:
    """Mails the code; raises 503 when it cannot. Without a mail server outside production the
    code goes to the log at WARNING instead (development, and the phones in device checks)."""
    try:
        await asyncio.wait_for(run_in_threadpool(send_code_mail, email, code, minutes), timeout=SEND_TIMEOUT_S)
    except EmailNotConfigured as e:
        if os.getenv("ENVIRONMENT", "development").strip().lower() == "production":
            logger.error("Email sign-in is not set up: %s", e)
            raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "Email sign-in isn't set up yet.")
        logger.warning("Email is not set up (%s). Sign-in code for %s: %s", e, _masked(email), code)
    except (EmailSendFailed, asyncio.TimeoutError) as e:
        logger.error("The sign-in code mail to %s did not go: %s", _masked(email), e or "timed out")
        raise HTTPException(status.HTTP_503_SERVICE_UNAVAILABLE, "We couldn't send the code. Try again in a moment.")


# --- accounts made before sign-in by email ---

def _profile_emails(rows, master_key: bytes) -> list:
    """(tourist id, normalized email or None, last_login, created_at) per row. Blocking."""
    out = []
    for tid, encrypted, wrapped, last_login, created_at in rows:
        email = None
        try:
            dek = unwrap_dek(json.loads(wrapped), master_key)
            raw = decrypt_json(json.loads(encrypted), dek).get("email")
            email = normalize_email(raw) if isinstance(raw, str) and "@" in raw else None
        except Exception:
            pass  # unreadable profile: no email to give it
        out.append((tid, email, last_login or 0, created_at or 0))
    return out


async def backfill_email_hashes(db: AsyncSession) -> int:
    """Gives each account without an email_hash the one for the email in its profile.

    When several accounts share an email, the latest sign-in keeps it and the others are logged
    and left without (their owners register again); so is an email another account already signs
    in with. Accounts with no email in the profile are left alone. Returns how many got one.
    """
    master_hex = os.getenv("MASTER_KEY")
    if not master_hex:
        logger.error("Email backfill skipped: MASTER_KEY is not set")
        return 0
    rows = (await db.execute(select(
        Tourist.id, Tourist.encrypted_profile, Tourist.profile_dek_wrapped, Tourist.last_login, Tourist.created_at,
    ).where(Tourist.email_hash.is_(None)))).all()
    if not rows:
        return 0
    taken = {h for (h,) in (await db.execute(select(Tourist.email_hash).where(Tourist.email_hash.is_not(None)))).all()}
    claims: dict[str, list] = {}
    for tid, email, last_login, created_at in await run_in_threadpool(
            _profile_emails, rows, binascii.unhexlify(master_hex)):
        if email:
            claims.setdefault(email_hash(email), []).append((last_login, created_at, tid))
    given = 0
    for key, owners in claims.items():
        owners.sort(reverse=True)
        ids = [tid for _, _, tid in owners]
        if key in taken:
            logger.warning("Email backfill: %s share an email another account signs in with; left without", ids)
            continue
        await db.execute(update(Tourist).where(Tourist.id == ids[0]).values(email_hash=key))
        given += 1
        if len(ids) > 1:
            logger.warning("Email backfill: %s keeps a shared email (latest sign-in); left without: %s", ids[0], ids[1:])
    await db.commit()
    if given:
        logger.info("Email backfill: %d account(s) can now sign in by email", given)
    return given
