"""The places a traveller keeps for later (the bookmark on the map's card). One sealed list for each person in the Kept table, so it goes
with the account. Every change can be sent twice without harm: a phone without internet sends its changes when it is back."""
from __future__ import annotations

import hashlib
from typing import Literal, Optional

from pydantic import BaseModel, Field

from . import trace
from .common import kept

KIND = "saved"
KEEP_S = 20 * 365 * 86400
MOST = 300


class SavedPlace(BaseModel):
    key: str = Field(..., min_length=3, max_length=260, description="Google's id, else the point")
    name: str = Field(..., min_length=1, max_length=160)
    lat: float = Field(..., ge=-90, le=90)
    lng: float = Field(..., ge=-180, le=180)
    gid: Optional[str] = Field(None, max_length=255)
    place_id: Optional[int] = None
    city: Optional[str] = Field(None, max_length=120)
    kind: Optional[str] = Field(None, max_length=40)
    at: int = Field(..., ge=0, description="when it was saved, in ms")


class SavedChange(BaseModel):
    do: Literal["put", "drop"]
    key: Optional[str] = Field(None, max_length=260)
    place: Optional[SavedPlace] = None


def _id(uid: str) -> str:
    return "sv" + hashlib.sha256(f"saved {trace.who(uid)}".encode()).hexdigest()[:22]


def applied(places: list[dict], changes: list[SavedChange]) -> list[dict]:
    """The newest first; a place that is saved again keeps its one entry."""
    now = {p["key"]: p for p in places}
    for c in changes:
        if c.do == "put" and c.place is not None:
            now[c.place.key] = c.place.model_dump(exclude_none=True)
        elif c.do == "drop":
            now.pop(c.key or "", None)
    return sorted(now.values(), key=lambda p: -p["at"])[:MOST]


async def of(uid: str) -> list[dict]:
    row = await kept.get(_id(uid))
    return row.data["places"] if row else []


async def change(uid: str, changes: list[SavedChange]) -> list[dict]:
    await kept.put(_id(uid), KIND, "kept", {"uid": uid, "places": []}, keep_s=KEEP_S)      # the first time; else it is there
    async with kept.alone(_id(uid)) as it:
        if it is None:
            return []
        it.data["places"] = applied(it.data["places"], changes)
        return it.data["places"]
