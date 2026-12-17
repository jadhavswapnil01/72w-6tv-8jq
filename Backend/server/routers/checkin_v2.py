"""Check-in timer (`/v2/checkin`): start, I'm safe, more time, and what is running; a ride check is a check-in with
the vehicle on it, and `/plate` reads the number plate from a photo. See server/checkin.py."""
from __future__ import annotations

import logging
from typing import Literal, Optional

from fastapi import APIRouter, Depends, File, HTTPException, UploadFile
from pydantic import BaseModel, Field
from sqlalchemy.ext.asyncio import AsyncSession

from server import checkin
from server.async_db import get_async_db
from server.db import Tourist
from server.routers.auth import get_current_user

router = APIRouter(prefix="/v2/checkin", tags=["checkin"])
logger = logging.getLogger(__name__)

MAX_PHOTO = 6 * 1024 * 1024


class RideIn(BaseModel):
    kind: Literal["auto", "cab", "bike", "bus", "other"] = "cab"
    plate: Optional[str] = Field(default=None, max_length=24)
    to: Optional[str] = Field(default=None, max_length=120)


class StartIn(BaseModel):
    minutes: int = Field(ge=checkin.MIN_MIN, le=checkin.MAX_MIN)
    note: Optional[str] = Field(default=None, max_length=140)
    groups: list[str] = Field(min_length=1, max_length=10)
    interval_s: int = Field(default=20, ge=5, le=60)
    ride: Optional[RideIn] = None
    # A ride only: the groups see the traveller on their map during the ride, not just when it is missed.
    live: bool = False


class MoreIn(BaseModel):
    minutes: int = Field(default=10, ge=5, le=120)


@router.get("")
async def now(user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    return await checkin.view(db, await checkin.current(db, user.id))


@router.post("")
async def start(body: StartIn, user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    try:
        s = await checkin.start(db, user.id, body.minutes, body.note or "", body.groups, body.interval_s,
                                ride=body.ride.model_dump() if body.ride else None, live=body.live)
    except ValueError as exc:
        raise HTTPException(400, str(exc)) from exc
    return await checkin.view(db, s)


@router.post("/safe")
async def safe(user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    await checkin.safe(db, user.id)
    return {"active": False}


@router.post("/more")
async def more(body: MoreIn, user: Tourist = Depends(get_current_user), db: AsyncSession = Depends(get_async_db)):
    s = await checkin.extend(db, user.id, body.minutes)
    if s is None:
        raise HTTPException(404, "No check-in is running")
    return await checkin.view(db, s)


class PlateOut(BaseModel):
    plate: Optional[str] = Field(default=None, description="the registration number exactly as on the plate, or null")
    kind: Optional[Literal["auto", "cab", "bike", "bus", "other"]] = Field(
        default=None, description="auto = auto rickshaw; cab = car or taxi; bike = motorcycle or scooter")
    colour: Optional[str] = Field(default=None, description="body colour in one or two words")
    model: Optional[str] = Field(default=None, description="make and model if clearly visible, e.g. Maruti Swift")
    confidence: float = Field(default=0.0, ge=0, le=1, description="how sure the plate reading is")


_PLATE_PROMPT = (
    "This photo was taken by a traveller in India getting into a vehicle (an auto rickshaw, a cab, a bike taxi or "
    "a bus). Read its number plate. Indian plates look like KA 01 AB 1234 (state, district, series, number) or "
    "22 BH 1234 AA. Copy only characters you can actually see; do not guess hidden ones. If no plate is readable, "
    "plate is null. Also say what kind of vehicle it is, its colour and, only if clearly visible, make and model.")


@router.post("/plate")
async def read_plate(photo: UploadFile = File(...), user: Tourist = Depends(get_current_user)):
    """The number plate in a photo (ride check). The photo is read and not kept."""
    from server.intel.common import cache
    from server.intel.llm.run import LLMError, image_part, run_json, text_part

    if not await cache.incr_window(f"checkin:plate:{user.id}", 3600) <= 30:
        raise HTTPException(429, "Too many photos for now. Type the number instead.")
    data = await photo.read()
    if not data:
        raise HTTPException(422, "The photo is empty")
    if len(data) > MAX_PHOTO:
        raise HTTPException(413, "The photo is larger than 6 MB")
    mime = (photo.content_type or "image/jpeg").lower()
    if mime not in ("image/jpeg", "image/png", "image/webp", "image/heic", "image/heif"):
        mime = "image/jpeg"
    try:
        r = await run_json("ride_plate", [image_part(data, mime), text_part(_PLATE_PROMPT)], PlateOut,
                           use_cache=False)
    except LLMError as exc:
        logger.info("checkin: plate not read: %s", exc)
        raise HTTPException(503, "Could not read the plate right now. Type the number instead.") from exc
    out: PlateOut = r.data
    typed = (out.plate or "").strip().upper()
    plate = checkin.plate_of(typed)
    return {
        # A plate that is not in the Indian format is still shown, marked unsure, for the traveller to correct.
        "plate": plate or (typed[:20] or None),
        "sure": bool(plate) and out.confidence >= 0.6,
        "kind": out.kind,
        "colour": (out.colour or "").strip()[:30] or None,
        "model": (out.model or "").strip()[:40] or None,
    }
