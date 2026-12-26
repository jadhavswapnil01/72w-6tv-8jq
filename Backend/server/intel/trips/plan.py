"""The trip plan: items, times, the stop list drawn from it, changes made the old way, and diffs for previews.

Times are local wall-clock strings as tickets print them: "2026-12-21" (a day) or "2026-12-21T06:15". A travel leg
runs from `start` (departure) to `end` (arrival); a stay from check-in to check-out; a visit from start to end.
"""
from __future__ import annotations

import re
import secrets
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Any, Literal, Optional

from pydantic import BaseModel, ConfigDict, Field, field_validator

# mode -> (label, icon). Own vehicles matter for the route: parking, permits, ghat roads, fuel.
MODES: dict[str, tuple[str, str]] = {
    "flight": ("Flight", "flight"), "train": ("Train", "train"), "bus": ("Bus", "directions_bus"),
    "cab": ("Cab", "local_taxi"), "own_car": ("Own car", "directions_car"), "own_bike": ("Own bike", "two_wheeler"),
    "rental": ("Rented vehicle", "car_rental"), "auto": ("Auto", "electric_rickshaw"), "metro": ("Metro", "subway"),
    "ferry": ("Ferry", "directions_boat"), "walk": ("Walk", "directions_walk"), "other": ("Other", "route"),
}
OWN = {"own_car", "own_bike", "rental"}
# Rough door-to-door speeds (km/h) for "is there time to get there": hill roads and city traffic included.
SPEED = {"flight": 500, "train": 55, "bus": 35, "cab": 32, "own_car": 35, "own_bike": 32, "rental": 35,
         "auto": 20, "metro": 30, "ferry": 15, "walk": 4.5, "other": 30}
KINDS = ("travel", "stay", "visit")
MARKS = ("done", "skipped", "missed")
SOURCES = ("ticket", "photo", "text", "voice", "manual", "map", "guide", "saarthi", "stops")
STATUSES = ("confirmed", "waitlist", "rac", "cancelled", "tentative")
_WHEN = re.compile(r"^\d{4}-\d{2}-\d{2}(T\d{2}:\d{2})?$")


class Spot(BaseModel):
    """A place on the plan: a station, an airport, a hotel, a sight, a city."""
    name: str = Field(..., min_length=1, max_length=160)
    city: Optional[str] = Field(None, max_length=80)
    code: Optional[str] = Field(None, max_length=12, description="station or airport code (MAS, CBE, BLR)")
    address: Optional[str] = Field(None, max_length=240)
    lat: Optional[float] = Field(None, ge=-90, le=90)
    lng: Optional[float] = Field(None, ge=-180, le=180)
    place_id: Optional[int] = Field(None, description="city guide place")
    city_id: Optional[int] = None
    gplace: Optional[str] = Field(None, max_length=200, description="Google place id from a search on the phone")
    category: Optional[str] = Field(None, max_length=40)


TOWN = "town"
_CODE = re.compile(r"^[A-Z]{2,5}$")
_HUB = re.compile(r"\s+(?:junction|jn|railway station|station|stn|bus stand|bus station)\.?$", re.I)


def goes_to(sp: Spot) -> str:
    """"Train to ...": the town, where the ticket's name for the stop says it too; else the stop's own name. The map's town may be a village
    beside the tracks that nobody has heard of."""
    said, town = _HUB.sub("", sp.name).strip() or sp.name, sp.city
    words = lambda v: set(re.findall(r"[^\W\d_]{3,}", v.lower()))  # noqa: E731
    if not town or _CODE.match(sp.name.strip()) or "airport" in sp.name.lower() or words(town) & words(sp.name):
        return town or said
    return said


class Item(BaseModel):
    model_config = ConfigDict(populate_by_name=True)

    id: str = Field("", max_length=64)
    kind: Literal["travel", "stay", "visit"]
    title: Optional[str] = Field(None, max_length=120, description="only when the place name is not enough")
    mode: Optional[str] = Field(None, description="travel: " + ", ".join(MODES))
    origin: Optional[Spot] = Field(None, alias="from")
    to: Optional[Spot] = None
    place: Optional[Spot] = None
    start: Optional[str] = Field(None, description="YYYY-MM-DD or YYYY-MM-DDTHH:MM, local time")
    end: Optional[str] = None
    carrier: Optional[str] = Field(None, max_length=80)
    number: Optional[str] = Field(None, max_length=24)
    seat: Optional[str] = Field(None, max_length=80)
    ref: Optional[str] = Field(None, max_length=60)
    status: Optional[str] = None
    notes: Optional[str] = Field(None, max_length=500)
    price: Optional[int] = Field(None, ge=0, le=10**10, description="paise, all travellers together, as the ticket says")
    source: Optional[str] = None
    locked: bool = Field(False, description="booked: a ticket backs it")
    state: Optional[str] = Field(None, description="what became of it: done, skipped or missed (trips/marks.py)")
    actual_start: Optional[str] = None
    actual_end: Optional[str] = None
    by: Optional[str] = Field(None, description="who said so: you or saarthi")
    trip: Optional[str] = Field(None, max_length=24, description="which trip it is part of (trips/split.py)")

    @field_validator("start", "end", "actual_start", "actual_end")
    @classmethod
    def _when_ok(cls, v: Optional[str]) -> Optional[str]:
        return norm_when(v)

    @field_validator("mode")
    @classmethod
    def _mode_ok(cls, v: Optional[str]) -> Optional[str]:
        return v if v in MODES else ("other" if v else None)

    @field_validator("status")
    @classmethod
    def _status_ok(cls, v: Optional[str]) -> Optional[str]:
        return v if v in STATUSES else None

    @field_validator("source")
    @classmethod
    def _source_ok(cls, v: Optional[str]) -> Optional[str]:
        return v if v in SOURCES else None

    @field_validator("state")
    @classmethod
    def _state_ok(cls, v: Optional[str]) -> Optional[str]:
        return v if v in MARKS else None

    @field_validator("by")
    @classmethod
    def _by_ok(cls, v: Optional[str]) -> Optional[str]:
        return v if v in ("you", "saarthi") else None

    def spot(self) -> Optional[Spot]:
        """Where the traveller is because of this item: the arrival of a leg, else the place."""
        return self.to if self.kind == "travel" else self.place

    @property
    def town(self) -> bool:
        """A town they are in for some days: the heading of those days, nothing to tick or to find a time for."""
        return self.kind == "visit" and self.place is not None and self.place.category == TOWN and not has_time(self.start)

    @property
    def sight(self) -> bool:
        return self.kind == "visit" and not self.town

    def label(self) -> str:
        if self.kind == "travel":
            m = MODES.get(self.mode or "other", MODES["other"])[0]
            if self.carrier:
                what = f"{self.carrier} {self.number or ''}".strip()
            else:
                what = f"{m} {self.number}" if self.number else m
            dest = goes_to(self.to) if self.to else None
            return self.title or (f"{what} to {dest}" if dest else what)
        return self.title or (self.place.name if self.place else self.kind.title())

    def icon(self) -> str:
        if self.kind == "travel":
            return MODES.get(self.mode or "other", MODES["other"])[1]
        if self.kind == "stay":
            return "hotel"
        from ..chat.blocks import CATEGORY_ICONS
        return CATEGORY_ICONS.get((self.place.category if self.place else None) or "", "place")


class Plan(BaseModel):
    v: int = 2
    rev: int = 0
    title: Optional[str] = Field(None, max_length=80)
    items: list[Item] = Field(default_factory=list, max_length=120)
    names: dict[str, str] = Field(default_factory=dict, description="trips they gave a name")
    updated_at: Optional[str] = None


# --------------------------------------------------------------------------------------------------- times

def norm_when(v: Any) -> Optional[str]:
    """Accepts ISO forms the phone and models send ("2026-12-21T00:00:00.000", "2026-12-21 06:15") and keeps
    "YYYY-MM-DD" or "YYYY-MM-DDTHH:MM"; midnight from a date picker means a day."""
    if v in (None, ""):
        return None
    s = str(v).strip().replace(" ", "T")
    m = re.match(r"^(\d{4}-\d{2}-\d{2})(?:T(\d{2}):(\d{2}))?", s)
    if not m:
        return None
    try:
        date.fromisoformat(m.group(1))
    except ValueError:
        return None
    # A date picker's midnight ("T00:00:00.000") is a day; a ticket's "00:05" is a time.
    if m.group(2) is None or re.search(r"T00:00:00(\.0+)?$", s):
        return m.group(1)
    h, mi = int(m.group(2)), int(m.group(3))
    if h > 23 or mi > 59:
        return m.group(1)
    return f"{m.group(1)}T{h:02d}:{mi:02d}"


def day_of(v: Optional[str]) -> Optional[date]:
    try:
        return date.fromisoformat(v[:10]) if v else None
    except ValueError:
        return None


def at(v: Optional[str], default_hour: int = 12) -> Optional[datetime]:
    """A comparable time; a bare day counts as [default_hour]:00."""
    if not v:
        return None
    try:
        if len(v) > 10:
            return datetime.fromisoformat(v)
        return datetime.combine(date.fromisoformat(v), datetime.min.time()).replace(hour=default_hour)
    except ValueError:
        return None


def has_time(v: Optional[str]) -> bool:
    return bool(v and len(v) > 10)


def arrives(it: Item) -> Optional[datetime]:
    """When a journey ends; reckoned from the distance when its ticket does not say."""
    if has_time(it.end):
        return at(it.end)
    a, b = it.origin, it.to
    if not has_time(it.start) or a is None or b is None or None in (a.lat, a.lng, b.lat, b.lng):
        return None
    from ..cities import km
    hours = km(a.lat, a.lng, b.lat, b.lng) * (1.0 if it.mode == "flight" else 1.35) / SPEED.get(it.mode or "other", 30)
    return at(it.start) + timedelta(hours=hours + (0.5 if it.mode == "flight" else 0))


ALL_DAY = timedelta(hours=10)


def _is_town(it: Item) -> bool:
    sp = it.place
    if it.kind != "visit" or sp is None or it.title:
        return False
    if has_time(it.start) and (not has_time(it.end) or at(it.end) - at(it.start) < ALL_DAY):
        return False
    if sp.category == TOWN:
        return True
    n = lambda s: re.sub(r"[^a-z0-9]", "", (s or "").lower())  # noqa: E731
    return bool(n(sp.name)) and n(sp.name) == n(sp.city)


def _heads(it: Item) -> None:
    if _is_town(it):                       # "Hampi, 8 am to 10 pm" is the day there, nothing to be on time for
        it.place.category, it.place.place_id = TOWN, None
        it.start, last = it.start and it.start[:10], it.end and it.end[:10]
        it.end = last if last != it.start else None


_DEFAULT_HOUR = {"travel": 8, "stay": 14, "visit": 10}


def sort_key(it: Item) -> tuple:
    t = at(it.start, _DEFAULT_HOUR[it.kind]) or at(it.end, _DEFAULT_HOUR[it.kind])
    return (t is None, t or datetime.max, {"travel": 0, "stay": 1, "visit": 2}[it.kind])


def _after_arrival(items: list[Item]) -> list[Item]:
    """What has no clock is not reached before the journey to it: a stay stands after the day's last arrival within its town, a sight as well,
    unless the day begins there."""
    from ..cities import km
    out = list(items)
    # The last first, each straight behind the arrival: so they keep their order, the stay before the sights.
    for it in sorted(reversed(items), key=lambda i: i.kind == "stay"):
        sp, d = it.place, day_of(it.start)
        if not (it.kind == "stay" or it.sight) or d is None or has_time(it.start) or sp is None or sp.lat is None:
            continue
        if it.sight:
            first = next((w for w in out if w.kind == "travel" and has_time(w.start) and at(w.start).date() == d), None)
            if first and first.origin and first.origin.lat is not None and km(first.origin.lat, first.origin.lng, sp.lat, sp.lng) <= 25:
                continue
        ways = [w for w in out if w.kind == "travel" and has_time(w.start) and (arrives(w) or at(w.start)).date() == d and w.to is not None
                and w.to.lat is not None and km(w.to.lat, w.to.lng, sp.lat, sp.lng) <= 25]
        if ways and out.index(ways[-1]) > out.index(it):
            out.remove(it)
            out.insert(out.index(ways[-1]) + 1, it)
    return out


def new_id() -> str:
    return "it_" + secrets.token_hex(5)


def tidy(plan: Plan) -> Plan:
    """Ids for new items, times in order, items sorted."""
    seen: set[str] = set()
    for it in plan.items:
        if not it.id or it.id in seen:
            it.id = new_id()
        seen.add(it.id)
        a, b = at(it.start), at(it.end)
        if a and b and b < a and it.kind != "travel":
            it.start, it.end = it.end, it.start
        if it.kind == "travel" and it.mode is None:
            it.mode = "other"
        _heads(it)
    plan.items.sort(key=sort_key)
    plan.items = _after_arrival(plan.items)
    return plan


def dump(plan: Plan) -> dict:
    return plan.model_dump(mode="json", by_alias=True, exclude_none=True)


def load(raw: Any) -> Optional[Plan]:
    if not isinstance(raw, dict):
        return None
    try:
        return Plan.model_validate(raw)
    except Exception:  # noqa: BLE001 - a damaged plan is rebuilt from the stops
        return None


# ------------------------------------------------------------------------------------- the stops, both ways

SAFETY_KEYS = ("safety_score", "safety_category", "safety_emoji", "current_aqi", "current_temperature",
               "calculated_at")


def stops_from(plan: Plan, old: list[dict]) -> list[dict]:
    """The stop list older features read (map pins, zone alerts, guide downloads, the Home trip card): one stop
    per stay and visit with a position, and one per arrival of a leg (the station or city reached)."""
    keep = {d.get("id"): d for d in old or [] if isinstance(d, dict)}
    out = []
    for i, it in enumerate(plan.items):
        sp = it.spot()
        if sp is None or sp.lat is None or sp.lng is None:
            continue
        if it.kind == "travel":
            first = last = it.end or it.start
        else:
            first, last = it.start, it.end or it.start
        d = {
            "id": it.id, "name": sp.name if it.kind != "visit" or not it.title else it.title,
            "latitude": sp.lat, "longitude": sp.lng,
            "date_range_start": first, "date_range_end": last,
            "city": sp.city, "place_id": sp.gplace, "is_ai_suggestion": it.source == "saarthi",
            "kind": "arrive" if it.kind == "travel" else it.kind, "plan_item": it.id, "order_index": i,
        }
        prev = keep.get(it.id)
        if prev and prev.get("latitude") == sp.lat and prev.get("longitude") == sp.lng:
            d.update({k: prev[k] for k in SAFETY_KEYS if k in prev})
        out.append(d)
    return out


def _f(v: Any) -> Optional[float]:
    try:
        return float(v)
    except (TypeError, ValueError):
        return None


def absorb(plan: Optional[Plan], stops: list[dict]) -> Plan:
    """Takes changes made to the stop list the old way (the map screen, an older app, "Add to trip" in chat, a
    copied group trip) into the plan: new stops become visits, moved or renamed ones update their item, deleted
    ones remove it. Travel legs stay: deleting the arrival pin does not cancel a ticket."""
    plan = plan or Plan()
    by_id = {it.id: it for it in plan.items}
    seen: set[str] = set()
    added = []
    for d in stops or []:
        if not isinstance(d, dict):
            continue
        lat, lng = _f(d.get("latitude")), _f(d.get("longitude"))
        name = str(d.get("name") or "").strip()[:160]
        if lat is None or lng is None or not name:
            continue
        it = by_id.get(str(d.get("plan_item") or d.get("id") or ""))
        first, last = norm_when(d.get("date_range_start")), norm_when(d.get("date_range_end"))
        if it is not None:
            seen.add(it.id)
            if it.kind == "travel":
                continue
            sp = it.place or Spot(name=name)
            if (sp.lat, sp.lng) != (lat, lng) or (sp.name != name and it.title != name):
                sp = sp.model_copy(update={"name": name, "lat": lat, "lng": lng,
                                           "gplace": d.get("place_id") or sp.gplace,
                                           "city": d.get("city") or sp.city})
                if (it.place and (it.place.lat, it.place.lng) != (lat, lng)):
                    sp.place_id, sp.city_id = None, None
                it.place, it.title = sp, None
            if first and day_of(first) != day_of(it.start):
                it.state = it.actual_start = it.actual_end = it.by = None        # on another day it is open again
            # Dates changed the old way keep the item's times when the day is the same; an end left as it was
            # moves with the start (a visit moved to another day ends on that day).
            old_start, old_end = it.start, it.end
            if first and day_of(first) != day_of(it.start):
                shift = (day_of(first) - day_of(it.start)).days if day_of(it.start) else 0
                it.start = first if not has_time(old_start) else f"{first[:10]}{old_start[10:]}"
                if old_end and day_of(last) == day_of(old_end) and shift:
                    moved = (at(old_end) + timedelta(days=shift)).isoformat(timespec="minutes")
                    it.end = moved if has_time(old_end) else moved[:10]
                    continue
            if last and day_of(last) != day_of(it.end or it.start):
                it.end = last
            continue
        item = Item(id=str(d.get("id") or "")[:64] or new_id(), kind="visit",
                    place=Spot(name=name, lat=lat, lng=lng, city=(d.get("city") or None),
                               gplace=(d.get("place_id") or None)),
                    start=first, end=last if last != first else None,
                    source="saarthi" if d.get("is_ai_suggestion") else "stops")
        seen.add(item.id)
        added.append(item)
    kept = []
    for it in plan.items:
        sp = it.spot()
        drawn = sp is not None and sp.lat is not None and sp.lng is not None
        if it.id in seen or it.kind == "travel" or not drawn:
            kept.append(it)
    plan.items = kept + added
    return tidy(plan)


def shift(plan: Plan, days: int, first: date, last: Optional[date] = None, booked: bool = False,
          now: Optional[datetime] = None) -> tuple[int, list[Item]]:
    """Moves what begins from [first] on (up to [last]) by whole days, times stay; what was before [now] is over. The town or the stay they
    are in then gets longer or shorter by as much. What is booked keeps its date, because its ticket does, unless [booked] says those were
    changed as well. Returns how many moved and the booked ones that stayed."""
    def moved(v: Optional[str]) -> Optional[str]:
        t = at(v)
        return v if t is None else (t + timedelta(days=days)).isoformat(timespec="minutes")[:16 if has_time(v) else 10]

    today, open_ = now.date() if now else first, [it for it in plan.items if not it.state and it.status != "cancelled"]
    # On the way already, and no ride today that still takes them on: what begins today is where they are.
    there = any((day_of(it.start) or today) < today for it in plan.items) and not any(
        it.kind == "travel" and day_of(it.start) == today and not it.actual_start and (now is None or at(it.start, 23) > now) for it in open_)
    n, stayed, around = 0, [], []
    for it in plan.items:
        day = day_of(it.start)
        if day is None or (last and day > last) or it.state or it.status == "cancelled":
            continue
        if day < first or (there and first <= day == today and (it.kind == "stay" or it.town)):
            if last is None and (it.kind == "stay" or it.town) and (day_of(it.end) or day) >= first:
                around.append(it)
            continue
        if it.actual_start or (now and has_time(it.start) and at(it.start) < now):
            continue
        if (it.locked or it.ref) and not booked:
            stayed.append(it)
            continue
        it.start, it.end = moved(it.start), moved(it.end)
        n += 1
    for it in around if n else ():
        end = moved(it.end)
        if (booked or not (it.locked or it.ref)) and day_of(end) >= day_of(it.start):
            it.end = end
            n += 1
    return n, stayed


def shareable(plan: Plan) -> Plan:
    """The plan as group members may copy it: no booking references, seats, prices or notes, and not when they were where."""
    p = plan.model_copy(deep=True)
    for it in p.items:
        it.ref = it.seat = it.notes = it.price = None
        it.state = it.actual_start = it.actual_end = it.by = it.trip = None
    p.names = {}
    return p


# ------------------------------------------------------------------------------------------------- diffs

FIELDS = ("title", "mode", "origin", "to", "place", "start", "end", "carrier", "number", "seat", "ref", "status",
          "notes", "price")


def _spot_text(s: Optional[Spot]) -> Optional[str]:
    return s.name if s else None


def _value(it: Item, f: str) -> Any:
    v = getattr(it, f)
    return _spot_text(v) if isinstance(v, Spot) else (rupees(v) if f == "price" and v is not None else v)


def rupees(paise: int) -> str:
    """124500 -> "₹1,245", 12345678 -> "₹1,23,456.78"."""
    whole, part = divmod(paise, 100)
    head, tail = str(whole)[:-3], str(whole)[-3:]
    while head:
        head, tail = head[:-2], f"{head[-2:]},{tail}"
    return f"₹{tail}" + (f".{part:02d}" if part else "")


def when_text(v: Optional[str]) -> Optional[str]:
    t = at(v)
    if t is None:
        return None
    s = t.strftime("%a %d %b").replace(" 0", " ")
    return s + (t.strftime(", %I:%M %p").replace(" 0", " ").lower() if has_time(v) else "")


def same_item(a: Item, b: Item) -> bool:
    """The same booking or the same plan: one ticket read twice, one hotel from two screenshots, a journey first told without its day."""
    if a.kind != b.kind or a.town != b.town:
        return False
    if a.kind == "travel":
        if a.start and b.start and day_of(a.start) != day_of(b.start):
            return False
        if a.ref and b.ref and re.sub(r"\W", "", a.ref) == re.sub(r"\W", "", b.ref) and bool(a.start) == bool(b.start):
            return True
        if a.number and b.number and re.sub(r"\W", "", a.number).lower() == re.sub(r"\W", "", b.number).lower():
            return True
        return bool(a.to and b.to and a.origin and b.origin and _close(a.to, b.to) and _close(a.origin, b.origin) and a.mode == b.mode)
    sa, sb = a.place, b.place
    if not (sa and sb and _close(sa, sb)) or _namesakes(sa, sb):
        return False
    if a.kind == "stay":
        x0, x1 = day_of(a.start), day_of(a.end) or day_of(a.start)
        y0, y1 = day_of(b.start), day_of(b.end) or day_of(b.start)
        return x0 is None or y0 is None or not (x1 < y0 or y1 < x0)
    return day_of(a.start) == day_of(b.start) or a.start is None or b.start is None


def _namesakes(a: Spot, b: Spot) -> bool:
    """Side by side and yet two places: a lake's boat house and the garden across the road."""
    if a.place_id and a.place_id == b.place_id or a.gplace and a.gplace == b.gplace:
        return False
    from ..geo.names import same_place
    return not (same_place(a.name, b.name, a.city, b.city) or same_place(b.name, a.name, a.city, b.city))


def _close(a: Spot, b: Spot) -> bool:
    if a.place_id and b.place_id:
        return a.place_id == b.place_id
    if a.gplace and b.gplace and a.gplace == b.gplace:
        return True
    if None not in (a.lat, a.lng, b.lat, b.lng):
        from ..cities import km
        if km(a.lat, a.lng, b.lat, b.lng) < 0.25:
            return True
    n = lambda s: re.sub(r"[^a-z0-9]", "", (s or "").lower())  # noqa: E731
    return bool(n(a.name)) and (n(a.name) == n(b.name) or (a.code and b.code and a.code.upper() == b.code.upper()))


def _spans(base: Plan) -> dict[str, tuple[date, date]]:
    """The days of its trip, for everything that has none of its own."""
    from .split import GAP_DAYS, split
    slack = timedelta(days=GAP_DAYS)
    return {it.id: (t.start - slack, t.end + slack) for t in split(base, datetime.now()) if t.start and t.end
            for it in t.items if not (day_of(it.start) or day_of(it.end))}


def merge(base: Plan, incoming: list[Item]) -> tuple[Plan, list[dict]]:
    """[incoming] laid over [base]: a match fills in and corrects what the base item had (a ticket beats a note),
    anything else is added. Returns the new plan and one change per incoming item."""
    out = base.model_copy(deep=True)
    changes = []
    for it in [*out.items, *incoming]:
        _heads(it)
    spans = _spans(base) if base.items else {}

    def elsewhen(it: Item, new: Item) -> bool:
        """The lake they mean to see on this trip is not the one they saw on another, weeks away."""
        day, span = day_of(new.start) or day_of(new.end), spans.get(it.id)
        return bool(day and span and not span[0] <= day <= span[1])

    for new in incoming:
        match = next((it for it in out.items if same_item(it, new) and not elsewhen(it, new)), None)
        if match is None:
            new.id = new.id if new.id and all(new.id != it.id for it in out.items) else new_id()
            out.items.append(new)
            changes.append(change("add", None, new))
            continue
        before = match.model_copy(deep=True)
        for f in FIELDS:
            v = getattr(new, f)
            if v in (None, ""):
                continue
            cur = getattr(match, f)
            if cur in (None, "") or new.locked or (f in ("start", "end") and has_time(v) and not has_time(cur)):
                if isinstance(v, Spot) and isinstance(cur, Spot) and cur.lat is not None and v.lat is None:
                    continue
                setattr(match, f, v)
        match.locked = match.locked or new.locked
        c = change("update", before, match)
        changes.append(c if c["fields"] else change("same", before, match))
    return tidy(out), changes


def change(op: str, before: Optional[Item], after: Optional[Item]) -> dict:
    """One row of a preview: what it is, and for an update which fields move from what to what."""
    it = after or before
    fields = []
    if op == "update" and before and after:
        for f in FIELDS:
            a, b = _value(before, f), _value(after, f)
            if a != b:
                if f in ("start", "end"):
                    a, b = when_text(a), when_text(b)
                fields.append({"field": f, "before": a, "after": b})
    return {"op": op, "id": it.id, "kind": it.kind, "icon": it.icon(), "title": it.label(),
            "when": when_text(it.start), "fields": fields}


def diff(old: Plan, new: Plan) -> list[dict]:
    """Every difference between two plans, item by item (for Saarthi's proposals and the editor's preview)."""
    a = {it.id: it for it in old.items}
    b = {it.id: it for it in new.items}
    out = []
    for it in new.items:
        if it.id not in a:
            out.append(change("add", None, it))
        else:
            c = change("update", a[it.id], it)
            if c["fields"]:
                out.append(c)
    for it in old.items:
        if it.id not in b:
            out.append(change("remove", it, None))
    return out


def summary(plan: Plan, today: Optional[date] = None) -> dict:
    """Numbers for the top of the trip screen: days, cities, legs, nights booked."""
    days = sorted({d for it in plan.items for d in (day_of(it.start), day_of(it.end)) if d})
    cities = []
    for it in plan.items:
        sp = it.spot()
        c = (sp.city or (sp.name if it.kind == "travel" else None)) if sp else None
        if c and c not in cities:
            cities.append(c)
    nights = 0
    for it in plan.items:
        if it.kind == "stay":
            a, b = day_of(it.start), day_of(it.end)
            if a and b and b > a:
                nights += (b - a).days
    return {"from": days[0].isoformat() if days else None, "to": days[-1].isoformat() if days else None,
            "days": (days[-1] - days[0]).days + 1 if days else 0, "cities": cities[:8],
            "legs": sum(1 for it in plan.items if it.kind == "travel"), "nights": nights,
            "visits": sum(1 for it in plan.items if it.sight),
            "done": sum(1 for it in plan.items if it.sight and it.state == "done")}


def brief(plan: Plan, limit: int = 40) -> str:
    """The plan as lines a model can read and refer to by id."""
    lines = []
    for it in plan.items[:limit]:
        when = it.start or "no date"
        if it.kind == "travel":
            frm = it.origin.name if it.origin else "?"
            to = it.to.name if it.to else "?"
            extra = ", ".join(x for x in (it.carrier, it.number, f"seat {it.seat}" if it.seat else None, it.status,
                                          rupees(it.price) if it.price else None) if x)
            lines.append(f"[{it.id}] travel {it.mode}: {frm} -> {to}, {when} to {it.end or '?'}"
                         + (f" ({extra})" if extra else ""))
        else:
            sp = it.place
            where = f"{sp.name}" + (f", {sp.city}" if sp and sp.city else "") if sp else "?"
            lines.append(f"[{it.id}] {'town' if it.town else it.kind}: {where}, {when}" + (f" to {it.end}" if it.end else "")
                         + (f" ({it.state}{f', there from {it.actual_start}' if it.actual_start else ''})" if it.state else "")
                         + (f" ({rupees(it.price)})" if it.price else ""))
    return "\n".join(lines) or "(empty)"


def days_between(a: Optional[str], b: Optional[str]) -> Optional[int]:
    x, y = day_of(a), day_of(b)
    return (y - x).days if x and y else None


def gap_hours(a: Optional[str], b: Optional[str]) -> Optional[float]:
    x, y = at(a), at(b)
    if not (x and y and has_time(a) and has_time(b)):
        return None
    return (y - x) / timedelta(hours=1)


# ------------------------------------------------------------------------------------- the plan at one moment

@dataclass
class Moment:
    """The plan seen from one moment: what is on, what is still to come today, where they sleep, what is tomorrow."""
    now: datetime
    on: list[Item] = field(default_factory=list)
    today: list[Item] = field(default_factory=list)          # still to come, in order
    tomorrow: list[Item] = field(default_factory=list)
    stay: Optional[Item] = None                              # tonight's; until check-out also last night's
    later: Optional[Item] = None                             # the next thing when nothing comes today or tomorrow
    first: Optional[date] = None
    last: Optional[date] = None

    @property
    def travelling(self) -> Optional[Item]:
        return next((it for it in self.on if it.kind == "travel"), None)

    @property
    def next(self) -> Optional[Item]:
        return next((it for it in [*self.today, *self.tomorrow, self.later] if it), None)

    @property
    def over(self) -> bool:
        return self.last is not None and self.last < self.now.date() and not self.on


_LONGEST = {"flight": 6, "train": 14, "bus": 10}             # hours a leg without an arrival time may still be under way


def moment(plan: Plan, now: datetime) -> Moment:
    """[now]: local wall-clock time, as the plan writes it."""
    now = now.replace(tzinfo=None)
    day, m = now.date(), Moment(now=now)
    days = sorted(d for it in plan.items for d in (day_of(it.start), day_of(it.end)) if d)
    m.first, m.last = (days[0], days[-1]) if days else (None, None)
    for it in plan.items:
        if it.status == "cancelled" or it.state or it.town:
            continue
        a, b = at(it.start), at(it.end)
        d0, d1 = day_of(it.start), day_of(it.end) or day_of(it.start)
        if d0 is None:
            continue
        if it.kind == "stay":
            if d0 <= day < (d1 or d0) or d0 == day or (d1 == day and has_time(it.end) and b > now and m.stay is None):
                m.stay = it
            if d0 == day and has_time(it.start) and a > now:
                m.today.append(it)
            elif d0 == day + timedelta(days=1):
                m.tomorrow.append(it)
            elif d0 > day and m.later is None:
                m.later = it
            continue
        if has_time(it.start) and a <= now:
            until = b if has_time(it.end) else (arrives(it) or a + timedelta(hours=_LONGEST.get(it.mode or "", 4))) if it.kind == "travel" \
                else a + timedelta(hours=2)
            if now <= until:
                m.on.append(it)
        elif d0 == day:                                      # with a time still to come, or some time today
            m.today.append(it)
        elif d0 == day + timedelta(days=1):
            m.tomorrow.append(it)
        elif d0 > day and m.later is None:
            m.later = it
    return m


def town_at(plan: Plan, m: Moment) -> Optional[str]:
    """The town the plan has them in at this moment; None on the way, before the trip and when the plan does not say."""
    if m.travelling:
        return None
    if m.first and m.first > m.now.date():
        return None
    been = [it for it in plan.items if it.status not in ("cancelled", "waitlist") and it.state not in ("skipped", "missed") and it.spot() is not None
            and (at(it.end if it.kind == "travel" else it.start) or at(it.start) or datetime.max) <= m.now]
    here = m.stay or (been[-1] if been else (m.today[0] if m.today and m.today[0].kind != "travel" else None))
    sp = here.spot() if here else None
    if sp is None or m.over:
        return None
    return sp.city or (re.sub(r"\s+(?:junction|jn|city|railway station|airport|bus stand)\b.*$", "", sp.name, flags=re.I)
                       if here.kind == "travel" else None)
