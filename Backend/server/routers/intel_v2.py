"""Intelligence API v2: zones with real shapes and schedules, cities, events, authority reports.

Phones keep zones offline: GET /v2/zones/sync?bbox=...&since=<seq> returns what changed since the last call
(new and updated zones, ids to delete), so a phone on a slow network downloads a zone only when it changes.
"""
from __future__ import annotations

import asyncio
import base64
import json
import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Any, Literal, Optional

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Request, Response
from fastapi.responses import StreamingResponse
from pydantic import AwareDatetime, BaseModel, Field, field_validator
from sqlalchemy import delete, func, select
from sqlalchemy.ext.asyncio import AsyncSession

from server.db import Authority, AuthorityRole, Tourist
from server.routers.auth import get_current_authority, get_current_user

from .. import switches
from ..intel import db as intel_db, feedback, trace
from ..intel.common import cache as cache_mod
from ..intel.cities import active_cities
from ..intel.models import City, Event, Fact, GuideSection, KbVideo, Place, RawItem, Signal, Zone
from ..intel.signals import zones as zone_mod
from ..intel.signals.taxonomy import CATEGORIES

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2", tags=["Intelligence v2"])
PAGE = 400


def _bbox(raw: str) -> tuple[float, float, float, float]:
    try:
        s, w, n, e = (float(x) for x in raw.split(","))
    except ValueError:
        raise HTTPException(422, "bbox is south,west,north,east")
    if not (-90 <= s < n <= 90 and -180 <= w < e <= 180):
        raise HTTPException(422, "bbox is south,west,north,east")
    if (n - s) > 6 or (e - w) > 6:
        raise HTTPException(422, "bbox may span at most 6 degrees; ask per region")
    return s, w, n, e


def _ready():
    if not intel_db.FEATURES["postgis"]:
        raise HTTPException(503, "The zones are not available right now. Try again in a while.")


# ---------------------------------------------------------------------------------------------------- zones

@router.get("/zones/sync")
async def zones_sync(bbox: str, since: int = Query(0, ge=0), kinds: str = Query("", max_length=40),
                     _: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """Zones in a box that changed after `since`. Keep `seq` and send it next time; `more` means call again.
    kinds=past adds what happened once and is over: a mark to read, for apps that do not draw it as an area."""
    _ready()
    sb, wb, nb, eb = _bbox(bbox)
    now = datetime.now(timezone.utc)
    env = func.ST_MakeEnvelope(wb, sb, eb, nb, 4326)
    known = set(kinds.split(",")) & {"past"}
    unseen = tuple(k for k in zone_mod.NOTICES if k not in known)      # never drawn, or not known to this app
    q = select(Zone).where(Zone.seq > since, Zone.geom.op("&&")(env))
    if since == 0:
        q = q.where(Zone.deleted.is_(False), Zone.valid_until > now, Zone.kind.notin_(unseen))
    rows = list((await s.execute(q.order_by(Zone.seq).limit(PAGE + 1))).scalars().all())
    more = len(rows) > PAGE
    rows = rows[:PAGE]
    live, gone = [], []
    for z in rows:
        if z.deleted or z.kind in unseen or (z.valid_until and z.valid_until <= now):
            gone.append(z.id)
        else:
            live.append(zone_mod.zone_json(z, at=now))
    top = rows[-1].seq if rows else since
    if not more:
        top = max(top, int((await s.execute(select(func.coalesce(func.max(Zone.seq), 0)))).scalar_one()))
    return {"seq": top, "more": more, "zones": live, "deleted": gone, "server_time": now.isoformat(),
            "levels": {"caution": "Be careful", "avoid": "Avoid if you can", "danger": "Stay away"}}


@router.get("/zones/at")
async def zones_at(lat: float = Query(..., ge=-90, le=90), lng: float = Query(..., ge=-180, le=180),
                   radius_m: float = Query(0, ge=0, le=5000), _: Tourist = Depends(get_current_user),
                   s: AsyncSession = Depends(intel_db.get_session)):
    """Zones at a point (radius_m > 0 also returns ones close by), strongest first, with the level right now."""
    _ready()
    now = datetime.now(timezone.utc)
    found = await zone_mod.zones_at(s, lat, lng, now, radius_m)
    out = []
    for z, lvl, dist in found:
        if z.kind == "note":
            continue                             # it is about no place
        j = zone_mod.zone_json(z, at=now)
        j["distance_m"] = round(dist)
        j["inside"] = dist <= 0.5
        out.append(j)
    out.sort(key=lambda j: (-zone_mod.RANK.get(j["level_now"], 0), j["distance_m"]))
    worst = next((j["level_now"] for j in out if j["inside"] and j["level_now"]), None)
    return {"level": worst, "zones": out}


@router.get("/zones/fences")
async def zone_fences(lat: float = Query(..., ge=-90, le=90), lng: float = Query(..., ge=-180, le=180),
                      limit: int = Query(99, ge=1, le=99), kinds: str = Query("zones", max_length=40),
                      user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """The circles a phone should ask Android to watch while Saarthi is closed: up to 99 zones that matter most
    here and on the trip (today and tomorrow), and a refresh circle whose exit asks for the next set. kinds can add
    "arrival" (the next trip cities, for their arrival brief) and "places" (sights nearby, for a tip on a stay)."""
    _ready()
    if not await cache_mod.incr_window(f"intel:fences:{user.id}", 3600) <= 60:
        raise HTTPException(429, "too many at once; try again later")
    from ..intel import fences
    wanted = tuple(k for k in fences.KINDS if k in {x.strip() for x in kinds.split(",")}) or ("zones",)
    return await fences.pick(s, user.id, lat, lng, limit, kinds=wanted)


@router.get("/zones/{zone_id}")
async def zone_detail(zone_id: int, _: Tourist = Depends(get_current_user),
                      s: AsyncSession = Depends(intel_db.get_session)):
    _ready()
    z = await s.get(Zone, zone_id)
    if z is None or z.deleted:
        raise HTTPException(404, "zone not found or no longer active")
    out = zone_mod.zone_json(z, detail=True)
    if z.event_id:
        ev = await s.get(Event, z.event_id)
        if ev:
            out["event"] = {"status": ev.status, "n_sources": ev.n_sources, "place": ev.place_text,
                            "starts": ev.time_start.isoformat() if ev.time_start else None,
                            "ends": ev.time_end.isoformat() if ev.time_end else None,
                            "first_seen": ev.created_at.isoformat() if ev.created_at else None,
                            "last_update": ev.last_signal_at.isoformat() if ev.last_signal_at else None}
            from ..intel.signals.investigate import last_check
            if (chk := last_check(ev)) is not None:
                out["event"]["check"] = chk
    return out


# --------------------------------------------------------------------------------------------------- cities

def _city_json(c: City) -> dict:
    return {"id": c.id, "name": c.name, "state": c.state, "kind": c.kind, "lat": c.lat, "lng": c.lng,
            "bbox": c.bbox, "pilot": c.pilot, "languages": c.languages, "kb_status": c.kb_status,
            "kb_version": c.kb_version,
            "signals_refreshed_at": c.signals_refreshed_at.isoformat() if c.signals_refreshed_at else None}


@router.get("/cities")
async def list_cities(_: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    _ready()
    return {"cities": [_city_json(c) for c in await active_cities(s, limit=200)]}


@router.get("/cities/{city_id}/events")
async def city_events(city_id: int, days: int = Query(7, ge=1, le=60), _: Tourist = Depends(get_current_user),
                      s: AsyncSession = Depends(intel_db.get_session)):
    """What is going on in a city: recent events, newest first, with how sure we are and who reported them."""
    _ready()
    city = await s.get(City, city_id)
    if city is None:
        raise HTTPException(404, "city not found")
    since = datetime.now(timezone.utc) - timedelta(days=days)
    rows = (await s.execute(select(Event).where(Event.city_id == city_id, Event.status != "refuted",
                                                Event.last_signal_at > since)
                            .order_by(Event.last_signal_at.desc()).limit(80))).scalars().all()
    zones_by_event = dict((await s.execute(select(Zone.event_id, Zone.id).where(
        Zone.event_id.in_([e.id for e in rows]), Zone.deleted.is_(False)))).all()) if rows else {}
    out = []
    for e in rows:
        cat = CATEGORIES.get(e.category)
        out.append({"id": e.id, "category": e.category, "label": cat.label if cat else e.category,
                    "icon": cat.icon if cat else "info", "title": e.title, "summary": e.summary,
                    "place": e.place_text, "status": e.status, "confidence": e.confidence,
                    "severity": e.severity, "starts": e.time_start.isoformat() if e.time_start else None,
                    "ends": e.time_end.isoformat() if e.time_end else None, "zone_id": zones_by_event.get(e.id),
                    "sources": [{k: x.get(k) for k in ("outlet", "url", "title", "published_at")}
                                for x in (e.sources or [])][-4:]})
    return {"city": _city_json(city), "events": out}


# ------------------------------------------------------------------------------------------ knowledge base

class TripStop(BaseModel):
    name: Optional[str] = Field(None, max_length=200)
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)
    start: Optional[str] = Field(None, max_length=40, description="first day there (ISO date or epoch ms)")
    end: Optional[str] = Field(None, max_length=40)


class PrefetchIn(BaseModel):
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    trip: list[TripStop] = Field(default_factory=list, max_length=40)
    have: dict[int, int] = Field(default_factory=dict, description="city id -> pack version on the phone")


@router.post("/kb/prefetch")
async def kb_prefetch(body: PrefetchIn, _: Tourist = Depends(get_current_user),
                      s: AsyncSession = Depends(intel_db.get_session)):
    """The city guides this phone should hold now: the city it is in, the next stop of the trip (on any network
    once within 150 km or 3 days of it), later stops (on Wi-Fi). Guides not built yet are queued for building;
    `check_again_s` says when to ask again."""
    _ready()
    from ..intel.kb import prefetch
    return await prefetch.plan(s, body.lat, body.lng, [t.model_dump() for t in body.trip], body.have)


@router.get("/kb/guides")
async def kb_guides(_: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """The towns with a guide, as the app lists them: how full it is (`ready`, `part`, `writing`), places, size, version."""
    _ready()
    from ..intel.kb import build
    return {"guides": await build.guides(s)}


@router.get("/cities/{city_id}/kb")
async def kb_status(city_id: int, _: Tourist = Depends(get_current_user),
                    s: AsyncSession = Depends(intel_db.get_session)):
    """How far a city's guide is: status, version, size, sections, counts."""
    _ready()
    city = await s.get(City, city_id)
    if city is None:
        raise HTTPException(404, "city not found")
    count = lambda m, *w: select(func.count()).select_from(m).where(*w)  # noqa: E731
    places = (await s.execute(count(Place, Place.city_id == city_id))).scalar()
    facts = (await s.execute(count(Fact, Fact.city_id == city_id, Fact.status == "active"))).scalar()
    videos = (await s.execute(count(KbVideo, KbVideo.city_id == city_id, KbVideo.status == "done"))).scalar()
    sections = (await s.execute(select(GuideSection.slug, GuideSection.title, GuideSection.icon)
                                .where(GuideSection.city_id == city_id).order_by(GuideSection.order))).all()
    m = city.meta or {}
    return {"city": _city_json(city), "status": city.kb_status, "version": city.kb_version,
            "refreshed_at": city.kb_refreshed_at.isoformat() if city.kb_refreshed_at else None,
            "pack_bytes": m.get("kb_pack_bytes"), "places": places, "facts": facts, "videos_watched": videos,
            "sections": [{"slug": a, "title": b, "icon": c} for a, b, c in sections],
            "legacy_guide": m.get("kb_legacy")}


@router.get("/cities/{city_id}/arrival")
async def city_arrival(city_id: int, lat: Optional[float] = Query(None, ge=-90, le=90),
                       lng: Optional[float] = Query(None, ge=-180, le=180), _: Tourist = Depends(get_current_user),
                       s: AsyncSession = Depends(intel_db.get_session)):
    """The arrival brief (also in the pack, for offline use) with what changes by the hour: the weather now and
    the zones in the city in force in the next 12 hours."""
    _ready()
    from ..intel.chat import live
    from ..intel.kb import arrival
    city = await s.get(City, city_id)
    if city is None:
        raise HTTPException(404, "city not found")
    brief = (city.meta or {}).get("kb_arrival")
    if arrival.empty(brief):
        sections = list((await s.execute(select(GuideSection).where(GuideSection.city_id == city_id))).scalars())
        brief = arrival.from_sections(sections)
    at = (lat, lng) if lat is not None and lng is not None else (city.lat, city.lng)
    weather = None
    if at[0] is not None and at[1] is not None:
        try:
            w = await live.weather(at[0], at[1], hours=12)
        except Exception as exc:  # noqa: BLE001 - the brief stands without it
            logger.info("arrival weather: %s", exc)
            w = None
        if w:
            temps = [h["temp_c"] for h in w.get("hours") or [] if h.get("temp_c") is not None]
            weather = {"now": w["now"], "min_c": min(temps) if temps else None,
                       "max_c": max(temps) if temps else None,
                       "rain_pct": max([h.get("rain_pct") or 0 for h in w.get("hours") or []] or [0])}
    return {"city": _city_json(city), "brief": brief, "weather": weather, "zones": await arrival.ahead(s, city)}


@router.get("/cities/{city_id}/kb/pack")
async def kb_pack(city_id: int, request: Request, have: int = Query(0, ge=0),
                  _: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """The whole city guide for offline use (gzip JSON): guide sections, place cards with coordinates, hospitals,
    police, pharmacies, ATMs and toilets, facts with their sources. 304 when the phone has this version."""
    _ready()
    import os
    from ..intel.kb import build, export
    city = await s.get(City, city_id)
    if city is None:
        raise HTTPException(404, "city not found")
    if not city.kb_version and build.set_aside(city):
        raise HTTPException(404, f"there is no guide for {city.name}")
    if not city.kb_version:
        await build.want(city.id)
        raise HTTPException(404, f"the guide for {city.name} is being prepared; ask again later")
    etag = f'"kb-{city.id}-{city.kb_version}"'
    headers = {"ETag": etag, "X-KB-Version": str(city.kb_version), "Cache-Control": "private, no-cache"}
    if have >= city.kb_version or request.headers.get("if-none-match") == etag:
        return Response(status_code=304, headers=headers)
    path = export.pack_path(city.id, city.kb_version)
    if not os.path.exists(path):
        await build.want(city.id)
        raise HTTPException(404, f"the guide for {city.name} is being prepared; ask again later")
    with open(path, "rb") as fh:
        data = fh.read()
    return Response(content=data, media_type="application/json",
                    headers={**headers, "Content-Encoding": "gzip"})


@router.get("/cities/{city_id}/kb/vectors")
async def kb_vectors(city_id: int, have: str = Query("", max_length=24), _: Tourist = Depends(get_current_user),
                     s: AsyncSession = Depends(intel_db.get_session)):
    """The guide cut into single statements, each filed by meaning (gzip JSON, kb/vectors.py), so the phone finds the right words of it
    without internet. 304 when the phone has this one ([have] is the file's stamp). Number 0 is what holds all over India (kb/basics.py)."""
    _ready()
    from ..intel.kb import vectors
    if city_id != vectors.INDIA:
        city = await s.get(City, city_id)
        if city is None or not city.kb_version:
            raise HTTPException(404, "there is no vector file for this guide yet")
    path = vectors.newest(city_id)
    if path is None:
        raise HTTPException(404, "there is no vector file for this guide yet")
    stamp = vectors.stamp_of(path)
    headers = {"ETag": f'"vec-{city_id}-{stamp}"', "X-KB-Stamp": stamp, "Cache-Control": "private, no-cache"}
    if have == stamp:
        return Response(status_code=304, headers=headers)
    with open(path, "rb") as fh:
        return Response(content=fh.read(), media_type="application/json", headers={**headers, "Content-Encoding": "gzip"})


@router.get("/kb/search")
async def kb_search(q: str = Query(..., min_length=2, max_length=300), city_id: Optional[int] = None,
                    k: int = Query(6, ge=1, le=20), _: Tourist = Depends(get_current_user),
                    s: AsyncSession = Depends(intel_db.get_session)):
    """Guide passages and place cards matching a question, best first, with the facts behind each."""
    _ready()
    from ..intel.kb import guide
    return {"results": await guide.search(s, city_id, q, k)}


@router.get("/places/{place_id}")
async def place_detail(place_id: int, _: Tourist = Depends(get_current_user),
                       s: AsyncSession = Depends(intel_db.get_session)):
    """One place: its card and every fact known about it, each with where it came from and when."""
    _ready()
    from ..intel.kb import pictures
    from ..intel.kb.export import cites
    p = await s.get(Place, place_id)
    if p is None:
        raise HTTPException(404, "place not found")
    rows = (await s.execute(select(Fact).where(Fact.place_id == place_id, Fact.status.in_(
        ["active", "conflicting"])).order_by(Fact.topic, Fact.confidence.desc()))).scalars().all()
    d = p.details or {}
    return {"id": p.id, "city_id": p.city_id, "name": p.name, "aliases": p.aliases, "category": p.category,
            "lat": p.lat, "lng": p.lng, "popularity": p.popularity, "summary": p.summary, "card": d.get("card"),
            "phone": d.get("phone"), "website": d.get("website"), "hours_osm": d.get("opening_hours"), "picture": pictures.shown(p),
            "facts": [{"id": f.id, "topic": f.topic, "key": f.key, "text": f.text, "value": f.value,
                       "confidence": f.confidence, "status": f.status, "sources": f.n_sources,
                       "seen": f.observed_at.isoformat() if f.observed_at else None,
                       "cite": cites(f.citations, 10)}
                      for f in rows]}


# --------------------------------------------------------------------------------------------------- chat

def _uid(user: Tourist) -> str:
    """Chat rows are keyed by a hash of the account id, not the id itself."""
    return trace.who(user.id)


def app_version(x_saarthi_app: Optional[str] = Header(None, max_length=40)) -> Optional[str]:
    """Which version of the app asks, as it says itself."""
    return x_saarthi_app


@router.get("/near")
async def near_places(lat: float = Query(..., ge=-90, le=90), lng: float = Query(..., ge=-180, le=180),
                      kind: str = Query(..., min_length=2, max_length=60, description="one of the kinds or any words"),
                      limit: int = Query(8, ge=1, le=20), closest: Optional[bool] = None,
                      user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session),
                      app: Optional[str] = Depends(app_version)):
    """The places of one kind that are really nearest to a point, with the walk, opening and phone. The point stays with
    the flow of this search for 30 days."""
    _ready()
    from ..intel import near
    from ..intel.common import cache
    from ..intel.me import likes
    if await cache.incr_window(f"intel:near:rl:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d%H}", 3700) > 60:
        raise HTTPException(429, "Too many searches for now; try again later.")
    async with trace.flow(_uid(user), "near", {"kind": kind, "closest": closest}, app=app) as f:
        f.knew(lat=lat, lng=lng)
        got = await near.find(s, lat, lng, kind, limit=limit, closest=closest, taste=await likes.of(s, user.id))
        places = [p.json() for p in got.places]
        f.step("found", {"kind": got.kind, "within_m": got.within_m, "online": got.google, "places": places})
        f.out(f"{got.label}: {len(places)}")
    return {"kind": got.kind, "label": got.label, "icon": got.icon, "within_m": got.within_m, "closest": got.closest,
            "places": places, "online": got.google, "flow_id": f.id,
            "credit": "Google Maps" if any(p.source == "google" for p in got.places) else None}


class RouteIn(BaseModel):
    start: tuple[float, float] = Field(alias="from")        # lat, lng
    end: tuple[float, float] = Field(alias="to")
    mode: Literal["walk", "drive"] = "walk"

    @field_validator("start", "end")
    @classmethod
    def _on_earth(cls, v: tuple[float, float]) -> tuple[float, float]:
        if not (-90 <= v[0] <= 90 and -180 <= v[1] <= 180):
            raise ValueError("lat, lng")
        return v


@router.post("/route")
async def ways_there(body: RouteIn, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """Up to three ways between two points as they are now, rated by the risk zones they lead through, the safest first. Neither
    point is written down."""
    _ready()
    from ..intel import routing
    from ..intel.cities import km
    from ..intel.common import cache
    if await cache.incr_window(f"intel:route:rl:{_uid(user)}:{datetime.now(timezone.utc):%Y%m%d%H}", 3700) > 60:
        raise HTTPException(429, "Too many ways asked for; try again later.")
    far = km(*body.start, *body.end)
    if far > (40 if body.mode == "walk" else 900):
        return {"ways": []}
    return {"ways": await routing.ways(s, body.start, body.end, body.mode)}


class ChatPoint(BaseModel):
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)
    accuracy_m: Optional[int] = Field(None, ge=0, le=100_000)
    age_s: Optional[int] = Field(None, ge=0, le=31_536_000,
                                 description="seconds since the phone was there (by the phone's own clock)")


class ChatStop(BaseModel):
    name: Optional[str] = Field(None, max_length=120)
    city: Optional[str] = Field(None, max_length=120)
    start: Optional[str] = Field(None, max_length=40)
    end: Optional[str] = Field(None, max_length=40)


class ChatImage(BaseModel):
    mime: str = Field("image/jpeg", pattern=r"^image/(jpeg|png|webp|heic|heif)$")
    data: str = Field(..., max_length=8_000_000, description="base64")


class ChatPhone(BaseModel):
    guides: list[str] = Field(default_factory=list, max_length=12, description="cities with a guide on the phone")
    offline_model: Optional[bool] = None
    contacts: Optional[int] = Field(None, ge=0, le=50, description="how many emergency contacts")
    screen: Optional[str] = Field(None, max_length=40)


class ChatGuide(BaseModel):
    place_id: int = Field(..., ge=1)
    stop: Optional[int] = Field(None, ge=0, le=20, description="the tour stop they are at, counted from 0")


class ChatAside(BaseModel):
    role: Literal["user", "assistant"]
    text: str = Field(..., max_length=8000)
    at: AwareDatetime


class ChatIn(BaseModel):
    message: str = Field(..., min_length=1, max_length=2000)
    conversation_id: Optional[str] = Field(None, max_length=64, pattern=r"^[A-Za-z0-9_-]+$")
    location: Optional[ChatPoint] = Field(None, description="only when the traveller shares it")
    city: Optional[str] = Field(None, max_length=120, description="the last town the phone was in")
    city_age_s: Optional[int] = Field(None, ge=0, le=31_536_000, description="seconds since it was there")
    trip: list[ChatStop] = Field(default_factory=list, max_length=10)
    use_trip: Optional[bool] = Field(None, description="whether the traveller lets this answer use their trip plans; an app "
                                     "that does not say is taken at its word by the stops it shared")
    health: list[str] = Field(default_factory=list, max_length=10)
    history: list[dict] = Field(default_factory=list, max_length=12, description="used when the server has none")
    aside: list[ChatAside] = Field(default_factory=list, max_length=60, description="messages of this chat since the server's last answer "
                                   "that the phone answered by itself; they are kept with the chat")
    language: Optional[str] = Field(None, max_length=10)
    image: Optional[ChatImage] = Field(None, description="one photo, from the guide sheet and app versions before 3.2")
    images: list[ChatImage] = Field(default_factory=list, max_length=3)
    can_render: Optional[list[str]] = Field(None, max_length=40, description="card types the app draws, and what else it can do "
                                            "with an answer: plan = draws a day plan with its map and puts it into the trip")
    can_do: list[str] = Field(default_factory=list, max_length=20, description="what the app carries out by itself when "
                              "the traveller asks for it, shown with Undo (place_reminder, reminder)")
    can_locate: bool = Field(False, description="the app answers the event `where` by sending the message again with its "
                             "position, if the traveller lets it; false once it has been asked")
    phone: Optional[ChatPhone] = None
    guide: Optional[ChatGuide] = Field(None, description="the place Saarthi is guiding the traveller around")
    want: Optional[Literal["shorter", "more"]] = Field(None, description="the same question asked again from the buttons "
                                                       "under an answer")
    previous: Optional[str] = Field(None, max_length=8000, description="with want: the answer they tapped it under")
    depth: Optional[Literal["line", "short", "normal", "detailed", "plan"]] = Field(None, description="with want: how long "
                                                                                    "that answer was, from its done event")
    length: float = Field(0.0, ge=-1, le=1, description="how long this person likes answers, learned on the phone")


def _sse(ev: dict) -> str:
    if "delta" in ev:
        return f"data: {json.dumps({'delta': ev['delta']}, ensure_ascii=False)}\n\n"
    kind = next(iter(ev))
    body = ev[kind]
    if kind == "error":
        # Old app versions read `error` as text and fall back to the phone's own model.
        return f"event: error\ndata: {json.dumps({'error': body['message'], 'code': body['code']})}\n\n"
    return f"event: {kind}\ndata: {json.dumps({kind: body}, ensure_ascii=False, default=str)}\n\n"


def _note(shown: dict, ev: dict) -> None:
    """What stands on their screen after this event, for the flow."""
    kind, what = next(iter(ev.items()))
    if kind == "delta":
        shown["text"] += what
    elif kind == "replace":
        shown["text"] = what
    elif kind == "block":
        shown["cards"].append(what)
    elif kind == "action":
        shown["buttons"].append(what)
    elif kind == "suggestions":
        shown["next"] = what
    elif kind == "error":
        shown["error"] = what.get("code")
    elif kind == "done":
        shown["model"] = what.get("model")


@router.post("/chat/stream")
async def chat_stream(body: ChatIn, user: Tourist = Depends(get_current_user), app: Optional[str] = Depends(app_version)):
    """Saarthi chat with tools, as server-sent events: `meta`, `tool` (progress), `block` (cards), `action`
    (buttons the traveller taps), text as `data: {"delta"}`, `suggestions`, `done`, then `data: [DONE]`.
    An `error` event means: answer on the phone instead. `where` alone ({"how": "exact" or "rough"}) means: the answer depends
    on where they are; send the message again with the position."""
    _ready()
    from ..intel.common import cache
    uid = _uid(user)
    minute = datetime.now(timezone.utc).strftime("%Y%m%d%H%M")
    if await cache.incr_window(f"intel:chat:rl:{uid}:{minute}", 120) > 12 or \
            await cache.incr_window(f"intel:chat:rd:{uid}:{minute[:8]}", 26 * 3600) > 300:
        raise HTTPException(429, "Too many messages for now; try again in a minute.")
    images = []
    for p in body.images or ([body.image] if body.image else []):
        try:
            images.append((base64.b64decode(p.data, validate=True), p.mime))
        except ValueError:
            raise HTTPException(422, "image is not base64")
        if len(images[-1][0]) > 5_000_000:
            raise HTTPException(413, "image is larger than 5 MB")

    async def produce(out: asyncio.Queue):
        from ..intel.chat import agent, tools
        from ..intel.kb import prefetch
        try:
            await switches.begin(user)
            async with intel_db.session() as s:
                ctx = tools.Ctx(s=s, user_id=uid, account_id=user.id, trip=[t.model_dump() for t in body.trip],
                                use_trip=bool(body.trip) if body.use_trip is None else body.use_trip,
                                health=[h.strip()[:80] for h in body.health if h.strip()],
                                language=body.language or "en",
                                can_do=set(body.can_do) if "did" in (body.can_render or []) else set(),
                                can_ask="ask" in (body.can_render or []), can_locate=body.can_locate,
                                draws_plan="plan" in (body.can_render or []),
                                draws=set(body.can_render) if body.can_render is not None else None,
                                phone={"guides": [g.strip()[:60] for g in body.phone.guides if g.strip()],
                                       "offline_model": body.phone.offline_model, "contacts": body.phone.contacts,
                                       "screen": (body.phone.screen or "").strip()[:40] or None}
                                if body.phone else {})
                if body.guide:
                    from ..intel.models import City, Place
                    ctx.guide = await s.get(Place, body.guide.place_id)
                    ctx.guide_stop = body.guide.stop
                    if ctx.guide is not None and ctx.guide.city_id and not body.location and not body.city:
                        ctx.city = await s.get(City, ctx.guide.city_id)  # the place says where they are
                if body.location:
                    ctx.lat, ctx.lng = body.location.lat, body.location.lng
                    ctx.accuracy_m, ctx.pos_age_s = body.location.accuracy_m, body.location.age_s
                    ctx.city = await prefetch.city_at(s, ctx.lat, ctx.lng, register=False)
                elif body.city:
                    ctx.city_age_s = body.city_age_s
                    ctx.city = await tools.find_city(ctx, body.city)
                asked = {"message": body.message, "want": body.want, "photos": len(images), "language": ctx.language}
                async with trace.flow(uid, "chat", asked, app=app) as f:
                    f.knew(conversation=body.conversation_id, lat=ctx.lat, lng=ctx.lng, accuracy_m=ctx.accuracy_m, age_s=ctx.pos_age_s,
                           town=ctx.city.name if ctx.city else body.city, phone=ctx.phone, use_trip=ctx.use_trip,
                           guide=ctx.guide.name if ctx.guide else None)
                    shown: dict[str, Any] = {"text": "", "cards": [], "buttons": [], "next": []}
                    async for ev in agent.respond(
                            s, uid, message=body.message, conversation_id=body.conversation_id, ctx=ctx,
                            city_hint=body.city, language=body.language or "en", client_history=body.history,
                            images=images, can_render=set(body.can_render) if body.can_render is not None else None,
                            want=body.want, previous=body.previous, depth=body.depth, length=body.length,
                            aside=[a.model_dump() for a in body.aside]):
                        if "done" in ev:
                            ev["done"]["flow_id"] = f.id
                        f.keep = "where" not in ev
                        _note(shown, ev)
                        await out.put(_sse(ev))
                    f.out(shown, shown.pop("model", None))
        except Exception as exc:  # noqa: BLE001 - the phone falls back to its own model
            logger.exception("chat v2 failed: %s", exc)
            await out.put(_sse({"error": {"code": "failed", "message": "Saarthi's online assistant had a problem."}}))
        finally:
            await out.put(None)

    async def events():
        # A tool and the answer after it can take longer than the phone waits for a sign of life: a comment
        # line every few seconds keeps the stream (and any proxy) from treating it as stalled.
        out: asyncio.Queue = asyncio.Queue()
        task = asyncio.create_task(produce(out))
        try:
            while True:
                try:
                    item = await asyncio.wait_for(out.get(), timeout=10)
                except asyncio.TimeoutError:
                    yield ": working\n\n"
                    continue
                if item is None:
                    break
                yield item
            yield "data: [DONE]\n\n"
        finally:
            if not task.done():
                task.cancel()

    return StreamingResponse(events(), media_type="text/event-stream",
                             headers={"Cache-Control": "no-cache", "X-Accel-Buffering": "no"})


@router.get("/chat/{conversation_id}")
async def chat_history(conversation_id: str, user: Tourist = Depends(get_current_user),
                       s: AsyncSession = Depends(intel_db.get_session)):
    """A conversation's turns with their cards (for a phone that lost them)."""
    _ready()
    from ..intel.models import ChatTurn
    rows = (await s.execute(select(ChatTurn).where(ChatTurn.conversation_id == conversation_id,
                                                   ChatTurn.user_id == _uid(user))
                            .order_by(ChatTurn.id).limit(200))).scalars().all()
    return {"conversation_id": conversation_id,
            "turns": [{"role": r.role, "text": r.text, "blocks": r.blocks, "at": r.created_at.isoformat()
                       if r.created_at else None} for r in rows]}


@router.delete("/chat/{conversation_id}")
async def chat_forget(conversation_id: str, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """They deleted this chat on their phone: its messages and its summary go here too, so that no later chat comes back to it."""
    _ready()
    from ..intel.common import cache
    from ..intel.models import ChatTurn
    gone = (await s.execute(delete(ChatTurn).where(ChatTurn.conversation_id == conversation_id, ChatTurn.user_id == _uid(user)))).rowcount
    await s.commit()
    if gone:
        await cache.set_json(f"chat:gist:{conversation_id}", {}, 60)
    return {"deleted": gone or 0}


class BlockEvent(BaseModel):
    conversation_id: str = Field(..., max_length=64, pattern=r"^[A-Za-z0-9_-]+$")
    block_id: str = Field(..., max_length=80)
    summary: str = Field(..., min_length=2, max_length=500, description="what changed, in words")
    card: Optional[dict] = Field(None, description="a changed day plan as it stands now, to go on from")


@router.post("/chat/block-event")
async def chat_block_event(body: BlockEvent, user: Tourist = Depends(get_current_user),
                           s: AsyncSession = Depends(intel_db.get_session)):
    """A card was edited on the phone ("moved Albert Hall to 5 pm"); the next answer knows."""
    _ready()
    from ..intel.chat import day_plan
    from ..intel.models import ChatTurn
    if body.card is not None:
        if len(json.dumps(body.card)) > 60_000:
            raise HTTPException(413, "the card is too large")
        if (card := day_plan.clean(body.card)) is not None:
            turns = (await s.execute(select(ChatTurn).where(ChatTurn.conversation_id == body.conversation_id, ChatTurn.user_id == _uid(user),
                                                            ChatTurn.role == "assistant").order_by(ChatTurn.id.desc()).limit(30))).scalars()
            for turn in turns:
                if (kept := day_plan.with_card(turn.blocks, body.block_id, card)) is not None:
                    turn.blocks = kept
                    break
    s.add(ChatTurn(conversation_id=body.conversation_id, user_id=_uid(user), role="event",
                   text=re.sub(r"\s+", " ", body.summary).strip(), blocks=[{"id": body.block_id}]))
    await s.commit()
    return {"ok": True}


class MemoryIn(BaseModel):
    key: str = Field(..., max_length=40)
    value: str = Field(..., min_length=1, max_length=300)


@router.get("/me/memory")
async def memory_list(user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """What Saarthi remembers about the traveller (they told it in chat or here)."""
    _ready()
    from ..intel.chat import memory
    return {"items": await memory.items(s, _uid(user)), "keys": memory.KEYS}


@router.put("/me/memory")
async def memory_put(body: MemoryIn, user: Tourist = Depends(get_current_user),
                     s: AsyncSession = Depends(intel_db.get_session)):
    _ready()
    from ..intel.chat import memory
    item = await memory.put(s, _uid(user), body.key, body.value, source="user")
    if not item:
        raise HTTPException(422, "nothing to keep")
    return item


@router.delete("/me/memory")
async def memory_delete(key: Optional[str] = Query(None, max_length=40), user: Tourist = Depends(get_current_user),
                        s: AsyncSession = Depends(intel_db.get_session)):
    """Delete one item, or everything when no key is given; then also how the answers came about and the thumbs."""
    _ready()
    from ..intel.chat import memory
    if key is None:
        await trace.forget(_uid(user))
        await feedback.forget(_uid(user))
        from ..intel.me import likes
        await likes.forget(_uid(user))
    return {"deleted": await memory.forget(s, _uid(user), key)}


# -------------------------------------------------------------------------------------- authority reports

class AuthoritySignal(BaseModel):
    text: str = Field(..., min_length=8, max_length=2000, description="what is happening, as you would say it")
    category: Optional[str] = Field(None, description="one of the zone categories; guessed from the text if empty")
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    radius_m: Optional[float] = Field(None, ge=30, le=20000)
    city_id: Optional[int] = None
    hours: float = Field(6, ge=0.5, le=24 * 30, description="how long it lasts from now (or from starts_at)")
    starts_at: Optional[datetime] = None
    severity: float = Field(0.6, ge=0.1, le=1.0)


@router.post("/signals")
async def authority_signal(body: AuthoritySignal, authority: Authority = Depends(get_current_authority),
                           s: AsyncSession = Depends(intel_db.get_session)):
    """An authority reports something: with a point it becomes a zone at once; with only text the place is
    read from it like a news item (same model, same mapping), then the zone appears."""
    _ready()
    from ..intel.geo import shapes
    from ..intel.signals import events as ev_mod
    from ..intel.signals import extract, pipeline
    from geoalchemy2.shape import from_shape

    now = datetime.now(timezone.utc)
    cities = await active_cities(s, limit=200)
    city: Optional[City] = await s.get(City, body.city_id) if body.city_id else None
    if city is None and body.lat is not None and body.lng is not None:
        from ..intel.cities import km
        near = sorted(cities, key=lambda c: km(c.lat, c.lng, body.lat, body.lng))
        city = near[0] if near and km(near[0].lat, near[0].lng, body.lat, body.lng) < 40 else None
    if city is None and (body.lat is None or body.lng is None):
        raise HTTPException(422, "give a point (lat, lng) or the city_id the report is about")

    who = authority.eth_address
    ident = f"{who}:{now.timestamp():.0f}:{body.text[:60]}"
    raw_ids = await pipeline.store(s, [{
        "source": "authority", "source_key": pipeline.sources.skey("authority", ident), "title": body.text[:300],
        "text": body.text, "lang": "en", "outlet": f"{authority.role.value.title()} ({authority.region or 'India'})",
        "published_at": now, "city_id": city.id if city else None,
        "meta": {"authority": who, "role": authority.role.value}}], status="extracted")
    raw = await s.get(RawItem, raw_ids[0]) if raw_ids else None

    cat_key = body.category if body.category in CATEGORIES else None
    summary, advice, geom, place_text = body.text[:400], None, None, None
    if city is not None and (cat_key is None or body.lat is None):
        res = await extract.extract_batch(city, [raw]) if raw else {}
        got = res.get(raw.id) if raw else None
        x = got.events[0] if got and got.events else None
        if x is not None:
            cat_key = cat_key or (x.category if x.category in CATEGORIES else None)
            summary, advice = x.summary, x.advice
            place_text = pipeline._place_text(x.location)
            if body.lat is None:
                r = await pipeline._place(x.location, city, cat_key or "unrest", False)
                geom = r.geom if r else None
    cat_key = cat_key or "unrest"
    cat = CATEGORIES[cat_key]
    if body.lat is not None and body.lng is not None:
        geom = shapes.circle(body.lat, body.lng, body.radius_m or max(150.0, cat.spread_m * 2))
    if geom is None:
        raise HTTPException(422, "could not place this report on the map; add lat and lng")

    start = body.starts_at or now
    sig = Signal(raw_item_id=raw.id if raw else None, city_id=city.id if city else None, category=cat_key,
                 summary=summary, severity=body.severity, confidence=0.95, place_text=place_text,
                 place_kind="area", geom=from_shape(geom, srid=4326), geo_source="manual",
                 geo_precision_m=body.radius_m or 100, time_start=start,
                 time_end=start + timedelta(hours=body.hours), tourist_relevance=0.9,
                 recurrence={"planned": start > now}, extraction={"advice": advice, "authority": True})
    s.add(sig)
    await s.flush()
    ev = await ev_mod.attach(s, sig, geom, {"source": "authority", "outlet": raw.outlet if raw else "Authority",
                                            "url": None, "published_at": now.isoformat(), "kind": "authority"},
                             body.text[:200])
    ev.status = "confirmed"
    await s.flush()
    stats = await zone_mod.build_for_events(s, [ev], now)
    await s.commit()
    zone = (await s.execute(select(Zone).where(Zone.event_id == ev.id, Zone.deleted.is_(False)))).scalars().first()
    logger.info("authority %s.. reported %s in %s -> event %s %s", who[:8], cat_key,
                city.name if city else "region", ev.id, stats)
    return {"event_id": ev.id, "zone": zone_mod.zone_json(zone) if zone else None, "stats": stats}


class CloseEvent(BaseModel):
    status: Literal["over", "refuted"] = "over"
    note: Optional[str] = Field(None, max_length=500)


@router.post("/events/{event_id}/close")
async def close_event(event_id: int, body: CloseEvent, authority: Authority = Depends(get_current_authority),
                      s: AsyncSession = Depends(intel_db.get_session)):
    """An authority says it is over (or never happened): its zone disappears from phones at their next sync."""
    _ready()
    ev = await s.get(Event, event_id)
    if ev is None:
        raise HTTPException(404, "event not found")
    now = datetime.now(timezone.utc)
    ev.status = body.status
    ev.time_end = min(ev.time_end or now, now)
    ev.evidence = list(ev.evidence or []) + [{"at": now.isoformat(), "by": f"authority:{authority.eth_address}",
                                              "action": body.status, "note": body.note}]
    for z in (await s.execute(select(Zone).where(Zone.event_id == ev.id, Zone.deleted.is_(False)))).scalars():
        z.deleted, z.version, z.seq = True, z.version + 1, await zone_mod.next_seq(s)
    await s.commit()
    return {"event_id": ev.id, "status": ev.status}


# ------------------------------------------------------------------------------------------------- admin

async def _admin(authority: Authority = Depends(get_current_authority)) -> Authority:
    if authority.role != AuthorityRole.ADMIN:
        raise HTTPException(403, "admin only")
    return authority


# --------------------------------------------------------------------------------------------------- alerts v2

class WatchIn(BaseModel):
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    trip: list[TripStop] = Field(default_factory=list, max_length=12)
    quiet_from: Optional[str] = Field(None, pattern=r"^\d{1,2}:\d{2}$")
    quiet_to: Optional[str] = Field(None, pattern=r"^\d{1,2}:\d{2}$")
    brief: bool = True      # the morning brief push


@router.put("/alerts/watch")
async def alerts_watch(body: WatchIn, user: Tourist = Depends(get_current_user)):
    """Where alerts should look for this traveller: an approximate position (the phone rounds it to about 500 m)
    and the trip's next stops. Kept in memory for a day, never stored in a database."""
    from ..intel import alerts
    quiet = (body.quiet_from, body.quiet_to) if body.quiet_from and body.quiet_to else None
    return await alerts.put_watch(user.id, body.lat, body.lng, [t.model_dump() for t in body.trip], quiet,
                                  brief=body.brief)


@router.get("/now")
async def now_items(lat: Optional[float] = Query(None, ge=-90, le=90), lng: Optional[float] = Query(None, ge=-180, le=180),
                    user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session)):
    """What matters now, for Home: a zone near the traveller or on today's stops, the weather turning, and Plan B
    for today's places that are closed, rained on or in a zone. At most three short items, most important first."""
    _ready()
    if not await cache_mod.incr_window(f"intel:now:{user.id}", 3600) <= 120:
        raise HTTPException(429, "too many at once; try again later")
    from ..intel import now
    return await now.items(s, user.id, lat, lng)


@router.delete("/alerts/watch")
async def alerts_unwatch(user: Tourist = Depends(get_current_user)):
    from ..intel import alerts
    await alerts.drop_watch(user.id)
    return {"ok": True}


@router.get("/alerts/inbox")
async def alerts_inbox(limit: int = Query(30, ge=1, le=50), user: Tourist = Depends(get_current_user)):
    """What the alerts engine told this traveller lately (pushed or kept for the app), newest first."""
    from ..intel import alerts
    return {"items": await alerts.inbox(user.id, limit)}


class AlertFeedback(BaseModel):
    zone_id: int
    kind: Literal["useful", "not_relevant", "wrong"]


@router.post("/alerts/feedback")
async def alerts_feedback(body: AlertFeedback, user: Tourist = Depends(get_current_user),
                          s: AsyncSession = Depends(intel_db.get_session), app: Optional[str] = Depends(app_version)):
    """Useful, Not relevant (fewer alerts like it) or Wrong (Saarthi checks the event again). Newer apps send a thumb (/feedback)."""
    reason = {"useful": None, "not_relevant": "not_for_me", "wrong": "not_true"}[body.kind]
    return await _thumb(s, user, feedback.Said(id=f"zone-{body.zone_id}", place="zone", up=body.kind == "useful", reason=reason,
                                               about=str(body.zone_id)), app)


class ThumbIn(BaseModel):
    """One thumb. The phone makes the id: the same thumb with a reason, or turned round, changes what was said."""
    id: str = Field(..., min_length=4, max_length=48, pattern=r"^[A-Za-z0-9_.:-]+$")
    place: str = Field(..., pattern=r"^[a-z_]{2,16}$")
    up: bool
    reason: Optional[str] = Field(None, pattern=r"^[a-z_]{2,40}$")
    text: Optional[str] = Field(None, max_length=600)
    about: Optional[str] = Field(None, max_length=80)
    flow_id: Optional[str] = Field(None, max_length=24)
    shown: Optional[dict[str, Any]] = None

    @field_validator("shown")
    @classmethod
    def _not_too_much(cls, v):
        if v is not None and len(json.dumps(v, default=str)) > 20_000:
            raise ValueError("shown is too long")
        return v


async def _thumb(s: AsyncSession, user: Tourist, said: feedback.Said, app: Optional[str]) -> dict:
    _ready()
    if not await cache_mod.incr_window(f"intel:fb:{user.id}", 3600) <= 120:
        raise HTTPException(429, "too many at once; try again later")
    try:
        out = await feedback.give(s, user.id, said, app)
    except feedback.NotYours:
        raise HTTPException(404, "no such answer of yours")
    from ..intel.me import likes
    likes.behind(likes.thumb(user.id, said.place, said.up, said.reason, said.about, said.shown))
    return out


@router.post("/feedback")
async def thumb(body: ThumbIn, user: Tourist = Depends(get_current_user), s: AsyncSession = Depends(intel_db.get_session),
                app: Optional[str] = Depends(app_version)):
    """A thumb up or down under anything smart. How the answer came about goes along with it and is kept for a year."""
    return await _thumb(s, user, feedback.Said(**body.model_dump()), app)


@router.get("/verification")
async def verification_queue(limit: int = Query(40, ge=1, le=200), _: Authority = Depends(get_current_authority),
                             s: AsyncSession = Depends(intel_db.get_session)):
    """Events Saarthi is still checking, most important first, with what the research agent found so far."""
    _ready()
    from .. import desk
    from ..intel.signals import investigate as inv
    now = datetime.now(timezone.utc)
    rows = (await s.execute(select(Event).where(Event.status == "checking", Event.time_end > now)
                            .order_by(Event.severity.desc()).limit(300))).scalars().all()
    rows = sorted(rows, key=inv.priority, reverse=True)[:limit]
    cids = {ev.city_id for ev in rows if ev.city_id}
    names = dict((await s.execute(select(City.id, City.name).where(City.id.in_(cids)))).all()) if cids else {}
    out = []
    for ev in rows:
        nxt = inv.next_check(ev, now)
        out.append({"id": ev.id, "city_id": ev.city_id, "city": names.get(ev.city_id), "category": ev.category,
                    "title": ev.title, "summary": ev.summary,
                    "place": ev.place_text, "severity": ev.severity, "confidence": ev.confidence,
                    "n_sources": ev.n_sources, "sources": (ev.sources or [])[-5:],
                    "starts": ev.time_start.isoformat() if ev.time_start else None,
                    "ends": ev.time_end.isoformat() if ev.time_end else None,
                    "check": inv.last_check(ev), "next_check": nxt.isoformat() if nxt else None,
                    "needs_person": desk.needs_person(ev)})
    out.sort(key=lambda e: not e["needs_person"])
    return {"events": out}


@router.post("/events/{event_id}/confirm")
async def confirm_event(event_id: int, body: CloseEvent, authority: Authority = Depends(get_current_authority),
                        s: AsyncSession = Depends(intel_db.get_session)):
    """An authority confirms an event: its zone loses the "checking" mark at the phones' next sync."""
    _ready()
    ev = await s.get(Event, event_id)
    if ev is None:
        raise HTTPException(404, "event not found")
    now = datetime.now(timezone.utc)
    ev.status = "confirmed"
    ev.confidence = max(ev.confidence, 0.95)
    ev.evidence = list(ev.evidence or []) + [{"at": now.isoformat(), "by": f"authority:{authority.eth_address}",
                                              "action": "confirmed", "note": body.note}]
    stats = await zone_mod.build_for_events(s, [ev], now)
    await s.commit()
    return {"event_id": ev.id, "status": ev.status, "zones": stats}


@router.post("/events/{event_id}/investigate")
async def investigate_event(event_id: int, _: Authority = Depends(get_current_authority),
                            s: AsyncSession = Depends(intel_db.get_session)):
    """Asks the research agent to check an event now (runs in the background)."""
    _ready()
    if await s.get(Event, event_id) is None:
        raise HTTPException(404, "event not found")
    from server.tasks.intel_tasks import investigate_one
    investigate_one.apply_async(args=[event_id], queue="intel")
    return {"event_id": event_id, "queued": True}


@router.get("/admin/llm-usage")
async def llm_usage(day: Optional[str] = None, _: Authority = Depends(_admin)):
    from ..intel.llm.quota import usage_report
    return await usage_report(day)


@router.get("/admin/llm-models")
async def llm_models(_: Authority = Depends(_admin)):
    """Which real model ids our model names map to (refreshed from the API every 12 hours)."""
    from ..intel.llm import catalog
    from ..intel.llm.run import api_key
    if api_key():
        await catalog.refresh(api_key())
    return catalog.snapshot()


@router.post("/admin/kb")
async def admin_kb(city_id: int, stages: Optional[str] = Query(None, description="comma list to force: skeleton,"
                                                                               "text,discover,videos,guide"),
                   _: Authority = Depends(_admin)):
    """Queue a knowledge base step for a city now (forcing stages that are not due)."""
    from server.tasks import intel_tasks as t
    force = [x.strip() for x in (stages or "").split(",") if x.strip()]
    res = t.kb_city.apply_async(args=[city_id, force], queue="intel")
    return {"queued": city_id, "force": force, "task_id": res.id}


@router.post("/admin/refresh")
async def admin_refresh(what: Literal["news", "official", "zones", "city"] = "zones", city_id: Optional[int] = None,
                        _: Authority = Depends(_admin)):
    """Queue a refresh now instead of waiting for the schedule."""
    from server.tasks import intel_tasks as t
    task = {"news": t.poll_news, "official": t.poll_official, "zones": t.rebuild_zones}.get(what)
    if what == "city":
        if not city_id:
            raise HTTPException(422, "city_id is required")
        res = t.refresh_city.apply_async(args=[city_id], queue="intel")
    else:
        res = task.apply_async(queue="intel")
    return {"queued": what, "task_id": res.id}
