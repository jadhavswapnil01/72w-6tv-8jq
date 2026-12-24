"""Decisions: when Saarthi wants to change something of the traveller's own, it asks first.

A decision is asked in a notification (two buttons), and waits on Home. When nobody answers by its deadline the
default is applied and the traveller is told, with Undo. Only reversible changes to the traveller's own plan are
ever applied without an answer; anything that contacts other people or shares a location is never decided here.

Kinds:
  trip_swap   today's stop is closed (or inside a zone): visit the nearby alternative of the same kind instead.
  trip_retime the day is drifting (intel/drift.py): running late, so move the rest of today later; or a stop was
              missed, so move it to tomorrow. Default Keep: nothing moves without a Yes.

A question stands in Postgres (common/kept.py): it outlives a restart, its default comes at the deadline all the same.

Runs inside the API process (`start()` from the app's lifespan): one tick a minute, under a Redis lock so only one
worker acts. Applying a change writes the encrypted profile, which the API process already does every request.
"""
from __future__ import annotations

import asyncio
import logging
import secrets
import time
from datetime import datetime, timedelta, timezone
from typing import Optional

from .common import cache, kept
from .alerts import IST
from .trips.plan import Plan, Spot, at, day_of, has_time

logger = logging.getLogger(__name__)

KIND = "decision"
TTL = 3 * 86400
ASK_FROM, ASK_TO = (6, 45), (10, 30)        # India time: the day's swap questions go out in the morning
KEEP_DONE = 24 * 3600                        # how long an answered decision stays on Home (for Undo)
TRIES, AGAIN_S = 3, 180                      # a default that could not be applied (a database was away) is tried again


async def get(did: str) -> Optional[dict]:
    it = await kept.get(did)
    return it.data if it is not None and it.kind == KIND else None


async def _of(uid: str) -> list[dict]:
    return [it.data for it in await kept.of(uid, KIND)]


def view(d: dict) -> dict:
    """What the phone shows: no user id, no stored plan pieces."""
    return {k: d.get(k) for k in ("id", "kind", "title", "line", "icon", "yes", "no", "default", "deadline",
                                  "state", "answer", "by", "result", "decided_at")} | {
        "can_undo": d.get("state") == "done" and bool(d.get("undo")) and time.time() - (d.get("decided_at") or 0)
        < KEEP_DONE}


async def create(uid: str, kind: str, *, title: str, line: str, icon: str, yes: str, no: str, default: str,
                 deadline: float, action: dict, undo: Optional[dict] = None, once: Optional[str] = None,
                 push: bool = True) -> Optional[dict]:
    """Asks [uid] (a notification with [yes] and [no]); [default] ("yes" or "no") happens at [deadline]. None when the same thing
    ([once]) was asked before."""
    now = time.time()
    d = {"id": secrets.token_urlsafe(9), "uid": uid, "kind": kind, "title": title, "line": line, "icon": icon,
         "yes": yes, "no": no, "default": default, "deadline": int(deadline), "created": int(now), "state": "asked",
         "action": action, "undo": undo}
    if not await kept.put(d["id"], KIND, "asked", d, keep_s=TTL, due=deadline, once=once):
        return None
    if push:
        mins = max(1, int((deadline - now) // 60))
        when = f"in {mins} min" if mins < 90 else datetime.fromtimestamp(deadline, IST).strftime("at %-I:%M %p")
        tail = f"Saarthi does it {when} unless you say no." if default == "yes" else f"Tap {yes} to change it."
        await _push(uid, title, f"{line}. {tail}",
                    {"type": "decision", "id": d["id"], "yes": yes, "no": no, "route": "/home"}, tag=f"d-{d['id']}")
    return d


async def mine(uid: str) -> list[dict]:
    """Waiting decisions, then those answered in the last day (newest first)."""
    out = [view(d) for d in await _of(uid) if d["state"] == "asked" or time.time() - (d.get("decided_at") or 0) < KEEP_DONE]
    out.sort(key=lambda v: (v["state"] != "asked", -(v.get("decided_at") or 0)))
    return out


def _theirs(it: Optional[kept.Row], uid: str) -> Optional[dict]:
    return it.data if it is not None and it.kind == KIND and it.data["uid"] == uid else None


def _end(it: kept.Row, state: str, result: str, **said: object) -> dict:
    it.data.update(state=state, result=result, **said)
    it.state, it.due = state, None
    return it.data


async def answer(uid: str, did: str, ans: str, by: str = "user") -> Optional[dict]:
    """Yes applies the change, no keeps things as they are. A second answer changes nothing."""
    async with kept.alone(did) as it:
        d = _theirs(it, uid)
        if d is None or d["state"] != "asked":
            return d
        said = {"answer": ans, "by": by, "decided_at": int(time.time())}
        if ans != "yes":
            return _end(it, "kept", "Kept as it was", **said)
        ok, result = await _apply(d)
        return _end(it, "done" if ok else "failed", result, **said)


async def undo(uid: str, did: str) -> Optional[dict]:
    async with kept.alone(did) as it:
        d = _theirs(it, uid)
        if d is None or d["state"] != "done" or not d.get("undo"):
            return d
        ok, result = await _revert(d)
        return _end(it, "undone", result) if ok else d


async def _at_its_deadline(did: str) -> Optional[dict]:
    """Nobody answered: the default happens. None when it could not be done now; it is tried again, and given up after a few times."""
    d = await get(did)
    if d is None:
        return None
    try:
        return await answer(d["uid"], did, d["default"], by="auto")
    except Exception as exc:  # noqa: BLE001 - one question never stops the others
        logger.warning("decision %s: %r", did, exc)
        if await kept.later(did, AGAIN_S) > TRIES:
            async with kept.alone(did) as it:
                if it is not None and it.state == "asked":
                    _end(it, "failed", "Saarthi could not make this change", answer=d["default"], by="auto", decided_at=int(time.time()))
        return None


# ----------------------------------------------------------------------------------------------- the kinds

def _swap(plan: Plan, item: str, expect: str, to: dict) -> Optional[Plan]:
    it = next((i for i in plan.items if i.id == item), None)
    if it is None or it.place is None or it.place.name != expect:
        return None                         # the stop changed meanwhile: leave it to the traveller
    it.place = Spot(**to)
    return plan


async def _apply(d: dict) -> tuple[bool, str]:
    if d["kind"] == "trip_swap":
        from ..routers.trip_v2 import change_for
        a = d["action"]
        saved = await change_for(d["uid"], lambda p: _swap(p, a["item"], a["from"]["name"], a["to"]))
        if saved is None:
            return False, "Your plan changed meanwhile, so nothing was swapped"
        return True, f"{a['to']['name']} instead of {a['from']['name']}"
    if d["kind"] == "trip_retime":
        from ..routers.trip_v2 import change_for
        from .drift import retime
        a = d["action"]
        if await change_for(d["uid"], lambda p: retime(p, a["edits"])) is None:
            return False, "Your plan changed meanwhile, so nothing was moved"
        return True, a.get("what") or "Moved"
    return False, "Unknown"


async def _revert(d: dict) -> tuple[bool, str]:
    if d["kind"] == "trip_swap":
        from ..routers.trip_v2 import change_for
        a = d["action"]
        saved = await change_for(d["uid"], lambda p: _swap(p, a["item"], a["to"]["name"], a["from"]))
        if saved is None:
            return False, "Your plan changed since, so it was left as it is"
        return True, f"Back to {a['from']['name']}"
    if d["kind"] == "trip_retime":
        from ..routers.trip_v2 import change_for
        from .drift import retime
        if await change_for(d["uid"], lambda p: retime(p, d["action"]["edits"], back=True)) is None:
            return False, "Your plan changed since, so it was left as it is"
        return True, "Back to the times you had"
    return False, "Unknown"


# --------------------------------------------------------------------------------------------- asking swaps

async def ask_swaps(uid: str, now: datetime) -> int:
    """Today's visits that are closed, each with an open alternative of the same kind nearby: one question each."""
    from . import db as intel_db
    from .trips import advice
    from ..routers.trip_v2 import load_for

    plan = await load_for(uid)
    if plan is None:
        return 0
    today = now.astimezone(IST).date()
    visits = [it for it in plan.items if it.kind == "visit" and day_of(it.start) == today and it.place]
    if not visits or not intel_db.FEATURES.get("postgis"):
        return 0
    async with intel_db.session() as s:
        found = await advice._closures(s, visits, today)
    asked = 0
    for f in found:
        act = f.get("action") or {}
        it = next((i for i in visits if i.id == act.get("item")), None)
        if act.get("kind") != "swap" or it is None:
            continue
        frm = it.place.model_dump(mode="json", exclude_none=True)
        to = {"name": act["name"], "lat": act["lat"], "lng": act["lng"], "place_id": act["place_id"],
              "city_id": act["city_id"], "city": it.place.city}
        start = at(it.start, 10)
        latest = now + timedelta(hours=2)
        if start is not None and has_time(it.start):
            latest = min(latest, start.replace(tzinfo=IST) - timedelta(minutes=45))
        deadline = max(latest, now + timedelta(minutes=30))
        reason = f["title"].split(":")[0]           # "Closed on Thursdays"
        d = await create(uid, "trip_swap", title=f"Swap {it.place.name} for {to['name']}?",
                         line=f"{reason}: {it.place.name}. {to['name']} is open, {f['line'].split(', ')[-1]}",
                         icon="alt_route", yes="Swap", no="Keep", default="yes", deadline=deadline.timestamp(),
                         action={"item": it.id, "from": frm, "to": to}, undo={"kind": "swap_back"},
                         once=f"swap:{today.isoformat()}:{it.id}")
        asked += bool(d)
    return asked


async def asked_about(uid: str, day: str, place: str) -> bool:
    """A swap question about [place] went out today (the morning brief leaves its Plan B line out)."""
    try:
        return any(d["kind"] == "trip_swap" and d["action"]["from"]["name"].lower() == place.lower()
                   and datetime.fromtimestamp(d["created"], IST).date().isoformat() == day for d in await _of(uid))
    except Exception:  # noqa: BLE001
        return False


# --------------------------------------------------------------------------------------------- the minute tick

async def _push(uid: str, title: str, body: str, data: dict, tag: str) -> None:
    from .alerts import _fcm_token
    from server.notifications import send_push_notification
    token = await asyncio.to_thread(_fcm_token, uid)
    if token:
        await asyncio.to_thread(send_push_notification, token, title, body, data, "saarthi_trip", tag, True)


async def tick() -> dict:
    """Defaults for questions past their deadline; in the morning, today's swap questions."""
    r = cache.redis()
    if not await r.set("intel:decide:tick", "1", nx=True, ex=50):
        return {"skipped": True}
    stats = {"applied": 0, "kept": 0, "asked": 0}
    for did in await kept.due(KIND, "asked"):
        d = await _at_its_deadline(did)
        if d is None:
            continue
        if d.get("state") == "done":
            stats["applied"] += 1
            await _push(d["uid"], f"Done: {d['result']}", "No answer came, so Saarthi made the change. Undo it in "
                        "the app or here.", {"type": "decision_done", "id": did, "route": "/home"}, tag=f"d-{did}")
        else:
            stats["kept"] += 1
    t = datetime.now(timezone.utc)
    local = t.astimezone(IST)
    if ASK_FROM <= (local.hour, local.minute) <= ASK_TO:
        from .alerts import TRIP_KEY
        day = local.strftime("%Y%m%d")
        for uid in await r.zrangebyscore(TRIP_KEY, t.timestamp(), "+inf"):
            uid = uid.decode() if isinstance(uid, bytes) else uid
            if not await r.set(f"intel:decide:swaps:{uid}:{day}", "1", nx=True, ex=2 * 86400):
                continue
            try:
                stats["asked"] += await ask_swaps(uid, t)
            except Exception as exc:  # noqa: BLE001 - one traveller never stops the others
                logger.info("decisions: swaps for %s: %s", uid, exc)
    # During the day: is the plan drifting (running late, a stop missed)? Each traveller every 10 minutes at most.
    if (7, 0) <= (local.hour, local.minute) <= (22, 0):
        from . import drift
        from .alerts import TRIP_KEY
        for uid in await r.zrangebyscore(TRIP_KEY, t.timestamp(), "+inf", start=0, num=500):
            uid = uid.decode() if isinstance(uid, bytes) else uid
            try:
                stats["asked"] += await drift.check(uid, t)
            except Exception as exc:  # noqa: BLE001 - one traveller never stops the others
                logger.info("decisions: drift for %s: %s", uid, exc)
    return stats


_task: Optional[asyncio.Task] = None


def start() -> None:
    """From the API's lifespan: the minute tick, for as long as the process runs."""
    global _task

    async def loop() -> None:
        await asyncio.sleep(20)
        try:
            await kept.from_redis()
        except Exception as exc:  # noqa: BLE001
            logger.warning("decisions: what waited in redis stays there: %r", exc)
        while True:
            try:
                s = await tick()
                if s.get("applied") or s.get("asked"):
                    logger.info("decisions: %s", s)
            except Exception as exc:  # noqa: BLE001
                logger.info("decisions tick: %s", exc)
            await asyncio.sleep(60)

    if _task is None or _task.done():
        _task = asyncio.create_task(loop())
