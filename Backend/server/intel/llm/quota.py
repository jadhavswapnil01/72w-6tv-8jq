"""Free-tier quotas per model and per API key, shared across processes through Redis (in-process fallback
without Redis).

Limits come from the project's AI Studio rate-limit page (owner's table, checked again 2026-12-17); LLM_QUOTAS (JSON
{"model": [rpm, rpd, tpm]}) overrides them without a code change. Background ("batch") work may use only part
of each window so a traveller's chat always finds room.

Google counts the free tier per Cloud project, so each key (GEMINI_API_KEY, GEMINI_API_KEY_2, ...) has its own
counters, named by a short hash of the key ("slot"): when one key's minute or day is used up, the next key serves.
An empty slot is the single-key layout (kept for callers that name none).
"""
from __future__ import annotations

import contextvars
import json
import logging
import os
import time
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timedelta
from typing import Optional
from zoneinfo import ZoneInfo

from ..common import cache

logger = logging.getLogger(__name__)
PACIFIC = ZoneInfo("America/Los_Angeles")


@dataclass(frozen=True)
class Quota:
    rpm: int
    rpd: int
    tpm: int


DEFAULT_QUOTAS = {
    "gemini-3.8-flash": Quota(5, 20, 250_000),
    "gemini-4-hydrogen": Quota(5, 20, 250_000),
    "gemini-3.6-flash": Quota(5, 20, 250_000),
    "gemini-3-flash-preview": Quota(5, 20, 250_000),
    "gemini-3.5-flash-lite": Quota(15, 500, 250_000),
    "gemini-3.1-flash-lite": Quota(15, 500, 250_000),
    "gemini-2.5-flash-lite": Quota(10, 20, 250_000),
    "gemma-4-31b-it": Quota(30, 14_400, 16_000),
    "gemma-4-26b-a4b-it": Quota(30, 14_400, 16_000),
}
BATCH_SHARE = {"rpm": 0.7, "tpm": 0.7, "rpd": 0.85}


def quotas() -> dict[str, Quota]:
    q = dict(DEFAULT_QUOTAS)
    raw = os.getenv("LLM_QUOTAS", "").strip()
    if raw:
        try:
            for model, (rpm, rpd, tpm) in json.loads(raw).items():
                q[model] = Quota(int(rpm), int(rpd), int(tpm))
        except (ValueError, TypeError) as exc:
            logger.warning("LLM_QUOTAS ignored: %s", exc)
    return q


def pacific_day(now: float | None = None) -> str:
    return datetime.fromtimestamp(now or time.time(), PACIFIC).strftime("%Y-%m-%d")


def seconds_to_pacific_midnight(now: float | None = None) -> int:
    local = datetime.fromtimestamp(now or time.time(), PACIFIC)
    nxt = datetime.combine((local + timedelta(days=1)).date(), datetime.min.time(), PACIFIC)
    return max(60, int(nxt.timestamp() - local.timestamp()))


# Fallback counters when Redis is unreachable (per process only).
_local: dict[str, float] = defaultdict(float)
_local_exp: dict[str, float] = {}


def _lincr(key: str, by: float, ttl: int) -> float:
    now = time.time()
    if _local_exp.get(key, 0) < now:
        _local[key], _local_exp[key] = 0.0, now + ttl
    _local[key] += by
    return _local[key]


async def _incr(key: str, by: int, ttl: int) -> float:
    try:
        r = cache.redis()
        pipe = r.pipeline()
        pipe.incrby(key, by)
        pipe.expire(key, ttl, nx=True)
        n, _ = await pipe.execute()
        return float(n)
    except Exception:  # noqa: BLE001
        return _lincr(key, by, ttl)


def _p(slot: str) -> str:
    return f"{slot}:" if slot else ""


async def _exists(key: str) -> bool:
    try:
        return bool(await cache.redis().exists(f"intel:llm:{key}"))
    except Exception:  # noqa: BLE001
        return _local_exp.get(key, 0) > time.time()


async def _set_cool(key: str, seconds: float, reason: str) -> None:
    seconds = max(1, int(seconds))
    try:
        await cache.redis().set(f"intel:llm:{key}", reason[:200] or "1", ex=seconds)
    except Exception:  # noqa: BLE001
        _local_exp[key] = time.time() + seconds


async def cooling(model: str, slot: str = "") -> bool:
    """The model rests everywhere (Google's side), or on this key (its quota), or the key itself rests."""
    if await _exists(f"cool:{model}"):
        return True
    return bool(slot) and (await _exists(f"cool:{slot}:{model}") or await _exists(f"keycool:{slot}"))


async def cool_down(model: str, seconds: float, reason: str = "", slot: str = "") -> None:
    """Rests [model] on one key (its quota ran out), or on every key when [slot] is empty (a server error)."""
    await _set_cool(f"cool:{_p(slot)}{model}", seconds, reason)


async def cool_key(slot: str, seconds: float, reason: str = "") -> None:
    """Rests a whole key (refused as invalid or not allowed): every model skips it meanwhile."""
    if slot:
        await _set_cool(f"keycool:{slot}", seconds, reason)


async def key_cooling(slot: str) -> bool:
    return bool(slot) and await _exists(f"keycool:{slot}")


OVERLOAD_REST_S = 40       # how long a model rests that Google has no room for; twice as long each time it happens again
OVERLOAD_MOST_S = 600


async def tired(model: str) -> bool:
    """It was overloaded or silent a moment ago: the others are asked first, it only when nobody else can answer."""
    return await _exists(f"tired:{model}")


async def tire(model: str, seconds: float, reason: str = "") -> None:
    await _set_cool(f"tired:{model}", seconds, reason)


async def overloaded(model: str, slot: Optional[str] = None) -> None:
    """Google has no room for [model] just now ("switch to another model", say its docs, and come back later each time).
    A refused call does not count in the day of the key ([slot]) it was made with."""
    times = await _incr(f"intel:llm:over:{model}", 1, 900)
    await tire(model, min(OVERLOAD_MOST_S, OVERLOAD_REST_S * 2 ** (int(times) - 1)), "overloaded")
    if slot is not None:
        await _incr(f"intel:llm:rpd:{_p(slot)}{model}:{pacific_day()}", -1, seconds_to_pacific_midnight() + 60)


SLOW_REST_S = 90           # how long a model rests that stayed silent and was overtaken; three times as long when it does so again
SLOW_MOST_S = 1800


async def slow(model: str) -> None:
    """It hung while somebody waited. One that hangs now mostly still does at the next question, minutes later, and each time that costs
    them the seconds until the next model is asked."""
    times = await _incr(f"intel:llm:slow:{model}", 1, 7200)
    await tire(model, min(SLOW_MOST_S, SLOW_REST_S * 3 ** (int(times) - 1)), "slow")


SCARCE = 50                # calls a day under which a model is kept for the questions that need it


async def acquire(model: str, est_tokens: int, priority: str = "batch", slot: str = "", day_share: float = 1.0,
                  tired_too: bool = False) -> bool:
    """Reserves one call and its tokens in this minute and today on one key. False (nothing reserved) if over.
    [day_share]: how much of a scarce model's day this task may use, the rest waits for harder questions.
    [tired_too]: nobody else is left, so a model that was overloaded a moment ago may be asked again."""
    q = quotas().get(model)
    if q is None or await cooling(model, slot) or not tired_too and await tired(model):
        return False
    share = dict(BATCH_SHARE) if priority == "batch" else {"rpm": 1.0, "tpm": 1.0, "rpd": 1.0}
    if q.rpd <= SCARCE:
        share["rpd"] = min(share["rpd"], day_share)
    if est_tokens > q.tpm * 0.75:
        return False
    minute = int(time.time() // 60)
    day = pacific_day()
    k = _p(slot)
    k_rpm, k_tpm, k_rpd = (f"intel:llm:rpm:{k}{model}:{minute}", f"intel:llm:tpm:{k}{model}:{minute}",
                           f"intel:llm:rpd:{k}{model}:{day}")
    rpm = await _incr(k_rpm, 1, 70)
    tpm = await _incr(k_tpm, est_tokens, 70)
    rpd = await _incr(k_rpd, 1, seconds_to_pacific_midnight() + 60)
    if rpm > q.rpm * share["rpm"] or tpm > q.tpm * share["tpm"] or rpd > q.rpd * share["rpd"]:
        await _incr(k_rpm, -1, 70)
        await _incr(k_tpm, -est_tokens, 70)
        await _incr(k_rpd, -1, seconds_to_pacific_midnight() + 60)
        return False
    return True


async def settle_tokens(model: str, estimated: int, actual: int, slot: str = "") -> None:
    """Corrects this minute's token count once the real usage is known."""
    if actual and actual != estimated:
        await _incr(f"intel:llm:tpm:{_p(slot)}{model}:{int(time.time() // 60)}", actual - estimated, 70)


async def exhaust_day(model: str, slot: str = "") -> None:
    q = quotas().get(model)
    if q:
        await _incr(f"intel:llm:rpd:{_p(slot)}{model}:{pacific_day()}", q.rpd, seconds_to_pacific_midnight() + 60)


# When set to a dict: what a piece of work asks of the models, {name: [calls, tokens in, tokens out]} (kb/steps.py).
SPENT: contextvars.ContextVar[Optional[dict]] = contextvars.ContextVar("llm_spent", default=None)


async def record_usage(task: str, model: str, tokens_in: int, tokens_out: int, ok: bool, cached: bool = False,
                       escalated: bool = False) -> None:
    if (spent := SPENT.get()) is not None and not cached:
        sums = spent.setdefault(model, [0, 0, 0])
        sums[0], sums[1], sums[2] = sums[0] + 1, sums[1] + int(tokens_in or 0), sums[2] + int(tokens_out or 0)
    day = datetime.utcnow().strftime("%Y-%m-%d")
    key = f"intel:llm:usage:{day}"
    try:
        r = cache.redis()
        pipe = r.pipeline()
        base = f"{task}|{model}"
        pipe.hincrby(key, f"{base}|calls", 0 if cached else 1)
        pipe.hincrby(key, f"{base}|cache_hits", 1 if cached else 0)
        pipe.hincrby(key, f"{base}|failures", 0 if ok else 1)
        pipe.hincrby(key, f"{base}|escalations", 1 if escalated else 0)
        pipe.hincrby(key, f"{base}|tokens_in", int(tokens_in or 0))
        pipe.hincrby(key, f"{base}|tokens_out", int(tokens_out or 0))
        pipe.expire(key, 40 * 24 * 3600)
        await pipe.execute()
    except Exception:  # noqa: BLE001
        pass


async def usage_report(day: str | None = None, slots: list[str] | None = None) -> dict:
    """Calls per task and model, and each model's use today on each key ("key 1" is GEMINI_API_KEY)."""
    if slots is None:
        from .run import api_keys
        slots = [s for s, _ in api_keys()]
    day = day or datetime.utcnow().strftime("%Y-%m-%d")
    try:
        raw = await cache.redis().hgetall(f"intel:llm:usage:{day}")
    except Exception:  # noqa: BLE001
        return {"day": day, "tasks": {}}
    tasks: dict = {}
    for field, value in raw.items():
        task, model, metric = field.split("|")
        tasks.setdefault(task, {}).setdefault(model, {})[metric] = int(value)
    models = {}
    for m, q in quotas().items():
        per_key = []
        for i, slot in enumerate(slots or [""]):
            try:
                used = int(await cache.redis().get(f"intel:llm:rpd:{_p(slot)}{m}:{pacific_day()}") or 0)
            except Exception:  # noqa: BLE001
                used = 0
            per_key.append({"key": i + 1, "used_today": min(used, q.rpd),
                            "cooling": await cooling(m, slot) or await tired(m)})
        models[m] = {"used_today": sum(k["used_today"] for k in per_key), "limit_per_day": q.rpd * len(per_key),
                     "keys": per_key}
    keys = [{"key": i + 1, "resting": await key_cooling(slot)} for i, slot in enumerate(slots or [])]
    return {"day": day, "tasks": tasks, "models": models, "keys": keys}
