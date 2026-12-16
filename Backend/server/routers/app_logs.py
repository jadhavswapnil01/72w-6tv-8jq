"""Diagnostic logs from the app: `POST /app/logs`.

A developer switch in the app (Settings > Developer > Send diagnostic logs, off by default) uploads a short
tail of the app's own log lines, so a problem seen only on a phone (a map that stays blank, a failed call)
can be read without a cable. Every line is written to the server's output with the prefix `APPLOG`, which the
read-only `diagnose` workflow can search for (it hides personal details and keys before showing a line).

The endpoint is public, because the problems worth reading often happen before sign-in. It therefore keeps
to what cannot hurt: small bodies, a handful of uploads per address per hour, control characters removed,
nothing stored on disk, nothing read back.
"""
import re
import time
from collections import defaultdict, deque
from typing import Deque, Dict, List

from fastapi import APIRouter, HTTPException, Request
from pydantic import BaseModel, Field

router = APIRouter(prefix="/app", tags=["App logs"])

MAX_LINES = 400
MAX_LINE_CHARS = 600
UPLOADS_PER_HOUR = 20
_WINDOW_S = 3600
_MAX_TRACKED_ADDRESSES = 5000

_recent: Dict[str, Deque[float]] = defaultdict(deque)
_UNSAFE = re.compile(r"[\x00-\x1f\x7f]")


class LogUpload(BaseModel):
    device: str = Field(..., min_length=1, max_length=40, pattern=r"^[A-Za-z0-9_-]+$")
    app_build: int = Field(0, ge=0)
    os: str = Field("", max_length=60)
    model: str = Field("", max_length=60)
    lines: List[str] = Field(..., max_length=MAX_LINES)


class LogAck(BaseModel):
    accepted: int


def _clean(text: str, limit: int) -> str:
    return _UNSAFE.sub(" ", text)[:limit]


def _allow(address: str, now: float) -> bool:
    if len(_recent) > _MAX_TRACKED_ADDRESSES:
        _recent.clear()  # a flood of addresses must not grow memory without bound
    hits = _recent[address]
    while hits and now - hits[0] > _WINDOW_S:
        hits.popleft()
    if len(hits) >= UPLOADS_PER_HOUR:
        return False
    hits.append(now)
    return True


def _emit(text: str) -> None:
    print(text, flush=True)


@router.post("/logs", response_model=LogAck)
def upload_logs(body: LogUpload, request: Request) -> LogAck:
    address = request.client.host if request.client else "unknown"
    if not _allow(address, time.monotonic()):
        raise HTTPException(429, "Too many uploads. Try again later.")
    tag = f"APPLOG device={body.device} build={body.app_build} os={_clean(body.os, 60)} model={_clean(body.model, 60)}"
    for line in body.lines:
        _emit(f"{tag} | {_clean(line, MAX_LINE_CHARS)}")
    return LogAck(accepted=len(body.lines))
