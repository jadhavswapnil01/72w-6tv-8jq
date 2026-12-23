"""Small JSON cache on Redis that never breaks the caller: when Redis is down, reads miss and writes are skipped."""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import os
import weakref
from typing import Any, Awaitable, Callable, Optional

import redis.asyncio as aioredis

logger = logging.getLogger(__name__)

REDIS_URL = os.getenv("REDIS_URL", "redis://redis:6379/0")
_clients: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, aioredis.Redis]" = weakref.WeakKeyDictionary()


def redis() -> aioredis.Redis:
    loop = asyncio.get_running_loop()
    r = _clients.get(loop)
    if r is None:
        r = aioredis.Redis.from_url(REDIS_URL, decode_responses=True, socket_timeout=3, socket_connect_timeout=3)
        _clients[loop] = r
    return r


def redis_of(url: str) -> aioredis.Redis:
    """Another database of it (the worker's queues); whoever asks for it closes it."""
    return aioredis.Redis.from_url(url, decode_responses=True, socket_timeout=3, socket_connect_timeout=3)


def key(prefix: str, *parts: Any) -> str:
    raw = json.dumps(parts, sort_keys=True, ensure_ascii=False, default=str)
    return f"intel:{prefix}:{hashlib.sha1(raw.encode()).hexdigest()[:24]}"


async def get_json(k: str) -> Optional[Any]:
    try:
        raw = await redis().get(k)
        return json.loads(raw) if raw else None
    except Exception as exc:  # noqa: BLE001 - cache must never fail a request
        logger.debug("cache get %s failed: %s", k, exc)
        return None


async def set_json(k: str, value: Any, ttl: int) -> None:
    try:
        await redis().set(k, json.dumps(value, ensure_ascii=False, default=str), ex=max(1, int(ttl)))
    except Exception as exc:  # noqa: BLE001
        logger.debug("cache set %s failed: %s", k, exc)


async def cached(k: str, ttl: int, produce: Callable[[], Awaitable[Any]],
                 keep: Callable[[Any], bool] = lambda v: bool(v)) -> Any:
    """Value from cache, else produce() and cache it when keep(value)."""
    hit = await get_json(k)
    if hit is not None:
        return hit
    value = await produce()
    if keep(value):
        await set_json(k, value, ttl)
    return value


async def incr_window(k: str, ttl: int, by: int = 1) -> int:
    """Counter that expires ttl seconds after its first increment (budgets, rate windows). 0 when Redis is down."""
    try:
        r = redis()
        n = await r.incrby(k, by)
        if n == by:
            await r.expire(k, ttl)
        return int(n)
    except Exception:  # noqa: BLE001
        return 0
