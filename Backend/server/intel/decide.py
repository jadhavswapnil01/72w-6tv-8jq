"""Decisions: when Saarthi wants to change something of the traveller's own, it asks first.

A decision is asked in a notification (two buttons), and waits on Home. When nobody answers by its deadline the
default is applied and the traveller is told, with Undo. Only reversible changes to the traveller's own plan are
ever applied without an answer; anything that contacts other people or shares a location is never decided here.

Kinds:
  trip_swap   today's stop is closed (or inside a zone): visit the nearby alternative of the same kind instead.
  trip_retime the day is drifting (intel/drift.py): running late, so move the rest of today later; or a stop was
              missed, so move it to tomorrow. Default Keep: nothing moves without a Yes.

Runs inside the API process (`start()` from the app's lifespan): one tick a minute, under a Redis lock so only one
worker acts. Applying a change writes the encrypted profile, which the API process already does every request.
"""
from __future__ import annotations

import asyncio
import logging
import secrets
import time
from datetime import datetime, timedelta, timezone
from typing import Any, Callable, Optional

from .common import cache
from .alerts import IST
from .trips.plan import Plan, Spot, at, day_of, has_time

logger = logging.getLogger(__name__)

TTL = 3 * 86400
DUE = "intel:decisions:due"
ASK_FROM, ASK_TO = (6, 45), (10, 30)        # India time: the day's swap questions go out in the morning
KEEP_DONE = 24 * 3600                        # how long an answered decision stays on Home (for Undo)


def _key(did: str) -> str:
    return f"intel:decision:{did}"


def _ukey(uid: str) -> str:
    return f"intel:decisions:u:{uid}"


async def get(did: str) -> Optional[dict]:
    d = await cache.get_json(_key(did))
    return d if isinstance(d, dict) else None


async def _put(d: dict) -> None:
    await cache.set_json(_key(d["id"]), d, TTL)


def view(d: dict) -> dict:
    """What the phone shows: no user id, no stored plan pieces."""
    return {k: d.get(k) for k in ("id", "kind", "title", "line", "icon", "yes", "no", "default", "deadline",
                                  "state", "answer", "by", "result", "decided_at")} | {
        "can_undo": d.get("state") == "done" and bool(d.get("undo")) and time.time() - (d.get("decided_at") or 0)
        < KEEP_DONE}


async def create(uid: str, kind: str, *, title: str, line: str, icon: str, yes: str, no: str, default: str,
                 deadline: float, action: dict, undo: Optional[dict] = None, once: Optional[str] = None,
                 push: bool = True) -> Optional[dict]:
    """Asks [uid] (a notification with [yes] and [no]); [default] ("yes" or "no") happens at [deadline]."""
    r = cache.redis()
    if once and not await r.set(f"intel:decision:once:{uid}:{once}", "1", nx=True, ex=2 * 86400):
        return None
    now = time.time()
    d = {"id": secrets.token_urlsafe(9), "uid": uid, "kind": kind, "title": title, "line": line, "icon": icon,
         "yes": yes, "no": no, "default": default, "deadline": int(deadline), "created": int(now), "state": "asked",
         "action": action, "undo": undo}
    await _put(d)
    await r.zadd(_ukey(uid), {d["id"]: now})
    await r.expire(_ukey(uid), TTL)
    await r.zadd(DUE, {d["id"]: deadline})
    if push:
        mins = max(1, int((deadline - now) // 60))
        when = f"in {mins} min" if mins < 90 else datetime.fromtimestamp(deadline, IST).strftime("at %-I:%M %p")
        tail = f"Saarthi does it {when} unless you say no." if default == "yes" else f"Tap {yes} to change it."
        await _push(uid, title, f"{line}. {tail}",
                    {"type": "decision", "id": d["id"], "yes": yes, "no": no, "route": "/home"}, tag=f"d-{d['id']}")
    return d


async def mine(uid: str) -> list[dict]:
    """Waiting decisions, then those answered in the last day (newest first)."""
    r = cache.redis()
    ids = await r.zrevrange(_ukey(uid), 0, 20)
    out = []
    for did in ids:
        did = did.decode() if isinstance(did, bytes) else did
        d = await get(did)
        if d is None:
            await r.zrem(_ukey(uid), did)
            continue
        if d["state"] == "asked" or time.time() - (d.get("decided_at") or 0) < KEEP_DONE:
            out.append(view(d))
    out.sort(key=lambda v: (v["state"] != "asked", -(v.get("decided_at") or 0)))
    return out


_BUSY = object()


async def _locked(did: str, fn: Callable[[], Any]) -> Any:
    """[fn] alone on this decision; _BUSY while another answer is being applied."""
    r = cache.redis()
    if not await r.set(f"intel:decision:lock:{did}", "1", nx=True, ex=60):
        return _BUSY
    try:
        return await fn()
    finally:
        await r.delete(f"intel:decision:lock:{did}")


async def _own(uid: str, did: str) -> Optional[dict]:
    d = await get(did)
    return d if d is not None and d["uid"] == uid else None


async def answer(uid: str, did: str, ans: str, by: str = "user") -> Optional[dict]:
    """Yes applies the change, no keeps things as they are. A second answer changes nothing."""
    async def go() -> Optional[dict]:
        d = await get(did)
        if d is None or d["uid"] != uid:
            return None
        if d["state"] != "asked":
            return d
        d.update(answer=ans, by=by, decided_at=int(time.time()))
        if ans == "yes":
            ok, result = await _apply(d)
            d["state"], d["result"] = ("done", result) if ok else ("failed", result)
        else:
            d["state"], d["result"] = "kept", "Kept as it was"
        await _put(d)
        await cache.redis().zrem(DUE, did)
        return d
    d = await _locked(did, go)
    return await _own(uid, did) if d is _BUSY else d


async def undo(uid: str, did: str) -> Optional[dict]:
    async def go() -> Optional[dict]:
        d = await get(did)
        if d is None or d["uid"] != uid:
            return None
        if d["state"] != "done" or not d.get("undo"):
            return d
        ok, result = await _revert(d)
        if ok:
            d["state"], d["result"] = "undone", result
            await _put(d)
        return d
    d = await _locked(did, go)
    return await _own(uid, did) if d is _BUSY else d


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
        if d:
            await cache.redis().set(f"intel:decision:place:{uid}:{today.isoformat()}:{it.place.name.lower()}", "1",
                                    ex=2 * 86400)
            asked += 1
    return asked


async def asked_about(uid: str, day: str, place: str) -> bool:
    """A swap question about [place] went out today (the morning brief leaves its Plan B line out)."""
    try:
        return bool(await cache.redis().exists(f"intel:decision:place:{uid}:{day}:{place.lower()}"))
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
    now = time.time()
    for did in await r.zrangebyscore(DUE, 0, now, start=0, num=50):
        did = did.decode() if isinstance(did, bytes) else did
        d = await get(did)
        if d is None or d["state"] != "asked":
            await r.zrem(DUE, did)
            continue
        d = await answer(d["uid"], did, d["default"], by="auto") or d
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
