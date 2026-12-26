"""The town guides as the developer sees them, and what they can do with them.

How far each guide is, what is built next and why, what every step took, cost and brought, and the raw content with where it
came from. Pausing, hiding and deleting act on one town:
  paused   the builder leaves it alone; what is written stays and is offered
  hidden   nobody is offered it, Saarthi does not answer from it, and phones that have it put it away. It comes back as it was
  deleted  everything written goes. A town in use gets a new guide, from the beginning
"""
from __future__ import annotations

import os
from datetime import datetime, timedelta, timezone
from typing import Any, Optional

from sqlalchemy import delete, func, or_, select
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..cities import in_use, note, using
from ..common import cache
from ..models import City, Fact, GuideSection, KbChunk, KbSource, KbStep, KbVideo, Place
from . import build, export, guide, pictures, vectors
from .topics import GUIDE_SECTIONS

PAGE = 40
KEEP = timedelta(days=60)                          # how long steps are remembered
BROKE_OFF = timedelta(seconds=build.STEP_SECONDS + 900)
WRITTEN = 200                                      # letters a section needs to count


def _iso(t: Optional[datetime]) -> Optional[str]:
    return t.isoformat() if t else None


# ------------------------------------------------------------------------------------------------------- steps

def _step(x: KbStep, now: datetime) -> dict:
    models = [m for g in x.stages or [] for m in (g.get("models") or {}).values()]
    lost = x.state in ("asked", "running") and now - x.at > BROKE_OFF
    return {"id": x.id, "at": _iso(x.at), "state": "lost" if lost else x.state, "why": x.why, "section": x.section, "took_s": x.took_s,
            "stages": x.stages or [], "gained": x.gained or {}, "error": x.error,
            "calls": sum(m[0] for m in models), "tokens": sum(m[1] + m[2] for m in models)}


async def _steps(s: AsyncSession, city_id: int, n: int = 20) -> list[dict]:
    now = datetime.now(timezone.utc)
    return [_step(x, now) for x in (await s.execute(select(KbStep).where(KbStep.city_id == city_id).order_by(
        KbStep.at.desc(), KbStep.id.desc()).limit(n))).scalars()]


async def clean() -> int:
    """Steps older than two months go."""
    async with db.session() as s:
        gone = (await s.execute(delete(KbStep).where(KbStep.at < datetime.now(timezone.utc) - KEEP))).rowcount
        await s.commit()
    return gone


# ------------------------------------------------------------------------------------------------------- lists

def _row(c: City, n: dict, state: str, **more) -> dict:
    m = c.meta or {}
    return {"city_id": c.id, "name": c.name, "region": c.state, "state": state, "sections": n["sections"], "of": len(GUIDE_SECTIONS),
            "places": n["places"], "cards": n["cards"], "facts": n["facts"], "videos": n["videos"], "bytes": m.get("kb_pack_bytes"), "vectors": m.get("kb_vec"),
            "version": build.written(c), "refreshed_at": _iso(c.kb_refreshed_at), "in_use": in_use(c), "trips": c.trip_count or 0,
            "next_trip": c.next_trip_start.isoformat() if c.next_trip_start else None, **more}


def _state(c: City, running: set[int], order: list[int], n: dict) -> str:
    """hidden | paused | running | next | queued | aside | writing | part | ready | hold"""
    m = c.meta or {}
    if m.get("kb_hidden") is not None:
        return "hidden"
    if c.id in running:
        return "running"
    if m.get("kb_paused"):
        return "paused"
    if c.id in order:
        return "next" if order[0] == c.id else "queued"
    if build.set_aside(c):
        return "aside"
    if not in_use(c):
        return "hold"
    return "ready" if n["sections"] >= build.FULL_SECTIONS else "part" if build.written(c) else "writing"


async def _running(s: AsyncSession) -> dict[int, KbStep]:
    return {x.city_id: x for x in (await s.execute(select(KbStep).where(
        KbStep.state.in_(("asked", "running")), KbStep.at > datetime.now(timezone.utc) - BROKE_OFF).order_by(KbStep.at))).scalars()}


async def overview(s: AsyncSession) -> dict:
    """Every town that has something of a guide or needs one, what is being worked on and what comes next."""
    towns = list((await s.execute(select(City).where(City.kind != "destination_area", or_(
        City.kb_version > 0, City.kb_status != "none", using(), City.meta.has_key("kb_hidden"))).order_by(City.name).limit(400))).scalars())
    counts, running = await build.counts(s, [c.id for c in towns]), await _running(s)
    queue = [(c.id, why, due) for c, why, due in await build.queue()]
    order, told = [i for i, *_ in queue], {i: {"why": why, "due": due} for i, why, due in queue}
    rows = [_row(c, counts[c.id], _state(c, set(running), order, counts[c.id]), **told.get(c.id, {})) for c in towns]
    place = {i: n for n, i in enumerate(order)}
    rows.sort(key=lambda r: (r["state"] not in ("running",), place.get(r["city_id"], 999), not r["in_use"], -r["sections"], r["name"]))
    now = datetime.now(timezone.utc)
    return {"guides": rows, "running": [{"name": next((c.name for c in towns if c.id == i), None), "city_id": i, **_step(x, now)} for i, x in running.items()]}


async def brief() -> dict:
    """For the overview: how many guides are offered, and the towns that are being worked on."""
    async with db.session() as s:
        offered = (await s.execute(select(func.count()).select_from(City).where(City.kb_version > 0))).scalar()
        at_it = list(await _running(s))
        names = list((await s.execute(select(City.name).where(City.id.in_(at_it)).order_by(City.name))).scalars()) if at_it else []
    return {"offered": offered, "building": names}


async def _sections(s: AsyncSession, c: City) -> list[dict]:
    """The twelve in their order: written, or what is missing."""
    there = {g.slug: g for g in (await s.execute(select(GuideSection).where(GuideSection.city_id == c.id))).scalars()}
    pools, out = await guide.pools(s, c), []
    for slug, title, icon, _ in GUIDE_SECTIONS:
        g, facts = there.get(slug), len(pools[slug])
        out.append({"slug": slug, "title": title, "icon": icon, "facts": facts, "version": g.version if g else 0,
                    "updated_at": _iso(g.updated_at) if g else None,
                    "state": "first" if g and not g.fact_ids else ("written" if len(g.body or "") > WRITTEN else "short") if g else "waits" if facts >= guide.ENOUGH else "few"})
    return out


async def town(s: AsyncSession, c: City) -> dict:
    """Everything about one guide but its content."""
    running, queue = await _running(s), await build.queue()
    n = (await build.counts(s, [c.id]))[c.id]
    order = [x.id for x, *_ in queue]
    videos = (await s.execute(select(func.count()).where(KbVideo.city_id == c.id, KbVideo.status == "found"))).scalar()
    m, place = c.meta or {}, order.index(c.id) + 1 if c.id in order else None
    shown = [p for p in (await s.execute(select(Place).where(Place.city_id == c.id, Place.status == "active",
                                                              Place.details.has_key("picture")))).scalars() if pictures.shown(p)]
    made = (await s.execute(select(KbSource.kind, func.count()).where(KbSource.city_id == c.id).group_by(KbSource.kind).order_by(
        func.count().desc(), KbSource.kind))).all()
    spent = {}
    for x in (await s.execute(select(KbStep.stages).where(KbStep.city_id == c.id))).scalars():
        for g in x or []:
            for name, (calls, tokens_in, tokens_out) in (g.get("models") or {}).items():
                was = spent.setdefault(name, [0, 0])
                was[0], was[1] = was[0] + calls, was[1] + tokens_in + tokens_out
    return {
        "guide": _row(c, n, _state(c, set(running), order, n), why=next((why for x, why, _ in queue if x.id == c.id), None), due=build.stages_due(c, videos),
                      place=place, paused=bool(m.get("kb_paused")), hidden=m.get("kb_hidden") is not None, pictures=len(shown),
                      tries=int(m.get("kb_tries") or 0), waits_until=_iso(build.waits_until(c, n["places"]))),
        "sections": await _sections(s, c), "steps": await _steps(s, c.id), "made_from": [{"kind": k, "n": i} for k, i in made],
        "spent": [{"model": k, "calls": a, "tokens": b} for k, (a, b) in sorted(spent.items(), key=lambda x: -x[1][0])]}


# ------------------------------------------------------------------------------------------------- raw content

async def _said_by(s: AsyncSession, rows: list[Fact]) -> list[dict]:
    """Facts with their place and their sources by name."""
    sources = {x.id: x for x in (await s.execute(select(KbSource).where(KbSource.id.in_(
        {i for f in rows for i in f.source_ids or []})))).scalars()}
    places = dict((await s.execute(select(Place.id, Place.name).where(Place.id.in_({f.place_id for f in rows if f.place_id})))).all())

    def cited(f: Fact) -> list[dict]:
        at = {c.get("source_id"): c for c in f.citations or []}
        return [{"title": x.title or x.ref, "url": (at.get(i) or {}).get("url") or x.url, "at": (at.get(i) or {}).get("at")}
                for i in f.source_ids or [] if (x := sources.get(i))]
    return [{"id": f.id, "text": f.text, "topic": f.topic, "key": f.key, "value": f.value, "place": places.get(f.place_id), "confidence": f.confidence,
             "status": f.status, "seen": _iso(f.observed_at), "sources": cited(f)} for f in rows]


async def section(s: AsyncSession, c: City, slug: str) -> Optional[dict]:
    """One section: its text, its points and every fact it may be written from."""
    row = next((x for x in await _sections(s, c) if x["slug"] == slug), None)
    if row is None:
        return None
    g = (await s.execute(select(GuideSection).where(GuideSection.city_id == c.id, GuideSection.slug == slug))).scalar_one_or_none()
    return {**row, "city": c.name, "body": g.body if g else "", "points": g.points or [] if g else [],
            "facts": await _said_by(s, (await guide.pools(s, c))[slug])}


async def raw(s: AsyncSession, c: City, what: str, q: str = "", offset: int = 0) -> Optional[dict]:
    """A page of what is kept: facts | places | videos | sources, as rows; essentials as it is."""
    if what == "essentials":
        m = c.meta or {}
        return {"data": {"arrival": m.get("kb_arrival"), "essentials": m.get("kb_essentials"),
                         "state": {k[3:]: v for k, v in sorted(m.items()) if k.startswith("kb_") and k not in ("kb_arrival", "kb_essentials", "kb_pools")}}}
    kinds: dict[str, tuple] = {
        "facts": (Fact, (Fact.text, Fact.key), (Fact.status != "active", Fact.topic, Fact.confidence.desc(), Fact.id)),
        "places": (Place, (Place.name, Place.category), (Place.status != "active", Place.popularity.desc(), Place.id)),
        "videos": (KbVideo, (KbVideo.title, KbVideo.channel), (KbVideo.status != "done", KbVideo.score.desc(), KbVideo.id)),
        "sources": (KbSource, (KbSource.title, KbSource.url), (KbSource.kind, KbSource.id))}
    if what not in kinds:
        return None
    model, words, order = kinds[what]
    wanted = [model.city_id == c.id]
    if q.strip():
        wanted.append(or_(*(w.icontains(q.strip(), autoescape=True) for w in words)))
    of = (await s.execute(select(func.count()).select_from(model).where(*wanted))).scalar()
    rows = list((await s.execute(select(model).where(*wanted).order_by(*order).offset(offset).limit(PAGE))).scalars())
    told: Any = {
        "places": lambda p: {"id": p.id, "name": p.name, "category": p.category, "status": p.status, "popularity": p.popularity, "summary": p.summary,
                             "lat": p.lat, "lng": p.lng, "picture": pictures.shown(p), "card": (p.details or {}).get("card"), "osm": p.osm_id,
                             "wikidata": p.wikidata_qid, "google": p.google_place_id,
                             "details": {k: v for k, v in (p.details or {}).items() if k not in ("card", "tour", "picture")},
                             "tour": bool((p.details or {}).get("tour"))},
        "videos": lambda v: {"title": v.title, "channel": v.channel, "status": v.status, "facts_added": v.facts_added, "score": round(v.score or 0, 2),
                             "duration_s": v.duration_s, "views": v.views, "published_at": _iso(v.published_at), "read_at": _iso(v.processed_at),
                             "error": v.error, "url": f"https://www.youtube.com/watch?v={v.video_id}"},
        "sources": lambda x: {"kind": x.kind, "title": x.title or x.ref, "url": x.url, "licence": x.licence, "author": x.author, "read_at": _iso(x.fetched_at)}}
    return {"rows": await _said_by(s, rows) if what == "facts" else [told[what](x) for x in rows], "of": of, "offset": offset}


# --------------------------------------------------------------------------------------------- the developer's hand

class Busy(Exception):
    """A step on this town is asked for or running."""


async def pause(s: AsyncSession, c: City, on: bool) -> None:
    await note(s, c, **({"kb_paused": True} if on else {}), gone=() if on else ("kb_paused",))
    await s.commit()


async def hide(s: AsyncSession, c: City, on: bool) -> None:
    """Everybody who offers guides looks at the version: without one there is no guide. A step that is running goes on, for the
    hidden guide."""
    if on and "kb_hidden" not in (c.meta or {}):
        await note(s, c, kb_hidden=c.kb_version or 0)
        c.kb_version = 0
        await s.execute(delete(KbChunk).where(KbChunk.city_id == c.id))
        await s.commit()
        await export.offer(s, c, False)
    elif not on and "kb_hidden" in (c.meta or {}):
        c.kb_version = c.meta["kb_hidden"]
        await note(s, c, gone=("kb_hidden",))
        await s.commit()
        await guide.index(s, c)
        await export.offer(s, c, c.kb_version > 0)


async def wipe(s: AsyncSession, c: City) -> None:
    """The guide goes with everything it was made from; the steps stay, to look at. The next one counts on from its number.
    Raises Busy while a step is writing it or waits to."""
    lock = None if c.id in await _running(s) else await build.locked(c.id, 300)
    if not lock:
        raise Busy
    try:
        m = c.meta or {}
        last = max(build.written(c), int(m.get("kb_last") or 0))
        for model in (KbChunk, GuideSection, Fact, KbVideo, Place, KbSource):
            await s.execute(delete(model).where(model.city_id == c.id))
        await note(s, c, kb_last=last, gone=[k for k in m if k.startswith("kb_") or k == "yt_queries_done"])
        c.kb_status, c.kb_version, c.kb_refreshed_at = "none", 0, None
        await s.commit()
        await export.offer(s, c, False)
        for v in range(max(1, last - 2), last + 1):
            if os.path.exists(path := export.pack_path(c.id, v)):
                os.remove(path)
        vectors.remove(c.id)
    finally:
        await cache.redis().delete(lock)


async def ask(s: AsyncSession, c: City, section: Optional[str] = None) -> KbStep:
    """Puts a step into the list, to be started by the worker. Raises Busy when there is one already."""
    if c.id in await _running(s):
        raise Busy
    row = KbStep(city_id=c.id, at=datetime.now(timezone.utc), state="asked", why="asked", section=section, stages=[], gained={})
    s.add(row)
    await s.commit()
    return row
