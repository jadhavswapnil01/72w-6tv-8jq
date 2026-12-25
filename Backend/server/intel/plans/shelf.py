"""What the app gets of the ready plans (best.py): the list of a town, one plan for a day, and how to arrange it (the offers of read.py).

The list is the same for everybody and kept for a few minutes; only its order follows what somebody likes."""
from __future__ import annotations

import logging
import time
from datetime import date, datetime, timedelta
from typing import Any, Iterable, Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import holidays_in
from ..chat.blocks import CATEGORY_ICONS
from ..common import cache
from ..kb import pictures
from ..me import taste as T
from ..models import BestPlan, City, Place, PlanReport, PlanSource
from ..now import _zones_near
from . import best, draft, verdict
from .draft import AROUND_KM, IST

logger = logging.getLogger(__name__)
KEEP_S = 600
WHOSE = {"everyone": {}, "parents": {"pace": "easy", "gentle": True}, "children": {"pace": "easy", "gentle": True}}
HALF_MIN = 285                                          # half a day
ENOUGH = 2                                              # so many travellers say an offer is wrong, and it goes


def _hhmm(m: Optional[int]) -> Optional[str]:
    return None if m is None else f"{m // 60 % 24:02d}:{m % 60:02d}"


def _stop(p: Place) -> dict:
    return {k: v for k, v in {"place_id": p.id, "name": p.name, "category": p.category, "icon": CATEGORY_ICONS.get(p.category, "place"),
                              "lat": p.lat, "lng": p.lng, "picture": pictures.shown(p)}.items() if v is not None}


async def _around(s: AsyncSession, city: City, now: datetime) -> tuple[dict, list]:
    """The forecast and the areas to avoid."""
    from ..chat import live
    try:
        weather = await live.days(city.lat, city.lng)
    except Exception as exc:  # noqa: BLE001 - a plan without the weather is still a plan
        logger.info("best plans: no forecast (%s)", type(exc).__name__)
        weather = {}
    return weather, await _zones_near(s, [(city.lat, city.lng, AROUND_KM)], now.replace(tzinfo=now.tzinfo or IST))


# ------------------------------------------------------------------------------------------------------ offers

async def offers(s: AsyncSession, city_id: int, states: Iterable[str] = ("live",)) -> list[dict]:
    """The tours and cars sold there, the state's own first, then by price."""
    out = []
    for src in (await s.execute(select(PlanSource).where(PlanSource.city_id == city_id, PlanSource.state.in_(list(states))))).scalars():
        for n, o in enumerate(src.offers or []):
            if not o.get("hidden"):
                out.append({**{k: v for k, v in o.items() if v not in (None, [], "")}, "id": f"{src.id}-{n}", "kind": src.kind, "site": src.site, "url": src.url,
                            "contact": src.contact, "seen_on": src.seen_on.isoformat() if src.seen_on else None})
    return sorted(out, key=lambda o: (o["kind"] != "government", not o.get("stops"), (o.get("prices") or [{"amount": 1e9}])[0]["amount"]))


def fitting(found: list[dict], stops: set[int]) -> list[dict]:
    """Which of them arrange a day with these stops: tours that go to at least half of it or lie within it, and cars by the day."""
    out = []
    for o in found:
        ids = {x.get("place_id") for x in o.get("stops") or []} - {None}
        both = len(ids & stops)
        if not ids and o.get("how") in ("car", "jeep", "auto") or both >= 2 and (both >= len(stops) / 2 or both >= 0.6 * len(ids)):
            out.append({**o, "covers": both})
    return sorted(out, key=lambda o: (-o["covers"], o["kind"] != "government"))[:8]


async def report(s: AsyncSession, uid: str, offer: str, what: str, now: datetime) -> bool:
    """Somebody says a number or a price is wrong. True when the offer goes from the lists with it."""
    src = await s.get(PlanSource, int(offer.partition("-")[0]))
    if src is None:
        return False
    row = await s.get(PlanReport, (src.id, uid))
    if row is None:
        s.add(PlanReport(source_id=src.id, user_id=uid, what=what, at=now))
    else:
        row.what, row.at = what, now
    await s.flush()
    many = (await s.execute(select(func.count()).select_from(PlanReport).where(PlanReport.source_id == src.id))).scalar_one()
    if gone := many >= ENOUGH and src.state == "live":
        src.state, src.why = "hidden", f"{many} travellers say it is wrong: {what}"
    await s.commit()
    return bool(gone)


# ---------------------------------------------------------------------------------------------------- the list

async def plans_of(s: AsyncSession, city: City) -> list[BestPlan]:
    """The plans of a town; the first who asks has them made, which takes less than a second."""
    asked = select(BestPlan).where(BestPlan.city_id == city.id, BestPlan.state == "live").order_by(BestPlan.id)
    rows = list((await s.execute(asked)).scalars())
    if not rows and not (await s.execute(select(BestPlan.id).where(BestPlan.city_id == city.id).limit(1))).first():
        await best.make(s, city)
        rows = list((await s.execute(asked)).scalars())
    return rows


async def _listing(s: AsyncSession, city: City, now: datetime) -> dict:
    rows = await plans_of(s, city)
    ids = {i for r in rows for i in (r.body or {}).get("stops") or []}
    places = {p.id: p for p in (await s.execute(select(Place).where(Place.id.in_(ids), Place.status == "active"))).scalars()} if ids else {}
    facts = await best.facts_of(s, ids, ("hours",)) if ids else {}
    weather, zones = await _around(s, city, now) if rows else ({}, [])
    found = await offers(s, city.id)
    out = []
    for r in rows:
        b = r.body or {}
        stops = [places[i] for i in b.get("stops") or [] if i in places]
        if len(stops) < 2:
            continue
        looks = verdict.week([(p, facts.get(p.id, [])) for p in stops], city=city, weather=weather, zones=zones, now=now, roof=bool(b.get("roof")))
        ways = fitting(found, {p.id for p in stops})
        prices = [{**o["prices"][0], "how": o.get("how")} for o in ways if o.get("prices")]
        out.append({k: v for k, v in {
            "id": r.id, "key": r.key, "title": r.title, "icon": b.get("icon"), "dims": b.get("dims"), "stops": [_stop(p) for p in stops],
            "start": _hhmm(b.get("start")), "end": _hhmm(b.get("end")), "km": b.get("km"), "travel_min": b.get("travel_min"), "tickets": b.get("tickets"),
            "from": min((p for p in prices if p["per"] == "person"), key=lambda p: p["amount"], default=None) or (prices[0] if prices else None),
            "verdict": verdict.said(looks, now, roof=bool(b.get("roof")), holiday=False)}.items() if v is not None})
    day = now.date() + timedelta(days=int(now.hour * 60 + now.minute >= verdict.LATE))
    return {"holiday": verdict.of_holiday(day, city.state), "city": {"id": city.id, "name": city.name, "state": city.state, "lat": city.lat, "lng": city.lng}, "plans": out, "offers": found}


async def listing(s: AsyncSession, city: City, now: datetime, taste: Optional[T.Taste] = None, with_offers: bool = True) -> dict:
    """All plans of a town, what they like first after the best of the town."""
    late = now.hour * 60 + now.minute >= verdict.LATE
    out = await cache.cached(cache.key("bestplans", city.id, now.date().isoformat(), int(late)), KEEP_S, lambda: _listing(s, city, now), keep=lambda v: bool(v.get("plans")))
    plans = [dict(p) for p in out["plans"]]
    if not with_offers:
        out = {**out, "offers": []}
        for p in plans:
            p.pop("from", None)
    if taste is not None and not taste.blank:
        fits = {p["id"]: T.fit(T.Thing(p["key"], {d: 1.0 for d in p.get("dims") or []}, 0.0, 0.0), taste) for p in plans if p.get("dims")}
        for p in plans:
            if (f := fits.get(p["id"])) is not None and f.reason and f.score > 0:
                p["why"] = f.reason
        plans.sort(key=lambda p: (p["key"] != "best", -(fits[p["id"]].score if p["id"] in fits else 0.0)))
    return {**out, "plans": plans}


async def fresh_list(city_id: int) -> None:
    """After a change by hand the list is made anew at once."""
    day = datetime.now(IST).date().isoformat()
    try:
        await cache.droppable().delete(*(cache.key("bestplans", city_id, day, late) for late in (0, 1)))
    except Exception as exc:  # noqa: BLE001 - it is old in ten minutes anyway
        logger.info("best plans: the kept list stays (%s)", type(exc).__name__)


# ---------------------------------------------------------------------------------------------------- one plan

def _span(length: str, day: date, now: datetime, start: Optional[int]) -> tuple[tuple[date, ...], Optional[int], Optional[int]]:
    """The days, and from when to when. Half a day today begins when they ask."""
    if length == "two":
        return (day, day + timedelta(days=1)), start, None
    if length == "half":
        begin = start if start is not None else max(9 * 60, now.hour * 60 + now.minute) if day == now.date() else 9 * 60
        return (day,), begin, min(begin + HALF_MIN, 22 * 60)
    return (day,), start, None


def _for(body: dict, places: dict[int, Place], whom: str) -> dict:
    """With children, what is made for them comes first."""
    from ..kb import serves
    if whom != "children":
        return body
    pool = {i: min(1.0, w + (0.25 if int(i) in places and {"family", "rides", "wildlife", "gardens", "beaches"} & {*serves.of(places[int(i)])} else 0))
            for i, w in (body.get("pool") or {}).items()}
    return {**body, "pool": pool}


async def one(s: AsyncSession, r: BestPlan, city: City, day: date, now: datetime, *, length: str = "day", whom: str = "everyone", start: Optional[int] = None,
              here: Optional[tuple[float, float]] = None, trip: Any = None, diet: str = "", needs: Optional[dict] = None, with_offers: bool = True) -> dict:
    """The plan worked out for a day: its card, whether that day is right, the week around it and how to arrange it."""
    began, body = time.monotonic(), r.body or {}
    ids = [int(i) for i in body.get("pool") or {}]
    places = {p.id: p for p in (await s.execute(select(Place).where(Place.id.in_(ids)))).scalars()}
    days, begin, end = _span(length, day, now, start)
    more = {**(needs or {}), **WHOSE.get(whom, {})}
    ask = best.ask_of(_for(body, places, whom), days, start=begin, end=end, diet=diet, **{k: v for k, v in more.items() if k in ("pace", "gentle") and v})
    town, made = await draft.draft(s, city, ask, now=now, here=here, plan=trip)
    card = draft.card(town, made, title=r.title, diet=diet)
    seen = [v.stop for m in made for v in m.plan.visits if v.stop.key.startswith("p")]
    stops = [(places[i], town.facts.get(i, [])) for x in seen if (i := int(x.key[1:])) in places]
    usual = [(places[i], town.facts.get(i, [])) for i in body.get("stops") or [] if i in places]
    weather = town.weather or (await _around(s, city, now))[0] if (day - now.date()).days <= 9 else {}
    looks = verdict.week(usual or stops, city=city, weather=weather, zones=town.zones, now=now, asked=day, roof=bool(body.get("roof")))
    found = await offers(s, city.id) if with_offers else []
    if card:
        card["asked"] = {k: v for k, v in {"pace": ask.pace, "start": begin, "end": end}.items() if v is not None}
    logger.info("best plan %s for %s in %.1f s", r.key, city.name, time.monotonic() - began)
    return {"plan": {"id": r.id, "key": r.key, "title": r.title, "icon": body.get("icon"), "city": {"id": city.id, "name": city.name, "state": city.state}},
            "card": card or None, "notes": [n["text"] for m in made for n in m.notes] if not card else [],
            "verdict": verdict.said(looks, now, asked=day, roof=bool(body.get("roof"))),
            "week": [{k: v for k, v in {"date": x.day.isoformat(), "good": round(x.score, 2), "rain_pct": x.rain, "closed": x.closed[:3], "holiday": x.holiday,
                                        "icon": (weather.get(x.day.isoformat()) or {}).get("icon"), "avoid": bool(x.zone) or None}.items() if v not in (None, [])}
                     for x in looks],
            "holiday": holidays_in.on(day, city.state), "offers": fitting(found, {p.id for p, _ in stops}),
            "tickets": {"sum": (card.get("totals") or {}).get("cost") if card else None, "known": sum(1 for m in made for v in m.plan.visits
                        if m.about.get(v.stop.key, {}).get("ticket") is not None), "of": len(stops)}}


__all__ = ["fitting", "fresh_list", "listing", "offers", "one", "plans_of", "report"]
