"""The authority desk on autopilot.

Nobody watches the dashboard all day, so Saarthi runs the desk itself and leaves a person only what is truly unclear.
Every minute it looks at:

SOS alerts (never dismissed on a guess)
  - Triage at once: night, low battery, a danger zone at the spot, relayed over Bluetooth (no internet), a repeat
    SOS today. The score orders the "Needs you" list.
  - 2 minutes with no officer on it: the traveller is told plainly "No officer has picked this up yet: call 112",
    so nobody waits for help that is not coming. Their live location stays shared as before.
  - 20 minutes: "Are you safe now?" (I'm safe on the SOS screen ends it).
  - Closed by the desk only when the traveller is clearly fine: moving normally for hours after the SOS, phone
    alive, no reply. They are told, and can press SOS again.
  - Needs a person: a Bluetooth-relayed SOS (the traveller cannot be reached), a high triage score, a phone gone
    silent after the SOS, or anything open for a day. Admin authorities get a short mail once.

Events Saarthi is checking (the review queue)
  - The research agent settles most of them. When its checks run out still unsure, the desk decides from the
    evidence: well corroborated becomes confirmed, nobody else reporting it becomes refuted, and only a serious
    one left in between goes to a person.

Every decision is written to a log the dashboard shows ("Saarthi handled"), with the reason, so a person can look
back and override with the usual buttons.
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
import os
import time
from datetime import datetime, timezone
from typing import Optional
from zoneinfo import ZoneInfo

from fastapi.concurrency import run_in_threadpool
from sqlalchemy import and_, func, select

from .async_db import get_db_session
from .db import (Alert, AlertStatus, AlertType, Authority, AuthorityRole, AuthorityStatus, LiveShareSession,
                 LocationSample, SessionStatus)
from .intel.common import cache
from .notifications import send_notification_to_user

logger = logging.getLogger(__name__)
IST = ZoneInfo("Asia/Kolkata")

LOG_KEY = "desk:log"
LOG_KEEP = 500
NUDGE_AFTER_MIN = 2           # "No officer has picked this up yet: call 112"
ASK_AFTER_MIN = 20            # "Are you safe now?"
CLOSE_AFTER_H = 6             # the earliest the desk closes an SOS for a traveller who is clearly fine
MOVED_M = 300                 # how far they must have moved since the SOS to count as moving normally
SILENT_MIN = 30               # no location for this long after the SOS: the phone went quiet
STALE_H = 24                  # open this long: a person looks
URGENT = 0.75                 # triage score that goes straight to a person
LOOK_BACK_H = 72


def _now_ms() -> int:
    return int(time.time() * 1000)


def _km(a: tuple[float, float], b: tuple[float, float]) -> float:
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2
    return 6371.0 * 2 * math.asin(min(1.0, math.sqrt(h)))


# ------------------------------------------------------------------------------------------------ log

async def note(kind: str, ref, action: str, reason: str, *, needs: bool = False, title: Optional[str] = None) -> None:
    """One line in the desk log, and today's counters."""
    entry = {"at": _now_ms(), "kind": kind, "ref": ref, "action": action, "reason": reason, "needs": needs,
             "title": title}
    try:
        r = cache.redis()
        await r.lpush(LOG_KEY, json.dumps(entry))
        await r.ltrim(LOG_KEY, 0, LOG_KEEP - 1)
        day = datetime.now(IST).strftime("%Y%m%d")
        await r.hincrby(f"desk:day:{day}", "needs" if needs else "handled", 1)
        await r.expire(f"desk:day:{day}", 8 * 86400)
    except Exception as exc:  # noqa: BLE001
        logger.info("desk log: %s", exc)
    logger.info("desk %s %s: %s (%s)", kind, ref, action, reason)


async def recent(limit: int = 60) -> list[dict]:
    try:
        rows = await cache.redis().lrange(LOG_KEY, 0, max(0, limit - 1))
    except Exception:  # noqa: BLE001
        return []
    out = []
    for raw in rows:
        try:
            out.append(json.loads(raw))
        except ValueError:
            continue
    return out


async def today() -> dict:
    day = datetime.now(IST).strftime("%Y%m%d")
    try:
        got = await cache.redis().hgetall(f"desk:day:{day}")
    except Exception:  # noqa: BLE001
        got = {}
    val = {(k.decode() if isinstance(k, bytes) else k): int(v) for k, v in (got or {}).items()}
    return {"handled": val.get("handled", 0), "needs": val.get("needs", 0)}


# ------------------------------------------------------------------------------------------------ people

def _desk_emails(authorities: list[Authority]) -> list[str]:
    """Who hears about "needs a person": DESK_EMAIL (comma list) when set, else the active admins' emails."""
    env = [e.strip() for e in os.getenv("DESK_EMAIL", "").split(",") if "@" in e]
    if env:
        return env
    out = []
    for a in authorities:
        mail = (a.contact_info or {}).get("email") if isinstance(a.contact_info, dict) else None
        if mail and "@" in mail:
            out.append(mail.strip())
    return out


async def _tell_people(subject: str, lines: list[str]) -> None:
    from .email_codes import EmailNotConfigured, EmailSendFailed, send_plain_mail
    try:
        async with get_db_session() as db:
            admins = (await db.execute(select(Authority).where(
                Authority.role == AuthorityRole.ADMIN, Authority.status == AuthorityStatus.ACTIVE))).scalars().all()
        to = _desk_emails(list(admins))
    except Exception as exc:  # noqa: BLE001
        logger.info("desk: no admin list (%s)", exc)
        to = _desk_emails([])
    text = "\n".join(lines + ["", "Open the authority dashboard, Desk, to act on it."])
    for addr in to[:5]:
        try:
            await asyncio.wait_for(run_in_threadpool(send_plain_mail, addr, subject, text), timeout=20)
        except (EmailNotConfigured, EmailSendFailed, asyncio.TimeoutError) as exc:
            logger.info("desk mail not sent: %s", exc or "timed out")
            return


# ------------------------------------------------------------------------------------------------ SOS

def _hour_ist(ms: int) -> int:
    return datetime.fromtimestamp(ms / 1000, IST).hour


def relayed(alert: Alert) -> bool:
    x = alert.extra_data or {}
    return bool(x.get("is_relayed_emergency") or x.get("relay_source"))


def _battery(alert: Alert) -> Optional[int]:
    x = alert.extra_data or {}
    for k in ("battery_level", "battery_pct"):
        v = x.get(k)
        if isinstance(v, (int, float)) and 0 <= v <= 100:
            return int(v)
    return None


async def _danger_at(lat: float, lng: float) -> Optional[str]:
    """The title of a danger or avoid zone at the spot right now (None when there is none, or no zones yet)."""
    try:
        from .intel import db as intel_db
        from .intel.signals import zones as zone_mod
        if not intel_db.FEATURES.get("postgis"):
            return None
        async with intel_db.session() as s:
            for z, level, _ in await zone_mod.zones_at(s, lat, lng, radius_m=150):
                if level in ("danger", "avoid"):
                    return z.title
    except Exception as exc:  # noqa: BLE001
        logger.info("desk zones: %s", exc)
    return None


async def triage(db, alert: Alert) -> dict:
    """Signals that make an SOS more urgent, and a score from 0.4 (a plain SOS) up to 1."""
    signals, score = [], 0.4
    if relayed(alert):
        signals.append("Relayed over Bluetooth: the traveller has no internet")
        score += 0.25
    hour = _hour_ist(alert.created_at)
    if hour >= 21 or hour < 5:
        signals.append("At night")
        score += 0.1
    bat = _battery(alert)
    if bat is not None and bat <= 15:
        signals.append(f"Battery {bat}%")
        score += 0.15
    if alert.location_lat is not None and alert.location_lon is not None:
        zone = await _danger_at(float(alert.location_lat), float(alert.location_lon))
        if zone:
            signals.append(f"In a risk zone: {zone}")
            score += 0.2
    since = alert.created_at - 86_400_000
    repeats = (await db.execute(select(func.count(Alert.id)).where(
        Alert.tourist_id == alert.tourist_id, Alert.alert_type == AlertType.SOS, Alert.id != alert.id,
        Alert.created_at > since))).scalar() or 0
    if repeats:
        signals.append(f"{repeats + 1} SOS from this traveller today")
        score += 0.1
    return {"score": round(min(1.0, score), 2), "signals": signals}


async def movement(db, alert: Alert) -> dict:
    """What the phone did after the SOS: points, how far it went, when it was last heard from."""
    rows = (await db.execute(select(LocationSample.lat, LocationSample.lon, LocationSample.timestamp).where(
        LocationSample.tourist_id == alert.tourist_id, LocationSample.timestamp > alert.created_at)
        .order_by(LocationSample.timestamp.desc()).limit(400))).all()
    if not rows:
        return {"points": 0, "moved_m": 0, "last_ms": None}
    origin = (float(alert.location_lat), float(alert.location_lon)) if alert.location_lat is not None else \
        (float(rows[-1][0]), float(rows[-1][1]))
    far = max(_km(origin, (float(la), float(lo))) for la, lo, _ in rows) * 1000
    return {"points": len(rows), "moved_m": round(far), "last_ms": int(rows[0][2])}


def decide_sos(alert: Alert, desk: dict, moved: dict, now_ms: int) -> tuple[str, Optional[str]]:
    """What the desk does now with an open SOS nobody has picked up: (action, reason).

    Actions: nudge (tell them to call 112), ask (are you safe now?), close (clearly fine), needs (a person),
    wait. Pure, so the rules can be tested."""
    age_min = (now_ms - alert.created_at) / 60_000
    if desk.get("needs"):
        return "wait", None
    if relayed(alert) and age_min >= 10:
        return "needs", "Relayed over Bluetooth and still open: the traveller cannot be reached by phone"
    if desk.get("score", 0) >= URGENT and age_min >= 5:
        return "needs", "High risk: " + ", ".join(desk.get("signals") or [])
    if age_min >= STALE_H * 60:
        return "needs", f"Open for {STALE_H} hours"
    last = moved.get("last_ms")
    if desk.get("asked") and age_min >= ASK_AFTER_MIN + SILENT_MIN and (last is None or now_ms - last > SILENT_MIN * 60_000):
        if not relayed(alert):
            return "needs", "No reply and the phone has gone quiet since the SOS"
    if (desk.get("asked") and age_min >= CLOSE_AFTER_H * 60 and last is not None and now_ms - last <= 30 * 60_000
            and moved.get("moved_m", 0) >= MOVED_M and moved.get("points", 0) >= 10):
        return "close", f"Moving normally for {int(age_min // 60)} hours after the SOS, no reply"
    if not desk.get("asked") and age_min >= ASK_AFTER_MIN:
        return "ask", None
    if not desk.get("nudged") and age_min >= NUDGE_AFTER_MIN and not relayed(alert):
        return "nudge", None
    return "wait", None


async def _close(db, alert: Alert, reason: str) -> None:
    from .mesh import service as mesh_service
    now = _now_ms()
    alert.status = AlertStatus.RESOLVED
    alert.resolved_at = now
    await mesh_service.close_sessions_for_alert(db, alert.id, "RESOLVED")
    if alert.live_session_id:
        live = (await db.execute(select(LiveShareSession).where(and_(
            LiveShareSession.id == alert.live_session_id, LiveShareSession.status == SessionStatus.ACTIVE))
        )).scalars().first()
        if live:
            live.status = SessionStatus.ENDED
            live.end_ts = now
    alert.extra_data = {**(alert.extra_data or {}), "desk": {**_desk(alert), "closed": now, "closed_why": reason}}


def _desk(alert: Alert) -> dict:
    return dict((alert.extra_data or {}).get("desk") or {})


async def sos_pass(now_ms: Optional[int] = None) -> dict:
    now_ms = now_ms or _now_ms()
    stats = {"triaged": 0, "nudged": 0, "asked": 0, "closed": 0, "needs": 0}
    needs_lines: list[str] = []
    async with get_db_session() as db:
        open_ = (await db.execute(select(Alert).where(
            Alert.alert_type == AlertType.SOS,
            Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]),
            Alert.created_at > now_ms - LOOK_BACK_H * 3_600_000).order_by(Alert.created_at).limit(200)
        )).scalars().all()
        for alert in open_:
            try:
                desk = _desk(alert)
                if "score" not in desk:
                    desk.update(await triage(db, alert))
                    desk["triaged"] = now_ms
                    stats["triaged"] += 1
                    await note("sos", alert.id, "triaged", ", ".join(desk["signals"]) or "No extra risk signs",
                               title=alert.title)
                moved = await movement(db, alert)
                action, reason = decide_sos(alert, desk, moved, now_ms)
                if action == "nudge":
                    desk["nudged"] = now_ms
                    await send_notification_to_user(
                        user_id=alert.tourist_id, title="No officer has picked up your SOS yet",
                        body="Call 112 now if you are in danger. Your live location stays shared.",
                        data={"type": "sos_desk", "alert_id": str(alert.id), "route": "/sos"},
                        channel_id="saarthi_alerts", tag=f"sos-desk-{alert.id}")
                    stats["nudged"] += 1
                    await note("sos", alert.id, "told to call 112", "No officer on it after 2 minutes",
                               title=alert.title)
                elif action == "ask":
                    desk["asked"] = now_ms
                    await send_notification_to_user(
                        user_id=alert.tourist_id, title="Are you safe now?",
                        body="Open Saarthi and tap I'm safe to end your SOS. Still in danger? Call 112.",
                        data={"type": "sos_desk", "alert_id": str(alert.id), "route": "/sos"},
                        channel_id="saarthi_alerts", tag=f"sos-desk-{alert.id}")
                    stats["asked"] += 1
                    await note("sos", alert.id, "asked if safe", f"{ASK_AFTER_MIN} minutes with no officer on it",
                               title=alert.title)
                elif action == "close":
                    alert.extra_data = {**(alert.extra_data or {}), "desk": desk}
                    await _close(db, alert, reason or "")
                    desk = _desk(alert)
                    stats["closed"] += 1
                    await note("sos", alert.id, "closed", reason or "", title=alert.title)
                    await send_notification_to_user(
                        user_id=alert.tourist_id, title="Your SOS is closed",
                        body="You have been moving normally for hours, so Saarthi closed it and stopped sharing "
                             "your location. Press SOS again if you need help.",
                        data={"type": "sos_resolved", "alert_id": str(alert.id)},
                        channel_id="saarthi_alerts", tag=f"sos-desk-{alert.id}")
                elif action == "needs":
                    desk["needs"] = {"at": now_ms, "why": reason}
                    stats["needs"] += 1
                    await note("sos", alert.id, "needs a person", reason or "", needs=True, title=alert.title)
                    where = (f"{float(alert.location_lat):.5f}, {float(alert.location_lon):.5f}"
                             if alert.location_lat is not None else "unknown place")
                    needs_lines.append(f"SOS #{alert.id} at {where}: {reason}")
                alert.extra_data = {**(alert.extra_data or {}), "desk": desk}
                await db.commit()
            except Exception as exc:  # noqa: BLE001
                await db.rollback()
                logger.warning("desk sos %s: %s", alert.id, exc)
    if needs_lines:
        await _tell_people("Saarthi: an SOS needs a person", needs_lines)
    return stats


# ------------------------------------------------------------------------------------------------ events

def decide_event(ev, checks_left: bool, now: datetime) -> tuple[str, Optional[str]]:
    """An event the research agent could not settle: confirm, refute, needs (a person) or wait. Pure."""
    if checks_left or ev.status != "checking":
        return "wait", None
    if ev.time_end is not None and ev.time_end <= now:
        return "wait", None
    if ev.confidence >= 0.72 and (ev.n_sources or 0) >= 3:
        return "confirm", f"{ev.n_sources} sources agree after every check"
    if ev.confidence <= 0.3:
        return "refute", "Nobody else reported it after every check"
    if ev.severity >= 0.5:
        return "needs", "Serious and still unclear after every check"
    return "wait", None


def needs_person(ev) -> bool:
    return any(e.get("kind") == "desk" and e.get("action") == "needs" for e in (ev.evidence or []))


async def events_pass() -> dict:
    from .intel import db as intel_db
    stats = {"confirmed": 0, "refuted": 0, "needs": 0}
    if not intel_db.FEATURES.get("postgis"):
        return stats
    from .intel.models import Event, Zone
    from .intel.signals import investigate as inv
    from .intel.signals import zones as zone_mod
    now = datetime.now(timezone.utc)
    needs_lines: list[str] = []
    async with intel_db.session() as s:
        rows = (await s.execute(select(Event).where(Event.status == "checking", Event.time_end > now)
                                .limit(300))).scalars().all()
        for ev in rows:
            if needs_person(ev):
                continue
            # Only events the research agent has finished with: checked at least once, no check to come.
            checks_left = not inv._checks(ev) or inv.next_check(ev, now) is not None
            action, reason = decide_event(ev, checks_left, now)
            if action == "wait":
                continue
            entry = {"kind": "desk", "at": now.isoformat(), "action": action, "reason": reason}
            ev.evidence = (list(ev.evidence or []) + [entry])[-40:]
            if action == "confirm":
                ev.status = "confirmed"
                await zone_mod.build_for_events(s, [ev], now)
                stats["confirmed"] += 1
            elif action == "refute":
                ev.status = "refuted"
                for z in (await s.execute(select(Zone).where(Zone.event_id == ev.id,
                                                             Zone.deleted.is_(False)))).scalars():
                    z.deleted, z.version, z.seq = True, z.version + 1, await zone_mod.next_seq(s)
                stats["refuted"] += 1
            else:
                stats["needs"] += 1
                needs_lines.append(f"Event #{ev.id}: {ev.title} ({reason})")
            await s.commit()
            await note("event", ev.id, {"confirm": "confirmed", "refute": "marked not true",
                                        "needs": "needs a person"}[action], reason or "",
                       needs=action == "needs", title=ev.title)
    if needs_lines:
        await _tell_people("Saarthi: a report needs a person", needs_lines)
    return stats


# ------------------------------------------------------------------------------------------------ run

async def tick() -> dict:
    """One pass (every minute, intel/clock.py); a lock lets one run at a time."""
    r = cache.redis()
    if not await r.set("desk:tick", "1", nx=True, ex=110):
        return {"skipped": True}
    try:
        out = {"sos": await sos_pass()}
        # Events change slowly: every fifth minute is plenty.
        if int(time.time() // 60) % 5 == 0:
            out["events"] = await events_pass()
        return out
    finally:
        await r.delete("desk:tick")


async def needs_list(limit: int = 30) -> list[dict]:
    """What waits for a person: SOS the desk handed over that nobody has picked up, then unclear events."""
    out = []
    async with get_db_session() as db:
        rows = (await db.execute(select(Alert).where(
            Alert.alert_type == AlertType.SOS, Alert.status.in_([AlertStatus.ACTIVE, AlertStatus.AWAITING_RESPONSE]))
            .order_by(Alert.created_at.desc()).limit(100))).scalars().all()
    for a in rows:
        d = _desk(a)
        if not d.get("needs"):
            continue
        out.append({"kind": "sos", "id": a.id, "title": a.title, "why": d["needs"].get("why"),
                    "since": d["needs"].get("at"), "score": d.get("score"), "signals": d.get("signals") or [],
                    "lat": float(a.location_lat) if a.location_lat is not None else None,
                    "lng": float(a.location_lon) if a.location_lon is not None else None})
    out.sort(key=lambda x: -(x.get("score") or 0))
    try:
        from .intel import db as intel_db
        if intel_db.FEATURES.get("postgis"):
            from .intel.models import Event
            now = datetime.now(timezone.utc)
            async with intel_db.session() as s:
                evs = (await s.execute(select(Event).where(Event.status == "checking", Event.time_end > now)
                                       .order_by(Event.severity.desc()).limit(300))).scalars().all()
            for ev in evs:
                if needs_person(ev):
                    why = next((e.get("reason") for e in reversed(ev.evidence or []) if e.get("kind") == "desk"), None)
                    out.append({"kind": "event", "id": ev.id, "title": ev.title, "why": why,
                                "severity": ev.severity, "confidence": ev.confidence, "place": ev.place_text})
    except Exception as exc:  # noqa: BLE001
        logger.info("desk events list: %s", exc)
    return out[:limit]
