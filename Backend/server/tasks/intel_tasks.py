"""Background work of the intelligence layer (queue "intel"). Each task runs its coroutine on a fresh loop.

What has @job runs by itself: its times stand here, the developer can change them (server/intel/clock.py)."""
import asyncio
import logging

from server.intel.clock import HERE, job
from server.worker import celery_app

logger = logging.getLogger(__name__)


def _run(coro):
    from server.intel.runtime import run
    return run(coro)


async def _ready() -> bool:
    from server.intel.db import FEATURES, init_db
    if not FEATURES["postgis"]:
        await init_db()
    return FEATURES["postgis"]


@job("seed", "Towns to begin with", "The pilot towns are in the list of towns", every=12 * 3600, timeout_s=240, task="intel.cities.seed_pilots")
async def seed_pilots():
    from server.intel import cities
    return await cities.seed_pilots()


@job("towns", "Towns in use", "Counts which towns are on somebody's way", at="02:17", timeout_s=1700, task="intel.cities.recount_trips")
async def recount_trips():
    from server.intel import cities
    return await cities.recount_trips()


@job("borders", "Borders of towns", "Border and encyclopedia for towns in use that have none yet", every=20 * 60, timeout_s=240, task="intel.cities.enrich_pending")
async def enrich_pending():
    """Boundary and wiki ids for the towns in use that have none yet."""
    from sqlalchemy import select
    from server.intel import cities, db
    from server.intel.models import City
    async with db.session() as s:
        ids = (await s.execute(select(City.id).where(
            cities.using(), ~City.meta.has_key("enriched_at")).limit(20))).scalars().all()
    for cid in ids:
        try:
            await cities.enrich(cid)
        except Exception as exc:  # noqa: BLE001
            logger.warning("enrich %s failed: %s", cid, exc)
    return len(ids)


# ------------------------------------------------------------------------------- signals and zones (phase 1)

@job("official", "Official warnings", "SACHET, weather and earthquake warnings become areas", every=15 * 60, timeout_s=840, task="intel.signals.official",
     off="No official warning reaches anybody.")
async def poll_official():
    """SACHET, Google Weather alerts and USGS: new alerts become regional zones (no model involved)."""
    from server.intel.signals import pipeline
    return await pipeline.ingest_official()


@job("kinds", "Kinds of travellers", "People with like tastes become a kind, which is used only after a yes", every=7 * 86400, timeout_s=600,
     task="intel.me.kinds", off="No new kinds are proposed.")
async def kinds_of_travellers():
    from server.intel.me import kinds
    return await kinds.look()


@job("rejudge", "Judged once more", "After a change of the rules a model reads what is still shown of every town", every=30 * 60, timeout_s=1500,
     task="intel.zones.rejudge", off="Towns on hold keep the areas they have until those run out.")
async def rejudge_zones():
    """Once per town whenever worth.RULE is raised."""
    from server.intel.signals import pipeline
    return await pipeline.rejudge()


@job("archive", "News archive", "What Indian towns are named in, from a file every quarter of an hour", every=15 * 60, timeout_s=800,
     task="intel.news.archive", off="Towns ask the archive one by one, and soon it refuses.")
async def news_archive():
    """GDELT's newest files, once for all towns."""
    from server.intel.web import archive
    return await archive.tick()


@job("news", "City news", "Headlines of towns in use become reports and areas", every=30 * 60, timeout_s=2900, task="intel.signals.news")
async def poll_news():
    """Every active city: headlines, extraction, places, events, zones."""
    from server.intel.signals import pipeline
    return await pipeline.refresh_all()


@celery_app.task(name="intel.signals.city", ignore_result=True, time_limit=1800, soft_time_limit=1700)
def refresh_city(city_id: int):
    async def go():
        if await _ready():
            from server.intel.signals import pipeline
            return await pipeline.refresh_city(int(city_id))
    return _run(go())


@job("zones", "Areas on the map", "Areas grow, fade and end with time, also when nothing new arrives", at=":07,:22,:37,:52", timeout_s=560,
     task="intel.zones.rebuild", off="Areas that are over stay on the map.")
async def rebuild_zones():
    """Schedules and decay move with time even when nothing new arrives."""
    from server.intel.signals import pipeline
    return await pipeline.rebuild_all_zones()


# ------------------------------------------------------------------------------------ knowledge base (phase 2)

@job("new_guides", "New towns", "What open data says of a town somebody just added: sights, help, the way there", every=3 * 60, timeout_s=1200,
     task="intel.kb.begin", off="A new town waits for its turn among the other guides.")
async def kb_begin():
    """Level 1 of the guides, without any model."""
    from server.intel.kb import build
    return await build.begin()


@job("guides", "City guides", "One step on the guide that is needed most", every=10 * 60, timeout_s=2300, task="intel.kb.tick")
async def kb_tick():
    """One bounded step on the city whose guide is needed most (asked for, trip soon, on a trip); towns nobody travels to wait."""
    from server.intel.kb import build
    return await build.tick()


@job("plans", "Trip plans", "Ready plans for towns in use, and the tours and cars sold there: read page by page, each once a month", every=20 * 60, timeout_s=840,
     task="intel.plans.tick", off="Ready plans stay as they are; no new tours, no new prices.")
async def plans_tick():
    """Ready plans (intel/plans/best.py) and one round of reading about tours (research.py)."""
    from server.intel.plans import research
    return await research.tick()


@celery_app.task(name="intel.plans.town", ignore_result=True, time_limit=900, soft_time_limit=840)
def plans_town(city_id: int):
    """The developer asks for a look at one town now."""
    async def go():
        if await _ready():
            from server.intel import db
            from server.intel.models import City
            from server.intel.plans import best, research
            async with db.session() as s:
                if (city := await s.get(City, int(city_id))) is not None:
                    await best.make(s, city)
                    return await research.town(s, city, search_now=True, limit_s=700)
    return _run(go())


@celery_app.task(name="intel.kb.city", ignore_result=True, time_limit=2400, soft_time_limit=2300)
def kb_city(city_id: int, force=None, section=None, asked=None):
    """A step somebody asked for: on the whole guide, or only [section] written again."""
    async def go():
        if await _ready():
            from server.intel.kb import build
            if section:
                return await build.rewrite(int(city_id), section, asked)
            return await build.step(int(city_id), force=list(force or []), why="asked", asked=asked)
    return _run(go())


# ------------------------------------------------------------------------------------- proactive (phase 4)

@job("checks", "Unclear reports", "The reports most worth checking are checked again", every=5 * 60, timeout_s=840, task="intel.signals.investigate")
async def investigate_due():
    """The research agent: the events most worth checking now, a few per run (plan section 9)."""
    from server.intel.signals import investigate
    return await investigate.run_due(limit=3)


@celery_app.task(name="intel.signals.investigate_one", ignore_result=True, time_limit=400, soft_time_limit=360)
def investigate_one(event_id: int):
    async def go():
        if await _ready():
            from server.intel.signals import investigate
            return await investigate.investigate(int(event_id))
    return _run(go())


@job("cells", "Cell towers", "Towers around towns in use, so that phones find themselves without GPS", every=30 * 60, timeout_s=2000,
     task="intel.cells.seed", off="Phones keep the towers they have; new ones are learned only when a phone asks.")
async def cells_seed():
    """Cell towers from OpenCelliD around pilot and trip cities, so phones can place themselves by cell there."""
    from server.cells import seed
    return await seed.tick()


@job("brief", "Morning brief", "One message between 7:15 and 9:30 for whoever has something to know today", every=15 * 60, timeout_s=840,
     task="intel.brief.morning")
async def brief_morning():
    """The morning brief: one push a day between 7:15 and 9:30 in India for travellers with something to know."""
    from server.intel import now
    return await now.morning()


@job("alerts", "Alerts", "Tells those concerned about areas that changed", every=3 * 60, lane=HERE, timeout_s=560, task="intel.alerts.run",
     off="Nobody is warned of a new danger.")
async def alerts_run():
    """Alerts engine v2: who should hear about the zones that changed (plan section 11)."""
    from server.intel import alerts
    return await alerts.run()


@job("tidy", "Tidying up", "What was kept for its time goes: positions, flows, thumbs, questions, runs of jobs, guide steps, unused pictures", at="03:11", timeout_s=280, task="intel.traces.clean",
     off="Data stays longer than the app promises.")
async def traces_clean():
    """How answers came about is kept for 30 days, what was said about them for a year."""
    from server.intel import clock, feedback, trace
    from server.intel.common import kept
    from server.intel.kb import backstage, pictures
    from server.intel.me import keep
    return {"observations": await keep.clean(), "thumbs": await feedback.clean(), "flows": await trace.clean(), "questions": await kept.clean(), "runs": await clock.clean(),
            "guide steps": await backstage.clean(), "pictures": await pictures.tidy()}


@job("history", "Past events", "Ten years of news per town from GDELT; it is read when missing or a month old", at="03:41", timeout_s=2300,
     task="intel.history.refresh")
async def history_refresh():
    """Reads BigQuery at most once in six days."""
    from server.intel.signals import history
    return await history.refresh(force=False)


@job("desk", "SOS follow-up", "Looks after an open SOS: call 112, are you safe, a person when it is unclear", every=60, lane=HERE,
     timeout_s=150, always=True, task="intel.desk.tick", off="Nobody follows up an SOS that no officer has picked up.")
async def desk_tick():
    """The authority desk on autopilot: SOS follow-ups and unclear reports, a person only for what is unclear."""
    from server import desk
    return await desk.tick()


@job("checkin", "Check-in timers", "Asks at the deadline, tells the chosen groups five minutes later", every=60, lane=HERE, timeout_s=100,
     always=True, task="intel.checkin.tick", off="Only the app's own server looks after check-in timers.")
async def checkin_tick():
    """Check-in timers: "Are you safe?" at the deadline, the chosen groups told five minutes later."""
    from server import checkin
    return await checkin.tick()
