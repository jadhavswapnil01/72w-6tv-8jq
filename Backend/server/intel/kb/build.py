"""Building city knowledge bases: which city next, and one resumable step of work on it.

A guide has levels: 1, within minutes of somebody planning to go there, what open data says without any model (`begin`); 2, the
twelve sections and the place cards, written from facts; 3, videos watched and walks to listen to.

A step walks the stages in order and does only what is due:
  1. skeleton   places from OpenStreetMap, Wikivoyage listings, popularity (every 30 days), and level 1 from them (first.py)
  2. text facts Wikivoyage sections and Wikipedia intros into facts (after each skeleton)
  3. videos     YouTube discovery (every 14 days), then the best videos watched, a few per step
  4. guide      sections, place cards and the arrival brief rewritten where their facts changed, search
                chunks rebuilt
  5. pictures   free ones of the best known sights, small copies on our server (after each skeleton)
  6. publish    the phone pack and the legacy guide, when the content changed
Model calls are cached and quotas are shared with the rest of the server, so a step that runs out of quota
stops where it is and the next one carries on.

Only towns in use (cities.in_use): on somebody's itinerary and not over, or a traveller is there. A guide of any other town
stays as it is, on hold, until somebody needs it again.

Which city (`rank`): towns without a guide before refreshes; among them the ones people need soonest (a phone asks for
it, a trip within 3 days, a town on somebody's trip). No town gets more than three steps in a row while
others wait, a step that brought nothing makes the next one wait longer, and a town the map knows no places of is set
aside for a week: its travellers get the nearest bigger town's guide instead (prefetch.plan).
"""
from __future__ import annotations

import logging
import os
import time
from dataclasses import dataclass
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import and_, case, func, or_, select

from .. import db
from ..cities import active_cities, in_use, note
from ..common import cache
from ..llm.run import quota_hit
from ..models import City, Fact, GuideSection, KbStep, KbVideo, Place
from . import arrival, essentials, export, facts, first, guide, pictures, serves, skeleton, tour, vectors, youtube
from .export import written
from .steps import Step
from .topics import GUIDE_SECTIONS

logger = logging.getLogger(__name__)

SKELETON_DAYS = 30
# Raised when towns must be read again. 2: facts about the town belong to the town; 3: addresses are no sights, no place twice.
RULES = 3
DISCOVER_DAYS = 14
VIDEOS_PER_STEP = int(os.getenv("KB_VIDEOS_PER_STEP", "6"))
STEP_SECONDS = int(os.getenv("KB_STEP_SECONDS", "1200"))
WANTED = "intel:kb:wanted"            # sorted set: city id -> last time a phone asked for its guide
WANT_HOURS = 48
LAST = "intel:kb:last"                # the towns of the last steps, newest first
IN_ROW = 3                            # steps in a row one town may have while others wait
READY_SECTIONS = 3
FULL_SECTIONS = 8                     # of the twelve; from here, and with so many places, a guide counts as complete in the list
FULL_PLACES = 40
WALKS = 3                             # so many walks to listen to, and videos watched, make level 3
FIRST = 1                             # raised when level 1 must be made once more for every town in use
FIRST_AGAIN_MIN = 30                  # after a try that failed (the map service was down)
AT_ONCE = 2                           # new towns in one round of `begin`
GAINS = ("places", "facts", "sections", "cards", "videos")
ASIDE_DAYS = 7
_WAIT_H = (0, 1, 6, 24, 72)           # hours to wait after 0, 1, 2, 3, 4 steps that brought nothing


@dataclass(frozen=True)
class CityNeed:
    """What the queue knows of a town."""
    id: int
    people_soon: int = 0                       # 3 a phone asks for it, 2 a trip within 3 days, 1 on a trip
    sections: int = 0
    places: int = 0
    tries_without_gain: int = 0
    last_step_at: Optional[datetime] = None
    in_row: int = 0                            # steps it has just had, one after the other
    nothing: bool = False                      # nobody can read a word about it yet


def _aside(places: int, tries: int, last: Optional[datetime], now: datetime) -> bool:
    return places == 0 and tries >= 2 and last is not None and now - last < timedelta(days=ASIDE_DAYS)


def rank(cities: list[CityNeed], now: datetime) -> list[CityNeed]:
    """The towns worth a step now, best first."""
    def waits(c: CityNeed) -> bool:
        if c.last_step_at is None:
            return False
        hours = _WAIT_H[min(c.tries_without_gain, len(_WAIT_H) - 1)]
        return _aside(c.places, c.tries_without_gain, c.last_step_at, now) or \
            now - c.last_step_at < timedelta(hours=hours)
    never = datetime.min.replace(tzinfo=timezone.utc)
    return sorted((c for c in cities if not waits(c)), key=lambda c: (
        c.in_row >= IN_ROW, not c.nothing, c.sections >= READY_SECTIONS, -c.people_soon, c.sections, c.last_step_at or never, c.id))


def set_aside(city: City) -> bool:
    """Nothing to build a guide from (a hamlet on the way), or the guide is hidden: the nearest other town's serves here."""
    m = city.meta or {}
    return "kb_hidden" in m or _aside(int((m.get("kb_counts") or {}).get("places", 1)), int(m.get("kb_tries") or 0),
                  _ts(m.get("kb_step_at")), datetime.now(timezone.utc))


def waits_until(city: City, places: int) -> Optional[datetime]:
    """When the next step is worth a try, if that is still to come."""
    m, now = city.meta or {}, datetime.now(timezone.utc)
    last, tries = _ts(m.get("kb_step_at")), int(m.get("kb_tries") or 0)
    if last is None:
        return None
    until = last + (timedelta(days=ASIDE_DAYS) if _aside(places, tries, last, now) else timedelta(hours=_WAIT_H[min(tries, len(_WAIT_H) - 1)]))
    return until if until > now else None


def _ts(raw: Optional[str]) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(raw) if raw else None
    except ValueError:
        return None


def _older(raw: Optional[str], days: float) -> bool:
    t = _ts(raw)
    return t is None or datetime.now(timezone.utc) - t > timedelta(days=days)


def _now() -> str:
    return datetime.now(timezone.utc).isoformat()


async def want(city_id: int) -> None:
    """A phone needs this city's guide soon: it goes to the front of the queue until it is ready."""
    await cache.redis().zadd(WANTED, {str(city_id): time.time()})


async def wanted_ids() -> dict[int, float]:
    r = cache.redis()
    await r.zremrangebyscore(WANTED, 0, time.time() - WANT_HOURS * 3600)
    return {int(k): v for k, v in await r.zrange(WANTED, 0, -1, withscores=True)}


def stages_due(city: City, queued_videos: int = 0) -> list[str]:
    m = city.meta or {}
    due = []
    if _older(m.get("kb_skeleton_at"), 0.15 if m.get("kb_no_map") else 1 if m.get("kb_half") else SKELETON_DAYS) or int(m.get("kb_rules") or 1) < RULES:
        due.append("skeleton")
    sk, tf = _ts(m.get("kb_skeleton_at")), _ts(m.get("kb_text_facts_at"))
    if "skeleton" in due or tf is None or (sk and tf < sk):
        due.append("text")
    if youtube.key() and _older(m.get("kb_discover_at"), DISCOVER_DAYS):
        due.append("discover")
    pause = _ts(m.get("kb_video_pause"))
    if youtube.key() and queued_videos and (pause is None or datetime.now(timezone.utc) > pause):
        due.append("videos")
    if city.kb_status != "ready" or "kb_essentials" not in m or m.get("kb_unwritten"):
        due.append("guide")
    seen = _ts(m.get("kb_pictures_at"))
    if seen is None or (sk and seen < sk) or _older(m.get("kb_pictures_at"), 1 if m.get("kb_pictures_left") else pictures.KEEP_DAYS):
        due.append("pictures")
    return due


async def _queued(s, ids: list[int]) -> dict[int, int]:
    if not ids:
        return {}
    rows = await s.execute(select(KbVideo.city_id, func.count()).where(
        KbVideo.city_id.in_(ids), KbVideo.status == "found").group_by(KbVideo.city_id))
    return dict(rows.all())


async def counts(s, ids: list[int]) -> dict[int, dict[str, int]]:
    """What each town's guide has: places, facts, sections written from facts and those with the first words only (`first`), place
    cards, places with something to read (`told`), walks to listen to, videos watched."""
    out = {i: {"places": 0, "facts": 0, "sections": 0, "cards": 0, "videos": 0, "first": 0, "told": 0, "walks": 0} for i in ids}
    if not ids:
        return out
    card, walk = (func.sum(case((Place.details.has_key(k), 1), else_=0)) for k in ("card", "tour"))  # noqa: W601 - a JSONB operator
    told = func.sum(case((and_(Place.summary.isnot(None), Place.category.notin_(guide.SERVICE)), 1), else_=0))
    facts_behind = func.cardinality(GuideSection.fact_ids)
    for what, q in (
        ("places", select(Place.city_id, func.count(), card, told, walk).where(Place.city_id.in_(ids), Place.status == "active")
         .group_by(Place.city_id)),
        ("facts", select(Fact.city_id, func.count()).where(Fact.city_id.in_(ids), Fact.status == "active")
         .group_by(Fact.city_id)),
        ("sections", select(GuideSection.city_id, func.count()).where(
            GuideSection.city_id.in_(ids), func.length(GuideSection.body) > 200, facts_behind > 0).group_by(GuideSection.city_id)),
        ("first", select(GuideSection.city_id, func.count()).where(GuideSection.city_id.in_(ids), facts_behind == 0)
         .group_by(GuideSection.city_id)),
        ("videos", select(KbVideo.city_id, func.count()).where(KbVideo.city_id.in_(ids), KbVideo.status == "done")
         .group_by(KbVideo.city_id)),
    ):
        for row in (await s.execute(q)).all():
            out[row[0]][what] = int(row[1])
            if what == "places":
                out[row[0]].update(cards=int(row[2] or 0), told=int(row[3] or 0), walks=int(row[4] or 0))
    return out


async def queue() -> list[tuple[City, str, list[str]]]:
    """The towns worth a step now, the one that needs it most first: (town, why, stages due). A paused or hidden one is none."""
    wanted = await wanted_ids()
    last = [int(x) for x in await cache.redis().lrange(LAST, 0, IN_ROW - 1)]
    async with db.session() as s:
        cities = {c.id: c for c in await active_cities(s, 80)}
        for cid in wanted:
            if cid not in cities:
                c = await s.get(City, cid)
                if c and in_use(c):
                    cities[cid] = c
        cities = {i: c for i, c in cities.items() if not (c.meta or {}).get("kb_paused") and "kb_hidden" not in (c.meta or {})}
        queued = await _queued(s, list(cities))
        has = await counts(s, list(cities))
    soon = date.today() + timedelta(days=3)
    due, needs, why = {}, [], {}
    for c in cities.values():
        due[c.id] = stages_due(c, queued.get(c.id, 0))
        if not due[c.id]:
            continue
        people, why[c.id] = (3, "a phone asks for it") if c.id in wanted else \
            (2, "trip starting soon") if c.next_trip_start and c.next_trip_start <= soon else \
            (1, "on a trip") if c.trip_count else (0, "a traveller is there")
        m, n = c.meta or {}, has[c.id]
        row = next((i for i, x in enumerate(last) if x != c.id), len(last))
        needs.append(CityNeed(c.id, people, n["sections"], n["places"], int(m.get("kb_tries") or 0),
                              _ts(m.get("kb_step_at")), row, not written(c)))
    return [(cities[x.id], why[x.id], due[x.id]) for x in rank(needs, datetime.now(timezone.utc))]


async def locked(city_id: int, seconds: int):
    """One step at a time on a town: the key to give back, or None while another one is at it."""
    lock = f"intel:kb:lock:{city_id}"
    return lock if await cache.redis().set(lock, "1", nx=True, ex=seconds) else None


async def step(city_id: int, budget_s: int = STEP_SECONDS, force: Optional[list[str]] = None, why: Optional[str] = None,
               asked: Optional[int] = None) -> dict:
    """One bounded step of work on a city. force: stages to run even if not due. asked: the row of a step the developer asked
    for."""
    lock = await locked(city_id, budget_s + 600)
    if not lock:
        await _refused(asked)
        return {"busy": True}
    started = time.monotonic()
    left = lambda: budget_s - (time.monotonic() - started)  # noqa: E731
    out: dict = {"city_id": city_id}
    log, before, gained = Step(city_id, why, asked=asked), None, {}
    try:
        async with db.session() as s:
            city = await s.get(City, city_id)
            if city is None:
                return {"error": "no such city"}
            due = set(stages_due(city, (await _queued(s, [city_id])).get(city_id, 0))) | set(force or [])
            before = (await counts(s, [city_id]))[city_id]
            await note(s, city, kb_step_at=_now())
            await s.commit()
        out["due"] = sorted(due)
        await log.begin()

        async def do(name: str, work) -> dict:
            """Runs one stage and keeps what it reports, under its name in the log."""
            async with log.stage(name) as told:
                told["got"] = got = await work
            return got

        if "skeleton" in due:
            out["skeleton"] = await do("places", skeleton.build(city_id))

        async with db.session() as s:
            city = await s.get(City, city_id)
            if "skeleton" in due or not has_first(city):
                await _first(s, city, do, out)
            m = city.meta or {}
            if "text" in due or "skeleton" in due:
                if int(m.get("kb_rules") or 1) < RULES:
                    out["put_right"] = await facts.put_right(s, city)
                    await note(s, city, kb_rules=RULES)
                    await s.commit()
                st = out["text"] = await do("texts", facts.from_skeleton(s, city))
                tries = int(m.get("kb_text_tries") or 0) + 1
                # Done when every source was read; after 3 tries the rest waits for the next skeleton.
                done = not st.get("errors") or tries >= 3
                await note(s, city, **({"kb_text_facts_at": _now(), "kb_text_tries": 0} if done else {"kb_text_tries": tries}))
                await s.commit()

            if youtube.key() and left() > 300:
                if "discover" in due:
                    out["discover"] = await do("search", youtube.discover(s, city))
                    await note(s, city, kb_discover_at=_now())
                    await s.commit()
                pause = _ts((city.meta or {}).get("kb_video_pause"))
                if pause is None or datetime.now(timezone.utc) > pause:
                    watched = await _watch(s, city, left, log)
                    if watched:
                        out["videos"] = watched

            out["sections"] = await do("sections", guide.write_sections(s, city))
            # Sections that had the facts but no model: another step soon, not at the next refresh in weeks.
            await note(s, city, kb_unwritten=out["sections"].get("failed", 0))
            await s.commit()
            out["cards"] = await do("cards", guide.write_cards(s, city))
            if left() > 120:
                out["serves"] = await do("tastes", serves.judge(s, city))
            if left() > 120:
                out["arrival"] = await do("arrival", arrival.write(s, city))
            if left() > 180:
                out["essentials"] = await do("essentials", essentials.write(s, city))
            if left() > 240:
                out["tours"] = await do("tours", tour.warm(s, city))
            if "pictures" in (due if "pictures" in (force or []) else stages_due(city)) and left() > 120:
                out["pictures"] = await do("pictures", pictures.find(s, city, budget_s=left() - 60))
                await note(s, city, kb_pictures_at=_now(), kb_pictures_left=out["pictures"].get("left", 0))
                await s.commit()
            out["publish"] = await do("publish", _publish(s, city))
            after = (await counts(s, [city_id]))[city_id]
            gained = {k: after[k] - before[k] for k in GAINS if after[k] > before[k]}
            await note(s, city, kb_counts=after, kb_tries=0 if gained else int((city.meta or {}).get("kb_tries") or 0) + 1)
            out["gained"] = gained
            if after["sections"] >= READY_SECTIONS and written(city) > 0:
                if city.kb_status != "ready":
                    city.kb_status = "ready"
                    await cache.redis().zrem(WANTED, str(city.id))
            await s.commit()
            out["status"] = city.kb_status
            out["version"] = written(city)
    except Exception as exc:  # noqa: BLE001 - the next step resumes
        out["error"] = str(exc)[:300]
        out["paused_for_quota"] = quota_hit(exc)
        logger.warning("kb step %s stopped: %s", city_id, exc)
        gained = await _gained(city_id, before)
    finally:
        await cache.redis().delete(lock)
        out["seconds"] = round(time.monotonic() - started)
        if before is not None:
            await log.end(gained, out.get("error"))
    logger.info("kb step %s", {k: v for k, v in out.items() if k not in ("videos",)})
    return out


async def _gained(city_id: int, before: Optional[dict]) -> dict:
    """What a step brought that broke off: its stages commit as they go."""
    if before is None:
        return {}
    async with db.session() as s:
        after = (await counts(s, [city_id]))[city_id]
    return {k: after[k] - before[k] for k in GAINS if after[k] > before[k]}


def has_first(city: City) -> bool:
    return int((city.meta or {}).get("kb_first") or 0) >= FIRST


async def _first(s, city: City, do, out: dict) -> None:
    """Level 1, offered at once when nobody could read anything about the town before."""
    out["first"] = await do("first", first.write(s, city))
    if city.kb_status in ("none", "skeleton"):
        city.kb_status = "building"
    n = (await counts(s, [city.id]))[city.id]
    await note(s, city, kb_first=FIRST, kb_counts=n)
    await s.commit()
    if n["places"] and not written(city):
        out["offered"] = await do("publish", _publish(s, city))


async def _start(city_id: int) -> dict:
    """Level 1 of one town. The texts of a guide that was up to date are not read again because of it."""
    lock = await locked(city_id, 900)
    if not lock:
        return {"busy": True}
    out: dict = {"city_id": city_id}
    log, before = Step(city_id, "a new town"), None
    try:
        async with db.session() as s:
            city = await s.get(City, city_id)
            due, had = stages_due(city), written(city) > 0
            before = (await counts(s, [city_id]))[city_id]
            await note(s, city, kb_first_try=_now())
            await s.commit()
        await log.begin()

        async def do(name: str, work) -> dict:
            async with log.stage(name) as told:
                told["got"] = got = await work
            return got
        out["skeleton"] = await do("places", skeleton.build(city_id))
        async with db.session() as s:
            city = await s.get(City, city_id)
            await _first(s, city, do, out)
            if had:
                if "text" not in due:
                    await note(s, city, kb_text_facts_at=_now())
                    await s.commit()
                out["publish"] = await do("publish", _publish(s, city))
    except Exception as exc:  # noqa: BLE001 - tried again in half an hour
        out["error"] = str(exc)[:300] or type(exc).__name__
        logger.warning("kb first %s stopped: %s", city_id, out["error"])
    finally:
        await cache.redis().delete(lock)
        if before is not None:
            await log.end(await _gained(city_id, before), out.get("error"))
    logger.info("kb first %s", out)
    return out


async def begin(most: int = AT_ONCE) -> dict:
    """Towns in use that have no level 1 yet get it now, those without any guide first: a long step on another town is not waited
    for. No model is asked, so it costs a minute or two and no share of anything."""
    async with db.session() as s:
        towns = [c for c in await active_cities(s, 80) if not has_first(c) and not (c.meta or {}).get("kb_paused")
                 and "kb_hidden" not in (c.meta or {}) and _older((c.meta or {}).get("kb_first_try"), FIRST_AGAIN_MIN / 1440)]
    towns.sort(key=lambda c: (written(c) > 0, c.next_trip_start or date.max, c.id))
    done = [await _start(c.id) for c in towns[:most]]
    return {"towns": sum(1 for d in done if not d.get("busy") and not d.get("error")), "waiting": max(0, len(towns) - most),
            **({"errors": n} if (n := sum(1 for d in done if d.get("error"))) else {})} if done else {}


async def _refused(asked: Optional[int]) -> None:
    if asked:
        async with db.session() as s:
            if row := await s.get(KbStep, asked):
                row.state, row.took_s, row.error = "failed", 0.0, "Another step on this town was still running"
                await s.commit()


async def _watch(s, city: City, left, log: Step) -> list[dict]:
    """The best videos not watched yet, one after the other while there is time."""
    watched: list[dict] = []
    async with log.stage("videos") as told:
        while len(watched) < VIDEOS_PER_STEP and left() > 300:
            batch = await youtube.process_queue(s, city, limit=1)
            if not batch:
                break
            watched += batch
            if batch[-1].get("skipped"):
                # Video budget or model quota used up for now: videos wait three hours.
                await note(s, city, kb_video_pause=(datetime.now(timezone.utc) + timedelta(hours=3)).isoformat())
                await s.commit()
                break
        told["got"] = {"watched": sum(1 for v in watched if not (v.get("skipped") or v.get("error"))),
                       "facts": sum(int(v.get("facts") or 0) for v in watched),
                       **({"waits": watched[-1]["skipped"]} if watched and watched[-1].get("skipped") else {})}
    return watched


async def _publish(s, city: City) -> dict:
    """The passages Saarthi answers from, and the guide phones download."""
    await s.refresh(city, ["meta", "kb_version"])            # hidden or shown while this step was running?
    n = 0 if "kb_hidden" in (city.meta or {}) else await guide.index(s, city)
    out = {"passages": n, **(await export.publish(s, city))}
    if "kb_hidden" not in (city.meta or {}) and (vec := await vectors.publish(s, city)):
        out["vectors"] = vec
    return out


async def rewrite(city_id: int, slug: str, asked: Optional[int] = None) -> dict:
    """One section written again from its facts, in other words than before, and the guide published. The others stay."""
    if slug not in {x for x, *_ in GUIDE_SECTIONS}:
        raise ValueError(f"no section {slug}")
    lock = await locked(city_id, 900)
    if not lock:
        await _refused(asked)
        return {"busy": True}
    out: dict = {"city_id": city_id, "section": slug}
    log = Step(city_id, "asked", slug, asked)
    try:
        await log.begin()
        async with db.session() as s:
            city = await s.get(City, city_id)
            async with log.stage("sections") as told:
                told["got"] = out["sections"] = await guide.write_sections(s, city, again=slug)
            if out["sections"]["failed"]:
                out["error"] = "No model was free to write it"
            elif out["sections"]["empty"]:
                out["error"] = "There are too few facts to write it from"
            else:
                async with log.stage("publish") as told:
                    told["got"] = out["publish"] = await _publish(s, city)
    except Exception as exc:  # noqa: BLE001
        out["error"] = str(exc)[:300]
        logger.warning("kb rewrite %s of %s stopped: %s", slug, city_id, exc)
    finally:
        await cache.redis().delete(lock)
        await log.end({"sections": 1} if out.get("sections", {}).get("written") else {}, out.get("error"))
    logger.info("kb rewrite %s", out)
    return out


async def tick() -> dict:
    """Beat: one step on the city that needs it most. Overlapping ticks skip."""
    r = cache.redis()
    if not await r.set("intel:kb:tick", "1", nx=True, ex=STEP_SECONDS + 900):
        return {"skipped": "a step is running"}
    try:
        async with db.session() as s:                     # passages written before the small model was here
            filled = await guide.fill_meanings(s, most=200)
            made = 0 if filled else await vectors.catch_up(s)
        if filled or made:
            logger.info("kb: %d passages can now be found by meaning, %d vector files made", filled, made)
        rows = await queue()
        if not rows:
            return {"idle": True}
        city, why, due = rows[0]
        await r.lpush(LAST, str(city.id))
        await r.ltrim(LAST, 0, IN_ROW - 1)
        logger.info("kb: city %s (%s), due %s", city.id, why, due)
        return {"why": why, **(await step(city.id, why=why))}
    finally:
        await r.delete("intel:kb:tick")


def guide_row(city: City, sections: int, places: int, first: int = 0, walks: int = 0, videos: int = 0, doing: Optional[str] = None) -> dict:
    """One town in the app's list of guides. A guide with nothing in it yet is "writing": nobody is offered an empty one.
    [sections] are written from facts, [first] have the first words only, [places] have something to read, [doing] is what is worked
    on right now."""
    m = city.meta or {}
    there = (city.kb_version or 0) > 0 and sections + first + places > 0
    # A small town has fewer places than that: when everything the map knows there was read, they are all.
    full = there and sections >= FULL_SECTIONS and (places >= FULL_PLACES or not m.get("kb_half"))
    level = 0 if not there else 1 if not full else 3 if walks >= WALKS and videos else 2
    return {"city_id": city.id, "name": city.name, "state": city.state, "lat": city.lat, "lng": city.lng,
            "status": ("writing", "part", "ready", "ready")[level], "level": level, "doing": doing, "walks": walks,
            "sections": sections + first, "of": len(GUIDE_SECTIONS), "places": places, "bytes": m.get("kb_pack_bytes"),
            "version": city.kb_version or 0, "legacy": m.get("kb_legacy"),
            "refreshed_at": city.kb_refreshed_at.isoformat() if city.kb_refreshed_at else None}


async def guides(s) -> list[dict]:
    """Every town that has a guide or gets one now, by name. Not: hamlets that were set aside, and towns on hold of which
    nothing was written."""
    rows = [c for c in (await s.execute(select(City).where(City.kind != "destination_area", or_(
        City.kb_version > 0, City.kb_status.in_(("skeleton", "building")))).order_by(City.name).limit(300))).scalars()
            if not set_aside(c) and ((c.kb_version or 0) > 0 or in_use(c))]
    n, now = await counts(s, [c.id for c in rows]), await _doing(s)
    return [guide_row(c, x["sections"], x["told"], x["first"], x["walks"], x["videos"], now.get(c.id)) for c in rows for x in [n[c.id]]]


async def _doing(s) -> dict[int, str]:
    """The stage each town is in that is being worked on this minute."""
    rows = (await s.execute(select(KbStep.city_id, KbStep.stages).where(
        KbStep.state == "running", KbStep.at > datetime.now(timezone.utc) - timedelta(minutes=45)).order_by(KbStep.at))).all()
    return {i: (stages[-1] or {}).get("stage") or "places" for i, stages in rows if stages}


async def status(city: City) -> dict:
    m = city.meta or {}
    return {"city_id": city.id, "name": city.name, "status": city.kb_status, "version": city.kb_version,
            "refreshed_at": city.kb_refreshed_at.isoformat() if city.kb_refreshed_at else None,
            "pack_bytes": m.get("kb_pack_bytes")}
