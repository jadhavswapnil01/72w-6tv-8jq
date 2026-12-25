"""An offer for a day out as somebody sells it: a day tour by bus, a car with a driver, a jeep safari. What it takes for one to be shown:
a price has a date and says whom it is for, a phone number has a business it belongs to."""
from __future__ import annotations

import re
from datetime import date, timedelta
from typing import Literal, Optional

from pydantic import BaseModel, Field, field_validator, model_validator

Per = Literal["person", "car", "group"]
How = Literal["bus", "car", "jeep", "auto", "walk", "boat", "train", "tour"]
Who = Literal["government", "operator", "stay", "market"]      # market: a site that sells for many

OLD = timedelta(days=550)                               # a price older than this says nothing about today
LEAST = {"person": 50, "car": 300, "group": 300}        # below it, it is a fee, not the day; above the most, a misread number
MOST = {"person": 25_000, "car": 40_000, "group": 150_000}
SEATS = {"bus": 1, "car": 4, "jeep": 6, "auto": 3}


class Price(BaseModel):
    amount: int = Field(..., description="rupees")
    top: Optional[int] = None                           # "3,000 to 3,500"
    per: Per
    car: str = Field("", max_length=40)                 # which car, where they differ: "Innova"
    seats: Optional[int] = Field(None, ge=1, le=60)
    seen_on: date                                       # when it stood there: a price without a date is none

    @model_validator(mode="after")
    def _sane(self) -> Price:
        if not LEAST[self.per] <= self.amount <= MOST[self.per]:
            raise ValueError("not what such a day costs")
        if self.top is not None and not self.amount < self.top <= 3 * self.amount:
            self.top = None
        return self


class Contact(BaseModel):
    name: str = Field(..., min_length=3, max_length=80)
    kind: Who = "operator"
    phone: Optional[str] = Field(None, pattern=r"^\+91\d{10}$")
    whatsapp: Optional[str] = Field(None, pattern=r"^\+91[6-9]\d{9}$")
    url: Optional[str] = Field(None, max_length=600)


class Seen(BaseModel):
    """A stop as the offer names it, and the place of our map it is."""
    name: str = Field(..., max_length=80)
    place_id: Optional[int] = None
    lat: Optional[float] = None                         # of what only the map knows
    lng: Optional[float] = None


class Offer(BaseModel):
    title: str = Field(..., min_length=3, max_length=90)
    how: How = "tour"
    stops: list[Seen] = Field(default_factory=list, max_length=20)
    days: float = Field(1, ge=0.25, le=15)
    prices: list[Price] = Field(default_factory=list, max_length=8)
    includes: list[str] = Field(default_factory=list, max_length=8)
    excludes: list[str] = Field(default_factory=list, max_length=8)
    starts: str = Field("", max_length=90)              # "8:30 from the bus stand"
    hidden: bool = False                                # the developer took it out, or travellers reported it

    @field_validator("prices")
    @classmethod
    def _one_kind(cls, v: list[Price]) -> list[Price]:
        """Per head and per car side by side would be compared as if they were one: what comes first counts."""
        return [p for p in v if p.per == v[0].per] if v else v

    @property
    def places(self) -> set[int]:
        return {x.place_id for x in self.stops if x.place_id is not None}


def fresh(seen_on: Optional[date], today: date) -> bool:
    return seen_on is not None and today - OLD <= seen_on <= today


def phone(said: Optional[str]) -> Optional[str]:
    """An Indian number as it is dialled from anywhere: +91 and ten digits; None when it is none."""
    d = re.sub(r"\D", "", said or "").lstrip("0")
    if len(d) == 12 and d.startswith("91"):
        d = d[2:]
    return f"+91{d}" if len(d) == 10 and d[0] in "123456789" and len(set(d)) > 2 else None


def mobile(number: Optional[str]) -> bool:
    return bool(number) and number[3] in "6789"
