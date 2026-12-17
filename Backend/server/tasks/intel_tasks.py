"""Background work of the intelligence layer (queue "intel"). Each task runs its coroutine on a fresh loop."""
import asyncio
import logging

from server.worker import celery_app

logger = logging.getLogger(__name__)


def _run(coro):
    return asyncio.run(coro)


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
    """Boundary and wiki ids for cities added since the last run."""
    async def go():
        if not await _ready():
            return 0
        from sqlalchemy import select
        from server.intel import cities, db
        from server.intel.models import City
        async with db.session() as s:
            ids = (await s.execute(select(City.id).where(~City.meta.has_key("enriched_at")).limit(20))).scalars().all()
        for cid in ids:
            try:
                await cities.enrich(cid)
            except Exception as exc:  # noqa: BLE001
                logger.warning("enrich %s failed: %s", cid, exc)
        return len(ids)
    return _run(go())
