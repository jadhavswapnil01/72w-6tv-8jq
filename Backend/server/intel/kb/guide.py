"""Readable guide pages and place cards written only from facts (plan section 12.2 steps 6 and 7).

The model sees numbered facts and must cite the ids each paragraph uses, so it cannot invent; a section is
rewritten only when its set of facts changed. Paragraphs and cards are then indexed for search: by meaning (the small model
the phone uses too, so a question in Hindi finds an English passage), by words and by names in titles.
"""
from __future__ import annotations

import asyncio
import logging
import re
from datetime import datetime, timezone
from typing import Optional

from pydantic import BaseModel, Field
from sqlalchemy import delete, select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km, note
from ..llm import LLMError, run_json
from ..models import City, Fact, GuideSection, KbChunk, Place
from ..small import meaning
from ..small.shelf import NotNow
from .topics import GUIDE_SECTIONS, TOPICS

logger = logging.getLogger(__name__)
ALIKE = 0.61                   # how close a passage must be in meaning to count (nothing to do with the question: under 0.6)
ENOUGH = 2                     # facts a section needs to be written
SERVICE = ("atm", "toilets", "fuel", "pharmacy", "clinic", "hospital", "police", "information", "transport")


class Para(BaseModel):
    text: str
    fact_ids: list[int] = Field(default_factory=list)


class Point(BaseModel):
    icon: str = "info"
    text: str
    fact_ids: list[int] = Field(default_factory=list)


class SectionOut(BaseModel):
    points: list[Point] = Field(default_factory=list)
    paragraphs: list[Para] = Field(default_factory=list)


# Icons the app draws (chat_cards.dart cardIcon); anything else becomes "info".
POINT_ICONS = (
    "currency_rupee", "schedule", "directions_bus", "directions_walk", "train", "flight_land", "restaurant",
    "partly_cloudy_day", "ac_unit", "rainy", "warning", "gpp_maybe", "lightbulb", "call", "place",
    "confirmation_number", "groups", "shopping_bag", "medical_services", "nights_stay", "event", "checkroom",
    "photo_camera", "landscape", "temple_hindu", "wifi", "local_atm", "info",
)


def clean_points(points: list[Point], valid: set[int]) -> list[dict]:
    out = []
    for p in points:
        t = re.sub(r"\s+", " ", p.text).strip().rstrip(".")
        if not t or len(t) > 140:
            continue
        out.append({"icon": p.icon if p.icon in POINT_ICONS else "info", "text": t,
                    "fact_ids": [i for i in p.fact_ids if i in valid]})
    return out[:5]


class CardOut(BaseModel):
    summary: str = Field(..., description="two or three sentences: what it is and why go")
    highlights: list[str] = Field(default_factory=list)
    tickets: Optional[str] = None
    hours: Optional[str] = None
    time_needed: Optional[str] = None
    best_time: Optional[str] = None
    how_to_reach: Optional[str] = None
    tips: list[str] = Field(default_factory=list)
    warnings: list[str] = Field(default_factory=list)
    fact_ids: list[int] = Field(default_factory=list)


def _fact_line(f: Fact, place_names: dict[int, str]) -> str:
    bits = [f"[{f.id}]", f.text]
    meta = []
    if f.place_id and f.place_id in place_names and place_names[f.place_id].lower() not in f.text.lower():
        meta.append(f"about {place_names[f.place_id]}")
    if f.n_sources > 1:
        meta.append(f"{f.n_sources} sources")
    if f.observed_at:
        meta.append(f"seen {f.observed_at:%b %Y}")
    if f.status == "conflicting":
        meta.append("sources disagree")
    if meta:
        bits.append("(" + ", ".join(meta) + ")")
    return " ".join(bits)


SECTION_SYSTEM = """You write one section of a travel guide for {city}, {state}, for travellers using a safety \
app that shows things at a glance. Use ONLY the numbered facts given.
1. points: the 3 to 5 things a traveller most needs from this section, most useful first. Each is ONE short line \
(at most 12 words, no full stop) a person can take in at a glance, with concrete numbers where the facts give \
them ("Toy train to Coonoor: about 1 h, book days ahead"). Pick each icon from: {icons}.
2. paragraphs: 2 to 4 short paragraphs of plain, warm, practical English with the details, for "Read more".
List the fact ids each point and paragraph relies on. Mention prices with the month they were seen, and say \
"reports differ" where sources disagree. No emojis, no headings, no links, nothing that is not in the facts."""

CARD_SYSTEM = """You write a compact place card for {place} in {city} for a travel safety app that shows \
things at a glance, using ONLY the numbered facts given. summary: at most 2 short sentences. tickets, hours, \
time_needed and best_time are shown as small tiles, so give just the value ("₹30 adults, ₹10 children", \
"9 am to 5 pm, closed Monday", "1 to 2 h", "October to March, early morning"). highlights: up to 5 of 2 to 4 \
words each. tips and warnings: at most 3 each, one short line. Leave a field empty when no fact covers it. List \
the fact ids you used."""


def _pools(facts: list[Fact], places: list[Place]) -> tuple[dict[str, list[Fact]], set[int]]:
    """For each section the facts it is written from, the surest first; and the best known sights."""
    top = {p.id for p in sorted([p for p in places if p.category not in SERVICE], key=lambda p: -p.popularity)[:15]}
    stations = {p.id for p in places if p.category in SERVICE}      # the airport, the hospital: part of "getting there", "health"
    out = {}
    for slug, _, _, topics in GUIDE_SECTIONS:
        # City-wide facts, plus place facts for the sections that are about places.
        pool = [f for f in facts if f.topic in topics and
                (f.place_id is None or f.place_id in stations or slug in ("food", "day_plans", "safety", "shopping"))]
        if slug == "top_sights":
            pool = [f for f in facts if f.place_id in top and f.topic in ("overview", "tickets", "hours",
                                                                       "duration", "best_time", "tips")]
        out[slug] = pool[:70]
    return out, top


async def _facts_and_places(s: AsyncSession, city: City) -> tuple[list[Fact], list[Place]]:
    facts = list((await s.execute(select(Fact).where(Fact.city_id == city.id, Fact.status.in_(
        ["active", "conflicting"])).order_by(Fact.confidence.desc()))).scalars().all())
    places = list((await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active"))).scalars().all())
    return facts, places


async def pools(s: AsyncSession, city: City) -> dict[str, list[Fact]]:
    return _pools(*await _facts_and_places(s, city))[0]


async def write_sections(s: AsyncSession, city: City, again: Optional[str] = None) -> dict:
    """The sections whose facts changed. [again]: only this one, in other words than before."""
    facts, places = await _facts_and_places(s, city)
    ready, top = _pools(facts, places)
    names = {p.id: p.name for p in places}
    existing = {g.slug: g for g in (await s.execute(select(GuideSection).where(
        GuideSection.city_id == city.id))).scalars().all()}
    stats = {"written": 0, "kept": 0, "empty": 0, "failed": 0}
    pools: dict[str, list[int]] = dict((city.meta or {}).get("kb_pools") or {})
    for order, (slug, title, icon, _) in enumerate(GUIDE_SECTIONS):
        if again and slug != again:
            continue
        pool = ready[slug]
        if len(pool) < ENOUGH:
            stats["empty"] += 1
            continue
        ids = sorted(f.id for f in pool)
        g = existing.get(slug)
        before = set(pools.get(slug) or [])
        # Rewritten when facts behind it went away, or at least 3 new ones arrived (not for every new tip, so
        # phones do not download a new guide for each video), or it has no key points yet.
        if g and g.points and not again and before and not (before - set(ids)) and len(set(ids) - before) < 3:
            stats["kept"] += 1
            continue
        extra = ""
        if slug == "day_plans":
            sights = sorted([p for p in places if p.id in top and p.lat], key=lambda p: -p.popularity)
            extra = "\nTop sights with distance from the centre: " + "; ".join(
                f"{p.name} ({p.category}, {km(city.lat, city.lng, p.lat, p.lng):.1f} km)" for p in sights)
        prompt = f"Section: {title}{extra}\n\nFacts:\n" + "\n".join(_fact_line(f, names) for f in pool)
        try:
            res = await run_json("kb_guide", prompt, SectionOut, use_cache=not again, system=SECTION_SYSTEM.format(
                city=city.name, state=city.state or "India", icons=", ".join(POINT_ICONS)))
        except LLMError as exc:
            logger.info("guide %s/%s failed: %s", city.name, slug, exc)
            stats["failed"] += 1
            continue
        valid = set(ids)
        paras = [p for p in res.data.paragraphs if p.text.strip()]
        body = "\n\n".join(p.text.strip() for p in paras)
        points = clean_points(res.data.points, valid)
        used = sorted({i for p in paras for i in p.fact_ids if i in valid}
                      | {i for p in points for i in p["fact_ids"]}) or ids
        if g is None:
            g = GuideSection(city_id=city.id, slug=slug, title=title, icon=icon, order=order, body=body,
                             points=points, fact_ids=used, version=1)
            s.add(g)
        else:
            g.body, g.fact_ids, g.version, g.title, g.icon, g.order = body, used, g.version + 1, title, icon, order
            g.points = points
        g.fact_ids = used
        pools[slug] = ids
        await note(s, city, kb_pools=pools)
        stats["written"] += 1
        await s.commit()
    return stats


async def write_cards(s: AsyncSession, city: City, limit: int = 40, force: bool = False) -> dict:
    places = list((await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active",
                                                       Place.category.notin_(SERVICE))
                                   .order_by(Place.popularity.desc()).limit(limit))).scalars().all())
    stats = {"written": 0, "kept": 0, "thin": 0}
    for p in places:
        pf = list((await s.execute(select(Fact).where(Fact.place_id == p.id, Fact.status.in_(
            ["active", "conflicting"])).order_by(Fact.confidence.desc()).limit(50))).scalars().all())
        if len(pf) < 3:
            stats["thin"] += 1
            continue
        ids = sorted(f.id for f in pf)
        before = set((p.details or {}).get("card_fact_ids") or [])
        if not force and before and not (before - set(ids)) and len(set(ids) - before) < 2:
            stats["kept"] += 1
            continue
        try:
            res = await run_json("kb_place_card", "Facts:\n" + "\n".join(_fact_line(f, {}) for f in pf), CardOut,
                                 system=CARD_SYSTEM.format(place=p.name, city=city.name))
        except LLMError as exc:
            logger.info("card %s failed: %s", p.name, exc)
            continue
        card = res.data.model_dump()
        card["fact_ids"] = [i for i in card["fact_ids"] if i in set(ids)] or ids
        p.summary = card["summary"][:1200]
        p.details = {**(p.details or {}), "card": card, "card_fact_ids": ids,
                     "card_at": datetime.now(timezone.utc).isoformat()}
        stats["written"] += 1
        await s.commit()
    return stats


def card_text(p: Place) -> str:
    c = (p.details or {}).get("card") or {}
    bits = [c.get("summary") or p.summary or ""]
    for k, label in (("tickets", "Tickets"), ("hours", "Timings"), ("time_needed", "Time needed"),
                     ("best_time", "Best time"), ("how_to_reach", "How to reach")):
        if c.get(k):
            bits.append(f"{label}: {c[k]}")
    if c.get("highlights"):
        bits.append("Highlights: " + "; ".join(c["highlights"]))
    if c.get("tips"):
        bits.append("Tips: " + "; ".join(c["tips"]))
    if c.get("warnings"):
        bits.append("Warnings: " + "; ".join(c["warnings"]))
    return "\n".join(b for b in bits if b)


async def fill_meanings(s: AsyncSession, city_id: Optional[int] = None, most: int = 400) -> int:
    """Gives search chunks without them their numbers (small/meaning.py), so a question in any language finds them."""
    if not meaning.ready():
        return 0
    rows = (await s.execute(select(KbChunk).where(KbChunk.embedding.is_(None),
                                                  *([KbChunk.city_id == city_id] if city_id else []))
                            .order_by(KbChunk.id).limit(most))).scalars().all()
    done = 0
    for i in range(0, len(rows), 16):
        part = rows[i:i + 16]
        try:
            vecs = await asyncio.to_thread(meaning.numbers, [c.text or "" for c in part], "passage", [c.title or "" for c in part])
        except NotNow as exc:
            logger.info("guide search: %s", exc)
            break
        for c, v in zip(part, vecs):
            c.embedding = v.tolist()
        await s.commit()
        done += len(part)
    return done


async def index(s: AsyncSession, city: City) -> int:
    """Rebuilds the city's search chunks from its guide sections and place cards."""
    await s.execute(delete(KbChunk).where(KbChunk.city_id == city.id))
    n = 0
    for g in (await s.execute(select(GuideSection).where(GuideSection.city_id == city.id)
                              .order_by(GuideSection.order))).scalars():
        for i, para in enumerate([p for p in g.body.split("\n\n") if p.strip()]):
            s.add(KbChunk(city_id=city.id, kind="guide", ref=f"{g.slug}#{i}", title=g.title, text=para.strip(),
                          fact_ids=g.fact_ids or []))
            n += 1
    for p in (await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active",
                                                    Place.summary.isnot(None)))).scalars():
        s.add(KbChunk(city_id=city.id, place_id=p.id, kind="place", ref=f"place:{p.id}", title=p.name,
                      text=card_text(p), fact_ids=(p.details or {}).get("card_fact_ids") or []))
        n += 1
    await s.flush()
    await s.execute(text("UPDATE kb_chunks SET tsv = to_tsvector('simple', coalesce(title,'') || ' ' || text) "
                         "WHERE city_id = :c"), {"c": city.id})
    await s.commit()
    await fill_meanings(s, city.id)
    return n


async def _by_meaning(s: AsyncSession, city_id: Optional[int], q: str) -> list[tuple[int, float]]:
    """(chunk, how alike) for the passages that mean what the question asks, whatever the language of either."""
    vec = await meaning.of(q, "ask")
    if vec is None:
        return []
    far = KbChunk.embedding.cosine_distance(vec)
    rows = (await s.execute(select(KbChunk.id, far.label("d")).where(
        KbChunk.embedding.isnot(None), *([KbChunk.city_id == city_id] if city_id else [])).order_by(far).limit(20))).all()
    return [(cid, 1 - d) for cid, d in rows if 1 - d >= ALIKE]


async def search(s: AsyncSession, city_id: Optional[int], q: str, k: int = 6) -> list[dict]:
    """By meaning, by words and by names in titles, fused by reciprocal rank."""
    where = "city_id = :c AND " if city_id else ""
    alike = await _by_meaning(s, city_id, q)
    fts = (await s.execute(text(
        f"SELECT id, ts_rank(tsv, websearch_to_tsquery('simple', :q)) r FROM kb_chunks WHERE {where}"
        "tsv @@ websearch_to_tsquery('simple', :q) ORDER BY r DESC LIMIT 30"), {"q": q, **({"c": city_id} if city_id else {})})).all()
    # Any of the words (to_tsquery syntax, so only plain words go in).
    words = " | ".join(dict.fromkeys(re.findall(r"[a-z0-9]{3,}", q.lower())))
    loose = (await s.execute(text(
        f"SELECT id, ts_rank(tsv, to_tsquery('simple', :w)) r FROM kb_chunks WHERE {where}"
        "tsv @@ to_tsquery('simple', :w) ORDER BY r DESC LIMIT 30"), {"w": words, **({"c": city_id} if city_id else {})})).all() \
        if words else []
    tri = (await s.execute(text(
        f"SELECT id, similarity(lower(coalesce(title,'')), lower(:q)) r FROM kb_chunks WHERE {where}"
        "similarity(lower(coalesce(title,'')), lower(:q)) > 0.2 ORDER BY r DESC LIMIT 20"),
        {"q": q, **({"c": city_id} if city_id else {})})).all()
    fused: dict[int, float] = {}
    for lst, w in ((alike, 1.4), (fts, 1.0), (loose, 0.6), (tri, 0.8)):
        for rank, (cid, _) in enumerate(lst):
            fused[cid] = fused.get(cid, 0) + w / (60 + rank)
    ids = [i for i, _ in sorted(fused.items(), key=lambda kv: -kv[1])[:k]]
    if not ids:
        return []
    rows = {c.id: c for c in (await s.execute(select(KbChunk).where(KbChunk.id.in_(ids)))).scalars()}
    out = []
    for i in ids:
        c = rows[i]
        out.append({"id": c.id, "kind": c.kind, "ref": c.ref, "title": c.title, "text": c.text,
                    "place_id": c.place_id, "fact_ids": c.fact_ids, "score": round(fused[i], 4)})
    return out
