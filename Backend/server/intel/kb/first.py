"""What a guide has within minutes, before any model has read a word (design section 14, level 1): what each sight is in two
sentences, how to get there and around, help nearby and the official page.

The words are those of Wikipedia and Wikivoyage, whose licence allows it when they are named; every text keeps where it is from.
Once there are facts, the sections and cards written from them take the place of these. Prices are left out: these pages rarely
say of which year they are.
"""
from __future__ import annotations

import re
from typing import Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km, note
from ..models import City, GuideSection, KbSource, Place
from ..web import wiki
from . import medical, official
from .guide import SERVICE
from .topics import GUIDE_SECTIONS

LICENCE = "CC BY-SA 4.0"
WIKIPEDIA, WIKIVOYAGE = "Wikipedia", "Wikivoyage"
# Which of the twelve sections a chapter of Wikivoyage belongs to; the longest beginning that fits decides.
CHAPTERS = {"introduction": "overview", "understand": "overview", "understand > read": "", "understand > climate": "when_to_go",
            "understand > talk": "etiquette", "do > fe": "when_to_go", "do > fairs": "when_to_go", "get in": "getting_there",
            "get around": "getting_around", "eat": "food", "drink": "food", "buy": "shopping", "stay safe": "safety",
            "stay safe > hospital": "health", "stay healthy": "health", "stay healthy > blood": "", "respect": "etiquette", "talk": "etiquette",
            "connect": "practical", "cope": "practical", "cope > emergency": "health"}
_ADDRESSES = {"getting_there", "getting_around", "health", "practical"}       # here a listing says something; elsewhere it is a place
_PRICE = re.compile(r"₹|\bRs\.?\s*\d|\brupees?\b|\bINR\b", re.I)
_PHONE = re.compile(r"\+91|\b\d{5}[- ]?\d{5}\b|\b0\d{2,4}[- ]\d{6,8}\b")         # who answers there today nobody knows
_ABROAD = re.compile(r"\s*\((?=[^()]*(?:[^\x00-\u024F\u2010-\u2027₹°]|IPA|pronounced|romani[sz]ed|ISO:|lit\.))[^()]*(?:\([^()]*\)[^()]*)*\)")
_END = re.compile(r"(?<=[.!?])(?<!\bSt\.)(?<!\bDr\.)(?<!\bMt\.)(?<!\bNo\.)(?<!\bSri\.)(?<!\bapprox\.)(?<!\b[A-Z]\.)(?<!\bc\.)\s+(?=[A-Z0-9\"“])")


def sentences(text: str) -> list[str]:
    """Without names in other scripts and how they are spoken: nobody reads those at a glance."""
    t = _ABROAD.sub("", re.sub(r"\s+", " ", text or "")).strip()
    return [x.strip() for x in _END.split(t) if len(x.split()) > 1 and "|" not in x]      # no lone numbers, no rests of a table


def opening(text: str, most: int = 320, count: int = 2) -> str:
    """The first sentences, whole ones only."""
    out = ""
    for x in sentences(text)[:count]:
        if out and len(out) + len(x) > most:
            break
        out = f"{out} {x}".strip()
    return out if 25 <= len(out) <= 2 * most else ""


def _line(line: str, addresses: bool) -> str:
    """A listing ("Bus stand; hours: 24 h; content: Buses to ...") as a sentence, or nothing where it is only a place."""
    if not re.search(r"; (?:directions|hours|price|content): ", line):
        return line
    name, _, rest = line.partition(";")
    said = re.search(r"content: (.+)$", rest)
    return f"{name.strip()}: {said.group(1).strip()}" if addresses and said else ""


def topics(chapters: list) -> dict[str, str]:
    """Paragraphs for the sections, from the chapters of a Wikivoyage page as (heading path, text)."""
    out: dict[str, list[str]] = {}
    for heading, body in chapters:
        h = heading.lower().strip()
        fits = max((c for c in CHAPTERS if h.startswith(c)), key=len, default="")
        slug = CHAPTERS.get(fits)
        if not slug:
            continue
        lines = [_line(x.strip(), slug in _ADDRESSES) for x in body.split("\n")]
        said = [x for ln in lines if len(ln) >= 40 for x in sentences(ln) if len(x) >= 20 and not _PRICE.search(x) and not _PHONE.search(x)]
        para = ""
        for x in said:
            if len(para) + len(x) > 520:
                break
            para = f"{para} {x}".strip()
        if len(para) < 40:
            continue
        way = heading.split(">")[-1].strip()
        out.setdefault(slug, []).append(f"{way}: {para}" if ">" in heading and re.match(r"(?:By|On) ", way) else para)
    return {slug: "\n\n".join(ps[:5]) for slug, ps in out.items()}


def ways_in(city: City, places: list[Place]) -> str:
    """Stations and bus stands of the map, for a town no travel guide describes."""
    near = sorted(((km(city.lat, city.lng, p.lat, p.lng), p) for p in places if p.category == "transport" and p.lat is not None),
                  key=lambda x: x[0])
    trains = [x for x in near if not re.search(r"\bbus\b|stand|depot", x[1].name, re.I)][:2]
    buses = [x for x in near if x not in trains and re.search(r"\bbus\b|stand|depot", x[1].name, re.I)][:2]
    told = [f"{what}: {', '.join(f'{p.name} ({d:.1f} km from the centre)' for d, p in rows)}."
            for what, rows in (("Railway stations", trains), ("Bus stands", buses)) if rows]
    return "\n\n".join(told)


async def _words_of_sights(s: AsyncSession, city: City, places: list[Place]) -> int:
    """Two sentences for every sight with an article, else those of the travel guide's listing. A card written from facts stays."""
    titles = {p.id: t for p in places if (t := wiki.english((p.details or {}).get("wikipedia")))}
    found = await wiki.intros(sorted(set(titles.values())))
    voyage = wiki.PAGE_URL["wikivoyage"] + (city.wikivoyage_title or "").replace(" ", "_")
    n = 0
    for p in places:
        d = p.details or {}
        page = found.get(titles.get(p.id) or "")
        text = opening(page["text"]) if page else ""
        source = {"label": WIKIPEDIA, "url": page["url"]} if text else None
        if not text and (listing := (d.get("wikivoyage") or {}).get("content")):
            text = opening(" ".join(x for x in sentences(listing) if not _PRICE.search(x) and not _PHONE.search(x)))
            source = {"label": WIKIVOYAGE, "url": voyage}
        if not text:
            continue
        n += 1
        if d.get("first") != {"text": text, **source}:
            p.details = d = {**d, "first": {"text": text, **source}}
        if not d.get("card"):
            p.summary = text
    return n


async def _about_town(city: City) -> Optional[dict]:
    """The beginning of the town's own article; only when it is known which one that is."""
    title = ((await wiki.entities([city.wikidata_qid])).get(city.wikidata_qid) or {}).get("title") if city.wikidata_qid else None
    return (await wiki.intros([title])).get(title) if title else None


async def _sections(s: AsyncSession, city: City, places: list[Place]) -> list[str]:
    voyage = (await s.execute(select(KbSource).where(KbSource.city_id == city.id, KbSource.kind == "wikivoyage"))).scalars().first()
    texts = topics((voyage.meta or {}).get("sections") or []) if voyage else {}
    source = {slug: {"label": WIKIVOYAGE, "url": voyage.url, "licence": LICENCE} for slug in texts}
    if len(texts.get("overview", "")) < 120 and (page := await _about_town(city)):
        texts["overview"] = opening(page["text"], 900, 6)
        source["overview"] = {"label": WIKIPEDIA, "url": page["url"], "licence": LICENCE}
    if len(texts.get("getting_there", "")) < 60:
        texts["getting_there"] = ways_in(city, places)
        source["getting_there"] = {"label": "OpenStreetMap", "url": "https://www.openstreetmap.org/copyright", "licence": "ODbL"}
    there = {g.slug: g for g in (await s.execute(select(GuideSection).where(GuideSection.city_id == city.id))).scalars()}
    kept: dict[str, dict] = {}
    for order, (slug, title, icon, _) in enumerate(GUIDE_SECTIONS):
        g, body = there.get(slug), texts.get(slug) or ""
        if (g and g.fact_ids) or len(body) < 60:
            continue                                       # written from facts already, or nothing to say
        if g is None:
            s.add(GuideSection(city_id=city.id, slug=slug, title=title, icon=icon, order=order, body=body, fact_ids=[], version=1))
        elif g.body != body:
            g.body, g.version = body, g.version + 1
        kept[slug] = source[slug]
    await note(s, city, kb_first_from=kept)
    return sorted(kept)


async def write(s: AsyncSession, city: City) -> dict:
    """Everything of level 1. No model is asked."""
    from .skeleton import _source
    places = list((await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active"))).scalars())
    sights = [p for p in places if p.category not in SERVICE]
    told = await _words_of_sights(s, city, sights)
    if any((p.details or {}).get("first", {}).get("label") == WIKIPEDIA for p in sights):
        await _source(s, city.id, "wikipedia", "first lines", licence=LICENCE, quality=0.75,
                      url="https://en.wikipedia.org", title="Wikipedia, the first lines of the articles")
    town, pages = await official.links(city, [(p.id, [p.name, *(p.aliases or [])]) for p in sorted(sights, key=lambda p: -p.popularity)])
    for p in sights:
        if (p.details or {}).get("official") != pages.get(p.id) and pages:
            p.details = {**(p.details or {}), "official": pages.get(p.id)}
    sections = await _sections(s, city, places)
    if town:
        await note(s, city, kb_official=town)
    await s.commit()
    return {"told": told, "sections": len(sections), "links": len(pages) + bool(town), "help": await medical.check(s, city)}
