"""What Saarthi knows of the photos of a trip: how many there are of each place and what is on them, as numbers.

The phone reads and looks at the photos itself and tells only this (PUT /v2/flex/photos): never a picture, an exact place, a file's name
or a camera. It stands sealed in common/kept.py and goes with the account."""
from __future__ import annotations

import hashlib
from typing import Optional

from pydantic import BaseModel, Field

from .. import trace
from ..common import kept

KIND, KEEP_S = "photos", 2 * 365 * 86400
_SHOWS = ("people", "views", "food", "details", "road")


class Stop(BaseModel):
    """Counts of one place of the plan; [item] is None for what was taken in between."""
    item: Optional[str] = Field(None, max_length=64)
    photos: int = Field(0, ge=0, le=5000)
    films: int = Field(0, ge=0, le=5000)
    good: int = Field(0, ge=0, le=5000, description="sharp, well lit, eyes open")
    golden: int = Field(0, ge=0, le=5000)
    people: int = Field(0, ge=0, le=5000)
    views: int = Field(0, ge=0, le=5000)
    food: int = Field(0, ge=0, le=5000)
    details: int = Field(0, ge=0, le=5000)
    road: int = Field(0, ge=0, le=5000)


class Album(BaseModel):
    trip: str = Field(max_length=24, pattern=r"^[A-Za-z0-9_-]+$")
    stops: list[Stop] = Field(max_length=120)


def _id(uid: str, trip: str) -> str:
    return "ph" + hashlib.sha256(f"{trace.who(uid)} {trip}".encode()).hexdigest()[:20]


async def put(uid: str, album: Album) -> None:
    """The places told now; what is known of the others stays (the phone may have looked at one day only)."""
    id, new = _id(uid, album.trip), [s.model_dump(exclude_defaults=True) for s in album.stops]
    if await kept.put(id, KIND, "known", {"uid": uid, "trip": album.trip, "stops": new}, keep_s=KEEP_S):
        return
    async with kept.alone(id) as row:
        if row is not None:
            told = {s.get("item") for s in new}
            row.data["stops"] = [s for s in row.data["stops"] if s.get("item") not in told] + new


async def of(uid: str, trip: str) -> dict[Optional[str], dict]:
    """By item of the plan; empty when the phone has told nothing yet."""
    row = await kept.get(_id(uid, trip))
    return {s.get("item"): s for s in row.data["stops"]} if row else {}


def said(known: dict[Optional[str], dict], items: list) -> Optional[str]:
    """In words, for the model: "Ooty Lake 14 (5 with people, 2 of food), Tea Museum none". Of a place the phone said nothing of yet
    nothing is said here either."""
    out = []
    for it in items:
        if it.kind != "visit" or it.place is None or it.id not in known:
            continue
        s = known[it.id]
        n = s.get("photos", 0) + s.get("films", 0)
        what = [f"{s[k]} {'with people' if k == 'people' else 'on the way' if k == 'road' else 'of ' + k}" for k in _SHOWS if s.get(k)]
        out.append(f"{it.place.name} {n or 'none'}" + (f" ({', '.join(what)})" if what else ""))
    return ", ".join(out[:12]) or None
