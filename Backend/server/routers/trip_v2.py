"""Trips v2 (plan section 16, feature 1): the trip as travel legs, stays and visits, imported from what the
traveller shares, edited by hand or by Saarthi, always with a preview before it is kept.

The plan is stored in the traveller's encrypted profile (itinerary.plan) next to the stop list that older app
versions and older features read (itinerary.destinations); that list is drawn from the plan on every save, and
changes made to it the old way are taken back into the plan when it is read.
"""
from __future__ import annotations

import asyncio
import logging
import time
from datetime import date, datetime, timezone
from typing import Literal, Optional

from fastapi import APIRouter, Depends, File, Form, HTTPException, Query, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from server.db import Tourist
from server.routers.auth import get_current_user

from ..async_db import AsyncSessionLocal, get_async_db
from ..intel import db as intel_db
from ..intel.common import cache
from ..intel.me import likes
from ..intel.me.keep import wall
from ..intel.rail import options as rail_options
from ..intel.rail import status as rail_status
from ..intel.rail import ticket
from ..intel.trips import advice, extract, marks, money, places, split, store, towns
from ..intel.trips import roads as roads_mod
from ..intel.trips import plan as plan_mod
from ..intel.trips.plan import Plan, Spot

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/v2/trip", tags=["Trips v2"])
trips = APIRouter(prefix="/v2/trips", tags=["Trips v2"])


# ------------------------------------------------------------------------------------------- the stored plan

async def load(user: Tourist) -> tuple[Plan, dict, bytes, bytes]:
    from .itinerary import get_and_decrypt_profile

    profile, dek, master = await get_and_decrypt_profile(user)
    itin = profile.get("itinerary") if isinstance(profile.get("itinerary"), dict) else {}
    plan = plan_mod.absorb(plan_mod.load(itin.get("plan")), itin.get("destinations") or [])
    return plan, profile, dek, master


async def save(user: Tourist, db: AsyncSession, profile: dict, dek: bytes, master: bytes, plan: Plan, *, same_rev: bool = False,
               chosen: bool = True) -> Plan:
    """[same_rev]: only marks changed. They are kept whatever a phone sends, so an edit begun before them still fits.
    [chosen]: what is new on it or gone from it says what they like (a trip that is put away or taken back does not)."""
    from .itinerary import update_and_encrypt_profile

    itin = profile.get("itinerary") if isinstance(profile.get("itinerary"), dict) else {}
    plan = split.label(plan_mod.tidy(plan), wall(datetime.now(timezone.utc)))
    old = plan_mod.load(itin.get("plan")) or Plan()
    plan.rev = old.rev + (0 if same_rev else 1)
    plan.updated_at = datetime.now(timezone.utc).isoformat(timespec="seconds")
    itin["plan"] = plan_mod.dump(plan)
    itin["destinations"] = plan_mod.stops_from(plan, itin.get("destinations") or [])
    itin.pop("follow", None)                     # the trip is the traveller's own again
    profile["itinerary"] = itin
    await update_and_encrypt_profile(user, profile, dek, master, db)
    if (moved := money.moves(old, plan)) and intel_db.FEATURES.get("postgis"):
        from .intel_v2 import _uid
        try:
            async with intel_db.session() as s:
                await money.move(s, _uid(user), moved)
        except Exception as exc:  # noqa: BLE001 - the plan is kept; the money stays where it was
            logger.warning("trips: money not moved: %s", type(exc).__name__)
    if chosen and intel_db.FEATURES.get("postgis"):
        likes.behind(likes.planned(user.id, old, plan))
    return plan


async def load_for(uid: str) -> Optional[Plan]:
    """The plan of [uid] outside a request (Saarthi's chat tools)."""
    async with AsyncSessionLocal() as db:
        user = (await db.execute(select(Tourist).where(Tourist.id == uid))).scalars().first()
        if user is None:
            return None
        plan, *_ = await load(user)
        return plan


async def change_for(uid: str, change, *, same_rev: bool = False, chosen: bool = True) -> Optional[Plan]:
    """Loads [uid]'s plan, applies [change] (a function of the plan that returns it changed, or None to leave it)
    and keeps the result, outside a request (Saarthi's decisions). None when nothing was kept."""
    async with AsyncSessionLocal() as db:
        user = (await db.execute(select(Tourist).where(Tourist.id == uid))).scalars().first()
        if user is None:
            return None
        plan, profile, dek, master = await load(user)
        new = change(plan.model_copy(deep=True))
        if new is None:
            return None
        return await save(user, db, profile, dek, master, new, same_rev=same_rev, chosen=chosen)


def _tips_soon(plan: Plan, uid: Optional[str]) -> None:
    """Works out the guide tips after the answer, so the next read has them."""
    async def go() -> None:
        try:
            async with intel_db.session() as s:
                found = await advice.checks(s, plan)
                await advice.make_tips(s, plan, found, uid)
        except Exception as exc:  # noqa: BLE001
            logger.info("trip tips later: %s", exc)
    if intel_db.FEATURES.get("postgis"):
        task = asyncio.create_task(go())
        _LATER.add(task)
        task.add_done_callback(_LATER.discard)


_LATER: set[asyncio.Task] = set()


async def _view(plan: Plan, user: Optional[Tourist] = None) -> dict:
    """[user]: whose it is, for what the trips cost. A proposal has none of that."""
    now = wall(datetime.now(timezone.utc))
    out = {"plan": plan_mod.dump(plan), "summary": plan_mod.summary(plan), "suggestions": [],
           "tips_pending": False, "rail": ticket.on(plan, now), "trips": [split.line(t, now) for t in split.split(plan, now)]}
    if not plan.items or not intel_db.FEATURES.get("postgis"):
        return out
    if user is not None:
        from .intel_v2 import _uid
        try:
            async with intel_db.session() as s:
                out["money"] = {t: p.wire() for t, p in (await money.of(s, _uid(user), [t["id"] for t in out["trips"]])).items()}
        except Exception as exc:  # noqa: BLE001 - without it the phone keeps what it has
            logger.warning("trip money: %s", type(exc).__name__)
    try:
        async with intel_db.session() as s:
            found = await advice.checks(s, plan)
        from .intel_v2 import _uid
        uid = _uid(user) if user is not None else None
        tips, all_there = await advice.ready_tips(plan, uid)
        if not all_there:
            _tips_soon(plan, uid)
        out["suggestions"] = found + tips
        out["tips_pending"] = not all_there
    except Exception as exc:  # noqa: BLE001 - the plan shows without its suggestions
        logger.info("trip advice: %s", exc)
    return out


async def _place_missing(plan: Plan) -> list[str]:
    todo = [it for it in plan.items if any(sp is not None and sp.lat is None for sp in (it.origin, it.to, it.place))]
    if not todo or not intel_db.FEATURES.get("postgis"):
        return []
    async with intel_db.session() as s:
        return await places.resolve_plan(s, todo)


async def _limit(uid: str, what: str, per_hour: int) -> None:
    if not await cache.incr_window(f"intel:trip:{what}:{uid}", 3600) <= per_hour:
        raise HTTPException(429, "too many at once; try again later")


# ----------------------------------------------------------------------------------------------- endpoints

@router.get("")
async def get_trip(trips: bool = Query(False, description="the app can show trips that are over, so they may leave the plan"),
                   user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """The plan with its summary and suggestions (guide tips arrive on a later read when not ready yet)."""
    plan, profile, dek, master = await load(user)
    if trips:
        plan = await _put_away(user, db, plan, profile, dek, master)
    return await _view(plan, user)


async def _put_away(user: Tourist, db: AsyncSession, plan: Plan, profile: dict, dek: bytes, master: bytes) -> Plan:
    """Trips that are over leave the plan and stay readable. The trip of a groupmate that is followed is only written down: it goes from
    here when it goes from theirs."""
    from .intel_v2 import _uid
    now = datetime.now(timezone.utc)
    done = split.over(plan, wall(now)) if intel_db.FEATURES.get("postgis") else []
    if not done:
        return plan
    follows = bool((profile.get("itinerary") or {}).get("follow"))
    try:
        async with intel_db.session() as s:
            have = {t.id for t in await store.all_of(s, _uid(user))} if follows else set()
            await store.put(s, _uid(user), [t for t in done if t.id not in have], now)
    except Exception as exc:  # noqa: BLE001 - it stays on the plan until the next time
        logger.warning("trips: not put away: %s", type(exc).__name__)
        return plan
    if follows:
        return plan
    gone = {it.id for t in done for it in t.items}
    plan.items = [it for it in plan.items if it.id not in gone]
    return await save(user, db, profile, dek, master, plan)


class SaveIn(BaseModel):
    rev: int = Field(..., ge=0, description="the rev the edit started from")
    plan: Plan
    force: bool = False


@router.put("")
async def put_trip(body: SaveIn, user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    """Keeps an edited plan (after the preview). 409 when the plan changed meanwhile, unless force."""
    await _limit(user.id, "save", 240)
    current, profile, dek, master = await load(user)
    if body.rev != current.rev and not body.force:
        raise HTTPException(409, "The trip changed on another device or in chat. Look at it again.")
    took = [time.monotonic()]
    new = marks.carry(current, plan_mod.tidy(body.plan))
    missing = await _place_missing(new)
    took.append(time.monotonic())
    towns.settle(current, new)
    saved = await save(user, db, profile, dek, master, new)
    took.append(time.monotonic())
    out = {**await _view(saved, user), "missing": missing}
    took.append(time.monotonic())
    logger.info("trip kept: %d things, places %d ms, saving %d ms, checks %d ms", len(new.items), *(round((b - a) * 1000) for a, b in zip(took, took[1:])))
    return out


class PreviewIn(BaseModel):
    plan: Plan


@router.post("/preview")
async def preview(body: PreviewIn, user: Tourist = Depends(get_current_user)):
    """What keeping [plan] would change, item by item, and the suggestions it would get."""
    await _limit(user.id, "preview", 300)
    current, *_ = await load(user)
    new = marks.carry(current, plan_mod.tidy(body.plan))
    missing = await _place_missing(new)
    towns.settle(current, new)
    view = await _view(new)
    return {**view, "base_rev": current.rev, "changes": plan_mod.diff(current, new), "missing": missing}


class MarkIn(BaseModel):
    state: Literal["open", "done", "skipped", "missed"]
    start: Optional[str] = Field(None, max_length=32, description="when it really was, on the clock in India")
    end: Optional[str] = Field(None, max_length=32)
    by: Optional[Literal["you", "saarthi"]] = Field("you", description="Undo sends what it was: saarthi for its own mark, null for none at all")
    at: Optional[datetime] = Field(None, description="when they tapped, with a time zone: a phone without internet sends it later")


@router.post("/items/{item}/state")
async def mark_item(item: str, body: MarkIn, user: Tourist = Depends(get_current_user)):
    """Marks one thing as done, skipped or missed, or open again. The trip after it."""
    from .me_v2 import heard
    await _limit(user.id, "mark", 300)
    state = None if body.state == "open" else body.state
    plan = await change_for(user.id, marks.mark(item, state, start=body.start, end=body.end, by=body.by), same_rev=True)
    if plan is None:
        plan, *_ = await load(user)
        if all(it.id != item for it in plan.items):
            raise HTTPException(404, "This is no longer on your trip")
    if state != "missed":
        await heard(user, state or "later", item, body.at)
    return await _view(plan, user)


class RailIn(BaseModel):
    item: Optional[str] = Field(None, max_length=64)
    text: Optional[str] = Field(None, max_length=4000, description="the reply of 139 or a copied page; without it the ticket is looked up")
    pnr: Optional[str] = Field(None, pattern=r"^\d{10}$", description="kept with the ticket first")


@router.get("/photo-ideas")
async def photo_ideas(item: Optional[str] = Query(None, max_length=64), day: Optional[date] = None, user: Tourist = Depends(get_current_user)):
    """What to photograph at a stop ([item]) or at all of a [day]: {"stops": [{"item", "name", "ideas", ...}], "alone"},
    for the hour of the plan."""
    from ..intel import photo_stops
    await _limit(user.id, "photo", 120)
    if (item is None) == (day is None):
        raise HTTPException(422, "One stop or one day")
    plan, *_ = await load(user)
    items = [it for it in plan.items if (it.id == item if item else (it.start or "")[:10] == day.isoformat()) and it.state not in ("skipped", "missed")][:12]
    if item and not items:
        raise HTTPException(404, "This is no longer on your trip")
    today = wall(datetime.now(timezone.utc)).date()
    if not intel_db.FEATURES.get("postgis"):
        return await photo_stops.of_items(None, items, user.id, today)
    async with intel_db.session() as s:
        return await photo_stops.of_items(s, items, user.id, today)


@router.get("/rail/{item}")
async def rail(item: str, user: Tourist = Depends(get_current_user)):
    """{"can_ask": whether the ticket can be looked up, "options": what still works today when it does not confirm}."""
    plan, *_ = await load(user)
    it = ticket.find(plan, item)
    if it is None:
        raise HTTPException(404, "This ticket is no longer on your trip")
    now = wall(datetime.now(timezone.utc))
    return {"can_ask": rail_status.can_ask(), "options": [o.model_dump(exclude_none=True) for o in rail_options.works_now(it, now)] if ticket.soon(it, now) else []}


@router.post("/rail/check")
async def rail_check(body: RailIn, user: Tourist = Depends(get_current_user)):
    """What became of a ticket, put on the plan. {"state": confirmed|rac|waitlist|partly|cancelled, "seats", "chart", "trip"}.
    With only a [pnr], and nothing to look it up with, it is kept and "state" is null."""
    await _limit(user.id, "rail", 30)
    plan, *_ = await load(user)
    it = ticket.find(plan, body.item, body.text)
    if it is None:
        raise HTTPException(404, "This ticket is not on your trip")
    if body.text:
        said, own = rail_status.pnr_in(body.text), rail_status.pnr_in(it.ref)
        if said and own and said != own:
            raise HTTPException(409, "That message is about another ticket")
        if (got := rail_status.read_reply(body.text)) is None:
            raise HTTPException(422, "That does not say what became of the ticket. Copy the whole message")
    else:
        if body.pnr and (kept := await change_for(user.id, ticket.number(it.id, body.pnr))) is not None and not rail_status.can_ask():
            return {"item": it.id, "state": None, "seats": None, "chart": None, "trip": await _view(kept, user)}
        if (pnr := body.pnr or rail_status.pnr_in(it.ref)) is None:
            raise HTTPException(422, "Add the PNR to this ticket first")
        try:
            got = await rail_status.ask(user.id, pnr)
        except rail_status.Busy as exc:
            raise HTTPException(503, str(exc))
    new = await change_for(user.id, ticket.put(it.id, got))
    if new is None:
        raise HTTPException(404, "This ticket is no longer on your trip")
    return {"item": it.id, "state": got.state, "seats": got.seats(), "chart": got.chart, "trip": await _view(new, user)}


class ResolveIn(BaseModel):
    name: str = Field(..., min_length=2, max_length=160)
    city: Optional[str] = Field(None, max_length=80)
    code: Optional[str] = Field(None, max_length=12)
    role: Literal["station", "airport", "bus", "city", "stay", "visit"] = "visit"


@router.post("/resolve")
async def resolve(body: ResolveIn, user: Tourist = Depends(get_current_user)):
    """A typed name ("Coimbatore Jn", "CBE", "Hotel Lakeview, Ooty") as a place on the map, or 404."""
    await _limit(user.id, "resolve", 120)
    if not intel_db.FEATURES.get("postgis"):
        raise HTTPException(503, "The trip planner is not available right now. Try again in a while.")
    async with intel_db.session() as s:
        sp = await places.resolve(s, Spot(name=body.name, city=body.city, code=body.code), body.role)
    if sp.lat is None:
        raise HTTPException(404, "Could not find that place. Pick it on the map instead.")
    return {"spot": sp.model_dump(mode="json", exclude_none=True)}


async def _inputs(text: Optional[str], files: list[UploadFile]) -> list[extract.Input]:
    """What the traveller shared (text, links, files) as the inputs the reader takes."""
    inputs: list[extract.Input] = []
    total = 0
    if text and text.strip():
        from ..intel.trips import links
        expanded, videos = await links.expand(text.strip()[:60000])
        inputs.append(extract.Input(kind="text", text=expanded))
        for v in videos:
            inputs.append(extract.Input(kind="video", text=v["url"], name=(v.get("title") or "YouTube")[:80]))
    for f in files[: extract.MAX_INPUTS]:
        data = await f.read()
        if not data:
            continue
        if len(data) > extract.MAX_FILE:
            raise HTTPException(413, f"{f.filename or 'A file'} is larger than 8 MB")
        total += len(data)
        if total > extract.MAX_TOTAL:
            raise HTTPException(413, "These files are larger than 18 MB together; send fewer at a time")
        mime = (f.content_type or "").lower()
        name = (f.filename or "")[:80]
        low = name.lower()
        if mime in extract.PDF or low.endswith(".pdf"):
            inputs.append(extract.Input(kind="pdf", data=data, mime="application/pdf", name=name))
        elif mime in extract.IMAGE or low.endswith((".jpg", ".jpeg", ".png", ".webp", ".heic", ".heif")):
            inputs.append(extract.Input(kind="image", data=data, mime=mime if mime in extract.IMAGE else "image/jpeg",
                                        name=name))
        elif mime in extract.AUDIO or low.endswith((".wav", ".m4a", ".mp3", ".aac", ".ogg", ".flac", ".webm")):
            audio_mime = {"audio/x-wav": "audio/wav", "audio/mp4": "audio/aac", "audio/m4a": "audio/aac",
                          "audio/x-m4a": "audio/aac", "audio/mpeg": "audio/mp3"}.get(mime, mime)
            if audio_mime not in extract.AUDIO:
                audio_mime = "audio/wav" if low.endswith(".wav") else "audio/aac"
            inputs.append(extract.Input(kind="audio", data=data, mime=audio_mime, name=name))
        elif mime.startswith("text/") or low.endswith((".txt", ".ics", ".eml")):
            inputs.append(extract.Input(kind="text", text=data.decode("utf-8", "replace")[:60000], name=name))
        else:
            raise HTTPException(415, f"{name or 'This file'} is not a PDF, an image, a voice note or text")
    return inputs


async def _here(plan: Plan, lat: Optional[float], lng: Optional[float]) -> Optional[dict]:
    """Where the traveller is, named: a stay in the plan within 300 m, else the street or area the phone is at."""
    if lat is None or lng is None or not (-90 <= lat <= 90 and -180 <= lng <= 180):
        return None
    from ..intel.geo import osm
    label, city = None, None
    for it in plan.items:
        sp = it.place
        if it.kind == "stay" and sp and sp.lat is not None and sp.lng is not None:
            if abs(sp.lat - lat) < 0.003 and abs(sp.lng - lng) < 0.003:
                label, city = sp.name, sp.city
                break
    if not label:
        try:
            found = await asyncio.wait_for(osm.reverse(lat, lng, zoom=17), 6)
        except Exception as exc:  # noqa: BLE001 - the coordinates alone still say where
            logger.info("here: reverse failed: %r", exc)
            found = None
        if found:
            label = found.get("name") or (found.get("display") or "").split(",")[0] or None
            city = found.get("city") or found.get("district")
    return {"lat": lat, "lng": lng, "city": city, "label": label or "my current location"}


@router.post("/roads")
async def roads(body: roads_mod.RoadsIn, user: Tourist = Depends(get_current_user)):
    """The way along the roads between places (see intel/trips/roads.py)."""
    await _limit(user.id, "roads", 600)
    return {"legs": await roads_mod.legs(body.legs)}


@router.post("/import")
async def start_import(user: Tourist = Depends(get_current_user),
                       files: list[UploadFile] = File(default=[]), text: Optional[str] = Form(None),
                       lat: Optional[float] = Form(None), lng: Optional[float] = Form(None)):
    """Reads tickets, bookings, itinerary photos, notes and voice notes together, in as many parts as it takes.
    [lat]/[lng] (where the phone is) let "from here" and "where I am staying" mean something. Returns a job to
    poll."""
    await _limit(user.id, "import", 20)
    if not intel_db.FEATURES.get("postgis"):
        raise HTTPException(503, "The trip planner is not available right now. Try again in a while.")
    inputs = await _inputs(text, files)
    if not inputs:
        raise HTTPException(422, "Add a ticket, a photo, a voice note or some text first")
    plan, *_ = await load(user)
    here = await _here(plan, lat, lng)
    job = await extract.start(user.id, inputs, plan, here)
    return {"job": job, "inputs": len(inputs)}


@router.post("/import/{job}/answer")
async def answer_import(job: str, user: Tourist = Depends(get_current_user),
                        answers: str = Form("{}"), text: Optional[str] = Form(None),
                        files: list[UploadFile] = File(default=[]),
                        lat: Optional[float] = Form(None), lng: Optional[float] = Form(None)):
    """The traveller's answers to a finished import's questions (by question id), with anything more they add as
    text, a photo or a voice note. Reads them against that import's draft and returns a new job to poll."""
    import json
    await _limit(user.id, "import", 20)
    prior = await extract.job_get(job, user.id)
    if prior is None or prior.get("status") != "done":
        raise HTTPException(404, "That import is over or was not found; start it again")
    try:
        given = json.loads(answers or "{}")
        if not isinstance(given, dict):
            raise ValueError
    except ValueError:
        raise HTTPException(422, "answers must be a JSON object of question id to answer") from None
    asked = {q.get("id"): q for q in (prior.get("result") or {}).get("questions", [])}
    lines = []
    for qid, a in given.items():
        q = asked.get(qid)
        if q and isinstance(a, str) and a.strip():
            lines.append(f"Question: {q.get('text')}\nAnswer: {a.strip()[:1500]}")
    if text and text.strip():
        lines.append(f"The traveller adds: {text.strip()[:6000]}")
    inputs = await _inputs("\n\n".join(lines) if lines else None, files)
    if not inputs:
        raise HTTPException(422, "Answer a question or add something first")
    plan, *_ = await load(user)
    here = await _here(plan, lat, lng)
    new_job = await extract.start(user.id, inputs, plan, here, prior=prior)
    return {"job": new_job, "inputs": len(inputs)}


@router.get("/import/latest")
async def import_latest(user: Tourist = Depends(get_current_user)):
    """The traveller's most recent import (running or finished), for a phone that lost track of it."""
    job, j = await extract.latest(user.id) or (None, {})
    return {"job": job, **{k: v for k, v in j.items() if k not in ("uid", "items", "asked")}}


@router.get("/import/{job}")
async def import_status(job: str, user: Tourist = Depends(get_current_user)):
    """One import's progress (`step`: reading, placing, checking) or its result. Polling marks it as watched, so the
    phone is not also notified while the traveller is looking at it."""
    from ..intel.common import jobs
    j = await extract.job_get(job, user.id)
    if j is None:
        raise HTTPException(404, "That import is over or was not found; start it again")
    if j.get("status") == "running":
        await jobs.watched("trip_import", job)
    return {k: v for k, v in j.items() if k not in ("uid", "items", "asked")}


# ------------------------------------------------------------------------------------------- several trips

def _known(got):
    if not got:
        raise HTTPException(404, "This trip is no longer here")
    return got


@trips.get("")
async def list_trips(user: Tourist = Depends(get_current_user)):
    """Every trip: what is on and what is to come, then those that are over, the newest first. "money": what each cost."""
    from .intel_v2 import _uid
    plan, *_ = await load(user)
    now, closed, cost = wall(datetime.now(timezone.utc)), [], {}
    if intel_db.FEATURES.get("postgis"):
        async with intel_db.session() as s:
            closed = await store.all_of(s, _uid(user))
            cost = await money.of(s, _uid(user))
    ids = {t.id for t in closed}
    return {"trips": [split.line(t, now) for t in split.split(plan, now) if t.id not in ids] + store.lines(closed, now),
            "money": {t: p.wire() for t, p in cost.items()}}


@trips.get("/{trip}")
async def closed_trip(trip: str, user: Tourist = Depends(get_current_user)):
    """A trip that is over, to look at."""
    from .intel_v2 import _uid
    async with intel_db.session() as s:
        t = _known(await store.get(s, _uid(user), trip))
        cost = await money.of(s, _uid(user), [trip])
    plan = Plan(title=t.title, items=t.items)
    return {"plan": plan_mod.dump(plan), "summary": plan_mod.summary(plan), "suggestions": [], "rail": {},
            "trips": store.lines([t], wall(datetime.now(timezone.utc))), "money": {t: p.wire() for t, p in cost.items()}}


class NameIn(BaseModel):
    title: Optional[str] = Field(None, max_length=60, description="empty: named after its towns again")


@trips.put("/{trip}")
async def name_trip(trip: str, body: NameIn, user: Tourist = Depends(get_current_user)):
    """Gives a trip a name."""
    from .intel_v2 import _uid
    await _limit(user.id, "save", 240)
    title = " ".join((body.title or "").split()) or None

    def name(plan: Plan) -> Optional[Plan]:
        if all(t.id != trip for t in split.split(plan, wall(datetime.now(timezone.utc)))):
            return None
        split.label(plan, wall(datetime.now(timezone.utc)))
        plan.names = {k: v for k, v in {**plan.names, trip: title}.items() if v}
        return plan
    if (kept := await change_for(user.id, name, same_rev=True)) is not None:
        return await _view(kept, user)
    async with intel_db.session() as s:
        _known(await store.name(s, _uid(user), trip, title, datetime.now(timezone.utc)))
    return await _view((await load(user))[0], user)


@trips.post("/{trip}/close")
async def close_trip(trip: str, user: Tourist = Depends(get_current_user)):
    """They say it is over: it leaves the plan at once, whatever was still to come on it."""
    from .intel_v2 import _uid
    await _limit(user.id, "save", 240)
    plan, *_ = await load(user)
    now = datetime.now(timezone.utc)
    t = split.whole(_known(next((t for t in split.split(plan, wall(now)) if t.id == trip), None)))
    async with intel_db.session() as s:
        await store.put(s, _uid(user), [t], now)
    gone = {it.id for it in t.items}

    def leave(p: Plan) -> Plan:
        p.items = [it for it in p.items if it.id not in gone]
        return p
    return await _view(await change_for(user.id, leave, chosen=False) or plan, user)


@trips.post("/{trip}/open")
async def open_trip(trip: str, user: Tourist = Depends(get_current_user)):
    """Undo: a trip that was put away is on the plan again."""
    from .intel_v2 import _uid
    await _limit(user.id, "save", 240)
    async with intel_db.session() as s:
        t = _known(await store.get(s, _uid(user), trip))

    def back(p: Plan) -> Plan:
        have = {it.id for it in p.items}
        p.items += [it.model_copy(update={"trip": trip}) for it in t.items if it.id not in have]
        p.names = {**p.names, **({trip: t.title} if t.title else {})}
        return p
    plan = _known(await change_for(user.id, back, chosen=False))
    async with intel_db.session() as s:
        await store.drop(s, _uid(user), trip)
    return await _view(plan, user)


@trips.delete("/{trip}")
async def delete_trip(trip: str, user: Tourist = Depends(get_current_user)):
    """A trip that is over goes for good."""
    from .intel_v2 import _uid
    async with intel_db.session() as s:
        _known(await store.drop(s, _uid(user), trip))
        await money.drop(s, _uid(user), trip)
    return {"gone": trip}


class MoneyIn(BaseModel):
    changes: list[money.Change] = Field(..., min_length=1, max_length=200)


@trips.post("/{trip}/money")
async def change_money(trip: str, body: MoneyIn, user: Tourist = Depends(get_current_user)):
    """What a trip costs: something bought, paid back or taken away, the budget, the people. Each change may be sent again. The purse
    after them."""
    from .intel_v2 import _uid
    await _limit(user.id, "money", 600)
    plan, *_ = await load(user)
    on = next((t for t in split.split(plan, wall(datetime.now(timezone.utc))) if t.id == trip), None)
    async with intel_db.session() as s:
        if on is None:
            _known(await store.get(s, _uid(user), trip))
        elif any(it.trip != trip for it in on.items):                    # its number is only worked out so far: write it down
            await change_for(user.id, lambda p: p, same_rev=True)
        return (await money.change(s, _uid(user), trip, body.changes)).wire()
