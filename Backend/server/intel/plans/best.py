"""Ready plans for a town: which of its sights make a good day together.

The best of the town, a side of it ("Coonoor side"), and days about one thing (temples, views, with children, under a roof). They come out
of the guide by themselves; the tours people sell there (read.py) lift the places they all go to. A plan is a pool of places with their
weights, never a fixed timetable: draft.py chooses and times them for the day, the length and the people asked for. What is kept with it is
how such a day usually goes, so that a list can be shown at once."""
from __future__ import annotations

import asyncio
import logging
import re
from collections import Counter
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Any, Iterable, Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km, norm
from ..geo import towns
from ..kb import serves
from ..models import BestPlan, City, Fact, Place, PlanSource
from ..now import OUTDOOR
from . import draft
from .draft import AROUND_KM, NOT_SIGHTS, Ask, Made, Town
from .when import When

logger = logging.getLogger(__name__)
RULE = 2                                                # goes up when plans are to be made anew
ANEW = timedelta(days=7)
POOL = 24                                               # places a day is chosen from
LEAST = 3                                               # sights that make a day
SAME = 0.6                                              # two days with so much in common are one
SIDE_KM, LINK_KM = 6.5, 6.0                             # a side begins so far from the middle; its sights are so close to each other
OWN_KM = 2.0                                            # a sight so much closer to the next town belongs to that one
ENOUGH = 6                                              # a town with so many sights of its own needs none of its neighbour's to be shown at its best
KNOWN = 0.1                                             # less known than this is only a name on a map
MEALS = {"lunch", "dinner"}
_NO_SIGHT = re.compile(r"\b(?:shop|stores?|school|college|office|cemetery|graveyard|hospital|clinic|travels|tours?|agency|academy|parking|bus stand|station|entrance|"
                       r"ticket|toilets?|reser\w* area)\b", re.I)
_ROOF = re.compile(r"\b(?:museum|gallery|factory|palace|mahal|wax|planetarium|aquarium|science|library|theatre|auditorium|market|bazaa?r|mall|emporium|temple|"
                   r"church|cathedral|basilica|mosque|masjid|monastery|gurdwara|gurudwara|mandir|house|haveli)\b", re.I)
_OPEN_AIR = {"gardens", "views", "treks", "water", "falls", "beaches", "wildlife", "adventure"}


@dataclass(frozen=True)
class Theme:
    key: str
    title: str                                          # {} is the town
    icon: str
    dims: tuple[str, ...]                               # me/taste.py
    least: float = serves.ALSO                          # a church between flowers is no day of gardens, a fort with a view is one of views


THEMES = (
    Theme("history", "Forts, palaces and old {}", "account_balance", ("history",)),
    Theme("temples", "Temples and holy places", "temple_hindu", ("temples",)),
    Theme("views", "Views, falls and lakes", "landscape", ("views", "falls", "water", "beaches")),
    Theme("green", "Gardens and wildlife", "park", ("gardens", "wildlife"), serves.MAIN),
    Theme("family", "A day with children", "family_restroom", ("family", "rides", "wildlife", "gardens")),
    Theme("photos", "The places for photos", "photo_camera", ("photos", "views")),
    Theme("markets", "Markets and life in {}", "storefront", ("markets", "local_life", "street_food", "shows")),
    Theme("active", "Treks and adventure", "hiking", ("treks", "adventure"), serves.MAIN),
)


@dataclass
class Pool:
    key: str
    title: str
    icon: str
    weights: dict[int, float]                           # place id: how much it belongs to this day
    dims: tuple[str, ...] = ()
    alike: bool = False
    roof: bool = False                                  # nothing in it needs dry weather
    places: list = field(default_factory=list)


async def sights(s: AsyncSession, city: City, limit: int = 160) -> list[Place]:
    """What there is to see around a town, also of the towns next to it that have a guide."""
    d = AROUND_KM / 111.0
    rows = (await s.execute(select(Place).where(
        Place.status == "active", Place.lat.between(city.lat - d, city.lat + d), Place.lng.between(city.lng - d * 1.1, city.lng + d * 1.1),
        Place.category.notin_(NOT_SIGHTS)).order_by(Place.popularity.desc()).limit(2 * limit))).scalars()
    return [p for p in rows if km(p.lat, p.lng, city.lat, city.lng) <= AROUND_KM and not _NO_SIGHT.search(p.name)][:limit]


async def toured(s: AsyncSession, city: City) -> dict[int, float]:
    """How often the tours sold there go to a place, 0 to 1; empty while fewer than three of them were read."""
    rows = (await s.execute(select(PlanSource.offers).where(PlanSource.city_id == city.id, PlanSource.state == "live"))).scalars()
    tours = [{x.get("place_id") for x in o.get("stops") or [] if x.get("place_id")} for offers in rows for o in offers or [] if not o.get("hidden")]
    tours = [t for t in tours if len(t) >= 2]
    count = Counter(i for t in tours for i in t)
    return {i: n / len(tours) for i, n in count.items()} if len(tours) >= 3 else {}


def _worth(p: Any, often: dict[int, float]) -> float:
    """How much a sight is worth seeing at all: how well it is known, and whether the tours go there."""
    return min(1.0, 0.75 * (p.popularity or 0) + 0.5 * often.get(p.id, 0.0))


def _sides(places: list, city: Any) -> list[list]:
    """The sights out of town in groups that lie together."""
    out = [p for p in places if km(p.lat, p.lng, city.lat, city.lng) >= SIDE_KM]
    groups: list[list] = []
    for p in out:
        close = [g for g in groups if any(km(p.lat, p.lng, x.lat, x.lng) <= LINK_KM for x in g)]
        groups = [g for g in groups if not any(g is c for c in close)] + [[p, *(x for g in close for x in g)]]
    return [sorted(g, key=lambda p: -(p.popularity or 0)) for g in groups if len(g) >= LEAST]


def _side_name(group: list, city: Any) -> str:
    lat, lng = sum(p.lat for p in group) / len(group), sum(p.lng for p in group) / len(group)
    town = towns.near(lat, lng, 5.0)
    if town is not None and norm(town.name) not in {norm(a) for a in [city.name, *(city.aliases or [])]}:
        return f"The {town.name} side"
    return f"Around {group[0].name}"


async def neighbours(s: AsyncSession, city: City) -> list[City]:
    """The other towns around that have a guide, and so days of their own."""
    d = 2 * AROUND_KM / 111.0
    rows = (await s.execute(select(City).where(City.id != city.id, City.kb_version > 0, City.kind != "destination_area",
                                               City.lat.between(city.lat - d, city.lat + d), City.lng.between(city.lng - d * 1.1, city.lng + d * 1.1)))).scalars()
    return [c for c in rows if km(c.lat, c.lng, city.lat, city.lng) >= 5.0]


def pools(places: list, city: Any, often: dict[int, float], others: Iterable[Any] = ()) -> list[Pool]:
    """The days a town could offer, the most general first. [others]: the towns next to it. Mathura's best day is not Agra's: what lies nearer
    to one of them counts half, and is not among the best of a town with enough of its own."""
    others = list(others)
    theirs = {p.id for p in places if any(km(p.lat, p.lng, c.lat, c.lng) + OWN_KM < km(p.lat, p.lng, city.lat, city.lng) for c in others)}
    worth = {p.id: _worth(p, often) * (0.5 if p.id in theirs else 1.0) for p in places}
    places = sorted((p for p in places if worth[p.id] >= KNOWN), key=lambda p: -worth[p.id])
    own = [p for p in places if p.id not in theirs]
    top = own if len(own) >= ENOUGH else places
    out = [Pool("best", f"The best of {city.name}", "auto_awesome", {p.id: worth[p.id] for p in top[:POOL]})]
    for g in _sides(places, city):
        out.append(Pool(f"side:{g[0].id}", _side_name(g, city), "explore", {p.id: 0.4 + 0.6 * worth[p.id] for p in g[:POOL]}))
    for t in THEMES:
        fits = {p.id: max((v for k, v in serves.of(p).items() if k in t.dims), default=0.0) for p in places}
        chosen = sorted((p for p in places if fits[p.id] >= t.least), key=lambda p: -(fits[p.id] + worth[p.id]))[:POOL]
        out.append(Pool(f"for:{t.key}", t.title.format(city.name), t.icon, {p.id: 0.5 * fits[p.id] + 0.5 * worth[p.id] for p in chosen}, t.dims, alike=True))
    dry = [p for p in places if p.category in ("museum", "market", "shopping", "religious") or p.category not in (*OUTDOOR, "trek") and _ROOF.search(p.name)
           and not {k for k, v in serves.of(p).items() if v == serves.MAIN} & _OPEN_AIR and not re.search(r"\bboat|\blight ?house", p.name, re.I)]
    out.append(Pool("roof", "For a rainy day", "umbrella", {p.id: worth[p.id] for p in dry[:POOL]}, roof=True))
    byid = {p.id: p for p in places}
    for x in out:
        x.places = [byid[i] for i in x.weights]
    return [x for x in out if len(x.weights) >= LEAST]


def ask_of(body: dict, days: tuple[date, ...], **more: Any) -> Ask:
    """The question for draft.py that a kept plan stands for."""
    weights = {int(i): float(w) for i, w in (body.get("pool") or {}).items()}
    return Ask(When(days, more.pop("start", None), more.pop("end", None), True), only={f"p{i}" for i in weights} | MEALS, fits=weights,
               alike=bool(body.get("alike")), **more)


def usual_day(today: date) -> date:
    """A day on which hardly anything is closed: the Wednesday after tomorrow."""
    return today + timedelta(days=(2 - today.weekday() - 2) % 7 + 2)


def _seen(m: Made) -> list:
    return [v for v in m.plan.visits if v.stop.kind not in ("meal", "leave")]


def _kept(x: Pool, m: Made) -> dict:
    visits = _seen(m)
    costs = [t for v in visits if (t := m.about.get(v.stop.key, {}).get("ticket")) is not None]
    ways = [v.way for v in m.plan.visits if v.way is not None]
    return {"icon": x.icon, "dims": list(x.dims), "alike": x.alike, "roof": x.roof, "pool": {str(i): round(w, 3) for i, w in x.weights.items()},
            "stops": [int(v.stop.key[1:]) for v in visits], "start": visits[0].start, "end": m.plan.visits[-1].end, "km": round(sum(w.km for w in ways), 1),
            "travel_min": sum(w.minutes for w in ways), "tickets": sum(costs) if costs else None, "tickets_known": len(costs)}


def work_out(town: Town, found: list[Pool], today: date) -> list[tuple[Pool, dict]]:
    """How each of these days usually goes; those that are no day, or the same as an earlier one, fall away."""
    day, out = usual_day(today), []
    for x in found:
        body = {"pool": x.weights, "alike": x.alike}
        made = draft.work_out(town, ask_of(body, (day,)), now=datetime.combine(today, datetime.min.time()))[0]
        stops = {v.stop.key for v in _seen(made)}
        if len(stops) < LEAST:
            continue
        kept = _kept(x, made)
        if x.key != "roof" and any(len({*kept["stops"]} & {*k["stops"]}) / len({*kept["stops"]} | {*k["stops"]}) >= SAME for _, k in out):
            continue
        out.append((x, kept))
    return out


async def facts_of(s: AsyncSession, ids: Iterable[int], topics: Iterable[str] = ("hours", "tickets", "duration", "best_time")) -> dict[int, list]:
    out: dict[int, list] = {}
    for f in (await s.execute(select(Fact).where(Fact.place_id.in_(list(ids)), Fact.status.in_(("active", "conflicting")), Fact.topic.in_(list(topics)))
                              .order_by(Fact.confidence.desc()))).scalars():
        out.setdefault(f.place_id, []).append(f)
    return out


def due(rows: Iterable[BestPlan], city: City, now: datetime) -> bool:
    """Whether a town's plans are to be made anew: never made, a week old, or its guide has changed since."""
    rows = list(rows)
    return not rows or any((r.body or {}).get("rule") != RULE or r.made_at < now - ANEW or (r.body or {}).get("guide") != city.kb_version for r in rows if not r.by_hand)


async def make(s: AsyncSession, city: City, now: Optional[datetime] = None) -> dict:
    """Makes a town's plans, or makes them anew. What the developer changed or hid stays as it is."""
    now = now or datetime.now(timezone.utc)
    places = draft._once(await sights(s, city), {}, [city.name, *(city.aliases or [])])
    rows = {r.key: r for r in (await s.execute(select(BestPlan).where(BestPlan.city_id == city.id))).scalars()}
    if len(places) < LEAST:
        return {"places": len(places), "plans": 0}
    town = Town(city, places, facts=await facts_of(s, [p.id for p in places]))
    made = await asyncio.to_thread(work_out, town, pools(places, city, await toured(s, city), await neighbours(s, city)), now.astimezone(draft.IST).date())
    for x, body in made:
        r = rows.get(x.key)
        if r is None:
            r = rows[x.key] = BestPlan(city_id=city.id, key=x.key, state="live")
            s.add(r)
        if r.by_hand:
            continue
        r.title, r.body, r.made_at = x.title[:120], {**body, "rule": RULE, "guide": city.kb_version}, now
        r.state = "live" if r.state == "old" else r.state
    for key, r in rows.items():
        if key not in {x.key for x, _ in made} and not r.by_hand and r.state != "hidden":
            r.state, r.made_at, r.body = "old", now, {**(r.body or {}), "rule": RULE, "guide": city.kb_version}
    await s.commit()
    logger.info("best plans of %s: %d from %d sights", city.name, len(made), len(places))
    return {"places": len(places), "plans": len(made)}
