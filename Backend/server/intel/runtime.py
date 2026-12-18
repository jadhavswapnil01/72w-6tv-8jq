"""Run intelligence coroutines from Celery: one fresh loop per task, its clients closed when it ends."""
from __future__ import annotations

import asyncio
import logging
from typing import Any, Awaitable

logger = logging.getLogger(__name__)


async def close_loop_clients() -> None:
    """Closes the httpx client, Redis client and database engine made for the running loop."""
    from . import db
    from .common import cache, http
    loop = asyncio.get_running_loop()
    for closer in (lambda: http._clients.pop(loop, None), lambda: cache._clients.pop(loop, None)):
        c = closer()
        if c is not None:
            try:
                await c.aclose()
            except Exception as exc:  # noqa: BLE001
                logger.debug("close client: %s", exc)
    db._makers.pop(loop, None)
    eng = db._engines.pop(loop, None)
    if eng is not None:
        try:
            await eng.dispose()
        except Exception as exc:  # noqa: BLE001
            logger.debug("dispose engine: %s", exc)


def run(coro: Awaitable[Any]) -> Any:
    async def main():
        try:
            return await coro
        finally:
            await close_loop_clients()
    return asyncio.run(main())
