"""Check-in timer ("Walk me home", plan section 16, feature 5).

The traveller says how long the walk takes and which groups should know if something goes wrong. From that moment
the phone records its position into a live share session that nobody can see. At the time they gave, Saarthi asks
"Are you safe?" (on the phone, and by push in case the phone's own alarm was held back). With no answer five
minutes later, the session opens to the chosen groups: they get a push and see the last position and the path on
the group map. "I'm safe" at any point ends it; once the groups were told, they hear that too.

Nothing is shared before the deadline has passed, and only with the groups the traveller picked.

A ride check is a check-in for a cab, auto or bike taxi: the plate, the kind and where it goes are on it. The groups
hear at once that the traveller is on the way (and see them on the map during the ride when the traveller allows
it), hear "reached" when they tap I arrived, and get the plate in the alert if the ride check is missed.

State lives on the session (`shared_with["checkin"]`); a Redis sorted set says when each needs a look.
"""
from __future__ import annotations

import asyncio
import logging
import re
import time
import uuid
from typing import Optional

from sqlalchemy import select

from .async_db import get_db_session
from .db import GroupMember, LiveShareSession, LocationSample, SessionStatus, Tourist, TouristGroup
from .intel.common import cache
from .notifications import send_notification_to_user

logger = logging.getLogger(__name__)

DUE_KEY = "checkin:due"
RELIST_KEY, RELIST_S = "checkin:relist", 300
GRACE_S = 300                  # after the deadline, before the groups are told
SHOW_FOR_S = 3 * 3600          # how long the groups can follow once told
MIN_MIN, MAX_MIN = 5, 240


def _now_ms() -> int:
    return int(time.time() * 1000)


def _clock(ms: int) -> str:
    """"9:40 pm" in India time."""
    from datetime import datetime
    from zoneinfo import ZoneInfo
    t = datetime.fromtimestamp(ms / 1000, ZoneInfo("Asia/Kolkata"))
    return t.strftime("%I:%M %p").lstrip("0").lower()


KINDS = {"auto": "Auto", "cab": "Cab", "bike": "Bike taxi", "bus": "Bus", "other": "Vehicle"}
_PLATE = re.compile(r"^(?:[A-Z]{2}\d{1,2}[A-Z]{0,3}\d{1,4}|\d{2}BH\d{4}[A-Z]{1,2})$")


def plate_of(text: Optional[str]) -> Optional[str]:
    """An Indian number plate, spaced the usual way ("KA 01 AB 1234", "22 BH 1234 AA"); None when it is not one."""
    raw = re.sub(r"[^A-Z0-9]", "", (text or "").upper())
    if not _PLATE.match(raw):
        return None
    m = re.match(r"^(\d{2})(BH)(\d{4})([A-Z]{1,2})$", raw)
    if m:
        return " ".join(m.groups())
    m = re.match(r"^([A-Z]{2})(\d{1,2})([A-Z]{0,3})(\d{1,4})$", raw)
    return " ".join(x for x in m.groups() if x)


def ride_of(raw: Optional[dict]) -> Optional[dict]:
    """The ride as stored: kind, plate (kept as typed when it is not a standard plate), where to."""
    if not isinstance(raw, dict):
        return None
    kind = raw.get("kind") if raw.get("kind") in KINDS else "other"
    typed = re.sub(r"\s+", " ", str(raw.get("plate") or "")).strip().upper()[:20]
    plate = plate_of(typed) or typed
    to = re.sub(r"\s+", " ", str(raw.get("to") or "")).strip()[:80]
    if not plate and not to:
        return None
    return {"kind": kind, "plate": plate, "to": to}


def ride_words(ride: Optional[dict]) -> str:
    """"Auto KA 01 AB 1234 to Hotel Lakeview"."""
    if not ride:
        return ""
    words = KINDS.get(ride.get("kind"), "Vehicle")
    if ride.get("plate"):
        words += f" {ride['plate']}"
    if ride.get("to"):
        words += f" to {ride['to']}"
    return words


def state_of(s: Optional[LiveShareSession]) -> Optional[dict]:
    if s is None or s.status != SessionStatus.ACTIVE:
        return None
    c = (s.shared_with or {}).get("checkin")
    return c if isinstance(c, dict) else None


async def _first_name(db, uid: str) -> str:
    from .routers.groups import get_decrypted_user_name
    row = (await db.execute(select(Tourist).where(Tourist.id == uid))).scalars().first()
    full = await get_decrypted_user_name(row) if row else None
    if not full or full in ("User", "Unknown User"):
        return "A group member"
    return full.split(" ")[0]


async def _schedule(sid: str, at_ms: int) -> None:
    await cache.redis().zadd(DUE_KEY, {sid: at_ms})


async def _unschedule(sid: str) -> None:
    await cache.redis().zrem(DUE_KEY, sid)


async def relist() -> int:
    """The list of deadlines stands in Redis, the check-in itself in its session: what is missing in the list (Redis was emptied) is
    put back from there."""
    async with get_db_session() as db:
        open_ones = (await db.execute(select(LiveShareSession).where(LiveShareSession.status == SessionStatus.ACTIVE))).scalars().all()
    due = {s.id: int(s.shared_with.get("ends_at") or 0) if c.get("state") == "escalated" else int(c["deadline"])
           for s in open_ones if (c := state_of(s))}
    return await cache.redis().zadd(DUE_KEY, due, nx=True) if due else 0


async def current(db, uid: str) -> Optional[LiveShareSession]:
    rows = (await db.execute(select(LiveShareSession).where(
        LiveShareSession.tourist_id == uid, LiveShareSession.status == SessionStatus.ACTIVE))).scalars().all()
    return next((s for s in rows if state_of(s)), None)


async def view(db, s: Optional[LiveShareSession]) -> dict:
    c = state_of(s)
    if c is None:
        return {"active": False}
    gids = c.get("groups") or []
    groups = (await db.execute(select(TouristGroup).where(TouristGroup.id.in_(gids)))).scalars().all() if gids else []
    return {
        "active": True, "session_id": s.id, "deadline": c["deadline"], "grace_s": c.get("grace_s", GRACE_S),
        "note": c.get("note") or "", "state": c.get("state", "armed"),
        "groups": [{"id": g.id, "name": g.name} for g in groups],
        "interval_s": s.sampling_rate_seconds, "started": s.start_ts, "told_at": c.get("escalated_at"),
        "ride": c.get("ride"), "live": bool(c.get("live")),
    }


async def start(db, uid: str, minutes: int, note: str, group_ids: list[str], interval_s: int = 20,
                ride: Optional[dict] = None, live: bool = False) -> LiveShareSession:
    minutes = max(MIN_MIN, min(MAX_MIN, int(minutes)))
    mine = set((await db.execute(select(GroupMember.group_id).where(
        GroupMember.tourist_id == uid, GroupMember.group_id.in_(group_ids or ["-"])))).scalars().all())
    groups = [g for g in group_ids if g in mine]
    if not groups:
        raise ValueError("Choose a group to tell")
    old = await current(db, uid)
    if old is not None:                     # one check-in at a time: the new one replaces it
        await _end(db, old, told_safe=False)
    now = _now_ms()
    deadline = now + minutes * 60_000
    ride = ride_of(ride)
    live = bool(live and ride)          # seen during the ride only for a ride, and only when the traveller allows it
    s = LiveShareSession(
        id=f"lsess-{uuid.uuid4().hex[:12]}", tourist_id=uid, sampling_rate_seconds=max(5, min(60, interval_s)),
        status=SessionStatus.ACTIVE, start_ts=now,
        # "groups" stays empty until the deadline has passed: the group map shows nothing before that.
        shared_with={"groups": list(groups) if live else [], "authorities": [],
                     "ends_at": deadline + GRACE_S * 1000 + SHOW_FOR_S * 1000,
                     "checkin": {"deadline": deadline, "note": (note or "").strip()[:140], "groups": groups,
                                 "state": "armed", "grace_s": GRACE_S, "asked": False,
                                 **({"ride": ride, "live": live} if ride else {})}})
    db.add(s)
    await db.commit()
    await _schedule(s.id, deadline)
    if ride:
        c = state_of(s) or {}
        seen = " See them on the {group} map." if live else " Saarthi tells you if they do not reach in time."
        await _tell_groups(db, s, c, f"{await _first_name(db, uid)} is on the way",
                           f"{ride_words(ride)}. Should reach by {_clock(deadline)}.{seen}", "ride")
    logger.info("checkin: %s armed for %d min with %d group(s)", s.id, minutes, len(groups))
    return s


async def extend(db, uid: str, minutes: int) -> Optional[LiveShareSession]:
    s = await current(db, uid)
    c = state_of(s)
    if c is None:
        return None
    minutes = max(MIN_MIN, min(120, int(minutes)))
    now = _now_ms()
    told = c.get("state") == "escalated"
    deadline = max(now, int(c["deadline"])) + minutes * 60_000
    c = {**c, "deadline": deadline, "state": "armed", "asked": False}
    s.shared_with = {**(s.shared_with or {}), "groups": list(c.get("groups") or []) if c.get("live") else [],
                     "checkin": c, "ends_at": deadline + GRACE_S * 1000 + SHOW_FOR_S * 1000}
    await db.commit()
    await _schedule(s.id, deadline)
    if told:
        hidden = "" if c.get("live") else " Their location is hidden again."
        await _tell_groups(db, s, c, f"{await _first_name(db, uid)} checked in",
                           f"They are fine and added {minutes} minutes.{hidden}", "safe")
    return s


async def safe(db, uid: str) -> bool:
    s = await current(db, uid)
    if s is None:
        return False
    await _end(db, s, told_safe=True)
    return True


async def _end(db, s: LiveShareSession, told_safe: bool) -> None:
    c = state_of(s) or {}
    s.status = SessionStatus.ENDED
    s.end_ts = _now_ms()
    s.shared_with = {**(s.shared_with or {}), "checkin": {**c, "state": "done"}}
    await db.commit()
    await _unschedule(s.id)
    ride = c.get("ride")
    if told_safe and ride:
        where = f" {ride['to']}" if ride.get("to") else ""
        await _tell_groups(db, s, c, f"{await _first_name(db, s.tourist_id)} reached{where}",
                           f"Ride check ended: {ride_words(ride)}. Sharing has stopped.", "safe")
    elif told_safe and c.get("state") == "escalated":
        await _tell_groups(db, s, c, f"{await _first_name(db, s.tourist_id)} is safe",
                           "They checked in. Sharing has stopped.", "safe")


async def _tell_groups(db, s: LiveShareSession, c: dict, title: str, body: str, kind: str) -> None:
    from .redis_client import redis_pubsub
    gids = c.get("groups") or []
    groups = (await db.execute(select(TouristGroup).where(TouristGroup.id.in_(gids)))).scalars().all() if gids else []
    told: set[str] = set()
    for g in groups:
        # The group map follows: someone appears (missed, or a ride they may watch) or goes away (safe).
        visible = kind == "missed" or (kind == "ride" and bool(c.get("live")))
        if kind != "ride" or visible:
            try:
                await redis_pubsub.publish(f"group:{g.id}", {
                    "event": "live_share_started" if visible else "live_share_ended",
                    "data": {"group_id": g.id, "tourist_id": s.tourist_id, "session_id": s.id,
                             "ends_at": (s.shared_with or {}).get("ends_at"), "checkin": kind}})
            except Exception as exc:  # noqa: BLE001
                logger.info("checkin: group event not published: %s", exc)
        members = (await db.execute(select(GroupMember.tourist_id).where(
            GroupMember.group_id == g.id, GroupMember.tourist_id != s.tourist_id))).scalars().all()
        for m in members:
            if m in told:
                continue
            told.add(m)
            try:
                await send_notification_to_user(
                    user_id=m, title=title, body=body.replace("{group}", g.name),
                    data={"type": {"missed": "checkin_alert", "ride": "ride_shared"}.get(kind, "checkin_safe"),
                          "group_id": g.id,
                          "live_session_id": s.id, "tourist_id": s.tourist_id},
                    channel_id="saarthi_sos" if kind == "missed" else "saarthi_alerts",
                    tag=f"checkin-{s.id}")
            except Exception as exc:  # noqa: BLE001
                logger.info("checkin: push to a member failed: %s", exc)


async def _last_seen(db, s: LiveShareSession) -> Optional[LocationSample]:
    q = select(LocationSample).where(LocationSample.live_session_id == s.id).order_by(
        LocationSample.timestamp.desc()).limit(1)
    last = (await db.execute(q)).scalars().first()
    if last is None:        # the phone shared another session meanwhile: its newest point will do
        last = (await db.execute(select(LocationSample).where(
            LocationSample.tourist_id == s.tourist_id,
            LocationSample.timestamp > s.start_ts - 3_600_000).order_by(
            LocationSample.timestamp.desc()).limit(1))).scalars().first()
    return last


async def _ask(db, s: LiveShareSession, c: dict) -> None:
    """The deadline: "Are you safe?" by push (the phone draws it with I'm safe and 10 more minutes)."""
    s.shared_with = {**(s.shared_with or {}), "checkin": {**c, "asked": True}}
    await db.commit()
    ride = c.get("ride")
    to = (ride or {}).get("to")
    await send_notification_to_user(
        user_id=s.tourist_id, title=f"Did you reach {to}?" if to else ("Did you reach?" if ride else "Are you safe?"),
        body=f"Your check-in time has come. If you do not answer by {_clock(c['deadline'] + GRACE_S * 1000)}, "
             f"your group sees where you are.",
        data={"type": "checkin_due", "session_id": s.id, "deadline": str(c["deadline"]), "ride": "1" if ride else "",
              "to": to or ""},
        tag=f"checkin-{s.id}", data_only=True)


async def _escalate(db, s: LiveShareSession, c: dict) -> None:
    name = await _first_name(db, s.tourist_id)
    now = _now_ms()
    c = {**c, "state": "escalated", "escalated_at": now}
    s.shared_with = {**(s.shared_with or {}), "groups": list(c.get("groups") or []), "checkin": c,
                     "ends_at": now + SHOW_FOR_S * 1000}
    await db.commit()
    last = await _last_seen(db, s)
    seen = f" Last seen at {_clock(last.timestamp)}." if last else ""
    if c.get("ride"):
        title = f"{name} has not reached"
        lead = f"Their ride ({ride_words(c['ride'])}) was due at {_clock(c['deadline'])}."
    else:
        what = f" ({c['note']})" if c.get("note") else ""
        title = f"{name} has not checked in"
        lead = f"Their check-in{what} was due at {_clock(c['deadline'])}."
    await _tell_groups(db, s, c, title, f"{lead}{seen} See where they are on the {{group}} map, and call them.",
                       "missed")
    await send_notification_to_user(
        user_id=s.tourist_id, title="Your group can see where you are",
        body="You did not check in, so Saarthi told them. Open Saarthi and tap I'm safe if you are.",
        data={"type": "checkin_missed", "session_id": s.id}, channel_id="saarthi_alerts", tag=f"checkin-{s.id}")
    await _schedule(s.id, now + SHOW_FOR_S * 1000)
    logger.info("checkin: %s escalated", s.id)


async def tick() -> dict:
    """Ask at the deadline, tell the groups after the grace, end what has run out. Runs every 30 seconds in the
    API process and every minute on the worker; a lock lets one of them work at a time."""
    r = cache.redis()
    if not await r.set("checkin:tick", "1", nx=True, ex=25):
        return {"skipped": True}
    if await r.set(RELIST_KEY, "1", nx=True, ex=RELIST_S) and (n := await relist()):
        logger.warning("checkin: %d deadline(s) were missing and are back", n)
    now = _now_ms()
    due = await r.zrangebyscore(DUE_KEY, 0, now, start=0, num=200)
    stats = {"asked": 0, "escalated": 0, "ended": 0}
    for raw in due:
        sid = raw.decode() if isinstance(raw, bytes) else raw
        try:
            async with get_db_session() as db:
                s = (await db.execute(select(LiveShareSession).where(LiveShareSession.id == sid))).scalars().first()
                c = state_of(s)
                if c is None:
                    await _unschedule(sid)
                    continue
                deadline = int(c["deadline"])
                if c.get("state") == "escalated":
                    if now >= int((s.shared_with or {}).get("ends_at") or 0):
                        await _end(db, s, told_safe=False)
                        stats["ended"] += 1
                    continue
                if now >= deadline + int(c.get("grace_s", GRACE_S)) * 1000:
                    await _escalate(db, s, c)
                    stats["escalated"] += 1
                elif now >= deadline and not c.get("asked"):
                    await _ask(db, s, c)
                    await _schedule(sid, deadline + int(c.get("grace_s", GRACE_S)) * 1000)
                    stats["asked"] += 1
                else:
                    await _schedule(sid, deadline + int(c.get("grace_s", GRACE_S)) * 1000)
        except Exception as exc:  # noqa: BLE001
            logger.warning("checkin: %s failed: %s", sid, exc)
    return stats


_task: Optional[asyncio.Task] = None


def run_loop() -> None:
    """From the API's lifespan: a tick every 30 seconds for as long as the process runs. The worker's minute tick
    is the backup; the API is never busy with hour-long jobs, so a deadline is not missed behind one."""
    global _task

    async def loop() -> None:
        await asyncio.sleep(15)
        while True:
            try:
                st = await tick()
                if any(st.get(k) for k in ("asked", "escalated", "ended")):
                    logger.info("checkin: %s", st)
            except Exception as exc:  # noqa: BLE001
                logger.info("checkin tick: %s", exc)
            await asyncio.sleep(30)

    if _task is None or _task.done():
        _task = asyncio.create_task(loop())
