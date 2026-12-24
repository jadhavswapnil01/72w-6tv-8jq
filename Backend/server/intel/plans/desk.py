"""Developer > Trip plans: the ready plans of each town and what was read about tours there. Hide, name, correct, publish."""
from __future__ import annotations

from datetime import datetime
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import cities
from ..models import BestPlan, City, Place, PlanReport, PlanSource
from . import shelf
from .draft import IST
from .schema import LEAST, MOST, phone

_LAST = {"live": 0, "draft": 0, "found": 1, "hidden": 2, "empty": 3, "failed": 3, "refused": 3}


async def towns(s: AsyncSession) -> list[dict]:
    """Every town in use, those with drafts to look at first."""
    plans = dict((await s.execute(select(BestPlan.city_id, func.count()).where(BestPlan.state == "live").group_by(BestPlan.city_id))).all())
    found: dict[int, dict[str, int]] = {}
    for c, state, n in (await s.execute(select(PlanSource.city_id, PlanSource.state, func.count()).group_by(PlanSource.city_id, PlanSource.state))).all():
        found.setdefault(c, {})[state] = n
    rows = {c.id: c for c in await cities.active_cities(s, limit=60)}
    more = [i for i in {*plans, *found} if i not in rows]
    if more:
        rows.update({c.id: c for c in (await s.execute(select(City).where(City.id.in_(more)))).scalars()})
    out = [{"id": c.id, "name": c.name, "state": c.state, "plans": plans.get(c.id, 0), "pages": sum(f.values()), "live": f.get("live", 0), "drafts": f.get("draft", 0),
            "waiting": f.get("found", 0), "searched_at": ((c.meta or {}).get("plans") or {}).get("searched_at")} for c in rows.values() if (f := found.get(c.id, {})) is not None]
    return sorted(out, key=lambda t: (-t["drafts"], -t["live"], t["name"]))


async def town(s: AsyncSession, city: City) -> dict:
    plans = list((await s.execute(select(BestPlan).where(BestPlan.city_id == city.id, BestPlan.state != "old").order_by(BestPlan.id))).scalars())
    ids = {i for p in plans for i in (p.body or {}).get("stops") or []}
    names = dict((await s.execute(select(Place.id, Place.name).where(Place.id.in_(ids)))).all()) if ids else {}
    told = dict((await s.execute(select(PlanReport.source_id, func.count()).group_by(PlanReport.source_id))).all())
    sources = sorted((await s.execute(select(PlanSource).where(PlanSource.city_id == city.id))).scalars(), key=lambda x: (_LAST.get(x.state, 3), x.state != "draft", x.id))
    return {"city": {"id": city.id, "name": city.name, "state": city.state},
            "plans": [{"id": p.id, "key": p.key, "title": p.title, "state": p.state, "by_hand": p.by_hand, "icon": (p.body or {}).get("icon"),
                       "stops": [names[i] for i in (p.body or {}).get("stops") or [] if i in names], "km": (p.body or {}).get("km")} for p in plans],
            "sources": [{"id": x.id, "site": x.site, "url": x.url, "title": x.title, "kind": x.kind, "state": x.state, "why": x.why, "contact": x.contact, "offers": x.offers or [],
                         "seen_on": x.seen_on.isoformat() if x.seen_on else None, "read_at": x.read_at.isoformat() if x.read_at else None, "reports": told.get(x.id, 0)}
                        for x in sources]}


async def change_plan(s: AsyncSession, plan_id: int, *, title: Optional[str] = None, hidden: Optional[bool] = None, anew: bool = False) -> Optional[int]:
    """What is changed here stays; [anew] gives the plan back to the machine. The town's id, None when there is no such plan."""
    p = await s.get(BestPlan, plan_id)
    if p is None:
        return None
    if title:
        p.title, p.by_hand = title.strip()[:120], True
    if hidden is not None:
        p.state = "hidden" if hidden else "live"
    if anew:
        p.by_hand, p.body = False, {**(p.body or {}), "rule": 0}
    await s.commit()
    await shelf.fresh_list(p.city_id)
    return p.city_id


async def change_source(s: AsyncSession, source_id: int, *, state: Optional[str] = None, offer: Optional[int] = None, hidden: Optional[bool] = None,
                        amount: Optional[int] = None, number: Optional[str] = None) -> Optional[int]:
    """Publishes or hides a page, one of its offers, or corrects a price or the phone number."""
    x = await s.get(PlanSource, source_id)
    if x is None:
        return None
    offers = [dict(o) for o in x.offers or []]
    if offer is not None:
        if not 0 <= offer < len(offers):
            return None
        if hidden is not None:
            offers[offer]["hidden"] = hidden
        if amount is not None and offers[offer].get("prices"):
            first = dict(offers[offer]["prices"][0])
            if not LEAST[first["per"]] <= amount <= MOST[first["per"]]:
                raise ValueError("not what such a day costs")
            offers[offer]["prices"] = [{**first, "amount": amount, "top": None, "seen_on": datetime.now(IST).date().isoformat()}, *offers[offer]["prices"][1:]]
        x.offers = offers
    if number is not None and x.contact:
        if number and phone(number) is None:
            raise ValueError("not an Indian number")
        x.contact = {**x.contact, "phone": phone(number) if number else None}
    if state is not None:
        x.state, x.why = state, None if state == "live" else x.why
        if state == "live":                             # looked at: what travellers said before counts no more
            for r in (await s.execute(select(PlanReport).where(PlanReport.source_id == x.id))).scalars():
                await s.delete(r)
    await s.commit()
    await shelf.fresh_list(x.city_id)
    return x.city_id
