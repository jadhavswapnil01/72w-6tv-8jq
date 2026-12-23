"""Background work of the intelligence layer (queue "intel"). Each task runs its coroutine on a fresh loop."""
import asyncio
import logging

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


@celery_app.task(name="intel.cities.seed_pilots", ignore_result=True)
def seed_pilots():
    async def go():
        if await _ready():
            from server.intel import cities
            return await cities.seed_pilots()
    return _run(go())


@celery_app.task(name="intel.cities.recount_trips", ignore_result=True, time_limit=1800, soft_time_limit=1700)
def recount_trips():
    async def go():
        if await _ready():
            from server.intel import cities
            return await cities.recount_trips()
    return _run(go())


@celery_app.task(name="intel.cities.enrich_pending", ignore_result=True)
def enrich_pending():
    """Boundary and wiki ids for the towns in use that have none yet."""
    async def go():
        if not await _ready():
            return 0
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
    return _run(go())


# ------------------------------------------------------------------------------- signals and zones (phase 1)

@celery_app.task(name="intel.signals.official", ignore_result=True, time_limit=900, soft_time_limit=840)
def poll_official():
    """SACHET, Google Weather alerts and USGS: new alerts become regional zones (no model involved)."""
    async def go():
        if await _ready():
            from server.intel.signals import pipeline
            return await pipeline.ingest_official()
    return _run(go())


@celery_app.task(name="intel.signals.news", ignore_result=True, time_limit=3000, soft_time_limit=2900)
def poll_news():
    """Every active city: headlines, extraction, places, events, zones."""
    async def go():
        if await _ready():
            from server.intel.signals import pipeline
            return await pipeline.refresh_all()
    return _run(go())


@celery_app.task(name="intel.signals.city", ignore_result=True, time_limit=1800, soft_time_limit=1700)
def refresh_city(city_id: int):
    async def go():
        if await _ready():
            from server.intel.signals import pipeline
            return await pipeline.refresh_city(int(city_id))
    return _run(go())


@celery_app.task(name="intel.zones.rebuild", ignore_result=True, time_limit=600, soft_time_limit=560)
def rebuild_zones():
    """Schedules and decay move with time even when nothing new arrives."""
    async def go():
        if await _ready():
            from server.intel.signals import pipeline
            return await pipeline.rebuild_all_zones()
    return _run(go())


# ------------------------------------------------------------------------------------ knowledge base (phase 2)

@celery_app.task(name="intel.kb.tick", ignore_result=True, time_limit=2400, soft_time_limit=2300)
def kb_tick():
    """One bounded step on the city whose guide is needed most (asked for, trip soon, on a trip); towns nobody travels to wait."""
    async def go():
        if await _ready():
            from server.intel.kb import build
            return await build.tick()
    return _run(go())


@celery_app.task(name="intel.kb.city", ignore_result=True, time_limit=2400, soft_time_limit=2300)
def kb_city(city_id: int, force=None):
    async def go():
        if await _ready():
            from server.intel.kb import build
            return await build.step(int(city_id), force=list(force or []))
    return _run(go())


# ------------------------------------------------------------------------------------- proactive (phase 4)

@celery_app.task(name="intel.signals.investigate", ignore_result=True, time_limit=900, soft_time_limit=840)
def investigate_due():
    """The research agent: the events most worth checking now, a few per run (plan section 9)."""
    async def go():
        if await _ready():
            from server.intel.signals import investigate
            return await investigate.run_due(limit=3)
    return _run(go())


@celery_app.task(name="intel.signals.investigate_one", ignore_result=True, time_limit=400, soft_time_limit=360)
def investigate_one(event_id: int):
    async def go():
        if await _ready():
            from server.intel.signals import investigate
            return await investigate.investigate(int(event_id))
    return _run(go())


@celery_app.task(name="intel.cells.seed", ignore_result=True, time_limit=2100, soft_time_limit=2000)
def cells_seed():
    """Cell towers from OpenCelliD around pilot and trip cities, so phones can place themselves by cell there."""
    async def go():
        if await _ready():
            from server.cells import seed
            return await seed.tick()
    return _run(go())


@celery_app.task(name="intel.brief.morning", ignore_result=True, time_limit=900, soft_time_limit=840)
def brief_morning():
    """The morning brief: one push a day between 7:15 and 9:30 in India for travellers with something to know."""
    async def go():
        if await _ready():
            from server.intel import now
            return await now.morning()
    return _run(go())


@celery_app.task(name="intel.alerts.run", ignore_result=True, time_limit=600, soft_time_limit=560)
def alerts_run():
    """Alerts engine v2: who should hear about the zones that changed (plan section 11)."""
    async def go():
        if await _ready():
            from server.intel import alerts
            return await alerts.run()
    return _run(go())


@celery_app.task(name="intel.traces.clean", ignore_result=True, time_limit=300, soft_time_limit=280)
def traces_clean():
    """How answers came about is kept for 30 days, what was said about them for a year."""
    async def go():
        if await _ready():
            from server.intel import feedback, trace
            return await feedback.clean(), await trace.clean()
    return _run(go())


@celery_app.task(name="intel.history.refresh", ignore_result=True, time_limit=2400, soft_time_limit=2300)
def history_refresh(force: bool = False):
    """Ten years of news events per city from GDELT on BigQuery: baselines, month profiles and history zones."""
    async def go():
        if await _ready():
            from server.intel.signals import history
            return await history.refresh(force=bool(force))
    return _run(go())


@celery_app.task(name="intel.desk.tick", ignore_result=True, time_limit=170, soft_time_limit=150)
def desk_tick():
    """The authority desk on autopilot: SOS follow-ups and unclear reports, a person only for what is unclear."""
    async def go():
        await _ready()
        from server import desk
        return await desk.tick()
    return _run(go())


@celery_app.task(name="intel.checkin.tick", ignore_result=True, time_limit=120, soft_time_limit=100)
def checkin_tick():
    """Check-in timers: "Are you safe?" at the deadline, the chosen groups told five minutes later."""
    async def go():
        from server import checkin
        return await checkin.tick()
    return _run(go())
