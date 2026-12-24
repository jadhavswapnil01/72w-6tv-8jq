"""What became of each story, and why: the developer page "Risk".

The outcome is worked out by the very rules that draw the map (zones.judged), so the page cannot tell another story than the
app does. "Right" and "wrong" from the developer are kept with the event: of what travellers see, at least 8 of 10 should be
right (design 13).
"""
from __future__ import annotations

import hashlib
from collections import Counter
from datetime import datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import City, Event, Zone
from . import events as ev_mod
from . import worth, zones

MARK = "mark"
SPAN = timedelta(days=14)
MOST, SAMPLE = 400, 50
SHOWN = ("zone", "past", "note")


def _mark(ev: Event) -> Optional[bool]:
    return next((e.get("right") for e in reversed(ev.evidence or []) if e.get("kind") == MARK), None)


def _outcome(j: zones.Judged) -> tuple[str, Optional[str]]:
    """What is shown of it, and the first test it did not pass. What was told once and is old news by now is nothing."""
    if j.lost and j.value.outcome != "nothing":
        return "nothing", "spot"
    return j.value.outcome, j.value.failed


def _tests(failed: Optional[str], known: bool) -> list[dict]:
    """Each test with how it went; what comes after the failed one was not asked."""
    out, open_ = [], True
    for key, (says, _) in worth.TESTS.items():
        out.append({"test": says, "ok": (key != failed) if open_ and known else None})
        open_ = open_ and key != failed
    return out


def _row(ev: Event, town: Optional[str], j: zones.Judged, z: Optional[Zone], now: datetime) -> dict:
    outcome, failed = _outcome(j)
    read = next((e for e in reversed(ev.evidence or []) if e.get("kind") == "worth"), None)
    said = worth.reading_of(ev)
    return {
        "id": ev.id, "town": town, "title": ev.title, "summary": ev.summary, "place": ev.place_text,
        "label": j.cat.label if j.cat else ev.category, "icon": j.cat.icon if j.cat else "warning",
        "at": (ev.time_start or ev.created_at).isoformat() if ev.time_start or ev.created_at else None,
        "outcome": outcome, "failed": worth.TESTS[failed][1] if failed else None, "tests": _tests(failed, ev.status != "refuted"),
        "status": ev.status, "confidence": round(ev.confidence, 2), "official": j.by_authority,
        "read_by": read.get("model") if read else None, "why": said.why if said else None, "who": said.who if said else [],
        "cases": j.cases.shown and j.cases.in_words(now) or None,
        "level": zones.level_now(z, now) if z else None, "until": z.valid_until.isoformat() if z and z.valid_until else None,
        "papers": [{"outlet": ev_mod.paper_name(x.get("outlet"), x.get("url")), "title": x.get("title"), "url": x.get("url")}
                   for x in (ev.sources or [])][-4:],
        "right": _mark(ev),
    }


async def _judged(s: AsyncSession, now: datetime) -> list[dict]:
    """The stories of the last two weeks with what became of them, the newest first."""
    rows = (await s.execute(select(Event, City.name).join(City, City.id == Event.city_id, isouter=True).where(
        Event.last_signal_at > now - SPAN).order_by(Event.last_signal_at.desc(), Event.id.desc()).limit(MOST))).all()
    drawn = {z.event_id: z for z in (await s.execute(select(Zone).where(
        Zone.event_id.in_([ev.id for ev, _ in rows]), Zone.deleted.is_(False)))).scalars()}
    return [_row(ev, town, await zones.judged(s, ev, now), drawn.get(ev.id), now) for ev, town in rows]


async def overview(s: AsyncSession, now: Optional[datetime] = None) -> dict:
    now = now or datetime.now(timezone.utc)
    rows = await _judged(s, now)
    shown = [r for r in rows if r["outcome"] in SHOWN]
    marked = [r["right"] for r in shown if r["right"] is not None]
    lost = Counter(r["failed"] for r in rows if r["failed"])
    return {
        "days": SPAN.days, "all": len(rows), "outcomes": Counter(r["outcome"] for r in rows),
        "failed": [{"test": t, "n": lost[t]} for _, t in worth.TESTS.values() if lost[t]],
        "unread": sum(1 for r in rows if not r["read_by"] and not r["official"]),
        "sample": {"of": min(SAMPLE, len(shown)), "marked": len(marked), "right": sum(marked)},
        "stories": rows,
    }


async def sample(s: AsyncSession, now: Optional[datetime] = None) -> dict:
    """What travellers are shown, mixed but always in the same order, so that marking can go on where it stopped."""
    rows = [r for r in await _judged(s, now or datetime.now(timezone.utc)) if r["outcome"] in SHOWN]
    return {"stories": sorted(rows, key=lambda r: hashlib.sha1(str(r["id"]).encode()).hexdigest())[:SAMPLE]}


async def mark(s: AsyncSession, event_id: int, right: Optional[bool]) -> bool:
    """[right] None takes a mark back. False: there is no such story."""
    ev = (await s.execute(select(Event).where(Event.id == event_id).with_for_update())).scalar_one_or_none()
    if ev is None:
        return False
    kept = [e for e in ev.evidence or [] if e.get("kind") != MARK]
    if right is not None:
        kept.append({"kind": MARK, "right": right, "at": datetime.now(timezone.utc).isoformat()})
    ev.evidence = kept
    await s.commit()
    return True
