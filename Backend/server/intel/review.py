"""What the developer section reads: how answers came about, what people said about them, and where the time goes.

A flow of somebody else is only shown when they sent it along with a thumb, and then with positions rounded to about 100
metres. Numbers over all flows name nobody."""
from __future__ import annotations

import math
import statistics
from datetime import datetime, timedelta, timezone
from typing import Any, Iterable, Optional

from sqlalchemy import func, literal_column, or_, select, update
from sqlalchemy.dialects.postgresql import JSONB
from sqlalchemy.ext.asyncio import AsyncSession

from .models import Feedback, Trace

STATES = ("open", "fixed", "test", "aside")          # test: goes into the questions the answers are measured with
PARTS = ("understood", "looked_up", "first_words", "written")


def _excerpt(said: Any, n: int = 140) -> Optional[str]:
    """What was asked, as one line."""
    if isinstance(said, dict):
        said = said.get("message") or said.get("kind") or said.get("text")
        said = " ".join(map(str, said)) if isinstance(said, list) else said
    text = " ".join(str(said or "").split())
    return (text[:n - 1] + "…" if len(text) > n else text) or None


def _nearly(value: Any) -> Any:
    """The same with every position rounded to about 100 metres."""
    if isinstance(value, dict):
        return {k: round(v, 3) if k in ("lat", "lng") and isinstance(v, (int, float)) else _nearly(v) for k, v in value.items()}
    return [_nearly(v) for v in value] if isinstance(value, list) else value


def _line(t: Any, me: str, up: Optional[bool] = None) -> dict:
    return {"id": t.id, "at": t.at.isoformat(), "feature": t.feature, "took_s": t.took_s, "model": t.model, "version": t.version,
            "app_version": t.app_version, "asked": _excerpt(t.input), "mine": t.user_id == me, "up": up}


async def flows(s: AsyncSession, me: str, *, feature: Optional[str] = None, before: Optional[datetime] = None,
                slow: bool = False, limit: int = 30) -> list[dict]:
    """The newest flows that may be read here ([slow]: the slowest of a week)."""
    sent = select(Feedback.flow_id).where(Feedback.flow_id.is_not(None))
    q = select(Trace.id, Trace.at, Trace.feature, Trace.took_s, Trace.model, Trace.version, Trace.app_version, Trace.input,
               Trace.user_id).where(or_(Trace.user_id == me, Trace.id.in_(sent)))
    if feature:
        q = q.where(Trace.feature == feature)
    if slow:
        q = q.where(Trace.at > datetime.now(timezone.utc) - timedelta(days=7)).order_by(Trace.took_s.desc())
    else:
        q = (q.where(Trace.at < before) if before else q).order_by(Trace.at.desc())
    rows = (await s.execute(q.limit(limit))).all()
    said = {f: up for f, up in (await s.execute(select(Feedback.flow_id, Feedback.up).where(
        Feedback.flow_id.in_([r.id for r in rows])))).all()} if rows else {}
    return [_line(r, me, said.get(r.id)) for r in rows]


async def flow(s: AsyncSession, me: str, id_: str) -> Optional[dict]:
    """One flow with every step; None when it is not there, or is of somebody who did not send it."""
    t = await s.get(Trace, id_)
    if t is None:
        return None
    said = (await s.execute(select(Feedback).where(Feedback.flow_id == id_).limit(1))).scalars().first()
    if t.user_id != me and said is None:
        return None
    whole = {"input": t.input, "state": t.state, "steps": t.steps, "models": t.models, "output": t.output}
    return {**_line(t, me, said.up if said else None), **(whole if t.user_id == me else _nearly(whole)),
            "said": _thumb(said) if said else None}


# ---- thumbs ----------------------------------------------------------------------------------------------------------

def _thumb(f: Any) -> dict:
    return {"key": f"{f.user_id}:{f.id}", "place": f.place, "up": f.up, "reason": f.reason, "text": f.text, "about": f.about,
            "state": f.state, "at": f.at.isoformat(), "version": f.version, "app_version": f.app_version, "flow_id": f.flow_id}


async def complaints(s: AsyncSession, state: str = "open", limit: int = 400) -> list[dict]:
    """Thumbs down put together by place and reason, the most frequent first; how often the same was settled before."""
    rows = (await s.execute(select(
        *(getattr(Feedback, c) for c in ("user_id", "id", "place", "up", "reason", "text", "about", "state", "at", "version",
                                         "app_version", "flow_id")),
        Feedback.flow["input"].label("asked"), Feedback.flow["model"].label("model"))
        .where(Feedback.up.is_(False), Feedback.state == state).order_by(Feedback.at.desc()).limit(limit))).all()
    settled = {(p, r): n for p, r, n in (await s.execute(select(Feedback.place, Feedback.reason, func.count()).where(
        Feedback.up.is_(False), Feedback.state == "fixed").group_by(Feedback.place, Feedback.reason))).all()}
    groups: dict[tuple, dict] = {}
    for f in rows:
        g = groups.setdefault((f.place, f.reason), {"place": f.place, "reason": f.reason, "last": f.at.isoformat(), "cases": [],
                                                    "fixed_before": settled.get((f.place, f.reason), 0)})
        g["cases"].append({**_thumb(f), "asked": _excerpt(f.asked), "model": f.model})
    return sorted(groups.values(), key=lambda g: (-len(g["cases"]), g["place"], g["reason"] or ""))


async def ratio(s: AsyncSession, since: datetime) -> list[dict]:
    """Thumbs up and down by place."""
    rows = (await s.execute(select(Feedback.place, func.count().filter(Feedback.up.is_(True)),
                                   func.count().filter(Feedback.up.is_(False)))
                            .where(Feedback.at > since).group_by(Feedback.place))).all()
    return sorted(({"place": p, "up": up, "down": down} for p, up, down in rows), key=lambda r: -(r["up"] + r["down"]))


async def open_count(s: AsyncSession) -> int:
    return (await s.execute(select(func.count()).select_from(Feedback).where(
        Feedback.up.is_(False), Feedback.state == "open"))).scalar_one()


async def case(s: AsyncSession, key: str) -> Optional[dict]:
    """One thumb with the copy of its flow."""
    who, _, id_ = key.partition(":")
    f = await s.get(Feedback, (who, id_))
    return None if f is None else {**_thumb(f), "flow": _nearly(f.flow)}


async def settle(s: AsyncSession, keys: Iterable[str], state: str) -> int:
    """These thumbs were looked into (STATES)."""
    n = 0
    for who, _, id_ in (k.partition(":") for k in keys):
        n += (await s.execute(update(Feedback).where(Feedback.user_id == who, Feedback.id == id_).values(state=state))).rowcount
    await s.commit()
    return n


# ---- where the time goes ----------------------------------------------------------------------------------------------

def _parts(look: Optional[dict], tools: list[float], words: Optional[dict]) -> dict[str, float]:
    """The seconds of one answer: what is asked, the lookups, waiting for the first words, writing the rest."""
    if not look or not words:
        return {}
    looked = max([t for t in tools if t <= words["first"]], default=look["at"])
    out = {"understood": look["at"], "looked_up": looked - look["at"], "first_words": words["first"] - looked,
           "written": words["all"] - words["first"]}
    return {k: max(0.0, v) for k, v in out.items() if k != "looked_up" or tools}


def _spread(values: list[float]) -> dict:
    """The middle one, and what nine of ten stay under."""
    values = sorted(values)
    return {"n": len(values), "middle_s": round(statistics.median(values), 2), "slow_s": round(values[math.ceil(0.9 * len(values)) - 1], 2)}


def _groups(pairs: Iterable[tuple[str, float]]) -> list[dict]:
    by: dict[str, list[float]] = {}
    for name, value in pairs:
        by.setdefault(name, []).append(value)
    return sorted(({"name": k, **_spread(v)} for k, v in by.items()), key=lambda g: -g["n"])


def _picked(path: str):
    """What this path finds in the steps of a flow: whole flows are large, and here a few numbers are wanted."""
    return func.jsonb_path_query_array(Trace.steps, literal_column(f"'{path}'"), type_=JSONB)


async def speed(s: AsyncSession, since: datetime, limit: int = 1000) -> dict:
    """How long the answers of the chat took: by part, by what was asked, by lookup and by model."""
    rows = (await s.execute(select(
        Trace.took_s, Trace.models, _picked('$[*] ? (@.name == "look")').label("look"),
        _picked('$[*] ? (@.name == "words" && @.data != null).data').label("words"), _picked('$[*] ? (@.name == "tool").at').label("tools_at"),
        _picked('$[*] ? (@.name == "tool").data.name').label("tools"), _picked('$[*] ? (@.name == "tool").data.took').label("took"))
        .where(Trace.feature == "chat", Trace.at > since).order_by(Trace.at.desc()).limit(limit))).all()
    whole = [t.words[0]["all"] if t.words else t.took_s for t in rows]
    parts = [_parts(t.look[0] if t.look else None, t.tools_at, t.words[0] if t.words else None) for t in rows]
    calls = [(f"{m['for']} {m['model']}", m) for t in rows for m in t.models or []]
    failed: dict[str, int] = {}
    for name, m in calls:
        failed[name] = failed.get(name, 0) + (m["how"] not in ("answered", "stopped", "stopped, was thinking"))
    middle = {p["name"]: p for p in _groups((k, v) for one in parts for k, v in one.items())}
    return {"all": _spread(whole) if rows else None,
            "first": _spread(first) if (first := [t.words[0]["first"] for t in rows if t.words]) else None,
            "parts": [middle[k] for k in PARTS if k in middle],
            "asks": _groups(((t.look[0].get("data") or {}).get("intent") or "other", w) for t, w in zip(rows, whole) if t.look),
            "lookups": _groups(x for t in rows if len(t.tools) == len(t.took) for x in zip(t.tools, t.took)),
            "models": [{**g, "failed": failed[g["name"]]} for g in _groups((name, m["took"]) for name, m in calls
                                                                          if m["how"] == "answered")]}
