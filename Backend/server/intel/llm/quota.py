"""Free-tier quotas per model, shared across processes through Redis (in-process fallback without Redis).

Limits come from the project's AI Studio rate-limit page (owner's table, 2026-12-02); LLM_QUOTAS (JSON
{"model": [rpm, rpd, tpm]}) overrides them without a code change. Background ("batch") work may use only part
of each window so a traveller's chat always finds room.
"""
from __future__ import annotations

import json
import logging
import os
import time
from collections import defaultdict
from dataclasses import dataclass
from datetime import datetime, timedelta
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
    "gemini-2.5-flash": Quota(5, 20, 250_000),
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


async def cooling(model: str) -> bool:
    try:
        return bool(await cache.redis().exists(f"intel:llm:cool:{model}"))
    except Exception:  # noqa: BLE001
        return _local_exp.get(f"cool:{model}", 0) > time.time()


async def cool_down(model: str, seconds: float, reason: str = "") -> None:
    seconds = max(1, int(seconds))
    try:
        await cache.redis().set(f"intel:llm:cool:{model}", reason[:200] or "1", ex=seconds)
    except Exception:  # noqa: BLE001
        _local_exp[f"cool:{model}"] = time.time() + seconds


async def acquire(model: str, est_tokens: int, priority: str = "batch") -> bool:
    """Reserves one call and its tokens in this minute and today. False (and nothing reserved) if over."""
    q = quotas().get(model)
    if q is None or await cooling(model):
        return False
    share = BATCH_SHARE if priority == "batch" else {"rpm": 1.0, "tpm": 1.0, "rpd": 1.0}
    if est_tokens > q.tpm * 0.75:
        return False
    minute = int(time.time() // 60)
    day = pacific_day()
    k_rpm, k_tpm, k_rpd = (f"intel:llm:rpm:{model}:{minute}", f"intel:llm:tpm:{model}:{minute}",
                           f"intel:llm:rpd:{model}:{day}")
    rpm = await _incr(k_rpm, 1, 70)
    tpm = await _incr(k_tpm, est_tokens, 70)
    rpd = await _incr(k_rpd, 1, seconds_to_pacific_midnight() + 60)
    if rpm > q.rpm * share["rpm"] or tpm > q.tpm * share["tpm"] or rpd > q.rpd * share["rpd"]:
        await _incr(k_rpm, -1, 70)
        await _incr(k_tpm, -est_tokens, 70)
        await _incr(k_rpd, -1, seconds_to_pacific_midnight() + 60)
        return False
    return True


async def settle_tokens(model: str, estimated: int, actual: int) -> None:
    """Corrects this minute's token count once the real usage is known."""
    if actual and actual != estimated:
        await _incr(f"intel:llm:tpm:{model}:{int(time.time() // 60)}", actual - estimated, 70)


async def exhaust_day(model: str) -> None:
    q = quotas().get(model)
    if q:
        await _incr(f"intel:llm:rpd:{model}:{pacific_day()}", q.rpd, seconds_to_pacific_midnight() + 60)


async def record_usage(task: str, model: str, tokens_in: int, tokens_out: int, ok: bool, cached: bool = False,
                       escalated: bool = False) -> None:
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


async def usage_report(day: str | None = None) -> dict:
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
        try:
            used = int(await cache.redis().get(f"intel:llm:rpd:{m}:{pacific_day()}") or 0)
        except Exception:  # noqa: BLE001
            used = 0
        models[m] = {"used_today": used, "limit_per_day": q.rpd, "cooling": await cooling(m)}
    return {"day": day, "tasks": tasks, "models": models}
