"""Semantic answer cache: a general city question asked again is answered at once from an earlier answer.

Matched by meaning, not wording ("best time for Doddabetta" and "when should I go to Doddabetta peak"): the
question is turned into 768 numbers (our own small model, small/meaning.py; Google's while that is not ready) and compared
with earlier questions of the same city and language; above COSINE and still fresh, the earlier answer is replayed. Alike is
not the same ("bus from Mysuru to Ooty" and back are 0.998 alike), so guards keep it honest:
- only first questions of a chat (no earlier turns it could depend on), never small talk, photos or emergencies;
- nothing about now (weather, open now, tonight, news, traffic) and nothing personal (trip, memory, health,
  guide mode): those answers are not stored, and a person with memory or health notes is not served one;
- only answers built from the city guide, place cards, phrases or a web search (shorter life) are stored;
- a different place name between the two questions blocks the match even when the numbers are close, and so do another
  order of the towns, another day, month, number, or another kind of visitor (adults, children, foreigners).
When the embedding service is busy, the cache is skipped and chat carries on as usual.
"""
from __future__ import annotations

import hashlib
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

import httpx
from sqlalchemy import delete, func, or_, select, update
from sqlalchemy.ext.asyncio import AsyncSession

from ..common import cache
from ..common.http import client
from ..geo import towns
from ..llm.run import API_ROOT, api_keys
from ..models import EMBED_DIM, ChatCache, City, Place
from ..small import meaning

logger = logging.getLogger(__name__)

MODEL = "gemini-embedding-001"
COSINE = 0.95
GUIDE_TTL = timedelta(days=3)
WEB_TTL = timedelta(hours=8)
STORE_TOOLS = {"search_guide", "place_info", "phrase_card", "web_search"}
NOW_WORDS = re.compile(
    r"\b(now|right now|today|tonight|tomorrow|this (morning|evening|afternoon|week|weekend)|currently|current|"
    r"latest|news|open|opened|closed|closing|weather|rain|raining|temperature|traffic|crowd|crowded|queue|"
    r"strike|bandh|protest|price today|live|happening|update|near me|nearby|around me|here)\b", re.I)
PLANS = re.compile(r"\bplan(?:s|ned|ning)?\b|\bitinerar", re.I)          # worked out for a day, never the same twice
PERSONAL = re.compile(r"\b(my|mine|i am|i'm|we are|we're|our|me)\b", re.I)


def _norm(text: str) -> str:
    return re.sub(r"\s+", " ", (text or "").strip().lower())[:500]


_STOP = set("""a an the and or but if then than to of in on at for from by with about into over after before is are
was were be been being am do does did have has had i you he she it we they me my your our their this that these
those there here what which who whom whose when where why how can could would should will shall may might must
not no yes ok okay please tell show give get go going want need like just also so very much more some any all
one two near me us them its let lets saarthi hi hello hey thanks thank""".split())


def words(text: str) -> list[str]:
    out = [w.strip("'") for w in re.findall(r"[\w']{3,}", (text or "").lower()) if w not in _STOP and not w.isdigit()]
    return list(dict.fromkeys(out))[:12]


def askable(message: str) -> bool:
    """Is this the kind of question whose answer does not depend on the moment or the person?"""
    m = (message or "").strip()
    return 8 <= len(m) <= 300 and not NOW_WORDS.search(m) and not PERSONAL.search(m) and not PLANS.search(m)


_POINTS = re.compile(
    r"\b(?:mon|tues|wednes|thurs|fri|satur|sun)days?\b|\b(?:january|february|march|april|may|june|july|august|september|october|"
    r"november|december)\b|\b(?:adult|child|children|kid|baby|foreigner|student|senior|couple|famil|women|woman|solo)\w*|"
    r"\b(?:morning|afternoon|evening|night|sunrise|sunset|summer|winter|monsoon|cheap|luxury)\w*|\d+", re.I)


def same_points(a: str, b: str) -> bool:
    """Do both name the same towns in the same order, the same days, numbers and people?"""
    return [t.name for _, t in towns.named(a)] == [t.name for _, t in towns.named(b)] and \
        sorted(x.lower() for x in _POINTS.findall(a)) == sorted(x.lower() for x in _POINTS.findall(b))


async def embed(text: str) -> Optional[list[float]]:
    """The question as 768 numbers, or None when nothing can say it within a moment."""
    own = await meaning.of(_norm(text), "ask")
    if own is not None:
        return own
    key = cache.key("intel:emb", MODEL, hashlib.sha256(_norm(text).encode()).hexdigest()[:24])
    have = await cache.get_json(key)
    if have:
        return have
    if await cache.get_json("intel:emb:cool"):
        return None
    for _slot, k in api_keys()[:3]:
        try:
            r = await client().post(
                f"{API_ROOT}/{MODEL}:embedContent", timeout=4.0, headers={"x-goog-api-key": k},
                json={"model": f"models/{MODEL}", "content": {"parts": [{"text": _norm(text)}]},
                      "taskType": "SEMANTIC_SIMILARITY", "outputDimensionality": EMBED_DIM})
        except (httpx.HTTPError, OSError) as exc:
            logger.info("embedding: network: %s", exc)
            return None
        if r.status_code == 429:
            continue
        if r.status_code != 200:
            logger.info("embedding: HTTP %s", r.status_code)
            await cache.set_json("intel:emb:cool", True, 300)
            return None
        values = ((r.json() or {}).get("embedding") or {}).get("values") or []
        if len(values) != EMBED_DIM:
            return None
        await cache.set_json(key, values, 7 * 86400)
        return values
    await cache.set_json("intel:emb:cool", True, 60)
    return None


async def _names_differ(s: AsyncSession, city_id: Optional[int], a: list[str], b: list[str]) -> bool:
    """True when the two questions name different places or cities (a word in one but not the other is a name)."""
    diff = sorted(set(a) ^ set(b))
    if not diff:
        return False
    if len(diff) > 6:
        return True
    q = select(func.count()).select_from(Place).where(
        or_(*[func.lower(Place.name).like(f"%{w}%") for w in diff]))
    if city_id:
        q = q.where(Place.city_id == city_id)
    if (await s.execute(q)).scalar_one():
        return True
    return bool((await s.execute(select(func.count()).select_from(City).where(
        func.lower(City.name).in_(diff)))).scalar_one())


async def lookup(s: AsyncSession, city_id: Optional[int], language: str, message: str) -> Optional[dict]:
    """An earlier answer to the same question, or None."""
    if not askable(message):
        return None
    vec = await embed(message)
    if vec is None:
        return None
    now = datetime.now(timezone.utc)
    dist = ChatCache.embedding.cosine_distance(vec)
    rows = (await s.execute(
        select(ChatCache, dist.label("d"))
        .where(ChatCache.city_id == city_id if city_id else ChatCache.city_id.is_(None),
               ChatCache.language == language, ChatCache.expires_at > now)
        .order_by(dist).limit(3))).all()
    mine = words(message)
    for row, d in rows:
        if 1 - d < COSINE:
            break
        if not same_points(message, row.question or "") or await _names_differ(s, city_id, mine, row.words or []):
            continue
        await s.execute(update(ChatCache).where(ChatCache.id == row.id).values(hits=ChatCache.hits + 1))
        return {"answer": row.answer, "blocks": row.blocks or [], "suggestions": row.suggestions or [],
                "tools": row.tools or [], "similarity": round(1 - d, 3)}
    return None


def storable(used: list[str], has_location: bool, blocks: list[dict]) -> bool:
    if not used or not set(used) <= STORE_TOOLS:
        return False
    if "place_info" in used and has_location:      # its answer may carry the distance from where they stood
        return False
    return not any(b.get("type") in ("trip_change", "profile_change", "did") for b in blocks)


async def store(s: AsyncSession, city_id: Optional[int], language: str, message: str, answer: str,
                blocks: list[dict], suggestions: list[str], used: list[str]) -> None:
    vec = await embed(message)
    if vec is None:
        return
    now = datetime.now(timezone.utc)
    ttl = WEB_TTL if "web_search" in used else GUIDE_TTL
    await s.execute(delete(ChatCache).where(ChatCache.expires_at < now))
    s.add(ChatCache(city_id=city_id, language=language, question=message.strip()[:500], words=words(message),
                    embedding=vec, answer=answer[:8000], blocks=blocks, suggestions=suggestions,
                    tools=list(dict.fromkeys(used)), expires_at=now + ttl))
