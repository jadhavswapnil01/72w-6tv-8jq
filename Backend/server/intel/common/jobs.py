"""Work that outlives the screen that started it: when a long job finishes and the traveller is not looking at it,
their phone hears about it as a notification that opens the same screen at its result.

A screen that is watching a job polls it; each poll marks the job as watched for a few seconds. A job that finishes
while nobody watches sends a push instead.
"""
from __future__ import annotations

import logging
from typing import Optional

from . import cache

logger = logging.getLogger(__name__)
WATCH_TTL = 8          # seconds a poll counts as "the traveller is looking"


def _watch_key(kind: str, job: str) -> str:
    return f"intel:jobwatch:{kind}:{job}"


async def watched(kind: str, job: str) -> None:
    """The phone polled this job just now."""
    try:
        await cache.redis().set(_watch_key(kind, job), "1", ex=WATCH_TTL)
    except Exception:  # noqa: BLE001 - a missed mark only means one extra notification
        pass


async def is_watched(kind: str, job: str) -> bool:
    try:
        return bool(await cache.redis().exists(_watch_key(kind, job)))
    except Exception:  # noqa: BLE001
        return False


async def latest(kind: str, uid: str) -> Optional[str]:
    """The traveller's most recent job of this kind, for a phone that lost track of it."""
    j = await cache.get_json(f"intel:joblast:{kind}:{uid}")
    return j.get("job") if isinstance(j, dict) else None


async def remember(kind: str, uid: str, job: str, ttl: int) -> None:
    await cache.set_json(f"intel:joblast:{kind}:{uid}", {"job": job}, ttl)


async def finished(uid: str, kind: str, job: str, *, title: str, body: str, route: str, ok: bool = True) -> bool:
    """Tells the phone a job is over, unless the traveller is watching it; True when a push went out."""
    if await is_watched(kind, job):
        return False
    try:
        from server.notifications import send_notification_to_user
        return bool(await send_notification_to_user(
            uid, title, body,
            data={"type": "job_done", "kind": kind, "job": job, "ok": "1" if ok else "0", "route": route},
            channel_id="saarthi_assistant", tag=f"job-{job}"))
    except Exception as exc:  # noqa: BLE001 - the result still waits on the screen
        logger.warning("job %s %s: could not notify: %s", kind, job, exc)
        return False
