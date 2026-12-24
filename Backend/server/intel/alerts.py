"""Alerts engine v2 (plan section 11): the same zones that phones draw decide who hears what, and how loudly.

Phones register a *watch*: an approximate position (rounded to about 500 m by the phone), the trip's next stops and
quiet hours. It lives in Redis for a day and is never written to a database.

Every few minutes the zones that changed since the last run are scored for each traveller who may care:

    relevance = severity x closeness in space x closeness in time x personal weight x confidence

Above PUSH_AT it is a notification; above INBOX_AT it waits in the in-app inbox. Non-critical pushes are limited
to DAILY_PUSHES a day and held back in quiet hours; a danger zone where the traveller is, or an official red
warning, ignores both. An update replaces the earlier notification (same tag), and a zone that is cleared sends a
"cleared" update to whoever was told. "Not relevant" and "Wrong" teach the engine: the first lowers that
category's weight for the traveller, the second sends the event back to the research agent.
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
from datetime import datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select

from . import db
from .cities import km
from .common import cache
from .me import likes
from .models import Event, Zone
from .signals import whom
from .signals.taxonomy import CATEGORIES
from .signals.zones import level_now

logger = logging.getLogger(__name__)

IST = timezone(timedelta(hours=5, minutes=30))
LEVEL_W = {"caution": 0.4, "avoid": 0.7, "danger": 1.0}
LEVEL_RANK = {None: 0, "caution": 1, "avoid": 2, "danger": 3}
LEVEL_LABEL = {"caution": "Take care", "avoid": "Avoid", "danger": "Danger"}
PUSH_AT = 0.35
INBOX_AT = 0.12
DAILY_PUSHES = 3
NEAR_KM = 5.0
WATCH_TTL = 24 * 3600
POSITION_FRESH_S = 3 * 3600
GEO_KEY = "intel:watch:geo"
TRIP_KEY = "intel:watch:trip"
CURSOR_KEY = "intel:alerts:cursor"
BEGAN_KEY = "intel:alerts:began"
HALF_HOUR = 1800                 # the steps in which areas begin and end (zones.STEP)


def _wkey(uid: str) -> str:
    return f"intel:watch:{uid}"


# ------------------------------------------------------------------------------------------------- watches

async def put_watch(uid: str, lat: Optional[float], lng: Optional[float], trip: list[dict],
                    quiet: Optional[tuple[str, str]] = None, brief: bool = True) -> dict:
    r = cache.redis()
    now = datetime.now(timezone.utc)
    w: dict = {"at": now.isoformat()}
    if lat is not None and lng is not None:
        lat, lng = round(lat, 3), round(lng, 3)
        w.update(lat=lat, lng=lng, pos_at=now.isoformat())
        await r.geoadd(GEO_KEY, (lng, lat, uid))
    else:
        await r.zrem(GEO_KEY, uid)
    stops = []
    for t in trip[:12]:
        try:
            stops.append({"lat": round(float(t["lat"]), 3), "lng": round(float(t["lng"]), 3),
                          "name": str(t.get("name") or "")[:80], "start": t.get("start"), "end": t.get("end")})
        except (KeyError, TypeError, ValueError):
            continue
    w["trip"] = stops
    w["brief"] = bool(brief)
    if quiet:
        w["quiet"] = list(quiet)
    await r.set(_wkey(uid), json.dumps(w), ex=WATCH_TTL)
    if stops:
        await r.zadd(TRIP_KEY, {uid: now.timestamp() + WATCH_TTL})
    else:
        await r.zrem(TRIP_KEY, uid)
    return {"ok": True, "stops": len(stops), "position": "lat" in w}


async def move_watch(uid: str, lat: float, lng: float) -> bool:
    """The phone was seen here while the app was closed: whoever has alerts on gets those of this place from now on."""
    r = cache.redis()
    raw = await r.get(_wkey(uid))
    if not raw:
        return False                            # alerts are off, or the app was not used for a day
    now, w = datetime.now(timezone.utc), json.loads(raw)
    w.update(lat=round(lat, 3), lng=round(lng, 3), pos_at=now.isoformat())
    await r.geoadd(GEO_KEY, (w["lng"], w["lat"], uid))
    await r.set(_wkey(uid), json.dumps(w), ex=WATCH_TTL)
    if w.get("trip"):
        await r.zadd(TRIP_KEY, {uid: now.timestamp() + WATCH_TTL})
    return True


async def drop_watch(uid: str) -> None:
    r = cache.redis()
    await r.delete(_wkey(uid))
    await r.zrem(GEO_KEY, uid)
    await r.zrem(TRIP_KEY, uid)


async def _watch(uid: str) -> Optional[dict]:
    raw = await cache.redis().get(_wkey(uid))
    return json.loads(raw) if raw else None


def _day(t: Optional[str]) -> Optional[datetime]:
    if not t:
        return None
    if str(t).isdigit():                       # epoch milliseconds, as the phone stores trip dates
        return datetime.fromtimestamp(int(t) / 1000, timezone.utc)
    try:
        d = datetime.fromisoformat(str(t).replace("Z", "+00:00"))
    except ValueError:
        return None
    return d if d.tzinfo else d.replace(tzinfo=IST)


def _in_quiet(w: dict, now: datetime) -> bool:
    start, end = (w.get("quiet") or ["22:00", "07:00"])[:2]
    try:
        sh, sm = (int(x) for x in start.split(":"))
        eh, em = (int(x) for x in end.split(":"))
    except ValueError:
        return False
    t = now.astimezone(IST)
    m, a, b = t.hour * 60 + t.minute, sh * 60 + sm, eh * 60 + em
    return (a <= m < b) if a < b else (m >= a or m < b)


# --------------------------------------------------------------------------------------------- scoring

def _peak(z: Zone, now: datetime, hours: int = 6) -> tuple[Optional[str], Optional[datetime]]:
    """The highest level in the next hours and when it first applies."""
    best, when = None, None
    for i in range(hours * 2 + 1):
        t = now + timedelta(minutes=30 * i)
        lvl = level_now(z, t) if (z.schedule or z.recurrence) else z.level
        if LEVEL_RANK[lvl] > LEVEL_RANK[best]:
            best, when = lvl, t
    return best, when


def _span(z: Zone, now: datetime) -> tuple[Optional[datetime], Optional[datetime]]:
    """Start and end of the next stretch in force (today and tomorrow)."""
    start = end = None
    for i in range(96):
        t = now + timedelta(minutes=30 * i)
        on = (level_now(z, t) if (z.schedule or z.recurrence) else z.level) is not None
        if on and start is None:
            start = t
        if start is not None and not on:
            end = t
            break
    return start, end


def _clock(t: datetime, now: datetime) -> str:
    lt, ln = t.astimezone(IST), now.astimezone(IST)
    h = lt.strftime("%I").lstrip("0")
    s = f"{h}:{lt:%M} {'am' if lt.hour < 12 else 'pm'}".replace(":00 ", " ")
    if lt.date() == ln.date():
        return s
    if lt.date() == (ln + timedelta(days=1)).date():
        return f"{s} tomorrow"
    return f"{s} on {lt:%d %b}"


def _when_text(z: Zone, now: datetime) -> str:
    start, end = _span(z, now)
    if start is None:
        return ""
    if start <= now + timedelta(minutes=5):
        return f"Until {_clock(end, now)}." if end else "In force now."
    return f"From {_clock(start, now)}" + (f" to {_clock(end, now)}." if end else ".")


def score(z: Zone, w: dict, now: datetime, weight: float = 1.0) -> Optional[dict]:
    """How much zone `z` matters to the traveller behind watch `w` (None: not at all)."""
    if z.kind in ("diffuse", "note"):
        return None          # history zones are drawn on the map and checked on the phone, never pushed; a note concerns no place
    peak, at = _peak(z, now)
    if peak is None:
        return None
    sev = LEVEL_W[peak]
    if z.kind in ("checking", "past"):
        sev *= 0.75
    space, why, dist = 0.0, None, None
    if w.get("lat") is not None and _day(w.get("pos_at")) and \
            (now - _day(w["pos_at"])).total_seconds() < POSITION_FRESH_S:
        d = max(0.0, km(w["lat"], w["lng"], z.center_lat, z.center_lng) - z.radius_m / 1000.0)
        if d <= NEAR_KM:
            space, why, dist = (1.0 if d <= 0.3 else math.exp(-d / 2.0)), "near", d
    for st in w.get("trip") or []:
        a, b = _day(st.get("start")), _day(st.get("end")) or _day(st.get("start"))
        if a is None or b is None:
            continue
        if b + timedelta(days=1) < now or a > now + timedelta(hours=30):
            continue
        d = max(0.0, km(st["lat"], st["lng"], z.center_lat, z.center_lng) - z.radius_m / 1000.0)
        if d > 3.0:
            continue
        today = a <= now + timedelta(hours=12)
        s = (0.6 if today else 0.4) * math.exp(-d / 3.0)
        if s > space:
            space, why, dist = s, "trip", d
            w = {**w, "_stop": st.get("name")}
    if space == 0:
        return None
    lead = (at - now).total_seconds() / 3600 if at else 0
    timing = 1.0 if lead <= 0.25 else 0.8 if lead <= 3 else 0.6
    conf = max(0.3, min(1.0, z.confidence))
    rel = round(sev * space * timing * weight * conf, 3)
    inside = why == "near" and dist is not None and dist <= 0.3
    critical = peak == "danger" and inside and lead <= 0.25 and z.kind not in ("checking", "town")
    if z.kind == "official" and peak == "danger" and why == "near" and (dist or 0) <= 1.0:
        critical = True
    if z.kind == "past":
        rel = min(rel, PUSH_AT / 2)          # over and done: it waits in the inbox and never rings
    return {"relevance": rel, "peak": peak, "why": why, "km": dist, "critical": critical,
            "stop": w.get("_stop")}


def message(z: Zone, s: dict, now: datetime) -> tuple[str, str]:
    past = z.kind == "past"
    title = z.title if past else f"{LEVEL_LABEL[s['peak']]}: {z.title}"
    if len(title) > 72:
        title = title[:71].rsplit(" ", 1)[0] + "..."
    where = ""
    if s["why"] == "near":
        where = "You are in this area." if (s["km"] or 0) <= 0.3 else f"About {s['km']:.1f} km from you."
    elif s["why"] == "trip":
        where = f"Near {s['stop']} on your trip." if s.get("stop") else "Near a stop on your trip."
    check = " Not confirmed yet." if z.kind == "checking" else ""
    if past:
        where = where.replace("You are in this area.", "Close to where you are.")
    when = f"{(z.reasons or ['Happened once'])[0]}." if past else _when_text(z, now)
    body = " ".join(x for x in [when, where + check, z.advice or ""] if x).strip()
    return title, body[:230]


# ------------------------------------------------------------------------------------------------ delivery

def _fcm_token(uid: str) -> Optional[str]:
    try:
        from server.db import SessionLocal, Tourist
        with SessionLocal() as dbs:
            row = dbs.query(Tourist.fcm_token).filter(Tourist.id == uid).first()
            return row[0] if row else None
    except Exception as exc:  # noqa: BLE001
        logger.info("alerts: token lookup failed: %s", exc)
        return None


async def _push(uid: str, title: str, body: str, zone_id: int, critical: bool) -> bool:
    token = await asyncio.to_thread(_fcm_token, uid)
    if not token:
        return False
    from server.notifications import send_push_notification
    data = {"type": "zone_alert", "zone_id": zone_id, "route": f"/zones/{zone_id}",
            "critical": "1" if critical else "0"}
    return await asyncio.to_thread(send_push_notification, token, title, body, data, "saarthi_alerts",
                                   f"zone-{zone_id}")


async def _passing(uid: str, now: datetime) -> bool:
    """On a train or a road at this moment: what lies beside it is behind them before they have read it."""
    from . import trace
    from .me import keep
    try:
        async with db.session() as s:
            return await keep.riding(s, trace.who(uid), now)
    except Exception as exc:  # noqa: BLE001
        logger.info("alerts: whether they ride is not known: %s", type(exc).__name__)
        return False


async def _inbox(uid: str, item: dict) -> None:
    r = cache.redis()
    k = f"intel:inbox:{uid}"
    await r.lpush(k, json.dumps(item))
    await r.ltrim(k, 0, 49)
    await r.expire(k, 8 * 86400)


async def inbox(uid: str, limit: int = 30) -> list[dict]:
    raw = await cache.redis().lrange(f"intel:inbox:{uid}", 0, limit - 1)
    seen, out = set(), []
    for x in raw:
        item = json.loads(x)
        if item.get("zone_id") in seen:
            continue                   # the newest word on each zone only
        seen.add(item.get("zone_id"))
        out.append(item)
    return out


async def weights(uid: str) -> dict[str, float]:
    raw = await cache.redis().hgetall(f"intel:alertw:{uid}")
    return {(k.decode() if isinstance(k, bytes) else k): float(v) for k, v in raw.items()}


async def _candidates(z: Zone) -> set[str]:
    r = cache.redis()
    out: set[str] = set()
    try:
        near = await r.geosearch(GEO_KEY, longitude=z.center_lng, latitude=z.center_lat,
                                 radius=z.radius_m / 1000.0 + NEAR_KM, unit="km", count=5000)
        out.update(m.decode() if isinstance(m, bytes) else m for m in near)
    except Exception as exc:  # noqa: BLE001
        logger.info("alerts: geosearch failed: %s", exc)
    now = datetime.now(timezone.utc).timestamp()
    await r.zremrangebyscore(TRIP_KEY, 0, now)
    trip = await r.zrangebyscore(TRIP_KEY, now, "+inf", start=0, num=5000)
    out.update(m.decode() if isinstance(m, bytes) else m for m in trip)
    return out


async def _deliver(z: Zone, now: datetime, stats: dict) -> None:
    r = cache.redis()
    day = now.astimezone(IST).strftime("%Y%m%d")
    for uid in await _candidates(z):
        w = await _watch(uid)
        if w is None:
            await r.zrem(GEO_KEY, uid)
            continue
        cat_w = (await weights(uid)).get(z.category, 1.0)
        s = score(z, w, now, cat_w)
        if s is not None and whom.PEOPLE & set(z.who or ()) and s["relevance"] >= INBOX_AT / whom.MORE:
            s["relevance"] = round(s["relevance"] * whom.factor(z.who, await asyncio.to_thread(whom.of_account, uid)), 3)
        if s is not None and not s["critical"] and INBOX_AT / 1.2 <= s["relevance"] <= PUSH_AT * 1.25:      # else it changes nothing
            async with db.session() as own:                                 # warned early, or only when it is serious: danger always is told
                s["relevance"] = round(s["relevance"] * (1 + 0.2 * (await likes.of(own, uid))["careful"]), 3)
        if s is None or s["relevance"] < INBOX_AT and not s["critical"]:
            continue
        told_raw = await r.hget(f"intel:told:{uid}", str(z.id))
        told = json.loads(told_raw) if told_raw else None
        if told and LEVEL_RANK[told.get("level")] >= LEVEL_RANK[s["peak"]] and not (s["critical"] and not told.get("critical")):
            continue                   # nothing new for this traveller
        title, body = message(z, s, now)
        pushed = False
        if s["critical"]:
            pushed = await _push(uid, title, body, z.id, True)
        elif s["relevance"] >= PUSH_AT and not _in_quiet(w, now) and not (s["why"] == "near" and await _passing(uid, now)):
            used = await cache.incr_window(f"intel:pushes:{uid}:{day}", 26 * 3600)
            if used <= DAILY_PUSHES:
                pushed = await _push(uid, title, body, z.id, False)
        cat = CATEGORIES.get(z.category)
        await _inbox(uid, {"zone_id": z.id, "version": z.version, "title": title, "body": body,
                           "level": s["peak"], "category": z.category,
                           "icon": "info" if z.kind == "past" else cat.icon if cat else "warning",
                           "why": s["why"], "critical": s["critical"], "pushed": pushed, "at": now.isoformat()})
        await r.hset(f"intel:told:{uid}", str(z.id), json.dumps({"level": s["peak"], "pushed": pushed,
                                                                "critical": s["critical"], "at": now.isoformat()}))
        await r.expire(f"intel:told:{uid}", 3 * 86400)
        await r.sadd(f"intel:zone_told:{z.id}", uid)
        await r.expire(f"intel:zone_told:{z.id}", 3 * 86400)
        stats["pushed" if pushed else "inbox"] += 1


async def _cleared(z: Zone, now: datetime, stats: dict) -> None:
    """A zone was refuted or ended: whoever was pushed about it in the last 12 hours sees it cleared."""
    r = cache.redis()
    if z.kind in ("past", "note"):               # it was told as over already, or never told
        await r.delete(f"intel:zone_told:{z.id}")
        return
    for m in await r.smembers(f"intel:zone_told:{z.id}"):
        uid = m.decode() if isinstance(m, bytes) else m
        raw = await r.hget(f"intel:told:{uid}", str(z.id))
        told = json.loads(raw) if raw else None
        if not told or told.get("cleared"):
            continue
        at = _day(told.get("at"))
        title = f"Cleared: {z.title}"[:72]
        body = "Saarthi no longer sees a risk here."
        if told.get("pushed") and at and now - at < timedelta(hours=12):
            await _push(uid, title, body, z.id, False)
            stats["cleared"] += 1
        await _inbox(uid, {"zone_id": z.id, "version": z.version, "title": title, "body": body, "level": None,
                           "category": z.category, "icon": "verified_user", "why": "cleared", "critical": False,
                           "pushed": bool(told.get("pushed")), "at": now.isoformat()})
        await r.hset(f"intel:told:{uid}", str(z.id), json.dumps({**told, "cleared": True}))
    await r.delete(f"intel:zone_told:{z.id}")


async def _beginning(s, now: datetime) -> list[Zone]:
    """Areas that come into force at this half hour: a street that is unsafe after dark was no news when it was found at noon."""
    r = cache.redis()
    half = datetime.fromtimestamp(now.timestamp() // HALF_HOUR * HALF_HOUR, timezone.utc).isoformat()
    last = await r.getset(BEGAN_KEY, half)
    if (last.decode() if isinstance(last, bytes) else last) in (None, half):
        return []
    rows = (await s.execute(select(Zone).where(Zone.deleted.is_(False), Zone.valid_until > now, Zone.schedule.contains([{"from": half}]))
                            .order_by(Zone.id).limit(400))).scalars().all()
    return [z for z in rows if not any(x["to"] == half for x in z.schedule)]


async def run() -> dict:
    """One pass over the zones that changed since the last pass, or begin now."""
    r = cache.redis()
    if not await r.set("intel:lock:alerts", "1", nx=True, ex=600):
        return {"skipped": "running"}
    stats = {"zones": 0, "pushed": 0, "inbox": 0, "cleared": 0}
    try:
        now = datetime.now(timezone.utc)
        async with db.session() as s:
            cursor = await r.get(CURSOR_KEY)
            if cursor is None:
                # First run: start from now, so the zones that already exist do not all arrive at once.
                top = (await s.execute(select(func.max(Zone.seq)))).scalar() or 0
                await r.set(CURSOR_KEY, top)
                return {**stats, "started_at_seq": top}
            zones = (await s.execute(select(Zone).where(Zone.seq > int(cursor)).order_by(Zone.seq)
                                     .limit(400))).scalars().all()
            for z in zones:
                stats["zones"] += 1
                try:
                    if z.deleted:
                        await _cleared(z, now, stats)
                    elif not z.valid_until or z.valid_until > now:
                        await _deliver(z, now, stats)
                except Exception as exc:  # noqa: BLE001
                    logger.warning("alerts: zone %s failed: %s", z.id, exc)
                await r.set(CURSOR_KEY, z.seq)
            done = {z.id for z in zones}
            for z in await _beginning(s, now):
                if z.id not in done:
                    stats["zones"] += 1
                    try:
                        await _deliver(z, now, stats)
                    except Exception as exc:  # noqa: BLE001
                        logger.warning("alerts: zone %s, beginning now, failed: %s", z.id, exc)
        if stats["zones"]:
            logger.info("alerts: %s", stats)
        return stats
    finally:
        await r.delete("intel:lock:alerts")


async def feedback(uid: str, zone_id: int, kind: str) -> dict:
    """useful | not_relevant | wrong."""
    r = cache.redis()
    out: dict = {"ok": True}
    async with db.session() as s:
        z = await s.get(Zone, zone_id)
        if z is None:
            return {"ok": False}
        k = f"intel:alertw:{uid}"
        w = (await weights(uid)).get(z.category, 1.0)
        if kind == "not_relevant":
            await r.hset(k, z.category, round(max(0.3, w * 0.8), 3))
        elif kind == "useful":
            await r.hset(k, z.category, round(min(1.5, w * 1.1), 3))
        elif kind == "wrong" and z.event_id:
            # One voice per traveller per zone; enough of them send the event back to the research agent.
            if await r.sadd(f"intel:wrong:{zone_id}", uid):
                await r.expire(f"intel:wrong:{zone_id}", 3 * 86400)
                n = await r.scard(f"intel:wrong:{zone_id}")
                ev = await s.get(Event, z.event_id)
                if ev is not None:
                    ev.evidence = (list(ev.evidence or []) + [{"kind": "feedback", "verdict": "wrong", "n": n,
                                                              "at": datetime.now(timezone.utc).isoformat()}])[-40:]
                    await s.commit()
                    if n in (1, 3, 10) and await r.set(f"intel:wrong:queued:{zone_id}", "1", nx=True, ex=1800):
                        from server.tasks.intel_tasks import investigate_one
                        investigate_one.apply_async(args=[z.event_id], queue="intel")
                        out["checking"] = True
    return out
