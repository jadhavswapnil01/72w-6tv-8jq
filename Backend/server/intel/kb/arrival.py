"""Arrival brief (plan section 16, feature 1): what a traveller needs in the first hour in a city.

Written from the city's facts the same way as the guide (the model sees numbered facts and cites the ids it uses),
and short and structured so the app can draw it: fares as tiles, the first steps from the station or bus stand,
what to watch out for, and money and phone. It travels in the phone pack, so it is on the phone before arrival and
works offline. The live endpoint adds the weather now and the zones in force in the next hours.
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from pydantic import BaseModel, Field
from sqlalchemy import or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..llm import LLMError, run_json
from ..models import City, Fact, GuideSection, Place
from .guide import POINT_ICONS, _fact_line

logger = logging.getLogger(__name__)

TOPICS_IN = ("getting_around", "how_to_reach", "scams", "warnings", "safety", "money", "connectivity",
             "emergency", "tips", "weather", "etiquette", "health")
SECTIONS_IN = ("getting_there", "getting_around", "safety", "practical", "health")
MAX_FACTS = 70
RETRY_HOURS = 6


class Tile(BaseModel):
    label: str = Field(..., description="2 to 4 words: what it is (\"Auto, bus stand to town\")")
    value: str = Field(..., description="only the value (\"₹80 to 120\", \"every 30 min\", \"about 1 h\")")
    icon: str = "currency_rupee"
    fact_ids: list[int] = Field(default_factory=list)


class Line(BaseModel):
    icon: str = "info"
    text: str
    fact_ids: list[int] = Field(default_factory=list)


class ArrivalOut(BaseModel):
    headline: str = Field("", description="at most 10 words: the one thing to know on arrival")
    first_steps: list[Line] = Field(default_factory=list)
    fares: list[Tile] = Field(default_factory=list)
    watch_out: list[Line] = Field(default_factory=list)
    good_to_know: list[Line] = Field(default_factory=list)


SYSTEM = """You write the arrival brief for {city}, {state}: what a traveller who has just arrived needs in the \
first hour, shown at a glance in a travel safety app. Use ONLY the numbered facts given.
- headline: at most 10 words, the single most useful thing to know on arrival.
- first_steps: 2 to 4 steps, in order, from the railway station, bus stand or airport into town and around it \
(which transport, where to find it, how long).
- fares: up to 4 typical prices or times as tiles. label: 2 to 4 words saying what it is; value: only the value \
("₹80 to 120", "₹2,500 per day", "every 30 min").
- watch_out: up to 3 scams or warnings a newcomer falls for, each with what to do instead.
- good_to_know: up to 3 on money, phone and internet, weather and clothes, or local customs.
Every line is ONE short sentence of at most 14 words, no full stop, concrete numbers where the facts give them. \
Pick each icon from: {icons}. List the fact ids each item relies on. Leave a list empty when no fact covers it; \
never fill it with general advice. No emojis, no links."""


def _clean(text: str, limit: int = 120) -> str:
    t = re.sub(r"\s+", " ", text or "").strip().rstrip(".")
    return t if 0 < len(t) <= limit else ""


def _lines(items: list[Line], valid: set[int], n: int) -> list[dict]:
    out = []
    for x in items:
        t = _clean(x.text)
        if t:
            out.append({"icon": x.icon if x.icon in POINT_ICONS else "info", "text": t,
                        "fact_ids": [i for i in x.fact_ids if i in valid]})
    return out[:n]


def tidy(res: ArrivalOut, valid: set[int]) -> dict:
    fares = []
    for f in res.fares:
        label, value = _clean(f.label, 40), _clean(f.value, 40)
        if label and value:
            fares.append({"label": label, "value": value,
                          "icon": f.icon if f.icon in POINT_ICONS else "currency_rupee",
                          "fact_ids": [i for i in f.fact_ids if i in valid]})
    return {"headline": _clean(res.headline, 90), "first_steps": _lines(res.first_steps, valid, 4),
            "fares": fares[:4], "watch_out": _lines(res.watch_out, valid, 3),
            "good_to_know": _lines(res.good_to_know, valid, 3)}


def from_sections(sections: list[GuideSection]) -> dict:
    """Without the model: the key points of the guide's arrival-related sections."""
    by = {g.slug: list(g.points or []) for g in sections}

    def take(slugs, n):
        out = []
        for slug in slugs:
            out += [p for p in by.get(slug, []) if p.get("text")]
        return out[:n]

    return {"headline": "", "first_steps": take(("getting_around", "getting_there"), 3), "fares": [],
            "watch_out": take(("safety",), 3), "good_to_know": take(("practical", "health"), 3)}


def empty(b: Optional[dict]) -> bool:
    return not b or not any(b.get(k) for k in ("first_steps", "fares", "watch_out", "good_to_know"))


async def _inputs(s: AsyncSession, city: City) -> tuple[list[Fact], list[GuideSection]]:
    sections = list((await s.execute(select(GuideSection).where(
        GuideSection.city_id == city.id, GuideSection.slug.in_(SECTIONS_IN)))).scalars().all())
    cited = {i for g in sections for p in (g.points or []) for i in (p.get("fact_ids") or [])}
    hubs = select(Place.id).where(Place.city_id == city.id, Place.category == "transport")
    rows = list((await s.execute(select(Fact).where(
        Fact.city_id == city.id, Fact.status.in_(["active", "conflicting"]),
        or_(Fact.id.in_(cited or [-1]),
            Fact.topic.in_(TOPICS_IN) & or_(Fact.place_id.is_(None), Fact.place_id.in_(hubs))))
        .order_by(Fact.confidence.desc()).limit(MAX_FACTS * 2))).scalars().all())
    # Facts the guide's key points already rely on first, then the most trusted.
    rows.sort(key=lambda f: (f.id not in cited, -f.confidence))
    return rows[:MAX_FACTS], sections


async def write(s: AsyncSession, city: City, force: bool = False) -> dict:
    """Writes the city's arrival brief into city.meta["kb_arrival"] when its facts changed."""
    m = city.meta or {}
    facts, sections = await _inputs(s, city)
    ids = sorted(f.id for f in facts)
    now = datetime.now(timezone.utc)
    if not force and m.get("kb_arrival") and m.get("kb_arrival_ids") == ids:
        return {"kept": True}
    tried = m.get("kb_arrival_try")
    if not force and tried and now - datetime.fromisoformat(tried) < timedelta(hours=RETRY_HOURS):
        return {"waiting": True}
    if len(facts) < 4:
        brief = from_sections(sections)
        if empty(brief):
            return {"thin": len(facts)}
        city.meta = {**m, "kb_arrival": {**brief, "source": "guide"}, "kb_arrival_at": now.isoformat()}
        await s.commit()
        return {"from_guide": True}
    names = {}
    pids = {f.place_id for f in facts if f.place_id}
    if pids:
        names = dict((await s.execute(select(Place.id, Place.name).where(Place.id.in_(pids)))).all())
    prompt = "Facts:\n" + "\n".join(_fact_line(f, names) for f in facts)
    try:
        res = await run_json("kb_arrival", prompt, ArrivalOut,
                             system=SYSTEM.format(city=city.name, state=city.state or "India",
                                                  icons=", ".join(POINT_ICONS)))
    except LLMError as exc:
        logger.info("arrival %s failed: %s", city.name, exc)
        brief = m.get("kb_arrival") or {**from_sections(sections), "source": "guide"}
        city.meta = {**m, "kb_arrival": brief, "kb_arrival_try": now.isoformat()}
        await s.commit()
        return {"failed": str(exc)[:120]}
    brief = tidy(res.data, set(ids))
    if empty(brief):
        brief = from_sections(sections)
    city.meta = {**(city.meta or {}), "kb_arrival": {**brief, "source": "facts"}, "kb_arrival_ids": ids,
                 "kb_arrival_try": None, "kb_arrival_at": now.isoformat()}
    await s.commit()
    return {"written": True, "facts": len(ids)}


async def ahead(s: AsyncSession, city: City, hours: int = 12, now: Optional[datetime] = None) -> dict:
    """Zones in the city in force at some point in the next hours: counts by level and the three that matter most."""
    from sqlalchemy import func

    from ..alerts import LEVEL_RANK, _peak
    from ..models import Zone
    from ..signals.taxonomy import CATEGORIES
    from ..signals.zones import TOLD

    now = now or datetime.now(timezone.utc)
    if city.bbox and len(city.bbox) == 4:
        south, west, north, east = city.bbox
        where = func.ST_Intersects(Zone.geom, func.ST_MakeEnvelope(west, south, east, north, 4326))
    elif city.lat is not None and city.lng is not None:
        where = func.ST_DWithin(func.Geography(Zone.geom), func.Geography(
            func.ST_SetSRID(func.ST_MakePoint(city.lng, city.lat), 4326)), 12000.0)
    else:
        return {"counts": {}, "top": []}
    rows = (await s.execute(select(Zone).where(Zone.deleted.is_(False), Zone.valid_until > now, Zone.kind.notin_(TOLD), where)
                            .limit(500))).scalars().all()
    found = []
    for z in rows:
        peak, when = _peak(z, now, hours=hours)
        if peak:
            found.append((LEVEL_RANK[peak], z, peak, when))
    found.sort(key=lambda r: (-r[0], r[3] or now, -(r[1].confidence or 0)))
    counts: dict[str, int] = {}
    for _, _, peak, _ in found:
        counts[peak] = counts.get(peak, 0) + 1
    top = []
    for _, z, peak, when in found[:3]:
        cat = CATEGORIES.get(z.category)
        top.append({"id": z.id, "title": z.title, "level": peak, "kind": z.kind,
                    "category_label": cat.label if cat else z.category,
                    "from": when.isoformat() if when and when > now + timedelta(minutes=20) else None})
    return {"counts": counts, "top": top, "hours": hours}
