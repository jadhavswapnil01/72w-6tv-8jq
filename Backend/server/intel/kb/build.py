"""Building city knowledge bases: which city next, and one resumable step of work on it.

A step walks the stages in order and does only what is due:
  1. skeleton   places from OpenStreetMap, Wikivoyage listings, popularity (every 30 days)
  2. text facts Wikivoyage sections and Wikipedia intros into facts (after each skeleton)
  3. videos     YouTube discovery (every 14 days), then the best videos watched, a few per step
  4. guide      sections, place cards and the arrival brief rewritten where their facts changed, search
                chunks rebuilt
  5. publish    the phone pack and the legacy guide, when the content changed
Model calls are cached and quotas are shared with the rest of the server, so a step that runs out of quota
stops where it is and the next one carries on.

Which city: a city a phone asked for (it is there or about to be) and not ready yet, then pilots, then cities
with a trip starting within 3 days, then other cities travellers have, then refreshes.
"""
from __future__ import annotations

import logging
import os
import time
from datetime import date, datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select

from .. import db
from ..cities import active_cities
from ..common import cache
from ..llm.run import quota_hit
from ..models import City, GuideSection, KbVideo
from . import arrival, essentials, export, facts, guide, skeleton, tour, youtube

logger = logging.getLogger(__name__)

SKELETON_DAYS = 30
DISCOVER_DAYS = 14
VIDEOS_PER_STEP = int(os.getenv("KB_VIDEOS_PER_STEP", "6"))
STEP_SECONDS = int(os.getenv("KB_STEP_SECONDS", "1200"))
WANTED = "intel:kb:wanted"            # sorted set: city id -> last time a phone asked for its guide
WANT_HOURS = 48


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
    if _older(m.get("kb_skeleton_at"), SKELETON_DAYS):
        due.append("skeleton")
    sk, tf = _ts(m.get("kb_skeleton_at")), _ts(m.get("kb_text_facts_at"))
    if "skeleton" in due or tf is None or (sk and tf < sk):
        due.append("text")
    if youtube.key() and _older(m.get("kb_discover_at"), DISCOVER_DAYS):
        due.append("discover")
    pause = _ts(m.get("kb_video_pause"))
    if youtube.key() and queued_videos and (pause is None or datetime.now(timezone.utc) > pause):
        due.append("videos")
    if city.kb_status != "ready" or "kb_essentials" not in m:
        due.append("guide")
    return due


async def _queued(s, ids: list[int]) -> dict[int, int]:
    if not ids:
        return {}
    rows = await s.execute(select(KbVideo.city_id, func.count()).where(
        KbVideo.city_id.in_(ids), KbVideo.status == "found").group_by(KbVideo.city_id))
    return dict(rows.all())


async def next_city() -> Optional[tuple[int, str, list[str]]]:
    """(city id, why, stages due) of the city to work on now, or None."""
    wanted = await wanted_ids()
    async with db.session() as s:
        cities = {c.id: c for c in await active_cities(s, 80)}
        for cid in wanted:
            if cid not in cities:
                c = await s.get(City, cid)
                if c:
                    cities[cid] = c
        queued = await _queued(s, list(cities))
    soon = date.today() + timedelta(days=3)
    best = None
    for c in cities.values():
        due = stages_due(c, queued.get(c.id, 0))
        if not due:
            continue
        # Not the same city again within 20 minutes, unless a phone is waiting for it.
        if not _older((c.meta or {}).get("kb_step_at"), 20 / 1440) and c.id not in wanted:
            continue
        ready = c.kb_status == "ready"
        if c.id in wanted and not ready:
            rank, why = 0, "asked for by a phone"
        elif c.pilot and not ready:
            rank, why = 1, "pilot city"
        elif c.next_trip_start and c.next_trip_start <= soon and not ready:
            rank, why = 2, "trip starting soon"
        elif not ready:
            rank, why = 3, "travellers have trips here"
        elif c.id in wanted or c.pilot or (c.next_trip_start and c.next_trip_start <= soon):
            rank, why = 4, "refresh"
        else:
            rank, why = 5, "refresh"
        key = (rank, -(c.trip_count or 0), c.id)
        if best is None or key < best[0]:
            best = (key, c.id, why, due)
    return (best[1], best[2], best[3]) if best else None


async def step(city_id: int, budget_s: int = STEP_SECONDS, force: Optional[list[str]] = None) -> dict:
    """One bounded step of work on a city. force: stages to run even if not due."""
    r = cache.redis()
    lock = f"intel:kb:lock:{city_id}"
    if not await r.set(lock, "1", nx=True, ex=budget_s + 600):
        return {"busy": True}
    started = time.monotonic()
    left = lambda: budget_s - (time.monotonic() - started)  # noqa: E731
    out: dict = {"city_id": city_id}
    try:
        async with db.session() as s:
            city = await s.get(City, city_id)
            if city is None:
                return {"error": "no such city"}
            due = set(stages_due(city, (await _queued(s, [city_id])).get(city_id, 0))) | set(force or [])
            city.meta = {**(city.meta or {}), "kb_step_at": _now()}
            await s.commit()
        out["due"] = sorted(due)

        if "skeleton" in due:
            out["skeleton"] = await skeleton.build(city_id)

        async with db.session() as s:
            city = await s.get(City, city_id)
            if city.kb_status in ("none", "skeleton"):
                city.kb_status = "building"
                await s.commit()
            m = city.meta or {}
            if "text" in due or "skeleton" in due:
                st = await facts.from_skeleton(s, city)
                out["text"] = st
                tries = int(m.get("kb_text_tries") or 0) + 1
                # Done when every source was read; after 3 tries the rest waits for the next skeleton.
                if not st.get("errors") or tries >= 3:
                    city.meta = {**(city.meta or {}), "kb_text_facts_at": _now(), "kb_text_tries": 0}
                else:
                    city.meta = {**(city.meta or {}), "kb_text_tries": tries}
                await s.commit()

            if youtube.key() and left() > 300:
                if "discover" in due:
                    out["discover"] = await youtube.discover(s, city)
                    city.meta = {**(city.meta or {}), "kb_discover_at": _now()}
                    await s.commit()
                watched = []
                pause = _ts((city.meta or {}).get("kb_video_pause"))
                paused = pause is not None and datetime.now(timezone.utc) < pause
                while not paused and len(watched) < VIDEOS_PER_STEP and left() > 300:
                    batch = await youtube.process_queue(s, city, limit=1)
                    if not batch:
                        break
                    watched += batch
                    if batch[-1].get("skipped"):
                        # Video budget or model quota used up for now: videos wait three hours.
                        city.meta = {**(city.meta or {}), "kb_video_pause": (
                            datetime.now(timezone.utc) + timedelta(hours=3)).isoformat()}
                        await s.commit()
                        break
                if watched:
                    out["videos"] = watched

            out["sections"] = await guide.write_sections(s, city)
            out["cards"] = await guide.write_cards(s, city)
            if left() > 120:
                out["arrival"] = await arrival.write(s, city)
            if left() > 180:
                out["essentials"] = await essentials.write(s, city)
            if left() > 240:
                out["tours"] = await tour.warm(s, city)
            out["chunks"] = await guide.index(s, city)
            out["publish"] = await export.publish(s, city)
            n_sections = (await s.execute(select(func.count()).where(
                GuideSection.city_id == city.id, func.length(GuideSection.body) > 200))).scalar() or 0
            if n_sections >= 3 and city.kb_version > 0:
                if city.kb_status != "ready":
                    city.kb_status = "ready"
                    await r.zrem(WANTED, str(city.id))
            await s.commit()
            out["status"] = city.kb_status
            out["version"] = city.kb_version
    except Exception as exc:  # noqa: BLE001 - the next step resumes
        out["error"] = str(exc)[:300]
        out["paused_for_quota"] = quota_hit(exc)
        logger.warning("kb step %s stopped: %s", city_id, exc)
    finally:
        await r.delete(lock)
        out["seconds"] = round(time.monotonic() - started)
    logger.info("kb step %s", {k: v for k, v in out.items() if k not in ("videos",)})
    return out


async def tick() -> dict:
    """Beat: one step on the city that needs it most. Overlapping ticks skip."""
    r = cache.redis()
    if not await r.set("intel:kb:tick", "1", nx=True, ex=STEP_SECONDS + 900):
        return {"skipped": "a step is running"}
    try:
        pick = await next_city()
        if not pick:
            return {"idle": True}
        cid, why, due = pick
        logger.info("kb: city %s (%s), due %s", cid, why, due)
        return {"why": why, **(await step(cid))}
    finally:
        await r.delete("intel:kb:tick")


async def status(city: City) -> dict:
    m = city.meta or {}
    return {"city_id": city.id, "name": city.name, "status": city.kb_status, "version": city.kb_version,
            "refreshed_at": city.kb_refreshed_at.isoformat() if city.kb_refreshed_at else None,
            "pack_bytes": m.get("kb_pack_bytes")}
