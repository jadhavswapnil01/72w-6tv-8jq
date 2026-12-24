"""Redis, in two stores. What must stay stands in the one that never drops anything (`redis()`: locks, counters, what is due, who was
told what, the worker's queue). What can be fetched again stands in the cache (`droppable()`), which throws the least used away when it
is full; the JSON functions here use only that one and never break the caller: when it is down, reads miss and writes are skipped."""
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
CACHE_URL = os.getenv("REDIS_CACHE_URL") or REDIS_URL             # without one of its own (development, checks) both are the same
_clients: "weakref.WeakKeyDictionary[asyncio.AbstractEventLoop, dict[str, aioredis.Redis]]" = weakref.WeakKeyDictionary()


def _client(url: str) -> aioredis.Redis:
    mine = _clients.setdefault(asyncio.get_running_loop(), {})
    if url not in mine:
        mine[url] = aioredis.Redis.from_url(url, decode_responses=True, socket_timeout=3, socket_connect_timeout=3)
    return mine[url]


def redis() -> aioredis.Redis:
    """The store that keeps."""
    return _client(REDIS_URL)


def droppable() -> aioredis.Redis:
    """The cache: anything in it may be gone the next moment."""
    return redis() if CACHE_URL == REDIS_URL else _client(CACHE_URL)


async def close_clients() -> None:
    """Those of the running loop."""
    for r in _clients.pop(asyncio.get_running_loop(), {}).values():
        await r.aclose()


def redis_of(url: str) -> aioredis.Redis:
    """Another database of it (the worker's queues); whoever asks for it closes it."""
    return aioredis.Redis.from_url(url, decode_responses=True, socket_timeout=3, socket_connect_timeout=3)


def key(prefix: str, *parts: Any) -> str:
    raw = json.dumps(parts, sort_keys=True, ensure_ascii=False, default=str)
    return f"intel:{prefix}:{hashlib.sha1(raw.encode()).hexdigest()[:24]}"


async def get_json(k: str) -> Optional[Any]:
    try:
        raw = await droppable().get(k) or await _from_before(k)
        return json.loads(raw) if raw else None
    except Exception as exc:  # noqa: BLE001 - cache must never fail a request
        logger.debug("cache get %s failed: %s", k, exc)
        return None


async def _from_before(k: str) -> Optional[str]:
    """Until 3.3.9 there was one store for everything: what was cached there moves over when it is asked for. (Can go in spring 2027.)"""
    if CACHE_URL == REDIS_URL or not (raw := await redis().get(k)):
        return None
    await droppable().set(k, raw, ex=max(1, await redis().ttl(k)))
    await redis().delete(k)
    return raw


async def set_json(k: str, value: Any, ttl: int) -> None:
    try:
        await droppable().set(k, json.dumps(value, ensure_ascii=False, default=str), ex=max(1, int(ttl)))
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
