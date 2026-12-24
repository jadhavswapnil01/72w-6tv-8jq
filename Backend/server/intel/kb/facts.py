"""Facts: small, checkable statements with sources, dates and confidence (plan section 12.2 steps 3 to 5).

Text sources (Wikivoyage sections and listings, Wikipedia intros) and videos are read by the model into facts
keyed by (place, attribute). A new claim about the same place and attribute either agrees (more sources, higher
confidence), replaces an older or weaker one (the old one is kept as outdated), or conflicts (both shown as a range).
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timezone
from typing import Any, Optional

from pydantic import BaseModel, Field, field_validator
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import norm
from ..llm import LLMError, run_json
from ..models import City, Fact, KbSource, Place
from .topics import FREE_PREFIXES, KEYS, SOURCE_QUALITY, TOPICS, TOWN_TOPICS, topic_of

logger = logging.getLogger(__name__)


class FactItem(BaseModel):
    place: Optional[str] = Field(None, description="exact name from the place list, or null for the whole city")
    key: str = Field(..., description="an attribute key from the list, or tip./warning./scam. plus a short slug")
    text: str = Field(..., description="one statement in your own words, under 200 characters")
    value: Optional[Any] = Field(None, description="number, short string, or {min,max,currency} / {open,close}")
    at: Optional[str] = Field(None, description="video time as m:ss when the fact is from a video")
    as_of: Optional[str] = Field(None, description="YYYY or YYYY-MM when the source says when")
    confidence: float = Field(0.7, ge=0, le=1)

    @field_validator("key")
    @classmethod
    def _key(cls, v: str) -> str:
        v = re.sub(r"[^a-z0-9_.]", "_", (v or "").strip().lower())[:150]
        return v or "tip.general"


class FactBatch(BaseModel):
    facts: list[FactItem] = Field(default_factory=list)


def system_prompt(city: City, places: list[str], kind: str) -> str:
    keys = ", ".join(KEYS)
    return f"""You build a travel knowledge base for {city.name}, {city.state or 'India'}, used by travellers in \
a safety app. From the {kind} below, list every useful, specific fact a visitor would want: what a place is, \
tickets and fees (INR), timings and closed days, how to get there and fares, time needed, best time to go, \
crowds and queues, tips, warnings, scams and touts, safety, dress code, photography rules, accessibility, \
food worth trying and where, facilities, money and phone signal, health (altitude, cold, water), emergencies.

Rules:
- place: copy the name exactly from this list when the fact is about one of them, else null for city-wide facts: \
{"; ".join(places[:120])}.
- key: use one of these when it fits: {keys}. Otherwise tip.<slug>, warning.<slug>, scam.<slug>, \
safety.<slug>, food.<slug> or festival.<slug> (slug: 2 to 4 English words joined by _).
- text: one self-contained sentence in your own words (never copy sentences), naming the place.
- value: prices as {{"min": 50, "max": 50, "currency": "INR", "per": "adult"}}; hours as \
{{"open": "09:00", "close": "17:30"}}; durations in hours as a number.
- Skip hotels, opinions without substance, and anything you are not told. Never invent.
- confidence: 0.9 stated plainly, 0.6 implied or vague, 0.4 hearsay."""


def _num(v: Any) -> Optional[float]:
    if isinstance(v, (int, float)):
        return float(v)
    if isinstance(v, dict):
        for k in ("min", "max", "value", "amount"):
            if isinstance(v.get(k), (int, float)):
                return float(v[k])
    if isinstance(v, str):
        m = re.search(r"\d+(?:\.\d+)?", v.replace(",", ""))
        return float(m.group()) if m else None
    return None


def _words(t: str) -> set[str]:
    return {w for w in re.findall(r"[a-z]{4,}", (t or "").lower())}


def agrees(a: Fact, key: str, text: str, value: Any) -> Optional[bool]:
    """True = same claim, False = contradicts, None = a different statement (both can stand)."""
    if key.startswith(FREE_PREFIXES):
        sim = len(_words(a.text) & _words(text)) / max(1, len(_words(a.text) | _words(text)))
        return True if sim >= 0.45 else None
    x, y = _num(a.value), _num(value)
    if x is not None and y is not None:
        return abs(x - y) <= max(1.0, 0.1 * max(abs(x), abs(y)))
    if isinstance(a.value, dict) and isinstance(value, dict) and a.value.get("open") and value.get("open"):
        return a.value.get("open") == value.get("open") and a.value.get("close") == value.get("close")
    sim = len(_words(a.text) & _words(text)) / max(1, len(_words(a.text) | _words(text)))
    return True if sim >= 0.5 else None


def _as_of(raw: Optional[str], default: Optional[datetime]) -> Optional[datetime]:
    if raw:
        m = re.match(r"(\d{4})(?:-(\d{1,2}))?", raw)
        if m and 1990 < int(m.group(1)) <= datetime.now().year + 1:
            return datetime(int(m.group(1)), int(m.group(2) or 6), 1, tzinfo=timezone.utc)
    return default


async def upsert(s: AsyncSession, city: City, place: Optional[Place], item: FactItem, source: KbSource,
                 citation: dict, observed: Optional[datetime]) -> str:
    """Adds one claim; returns created | merged | replaced | conflict."""
    q = float(source.quality or SOURCE_QUALITY.get(source.kind, 0.55))
    conf = round(min(0.97, item.confidence * q), 3)
    topic = topic_of(item.key)
    where_place = Fact.place_id == place.id if place else Fact.place_id.is_(None)
    if item.key.startswith(FREE_PREFIXES):        # tips with different slugs can still be the same tip
        where_key = Fact.key.like(item.key.split(".")[0] + ".%")
    else:
        where_key = Fact.key == item.key
    rows = (await s.execute(select(Fact).where(Fact.city_id == city.id, where_place, where_key,
                                               Fact.status.in_(["active", "conflicting"])))).scalars().all()
    for f in rows:
        verdict = agrees(f, item.key, item.text, item.value)
        if verdict is True:
            if source.id not in (f.source_ids or []):
                f.source_ids = list(f.source_ids or []) + [source.id]
                f.n_sources = len(f.source_ids)
                f.confidence = round(1 - (1 - f.confidence) * (1 - conf * 0.8), 3)
                f.citations = (list(f.citations or []) + [citation])[-8:]
            if observed and (f.observed_at is None or observed > f.observed_at):
                f.observed_at = observed
                if conf >= f.confidence * 0.8:
                    f.text, f.value = item.text[:400], item.value
            return "merged"
        if verdict is False and list(f.source_ids or []) == [source.id]:
            # The only source of this fact now says something else (a page was edited, a rebuild read it
            # differently): it corrects itself rather than disagreeing with itself.
            f.text, f.value, f.citations = item.text[:400], item.value, [citation]
            f.observed_at = observed or f.observed_at
            f.confidence, f.topic = conf, topic
            return "merged"
        if verdict is False:
            newer = observed and f.observed_at and (observed - f.observed_at).days > 150
            stronger = conf > f.confidence + 0.2
            if newer or stronger:
                f.status = "outdated"
                s.add(_new(city, place, item, topic, conf, source, citation, observed))
                return "replaced"
            f.status = "conflicting"
            nf = _new(city, place, item, topic, conf, source, citation, observed)
            nf.status = "conflicting"
            s.add(nf)
            return "conflict"
    s.add(_new(city, place, item, topic, conf, source, citation, observed))
    return "created"


def _new(city, place, item, topic, conf, source, citation, observed) -> Fact:
    return Fact(city_id=city.id, place_id=place.id if place else None, topic=topic, key=item.key,
                text=item.text[:400], value=item.value, observed_at=observed, confidence=conf, n_sources=1,
                source_ids=[source.id], citations=[citation], status="active")


_SMALL_WORDS = {"the", "and", "city", "town", "district", "area", "india", "near", "old", "new"}


class PlaceIndex:
    """Finds the place a fact names (exact, alias, or close spelling). A fact about the town itself has no place: "Ooty" is
    not "Ooty Lake", however much the names have in common."""

    def __init__(self, places: list[Place], city: Optional[City] = None):
        self.places = places
        self.by = {}
        for p in places:
            for n in [p.name, *(p.aliases or [])]:
                if n:
                    self.by.setdefault(norm(n), p)
        names = [city.name, *(city.aliases or [])] if city else []
        self.town = {norm(n) for n in names}
        self.town_names = {w for n in names for w in self._split(n)} - _SMALL_WORDS
        self.town_words = {w for n in [*names, (city.state if city else None) or ""] for w in self._split(n)} | _SMALL_WORDS
        self.own = [(self.words(n), p) for p in places for n in [p.name, *(p.aliases or [])] if n]

    @staticmethod
    def _split(text: str) -> set[str]:
        return {norm(w) for w in re.split(r"[^\w']+", text or "") if len(norm(w)) >= 3}

    def words(self, text: str) -> set[str]:
        """The words of a name that are its own, without those of the town."""
        return self._split(text) - self.town_words

    def is_town(self, name: str) -> bool:
        return norm(name) in self.town or not self.words(name)

    def find(self, name: Optional[str]) -> Optional[Place]:
        if not name:
            return None
        if norm(name) in self.by:
            return self.by[norm(name)]
        said, best, how = self.words(name), None, (0.0, 0.0)
        for own, p in self.own:
            if own and said and (own <= said or said <= own):
                alike = (min(len(own), len(said)) / max(len(own), len(said)), p.popularity or 0.0)
                if alike[0] >= 0.5 and alike > how:
                    best, how = p, alike
        return best

    def misplaced(self, fact: Fact, place: Place) -> bool:
        """The statement speaks of the town and never of this place: it was hung there because the names are alike. ("Entry
        is 50 rupees", without any name, stays where it is.)"""
        said = self._split(fact.text)
        return bool(said & self.town_names) and not any(self.words(n) & said for n in [place.name, *(place.aliases or [])] if n)


async def extract_text(s: AsyncSession, city: City, source: KbSource, text: str, label: str,
                       places: PlaceIndex) -> dict:
    """One text source (up to ~7,000 characters at a time) into facts."""
    stats = {"facts": 0, "created": 0, "merged": 0, "replaced": 0, "conflict": 0, "unplaced": 0}
    names = [p.name for p in sorted(places.places, key=lambda p: -p.popularity) if p.category not in (
        "atm", "toilets", "fuel", "pharmacy", "clinic")]
    chunks = [text[i:i + 7000] for i in range(0, len(text), 7000)] or [""]
    for i, chunk in enumerate(chunks):
        if len(chunk.strip()) < 80:
            continue
        try:
            res = await run_json("kb_text_facts", f"Source: {label}\n\n{chunk}", FactBatch,
                                 system=system_prompt(city, names, "travel guide text"), priority="batch")
        except LLMError as exc:
            logger.info("kb facts %s/%s failed: %s", city.name, label, exc)
            stats["error"] = str(exc)[:120]
            continue
        observed = source.published_at or source.fetched_at
        for item in res.data.facts:
            place = None if places.is_town(item.place or "") else places.find(item.place)
            if item.place and place is None and not places.is_town(item.place) and topic_of(item.key) not in TOWN_TOPICS:
                stats["unplaced"] += 1
                continue
            r = await upsert(s, city, place, item, source,
                             {"source_id": source.id, "url": source.url, "label": label}, _as_of(item.as_of, observed))
            stats[r] += 1
            stats["facts"] += 1
        await s.flush()
    return stats


def osm_facts(place: Place) -> list[FactItem]:
    """Structured facts straight from map tags (no model needed)."""
    d = place.details or {}
    out = []
    if d.get("opening_hours"):
        out.append(FactItem(key="hours.open", text=f"{place.name} opening hours (map data): {d['opening_hours']}.",
                            value={"osm": d["opening_hours"]}, confidence=0.7))
    if d.get("fee") in ("no",):
        out.append(FactItem(key="entry_fee.indian_adult", text=f"Entry to {place.name} is free (map data).",
                            value={"min": 0, "max": 0, "currency": "INR"}, confidence=0.6))
    if d.get("wheelchair") in ("yes", "limited", "no"):
        word = {"yes": "is", "limited": "is partly", "no": "is not"}[d["wheelchair"]]
        out.append(FactItem(key="accessibility.wheelchair", text=f"{place.name} {word} wheelchair accessible.",
                            value=d["wheelchair"], confidence=0.6))
    if d.get("ele"):
        out.append(FactItem(key="overview.elevation", text=f"{place.name} is at about {d['ele']} m above sea level.",
                            value=_num(d["ele"]), confidence=0.8))
    return out


async def put_right(s: AsyncSession, city: City) -> int:
    """Facts about the town that were hung on a place of a similar name become facts of the town again."""
    places = {p.id: p for p in (await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active"))).scalars()}
    index, n = PlaceIndex(list(places.values()), city), 0
    for f in (await s.execute(select(Fact).where(Fact.city_id == city.id, Fact.place_id.is_not(None)))).scalars():
        if f.place_id in places and index.misplaced(f, places[f.place_id]):
            f.place_id, n = None, n + 1
    return n


async def from_skeleton(s: AsyncSession, city: City) -> dict:
    """Facts from Wikivoyage (sections and listings) and map tags. Idempotent through upsert merging."""
    places = list((await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active"))).scalars().all())
    index = PlaceIndex(places, city)
    sources = {k.kind: k for k in (await s.execute(select(KbSource).where(KbSource.city_id == city.id))).scalars()}
    total = {"facts": 0}
    osm = sources.get("osm")
    if osm:
        for p in places:
            for item in osm_facts(p):
                await upsert(s, city, p, item, osm, {"source_id": osm.id, "url": osm.url, "label": "OpenStreetMap"},
                             None)
                total["facts"] += 1
    # Wikipedia intros of the best-known places (encyclopedic: what, history, height, area).
    from ..web import wiki
    from .skeleton import _source
    known = sorted([p for p in places if (p.details or {}).get("wikipedia")], key=lambda p: -p.popularity)[:25]
    for p in known:
        title = p.details["wikipedia"].split(":", 1)[-1]
        page = await wiki.extract(title, "wikipedia", intro_only=True, chars=3000)
        if not page or len(page.get("text") or "") < 200:
            continue
        sid = await _source(s, city.id, "wikipedia", page["title"], url=page.get("url"), licence="CC BY-SA 4.0",
                            title=f"Wikipedia: {page['title']}", quality=0.75)
        src = await s.get(KbSource, sid)
        st = await extract_text(s, city, src, page["text"], f"Wikipedia: {page['title']} (about {p.name})", index)
        total["facts"] += st.get("facts", 0)
        total["errors"] = total.get("errors", 0) + (1 if st.get("error") else 0)
        await s.commit()
    wv = sources.get("wikivoyage")
    if wv:
        for heading, body in (wv.meta or {}).get("sections") or []:
            if heading.lower().startswith(("sleep", "go next")):
                continue
            st = await extract_text(s, city, wv, body, f"Wikivoyage {city.wikivoyage_title}: {heading}", index)
            for k, v in st.items():
                if isinstance(v, int):
                    total[k] = total.get(k, 0) + v
            total["errors"] = total.get("errors", 0) + (1 if st.get("error") else 0)
            await s.commit()
    return total
