"""The developer section of the app (`/v2/dev`). For everybody but the accounts in the setting DEV_ACCOUNTS there is nothing
here: 404. The app asks `/v2/me/flags` whether to show it."""
from __future__ import annotations

import asyncio
import logging
import time
from datetime import datetime, timedelta, timezone
from typing import Literal, Optional

from fastapi import APIRouter, Depends, HTTPException, Query
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from .. import pulse, switches
from ..db import Tourist
from ..dev_access import allowed, require_dev
from ..intel import clock, db as intel_db, review, trace
from ..intel.kb import backstage
from ..intel.kb.topics import GUIDE_SECTIONS
from ..intel.me import kinds
from ..intel.models import City
from ..intel.signals import ledger
from .auth import get_current_user

router = APIRouter(prefix="/v2/dev", tags=["developer"], dependencies=[Depends(require_dev)])
me = APIRouter(prefix="/v2/me", tags=["me"])
logger = logging.getLogger(__name__)

State = Literal["open", "fixed", "test", "aside"]


@me.get("/flags")
async def flags(user: Tourist = Depends(get_current_user)):
    """What this account sees that others do not, and which unfinished things are on for it."""
    await switches.begin(user)
    return {"dev": allowed(user), "on": [name for name in switches.ALL if switches.on(name)]}


def _ago(**span) -> datetime:
    return datetime.now(timezone.utc) - timedelta(**span)


# ---- overview --------------------------------------------------------------------------------------------------------

async def _else(instead, ask):
    """What [ask] brings, or [instead]: when a part is down, this is the page that has to come up."""
    try:
        return await ask
    except Exception as exc:  # noqa: BLE001
        logger.info("developer section: %s", clock.said(exc))
        return instead


async def _answers() -> dict:
    async with intel_db.session() as s:
        speed = await review.speed(s, _ago(days=1))
        return {"today": speed["all"], "first": speed["first"], "open": await review.open_count(s),
                "thumbs": await review.ratio(s, _ago(days=7))}


@router.get("/overview")
async def overview():
    """The state of everything in a few numbers. What cannot be read now is null."""
    clock.load()
    from ..intel.llm import quota
    checks, jobs, use, kinds, answers, guides_now = await asyncio.gather(
        pulse.checks(), _else(None, clock.overview()), quota.usage_report(), _else(None, pulse.errors_since(86400)), _else(None, _answers()),
        _else(None, backstage.brief()))
    models = use.get("models", {})
    await switches.look()
    return {
        "at": datetime.now(timezone.utc).isoformat(), "version": trace.version(), "up_s": int(time.time() - pulse.BEGAN),
        "checks": checks, "machine": pulse.machine(), "answers": answers, "errors": kinds, "guides": guides_now,
        "switches": [s.title for s in switches.ALL.values() if switches.who(s.name) == "developers"],
        "jobs": None if jobs is None else {
            "all": len(jobs), "off": [j["title"] for j in jobs if not j["enabled"]],
            "failing": [j["title"] for j in jobs if (j["last"] or {}).get("state") in ("failed", "lost", "dropped")]},
        "models": {"calls": sum(m["used_today"] for m in models.values()), "of": sum(m["limit_per_day"] for m in models.values()),
                   "resting": [name for name, m in models.items() if m["keys"] and all(k["cooling"] for k in m["keys"])]},
    }


@router.get("/errors")
async def errors():
    return {"errors": await pulse.errors()}


@router.delete("/errors")
async def forget_errors():
    return {"gone": await pulse.forget_errors()}


@router.get("/models")
async def models():
    """What answers: Google's models with today's use, and the small ones on this computer."""
    from ..intel.llm import catalog, quota
    from ..intel.small import shelf
    use = await quota.usage_report()
    names = {real: name for name, real in catalog.snapshot()["mapped"].items()}
    return {"google": [{"name": m, "stands_for": names.get(m), **u} for m, u in use.get("models", {}).items()],
            "keys": use.get("keys", []), "tasks": use["tasks"], "small": shelf.state(), "memory": pulse.machine()}


# ---- switches --------------------------------------------------------------------------------------------------------

class SwitchIn(BaseModel):
    who: switches.Who


@router.get("/switches")
async def all_switches():
    return {"switches": await switches.overview()}


@router.post("/switches/{name}")
async def change_switch(name: str, body: SwitchIn):
    from ..intel.small import shelf
    if name not in switches.ALL:
        raise HTTPException(404, "No such switch")
    await switches.choose(name, body.who)
    shelf.warm()                                        # a model it needs is loaded now, not while somebody waits
    return {"switches": await switches.overview()}


# ---- jobs ------------------------------------------------------------------------------------------------------------

class JobIn(BaseModel):
    enabled: Optional[bool] = None
    every_s: Optional[int] = Field(None, description="seconds from one start to the next")
    at: Optional[str] = Field(None, max_length=160, description='hours in India: "02:17" or ":07,:37"')
    usual: bool = Field(False, description="back to the times in the code")


async def _job(name: str) -> dict:
    if name not in clock.load():
        raise HTTPException(404, "No such job")
    return next(j for j in await clock.overview() if j["name"] == name)


@router.get("/jobs")
async def jobs():
    clock.load()
    return {"jobs": await clock.overview()}


@router.get("/jobs/{name}")
async def job(name: str):
    return {"job": await _job(name), "runs": await clock.history(name)}


@router.post("/jobs/{name}")
async def change_job(name: str, body: JobIn):
    """On or off, or other times."""
    await _job(name)
    try:
        await clock.set_job(name, enabled=body.enabled, every=body.every_s, at=body.at, usual=body.usual)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from exc
    return {"job": await _job(name)}


@router.post("/jobs/{name}/run")
async def run_job(name: str):
    """At the clock's next look, within 20 seconds; also while the job is off."""
    await _job(name)
    return {"run": await clock.start(name), "job": await _job(name)}


# ---- town guides -----------------------------------------------------------------------------------------------------

class GuideIn(BaseModel):
    paused: Optional[bool] = Field(None, description="the builder leaves this town alone")
    hidden: Optional[bool] = Field(None, description="nobody is offered this guide")


class BuildIn(BaseModel):
    all: bool = Field(False, description="read every source again, not only what is due")
    section: Optional[str] = Field(None, max_length=64, description="only write this section again")


async def _town(city_id: int, s: AsyncSession = Depends(intel_db.get_session)) -> City:
    if (town := await s.get(City, city_id)) is None:
        raise HTTPException(404, "No such town")
    return town


@router.get("/guides")
async def guides(s: AsyncSession = Depends(intel_db.get_session)):
    """Every town with something of a guide, or in need of one: how far it is, and what is built next."""
    return await backstage.overview(s)


@router.get("/guides/{city_id}")
async def guide(town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    return await backstage.town(s, town)


@router.get("/guides/{city_id}/sections/{slug}")
async def guide_section(slug: str, town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    """A section with every fact it may be written from."""
    if (found := await backstage.section(s, town, slug)) is None:
        raise HTTPException(404, "No such section")
    return found


@router.get("/guides/{city_id}/raw/{what}")
async def guide_raw(what: Literal["facts", "places", "videos", "sources", "essentials"], q: str = Query("", max_length=80),
                    offset: int = Query(0, ge=0), town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    return await backstage.raw(s, town, what, q, offset)


@router.post("/guides/{city_id}")
async def change_guide(body: GuideIn, town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    if body.paused is not None:
        await backstage.pause(s, town, body.paused)
    if body.hidden is not None:
        await backstage.hide(s, town, body.hidden)
    return await backstage.town(s, town)


@router.post("/guides/{city_id}/build")
async def build_guide(body: BuildIn, town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    """One step on this town now, before its turn; the worker does it."""
    from ..tasks import intel_tasks
    if body.section and body.section not in {slug for slug, *_ in GUIDE_SECTIONS}:
        raise HTTPException(404, "No such section")
    try:
        step = await backstage.ask(s, town, body.section)
    except backstage.Busy:
        raise HTTPException(409, "A step on this town is running already") from None
    try:
        await asyncio.to_thread(intel_tasks.kb_city.apply_async, args=[town.id], queue="intel", expires=1800, kwargs={
            "force": ["skeleton", "text", "discover", "pictures"] if body.all else [], "section": body.section, "asked": step.id})
    except Exception as exc:  # noqa: BLE001
        step.state, step.error = "failed", "The worker cannot be reached"
        await s.commit()
        raise HTTPException(503, step.error) from exc
    return await backstage.town(s, town)


@router.delete("/guides/{city_id}")
async def delete_guide(town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    try:
        await backstage.wipe(s, town)
    except backstage.Busy:
        raise HTTPException(409, "A step is writing this guide; delete it when the step is over") from None
    return await backstage.town(s, town)


# ---- answers ---------------------------------------------------------------------------------------------------------

@router.get("/flows")
async def flows(feature: Optional[str] = Query(None, max_length=24), before: Optional[datetime] = None, slow: bool = False,
                limit: int = Query(30, ge=1, le=100), user: Tourist = Depends(require_dev),
                s: AsyncSession = Depends(intel_db.get_session)):
    return {"flows": await review.flows(s, trace.who(user.id), feature=feature, before=before, slow=slow, limit=limit)}


@router.get("/flows/{flow_id}")
async def flow(flow_id: str, user: Tourist = Depends(require_dev), s: AsyncSession = Depends(intel_db.get_session)):
    if (found := await review.flow(s, trace.who(user.id), flow_id)) is None:
        raise HTTPException(404, "This flow is not here any more")
    return found


@router.get("/speed")
async def speed(days: int = Query(1, ge=1, le=30), s: AsyncSession = Depends(intel_db.get_session)):
    return await review.speed(s, _ago(days=days))


# ---- thumbs ----------------------------------------------------------------------------------------------------------

class SettleIn(BaseModel):
    keys: list[str] = Field(min_length=1, max_length=400)
    state: State


class MarkIn(BaseModel):
    right: Optional[bool] = Field(None, description="what became of the story is right; null takes the mark back")


@router.get("/risk")
async def risk(s: AsyncSession = Depends(intel_db.get_session)):
    """What became of the stories of two weeks, and which test kept each from being an area."""
    return await ledger.overview(s)


@router.get("/risk/sample")
async def risk_sample(s: AsyncSession = Depends(intel_db.get_session)):
    return await ledger.sample(s)


@router.post("/risk/{event_id}")
async def mark_story(event_id: int, body: MarkIn, s: AsyncSession = Depends(intel_db.get_session)):
    if not await ledger.mark(s, event_id, body.right):
        raise HTTPException(404, "This story is not here any more")
    return {"ok": True}


class KindIn(BaseModel):
    state: kinds.State
    name: Optional[str] = Field(default=None, max_length=120)


@router.get("/plans")
async def plan_towns(s: AsyncSession = Depends(intel_db.get_session)):
    """The towns with ready plans, and what was read about tours there."""
    from ..intel.plans import desk
    return {"towns": await desk.towns(s), "offers": switches.who("offers")}


@router.get("/plans/{city_id}")
async def plan_town(town: City = Depends(_town), s: AsyncSession = Depends(intel_db.get_session)):
    from ..intel.plans import desk
    return await desk.town(s, town)


@router.post("/plans/{city_id}/look")
async def plan_look(town: City = Depends(_town)):
    """Makes the plans anew, searches again and reads the next pages; the worker does it."""
    from ..tasks import intel_tasks
    try:
        await asyncio.to_thread(intel_tasks.plans_town.apply_async, args=[town.id], queue="intel", expires=1800)
    except Exception as exc:  # noqa: BLE001
        raise HTTPException(503, "The worker cannot be reached") from exc
    return {"asked": True}


class PlanIn(BaseModel):
    title: Optional[str] = Field(None, min_length=3, max_length=120)
    hidden: Optional[bool] = None
    anew: bool = False


@router.post("/plans/plan/{plan_id}")
async def plan_change(plan_id: int, body: PlanIn, s: AsyncSession = Depends(intel_db.get_session)):
    from ..intel.plans import desk
    if (city_id := await desk.change_plan(s, plan_id, title=body.title, hidden=body.hidden, anew=body.anew)) is None:
        raise HTTPException(404, "This plan is not there any more")
    return await desk.town(s, await s.get(City, city_id))


class SourceIn(BaseModel):
    state: Optional[Literal["live", "hidden"]] = None
    offer: Optional[int] = Field(None, ge=0, le=20)
    hidden: Optional[bool] = None
    amount: Optional[int] = Field(None, ge=1)
    phone: Optional[str] = Field(None, max_length=20)


@router.post("/plans/source/{source_id}")
async def source_change(source_id: int, body: SourceIn, s: AsyncSession = Depends(intel_db.get_session)):
    from ..intel.plans import desk
    try:
        got = await desk.change_source(s, source_id, state=body.state, offer=body.offer, hidden=body.hidden, amount=body.amount, number=body.phone)
    except ValueError as exc:
        raise HTTPException(422, str(exc)) from None
    if got is None:
        raise HTTPException(404, "This page is not there any more")
    return await desk.town(s, await s.get(City, got))


@router.get("/kinds")
async def kinds_found(s: AsyncSession = Depends(intel_db.get_session)):
    """Kinds of travellers that were found, and which of them are used."""
    return await kinds.shown(s)


@router.post("/kinds/{kind_id}")
async def answer_kind(kind_id: int, body: KindIn, s: AsyncSession = Depends(intel_db.get_session)):
    if not await kinds.answer(s, kind_id, body.state, body.name):
        raise HTTPException(404, "This kind is not there any more")
    return {"ok": True}


@router.get("/feedback")
async def feedback(state: State = "open", s: AsyncSession = Depends(intel_db.get_session)):
    return {"groups": await review.complaints(s, state), "thumbs": await review.ratio(s, _ago(days=30))}


@router.get("/feedback/case")
async def feedback_case(key: str = Query(max_length=120), s: AsyncSession = Depends(intel_db.get_session)):
    if (found := await review.case(s, key)) is None:
        raise HTTPException(404, "This thumb was taken back")
    return found


@router.post("/feedback")
async def settle(body: SettleIn, s: AsyncSession = Depends(intel_db.get_session)):
    return {"changed": await review.settle(s, body.keys, body.state)}
