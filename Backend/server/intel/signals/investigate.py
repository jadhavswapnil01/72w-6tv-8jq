"""Research agent for events Saarthi is not sure about (plan section 9).

An event stays "checking" while its sources are few or weak. The agent looks for more, within a budget:
1. inside Saarthi: other signals near it, SOS raised near it (counts only, never who);
2. news of the last day (Google News in English and the state language, GDELT);
3. a fresh web search;
4. live traffic on the road it names (a march or a blockage slows it);
5. for a severe event still unclear: one search-grounded model answer.
A judge model then weighs the numbered evidence: confirmed, refuted, over, or still unclear, with "what we know" and
"what we do not know yet". The verdict moves the event (and its zone), and a re-check is scheduled (10 minutes, 30,
2 hours, 6 hours) until the event is settled or ends.
"""
from __future__ import annotations

import asyncio
import logging
import math
import time
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from geoalchemy2.shape import to_shape
from pydantic import BaseModel, Field
from sqlalchemy import select, text
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..cities import km
from ..common import cache
from ..llm import LLMError, generate, run_json
from ..models import City, Event, RawItem, Signal, Zone
from . import worth
from .events import combine, reliability
from .taxonomy import CATEGORIES

logger = logging.getLogger(__name__)

RECHECK_MIN = [10, 30, 120, 360]
MAX_CHECKS = 5
TIME_BUDGET_S = 180.0
TRAFFIC_CATEGORIES = {"protest", "traffic", "unrest", "flood", "road_hazard", "landslide", "crowd", "transport"}
IST = timezone(timedelta(hours=5, minutes=30))
LANG_NAMES = {"ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "te": "Telugu", "hi": "Hindi", "mr": "Marathi",
              "bn": "Bengali", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "as": "Assamese"}


class Verdict(BaseModel):
    verdict: Literal["confirmed", "refuted", "over", "unclear"]
    confidence: float = Field(..., ge=0, le=1, description="how sure the verdict is")
    known: list[str] = Field(default_factory=list, description="what we know, each with its time when given")
    unknown: list[str] = Field(default_factory=list, description="what we do not know yet")
    supporting: list[int] = Field(default_factory=list, description="numbers of the evidence that support it")
    ends_at: Optional[str] = Field(None, description="ISO time the evidence gives for the end, if any")
    reason: str = ""


JUDGE = """You check one reported event for a travel safety app in India. Weigh the numbered evidence.
- confirmed: independent, specific evidence that it happened or is happening (not a copy of the same report).
- refuted: credible evidence that it did not happen, or the report was about another place or time.
- over: it happened but has clearly ended (cleared, called off, reopened).
- unclear: not enough to say either way. Silence alone is not a refutation within the first hours.
Official sources (police, district administration, IMD, NDMA) weigh most; one outlet copied by others counts once;
traffic far slower than usual supports a blockage on that road; SOS near the place supports danger but proves
nothing alone. Write "known" and "unknown" as short plain sentences a traveller understands, with times in
India time. Never name private people."""


def _checks(ev: Event) -> list[dict]:
    return [e for e in (ev.evidence or []) if e.get("kind") == "check"]


def next_check(ev: Event, now: datetime) -> Optional[datetime]:
    """When the event should next be looked at (None: never again)."""
    checks = _checks(ev)
    if len(checks) >= MAX_CHECKS:
        return None
    if not checks:
        return now
    nxt = checks[-1].get("next")
    return datetime.fromisoformat(nxt) if nxt else None


def priority(ev: Event) -> float:
    cat = CATEGORIES.get(ev.category)
    weight = cat.tourist_weight if cat else 0.8
    unsure = 1.0 - abs(ev.confidence - 0.5) * 1.4          # most worth checking near 0.5
    return ev.severity * weight * max(0.2, unsure) * (0.5 + ev.tourist_relevance)


async def due(s: AsyncSession, now: datetime, limit: int = 3) -> list[Event]:
    rows = (await s.execute(
        select(Event).where(Event.status == "checking", Event.time_end > now - timedelta(hours=1),
                            Event.confidence >= 0.2, Event.confidence < 0.85)
        .order_by((Event.severity * Event.tourist_relevance).desc()).limit(80))).scalars().all()
    ready = []
    for ev in rows:
        when = next_check(ev, now)
        # Searches are few: they go to what may become an area or a notice, not to a crime that is over or a land deal.
        if worth.judge(ev, now, wide=ev.place_kind == "city").outcome != "zone":
            continue
        if when is not None and when <= now and (ev.severity >= 0.35 or ev.tourist_relevance >= 0.6):
            ready.append(ev)
    ready.sort(key=priority, reverse=True)
    return ready[:limit]


# ------------------------------------------------------------------------------------------------ evidence

async def _inside(s: AsyncSession, ev: Event, centre: tuple[float, float]) -> list[dict]:
    """Other Saarthi signals near the event in time and space that are not already part of it."""
    if ev.geom is None:
        return []
    t0 = (ev.time_start or ev.created_at or datetime.now(timezone.utc)) - timedelta(hours=12)
    t1 = (ev.time_end or datetime.now(timezone.utc)) + timedelta(hours=6)
    rows = (await s.execute(
        select(Signal, RawItem).join(RawItem, RawItem.id == Signal.raw_item_id, isouter=True)
        .where(Signal.event_id.is_distinct_from(ev.id), Signal.created_at >= t0, Signal.created_at <= t1,
               Signal.geom.isnot(None),
               text("ST_DWithin(signals.geom::geography, (SELECT geom FROM events WHERE id = :eid)::geography, 2000)")
               .bindparams(eid=ev.id))
        .order_by(Signal.created_at.desc()).limit(8))).all()
    out = []
    for sig, raw in rows:
        at = (raw.published_at if raw and raw.published_at else None) or sig.created_at
        out.append({"type": "saarthi", "text": f"{sig.category}: {sig.summary or ''}"[:300],
                    "source": (raw.outlet or raw.source) if raw else "Saarthi",
                    "url": raw.url if raw else None, "at": at.isoformat() if at else None,
                    "r": reliability(raw.source if raw else "", raw.outlet if raw else None, raw.url if raw else None)})
    return out


def _sos_near(lat: float, lng: float, hours: int = 6, radius_km: float = 1.0) -> int:
    """How many SOS were raised near a point lately (a count only; who raised them never leaves the database)."""
    try:
        from server.db import Alert, AlertType, SessionLocal
    except Exception:  # noqa: BLE001
        return 0
    since = int((time.time() - hours * 3600) * 1000)
    dlat = radius_km / 111.0
    dlng = radius_km / (111.0 * max(0.2, abs(math.cos(math.radians(lat)))))
    try:
        with SessionLocal() as dbs:
            return dbs.query(Alert).filter(
                Alert.alert_type == AlertType.SOS, Alert.created_at >= since,
                Alert.location_lat.between(lat - dlat, lat + dlat),
                Alert.location_lon.between(lng - dlng, lng + dlng)).count()
    except Exception as exc:  # noqa: BLE001
        logger.debug("sos count failed: %s", exc)
        return 0


def _query(ev: Event, city: Optional[City]) -> str:
    cat = CATEGORIES.get(ev.category)
    place = (ev.place_text or "").split(",")[0].strip()
    words = [place] if place else []
    if city and city.name.lower() not in place.lower():
        words.append(city.name)
    words.append((cat.label if cat else ev.category).split(" or ")[0].lower())
    return " ".join(w for w in words if w)[:120]


async def _news(ev: Event, city: Optional[City]) -> list[dict]:
    from ..web.news import latest_news
    langs = ["en"] + [x for x in ((city.languages or []) if city else [])[:1] if x != "en"]
    known = {x.get("url") for x in ev.sources or []}
    try:
        arts = await latest_news(_query(ev, city), days=1, limit=8, languages=tuple(langs))
    except Exception as exc:  # noqa: BLE001
        logger.info("investigate news failed: %s", exc)
        return []
    return [{"type": "news", "text": f"{a.get('title', '')}. {a.get('snippet', '')}"[:400],
             "source": a.get("source"), "url": a.get("url"), "at": a.get("published_at"),
             "r": reliability("news", a.get("source"), a.get("url"))}
            for a in arts if a.get("url") not in known]


async def _web(ev: Event, city: Optional[City]) -> list[dict]:
    from ..web.search import web_search
    try:
        res = await web_search(_query(ev, city) + " today", n=5, freshness="day")
    except Exception as exc:  # noqa: BLE001
        logger.info("investigate web failed: %s", exc)
        return []
    known = {x.get("url") for x in ev.sources or []}
    return [{"type": "web", "text": f"{r.get('title', '')}. {r.get('snippet', '')}"[:400], "source": r.get("domain"),
             "url": r.get("url"), "at": r.get("published"), "r": reliability("web", r.get("domain"), r.get("url"))}
            for r in res.get("results") or [] if r.get("url") not in known]


async def _traffic(ev: Event) -> list[dict]:
    if ev.category not in TRAFFIC_CATEGORIES or ev.geom is None:
        return []
    g = to_shape(ev.geom)
    if "LineString" not in g.geom_type:
        return []
    line = g if g.geom_type == "LineString" else max(g.geoms, key=lambda x: x.length)
    (x0, y0), (x1, y1) = line.coords[0], line.coords[-1]
    length = km(y0, x0, y1, x1)
    if not 0.3 <= length <= 15:
        return []
    from ..geo.google import traffic_ratio
    t = await traffic_ratio((y0, x0), (y1, x1))
    if not t:
        return []
    mins_now, mins_usual = round(t["now_s"] / 60), max(1, round(t["usual_s"] / 60))
    note = ("far slower than usual" if t["ratio"] >= 1.8 else "slower than usual" if t["ratio"] >= 1.3
            else "about as usual")
    return [{"type": "traffic", "text": f"Driving along {ev.place_text or 'the road'} takes {mins_now} min now against "
             f"about {mins_usual} min usually ({note}).", "source": "Google live traffic",
             "at": datetime.now(timezone.utc).isoformat(), "ratio": t["ratio"], "r": 0.7}]


async def _grounded(ev: Event, city: Optional[City]) -> list[dict]:
    """One search-grounded answer from Gemini (free Google Search grounding), for severe events still unclear."""
    now = datetime.now(IST).strftime("%d %b %Y %H:%M")
    q = (f"It is {now} India time. Is this happening now, according to news or official sources from the last "
         f"day? \"{ev.title}\" at {ev.place_text or (city.name if city else 'India')}. Answer in 3 sentences with "
         f"dates and say clearly if you find nothing.")
    try:
        res = await generate("grounded_check", [{"role": "user", "parts": [{"text": q}]}],
                             tools=[{"google_search": {}}])
    except LLMError as exc:
        logger.info("grounded check skipped: %s", exc)
        return []
    meta = (res.raw or {}).get("grounding") or {}
    links = [c.get("web") or {} for c in meta.get("groundingChunks") or []]
    return [{"type": "search", "text": res.text[:600], "source": "Google Search (grounded)",
             "url": (links[0].get("uri") if links else None),
             "links": [{"title": l.get("title"), "url": l.get("uri")} for l in links[:4]],
             "at": datetime.now(timezone.utc).isoformat(), "r": 0.65}]


def _line(i: int, e: dict) -> str:
    when = ""
    if e.get("at"):
        try:
            when = datetime.fromisoformat(str(e["at"]).replace("Z", "+00:00")).astimezone(IST).strftime("%d %b %H:%M")
        except ValueError:
            when = str(e["at"])[:16]
    src = e.get("source") or e["type"]
    return f"[{i}] ({e['type']}, {src}{', ' + when if when else ''}) {e['text']}"


# ---------------------------------------------------------------------------------------------- the agent

async def investigate(event_id: int, *, deadline_s: float = TIME_BUDGET_S, grounded: Optional[bool] = None) -> dict:
    started = time.monotonic()
    now = datetime.now(timezone.utc)
    async with db.session() as s:
        ev = await s.get(Event, event_id)
        if ev is None:
            return {"event": event_id, "skipped": "not found"}
        city = await s.get(City, ev.city_id) if ev.city_id else None
        centre = None
        if ev.geom is not None:
            c = to_shape(ev.geom).centroid
            centre = (c.y, c.x)

        found: list[dict] = []
        found += await _inside(s, ev, centre) if centre else []
        if centre:
            n_sos = await asyncio.to_thread(_sos_near, centre[0], centre[1])
            if n_sos:
                found.append({"type": "sos", "text": f"{n_sos} SOS raised within 1 km in the last 6 hours.",
                              "source": "Saarthi SOS", "at": now.isoformat(), "r": 0.6})
        steps = await asyncio.gather(_news(ev, city), _web(ev, city), _traffic(ev), return_exceptions=True)
        for st in steps:
            if isinstance(st, list):
                found += st
        if time.monotonic() - started > deadline_s - 60:
            grounded = False
        if grounded is None:
            grounded = ev.severity >= 0.6 and not any(e["r"] >= 0.75 for e in found)
        if grounded:
            found += await _grounded(ev, city)
        found = found[:16]

        reported = "; ".join(f"{x.get('outlet') or 'source'}: {x.get('title', '')}" for x in (ev.sources or [])[-4:])
        when = ""
        if ev.time_start:
            when = f"reported for {ev.time_start.astimezone(IST):%d %b %H:%M}"
            if ev.time_end:
                when += f" to {ev.time_end.astimezone(IST):%d %b %H:%M}"
        claim = (f"Event: {ev.title}\nCategory: {ev.category}\nPlace: {ev.place_text or 'unknown'}"
                 f"{', ' + city.name if city else ''}\nWhen: {when or 'unknown'}\n"
                 f"Already reported by: {reported or 'one source'}\n"
                 f"Now: {now.astimezone(IST):%d %b %Y %H:%M} India time")
        evidence = "\n".join(_line(i + 1, e) for i, e in enumerate(found)) or "(no new evidence found)"
        prompt = f"{claim}\n\nNew evidence:\n{evidence}"
        left = max(20.0, deadline_s - (time.monotonic() - started))
        task = "verdict" if ev.severity >= 0.7 else "investigate_verdict"
        try:
            try:
                res = await run_json(task, prompt, Verdict, system=JUDGE, use_cache=False, deadline_s=left)
            except LLMError:
                if task == "investigate_verdict":
                    raise
                res = await run_json("investigate_verdict", prompt, Verdict, system=JUDGE, use_cache=False,
                                     deadline_s=left)
            v: Verdict = res.data
            model = res.model
        except LLMError as exc:
            logger.info("investigate %s: no verdict (%s)", ev.id, exc)
            v, model = Verdict(verdict="unclear", confidence=0.0, reason="no judge available"), None

        return await _apply(s, ev, v, found, now, model)


async def _apply(s: AsyncSession, ev: Event, v: Verdict, found: list[dict], now: datetime,
                 model: Optional[str]) -> dict:
    from . import zones as zone_mod
    checks = _checks(ev)
    n = len(checks) + 1
    sure = v.confidence >= 0.6
    status_before = ev.status
    # Corroborating items become sources of the event, so its confidence follows the usual combination.
    sources = list(ev.sources or [])
    for i in v.supporting:
        if 1 <= i <= len(found):
            e = found[i - 1]
            if e.get("url") and not any(x.get("url") == e["url"] for x in sources):
                sources.append({"outlet": e.get("source"), "url": e["url"], "title": e["text"][:200],
                                "published_at": e.get("at"), "kind": e["type"], "r": e.get("r", 0.5),
                                "s": round(v.confidence, 2)})
    if v.verdict == "confirmed" and sure:
        ev.sources = sources[-30:]
        ev.confidence = max(combine(ev.sources), round(min(0.95, v.confidence), 3))
        ev.status = "confirmed"
    elif v.verdict == "refuted" and sure:
        ev.status = "refuted"
        ev.confidence = round(min(ev.confidence, 1 - v.confidence), 3)
    elif v.verdict == "over" and sure:
        ev.status = "over"
        end = now
        if v.ends_at:
            try:
                end = min(now, datetime.fromisoformat(v.ends_at.replace("Z", "+00:00")))
            except ValueError:
                pass
        ev.time_end = end if end.tzinfo else end.replace(tzinfo=timezone.utc)
    else:
        if v.supporting:
            ev.sources = sources[-30:]
            ev.confidence = max(ev.confidence, combine(ev.sources))
        elif n >= 3 and not found:
            # Nobody else mentions it hours later: trust it a little less each time.
            ev.confidence = round(ev.confidence * 0.9, 3)
    settled = ev.status != "checking"
    nxt = None if settled or n >= MAX_CHECKS else now + timedelta(minutes=RECHECK_MIN[min(n - 1, len(RECHECK_MIN) - 1)])
    if nxt and ev.time_end and nxt > ev.time_end + timedelta(hours=1):
        nxt = None
    entry = {"kind": "check", "n": n, "at": now.isoformat(), "verdict": v.verdict, "confidence": round(v.confidence, 2),
             "known": v.known[:5], "unknown": v.unknown[:4], "reason": v.reason[:400], "model": model,
             "found": [{k: e.get(k) for k in ("type", "text", "source", "url", "at")} for e in found[:10]],
             "next": nxt.isoformat() if nxt else None}
    ev.evidence = (list(ev.evidence or []) + [entry])[-40:]

    zones_changed = 0
    if ev.status in ("refuted", "over"):
        for z in (await s.execute(select(Zone).where(Zone.event_id == ev.id, Zone.deleted.is_(False)))).scalars():
            z.deleted, z.version, z.seq = True, z.version + 1, await zone_mod.next_seq(s)
            zones_changed += 1
    elif ev.status != status_before or v.supporting:
        st = await zone_mod.build_for_events(s, [ev], now)
        zones_changed = st.get("created", 0) + st.get("updated", 0)
    await s.commit()
    logger.info("investigate %s: %s (%.2f) -> %s, %d items, next %s", ev.id, v.verdict, v.confidence, ev.status,
                len(found), entry["next"])
    return {"event": ev.id, "verdict": v.verdict, "status": ev.status, "confidence": ev.confidence,
            "found": len(found), "zones_changed": zones_changed, "next": entry["next"]}


async def run_due(limit: int = 3) -> list[dict]:
    """One pass of the scheduler: the most worthwhile events due for a check, one at a time."""
    r = cache.redis()
    if not await r.set("intel:lock:investigate", "1", nx=True, ex=900):
        return []
    try:
        async with db.session() as s:
            ids = [e.id for e in await due(s, datetime.now(timezone.utc), limit)]
        out = []
        for eid in ids:
            try:
                out.append(await investigate(eid))
            except Exception as exc:  # noqa: BLE001
                logger.warning("investigate %s failed: %s", eid, exc)
        return out
    finally:
        await r.delete("intel:lock:investigate")


def last_check(ev: Event) -> Optional[dict]:
    """The latest verdict, for the zone sheet ("What we know", "What we do not know yet")."""
    checks = _checks(ev)
    if not checks:
        return None
    c = checks[-1]
    return {"at": c.get("at"), "verdict": c.get("verdict"), "known": c.get("known") or [],
            "unknown": c.get("unknown") or [], "next": c.get("next"), "checks": len(checks)}
