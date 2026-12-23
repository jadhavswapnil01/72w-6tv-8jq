"""Database access for the intelligence tables (Postgres geofencing_db with PostGIS and pgvector).

One async engine per event loop: the API runs a single loop, while each Celery task runs asyncio.run() on a
fresh loop, and asyncpg connections can never cross loops.
"""
from __future__ import annotations

import asyncio
import logging
import os
import weakref
from contextlib import asynccontextmanager
from typing import AsyncIterator

from sqlalchemy import text
from sqlalchemy.ext.asyncio import AsyncEngine, AsyncSession, async_sessionmaker, create_async_engine

logger = logging.getLogger(__name__)

URL = os.getenv("GEOFENCE_DATABASE_URL", "postgresql+asyncpg://postgres:postgres@postgres:5432/geofencing_db")
if URL.startswith("postgresql://"):
    URL = URL.replace("postgresql://", "postgresql+asyncpg://", 1)

_engines: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, AsyncEngine]" = weakref.WeakKeyDictionary()
_makers: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, async_sessionmaker]" = weakref.WeakKeyDictionary()

# Set by init_db(): whether PostGIS / pgvector could be enabled (the old postgres:15-alpine image has neither).
FEATURES = {"postgis": False, "vector": False, "trgm": False}


def engine() -> AsyncEngine:
    loop = asyncio.get_running_loop()
    eng = _engines.get(loop)
    if eng is None:
        eng = create_async_engine(URL, pool_size=5, max_overflow=10, pool_recycle=1800, pool_pre_ping=True)
        _engines[loop] = eng
        _makers[loop] = async_sessionmaker(eng, class_=AsyncSession, expire_on_commit=False, autoflush=False)
    return eng


@asynccontextmanager
async def session() -> AsyncIterator[AsyncSession]:
    engine()
    maker = _makers[asyncio.get_running_loop()]
    async with maker() as s:
        try:
            yield s
        except Exception:
            await s.rollback()
            raise


async def get_session() -> AsyncIterator[AsyncSession]:
    """FastAPI dependency."""
    async with session() as s:
        yield s


async def init_db() -> dict:
    """Enables extensions and creates missing tables. Safe to run at every start."""
    from . import models  # noqa: F401 - registers the tables

    eng = engine()
    for ext, flag in (("postgis", "postgis"), ("vector", "vector"), ("pg_trgm", "trgm"), ("unaccent", None)):
        try:
            async with eng.begin() as conn:
                await conn.execute(text(f"CREATE EXTENSION IF NOT EXISTS {ext}"))
            if flag:
                FEATURES[flag] = True
        except Exception as exc:  # noqa: BLE001
            logger.warning("Extension %s unavailable: %s", ext, str(exc).splitlines()[0][:160])
    if not FEATURES["postgis"]:
        logger.error("PostGIS is missing: the intelligence tables need the saarthi-postgres image (db/postgres)")
        return dict(FEATURES)
    async with eng.begin() as conn:
        # The server, the clock and the worker start together: one creates, the others wait and find everything there.
        await conn.execute(text("SELECT pg_advisory_xact_lock(7206)"))
        await conn.run_sync(models.IntelBase.metadata.create_all, checkfirst=True)
        await conn.execute(text("CREATE SEQUENCE IF NOT EXISTS intel_zone_seq"))
        for stmt in models.POST_CREATE_SQL:
            await conn.execute(text(stmt))
    logger.info("Intelligence tables ready (%s)", ", ".join(k for k, v in FEATURES.items() if v))
    return dict(FEATURES)
