"""Headlines and alerts to structured signals, in batches through the model router (task extract_signals)."""
from __future__ import annotations

import asyncio
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional
from zoneinfo import ZoneInfo

from bs4 import BeautifulSoup
from pydantic import BaseModel, Field, field_validator, model_validator

from ..common.http import client
from ..llm import LLMError, run_json
from ..llm.run import asks_for, whole
from ..models import City, RawItem
from .taxonomy import CATEGORIES

logger = logging.getLogger(__name__)
IST = ZoneInfo("Asia/Kolkata")
BATCH = 10


class Location(BaseModel):
    kind: Literal["point", "venue", "road", "route", "area", "city", "district", "region", "unknown"] = "unknown"
    name: Optional[str] = Field(None, description="main place as written: venue, locality, road or district")
    road: Optional[str] = Field(None, description="named road or highway, if any")
    from_place: Optional[str] = Field(None, description="route start (marches, rallies, convoys)")
    to_place: Optional[str] = Field(None, description="route end")
    via: list[str] = Field(default_factory=list, description="roads or places the route passes")
    locality: Optional[str] = Field(None, description="neighbourhood or area name")
    landmark: Optional[str] = None
    near: bool = Field(False, description="text says near / opposite / behind / around")
    city: Optional[str] = Field(None, description="town or city the place is in, as written")


class TimeInfo(BaseModel):
    start: Optional[str] = Field(None, description="ISO 8601 with +05:30, if the text implies one")
    end: Optional[str] = None
    time_of_day: Literal["morning", "afternoon", "evening", "night", "all_day", "unknown"] = "unknown"
    planned: bool = Field(False, description="announced in advance (march, closure, VIP visit, festival)")
    recurring: Optional[str] = Field(None, description="e.g. 'every weekend', 'evenings', 'monsoon'")


class ExtractedEvent(BaseModel):
    model_config = asks_for("category", "summary", "severity", "tourist_relevance", "location", "time", "still_relevant", "confidence")

    category: str
    subtype: Optional[str] = None
    summary: str = Field(..., description="neutral English, under 160 characters, no names of private people")
    severity: float = Field(0.3, ge=0, le=1)
    tourist_relevance: float = Field(0.5, ge=0, le=1)
    location: Location = Field(default_factory=Location)
    time: TimeInfo = Field(default_factory=TimeInfo)
    still_relevant: bool = Field(True, description="happening now or coming up; false if long over")
    advice: Optional[str] = Field(None, description="one practical line for a traveller, under 110 characters")
    confidence: float = Field(0.6, ge=0, le=1)

    @field_validator("category")
    @classmethod
    def _known(cls, v: str) -> str:
        v = (v or "").strip().lower()
        return v if v in CATEGORIES else "other"


class ItemResult(BaseModel):
    id: int
    relevant: bool
    events: list[ExtractedEvent]

    @model_validator(mode="before")
    @classmethod
    def _said(cls, v):
        """Events without "relevant" are relevant; neither of the two is no answer. An event that cannot be read is left out."""
        if not isinstance(v, dict) or not isinstance(v.get("events", []), list):
            return v
        events = whole(ExtractedEvent, v.get("events", []))
        return {**({"relevant": True} if events else {}), **v, "events": events}


class ExtractionBatch(BaseModel):
    items: list[ItemResult]

    @field_validator("items", mode="before")
    @classmethod
    def _whole(cls, v):
        return whole(ItemResult, v)


def _system(city: City, now: datetime) -> str:
    cats = "; ".join(f"{k} ({c.label.lower()})" for k, c in CATEGORIES.items() if k != "night_isolation")
    return f"""You read local news and official alerts for a travel safety app used by tourists in {city.name}, \
{city.state or 'India'}. Current local time: {now.strftime('%A %d %B %Y, %H:%M')} IST.

For every item decide whether it reports something that affects a traveller's safety or movement in or near \
{city.name} (within about 30 km): crime, harassment, scams, protests, closures, accidents, landslides, floods, \
weather warnings, wild animals, fires, crowds, health alerts, transport strikes. Politics, sport, business, \
court verdicts and opinion are not relevant unless they cause something on the ground (a bandh, a march, a closure).
Items about other cities are not relevant.

For each relevant item give one or more events:
- category: one of {cats}.
- severity 0..1 for a traveller there: 0.1 minor inconvenience, 0.3 notable, 0.5 serious, 0.7 dangerous, 0.9 life-threatening.
- tourist_relevance 0..1: how much it concerns a visitor (a tourist area, highway, station or attraction is high).
- location: copy place names exactly as written (transliterate to English). kind = route for marches with \
start and end; road for a named road or highway; area for a locality; venue/point for a building, junction, \
station or landmark; city when only the town is known; district for district-wide alerts. Never invent a place.
- time: resolve "today", "tomorrow", weekdays and clock times against the current time above; leave empty \
when unknown. still_relevant = false when it clearly ended more than two days ago.
- summary: neutral and factual; never name or blame a community, caste or religion; no names of victims or suspects.
- confidence: how sure you are that this happened or will happen as described (rumour 0.3, reported 0.6, \
official or confirmed 0.9).
Return every input id exactly once."""


def _item_text(it: RawItem) -> str:
    parts = [f"[{it.id}] {it.title or ''}".strip()]
    meta = []
    if it.outlet:
        meta.append(it.outlet)
    if it.published_at:
        meta.append(it.published_at.astimezone(IST).strftime("%d %b %H:%M"))
    if it.lang and it.lang != "en":
        meta.append(f"lang {it.lang}")
    if meta:
        parts.append("(" + ", ".join(meta) + ")")
    body = (it.text or "").strip()
    if body and body.lower() not in (it.title or "").lower():
        parts.append(body[:900])
    return " ".join(parts)


async def extract_batch(city: City, items: list[RawItem]) -> dict[int, ItemResult]:
    now = datetime.now(IST)
    prompt = "Items:\n" + "\n\n".join(_item_text(it) for it in items)
    try:
        res = await run_json("extract_signals", prompt, ExtractionBatch, system=_system(city, now),
                             priority="batch", cache_key_extra=now.strftime("%Y-%m-%d"))
    except LLMError as exc:
        logger.info("extraction for %s failed: %s", city.name, exc)
        return {}
    return {r.id: r for r in res.data.items}


# ------------------------------------------------------------------------------- article text (GDELT links)

_BOILER = re.compile(r"(subscribe|sign up|advertisement|cookie|all rights reserved|follow us|read more)", re.I)


async def fetch_article_text(url: str, limit: int = 1400) -> str:
    """The first paragraphs of an article (for place names and times the headline leaves out)."""
    if not url or "news.google.com" in url:
        return ""
    try:
        resp = await client().get(url, timeout=10, headers={
            "User-Agent": "Mozilla/5.0 (compatible; SaarthiTravelSafety/2.0)"})
        if resp.status_code != 200 or "html" not in resp.headers.get("content-type", ""):
            return ""
        soup = BeautifulSoup(resp.text[:600_000], "lxml")
    except Exception:  # noqa: BLE001
        return ""
    for tag in soup(["script", "style", "nav", "header", "footer", "aside", "form"]):
        tag.decompose()
    paras = []
    for p in soup.find_all("p"):
        t = p.get_text(" ", strip=True)
        if len(t) > 60 and not _BOILER.search(t):
            paras.append(t)
        if sum(len(x) for x in paras) > limit:
            break
    return " ".join(paras)[:limit]


async def add_article_texts(items: list[RawItem], max_fetch: int = 12) -> None:
    sem = asyncio.Semaphore(4)
    todo = [it for it in items if len(it.text or "") < 200 and it.url and "news.google.com" not in it.url][:max_fetch]

    async def one(it: RawItem):
        async with sem:
            it.text = await fetch_article_text(it.url)

    await asyncio.gather(*(one(it) for it in todo))


def parse_time(raw: Optional[str]) -> Optional[datetime]:
    if not raw:
        return None
    try:
        d = datetime.fromisoformat(raw.replace("Z", "+00:00"))
    except ValueError:
        return None
    if d.tzinfo is None:
        d = d.replace(tzinfo=IST)
    # Model dates far from now are almost always wrong years: ignore them.
    if abs((d - datetime.now(timezone.utc)).days) > 400:
        return None
    return d


def window(ev: ExtractedEvent, published: Optional[datetime]) -> tuple[datetime, datetime]:
    """Start and end of an event, defaulting by category and time of day."""
    cat = CATEGORIES.get(ev.category)
    start = parse_time(ev.time.start) or published or datetime.now(timezone.utc)
    end = parse_time(ev.time.end)
    if end is None or end <= start:
        hours = cat.default_duration_h if cat else 6
        end = start + timedelta(hours=max(1.0, hours))
    return start, end
