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

from .. import pulse
from ..db import Tourist
from ..dev_access import allowed, require_dev
from ..intel import clock, db as intel_db, review, trace
from .auth import get_current_user

router = APIRouter(prefix="/v2/dev", tags=["developer"], dependencies=[Depends(require_dev)])
me = APIRouter(prefix="/v2/me", tags=["me"])
logger = logging.getLogger(__name__)

State = Literal["open", "fixed", "test", "aside"]


@me.get("/flags")
async def flags(user: Tourist = Depends(get_current_user)):
    """What this account sees that others do not."""
    return {"dev": allowed(user)}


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
    checks, jobs, use, kinds, answers = await asyncio.gather(
        pulse.checks(), _else(None, clock.overview()), quota.usage_report(), _else(None, pulse.errors_since(86400)), _else(None, _answers()))
    models = use.get("models", {})
    return {
        "at": datetime.now(timezone.utc).isoformat(), "version": trace.version(), "up_s": int(time.time() - pulse.BEGAN),
        "checks": checks, "machine": pulse.machine(), "answers": answers, "errors": kinds,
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
