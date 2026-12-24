"""What was seen, said or tapped. An observation is put down once and never changed; the same one sent twice counts once.

`Obs` is what the phone sends. A new kind, or a new word, is added here and in what reads it (`split`). What this version does not know,
or what makes no sense, is left out and the rest of the batch still counts: a phone that cannot get rid of one bad line would never
send another."""
from __future__ import annotations

from datetime import datetime, timedelta
from typing import Any, Literal, Optional

from pydantic import BaseModel, Field, ValidationError

from .state import Word
from .timeline import Fix, Motion

Kind = Literal["position", "activity", "arrive", "leave", "said", "answer"]
# position, activity: from the phone's sensors; arrive, leave: a place of the plan it watches; said: in the chat; answer: tapped.
KEEP = {"position": timedelta(days=30), "activity": timedelta(days=30)}
KEEP_REST = timedelta(days=90)
WORDS = {"arrived", "left", "aboard", "missed", "done", "skipped", "later", "here", "not_here", "over", "going"}
AHEAD = timedelta(minutes=5)                    # a clock that is a little fast


class Position(BaseModel):
    lat: float = Field(ge=-90, le=90)
    lng: float = Field(ge=-180, le=180)
    acc: float = Field(ge=0, le=100_000, description="how far off it may be, in metres")


class Activity(BaseModel):
    how: Literal["still", "walk", "run", "cycle", "vehicle", ""]


class Said(BaseModel):
    what: str
    item: Optional[str] = Field(None, max_length=64, description="of the plan")
    name: Optional[str] = Field(None, max_length=120)
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)


SHAPE: dict[str, type[BaseModel]] = {"position": Position, "activity": Activity, "arrive": Said, "leave": Said, "said": Said, "answer": Said}


class Obs(BaseModel):
    kind: Kind
    at: datetime
    source: str = Field("phone", min_length=1, max_length=12)
    data: dict[str, Any]


def read(items: list[Any], now: datetime, off: timedelta = timedelta()) -> list[Obs]:
    """Those that can be used, [off] being how far the phone's clock is behind. [now] and what comes out have a time zone."""
    out = []
    for it in items:
        try:
            o = Obs.model_validate(it)
            if o.at.tzinfo is None:
                continue
            o.at += off                                          # two answers may be tapped within one second, positions do not matter
            o.at = o.at.replace(microsecond=0 if o.kind in ("position", "activity") else o.at.microsecond // 1000 * 1000)
            if o.kind in ("arrive", "leave"):
                o.data = {**o.data, "what": "arrived" if o.kind == "arrive" else "left"}
            o.data = SHAPE[o.kind].model_validate(o.data).model_dump(exclude_none=True)
        except ValidationError:
            continue
        if o.data.get("what", "here") in WORDS and now - KEEP.get(o.kind, KEEP_REST) < o.at <= now + AHEAD:
            out.append(o)
    return out


def clock_off(sent_at: Optional[datetime], now: datetime) -> timedelta:
    """How far the phone's clock is behind ours, in whole minutes; a little is the time the message took."""
    if sent_at is None or sent_at.tzinfo is None:
        return timedelta()
    minutes = round((now - sent_at).total_seconds() / 60)
    return timedelta(minutes=minutes) if abs(minutes) >= 3 else timedelta()


def split(rows: list[tuple[datetime, str, dict]]) -> tuple[list[Fix], list[Motion], list[Word]]:
    """(when, kind, data) as positions, movement and words."""
    fixes, motions, words = [], [], []
    for at, kind, d in rows:
        if kind == "position":
            fixes.append(Fix(at, d["lat"], d["lng"], d["acc"]))
        elif kind == "activity":
            motions.append(Motion(at, d["how"]))
        else:
            words.append(Word(at, d["what"], d.get("item"), d.get("name"), d.get("lat"), d.get("lng")))
    return fixes, motions, words
