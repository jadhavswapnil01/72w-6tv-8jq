"""Which model ids the key can really call. The router's chains name models the way the AI Studio rate-limit
page shows them; this maps each name to the id the API lists (by display name), once every 12 hours, so a
renamed or preview-suffixed model keeps working without a code change. Quotas stay keyed by our names.
"""
from __future__ import annotations

import logging
import re
import time
from typing import Optional

from ..common import cache
from ..common.http import client

logger = logging.getLogger(__name__)
LIST_URL = "https://generativelanguage.googleapis.com/v1beta/models"
TTL = 12 * 3600

# Our name -> the display name on the rate-limit page (normalised: lower case, no "preview").
DISPLAY = {
    "gemini-3.8-flash": "gemini 3.8 flash",
    "gemini-4-hydrogen": "gemini 4 hydrogen",
    "gemini-3.6-flash": "gemini 3.6 flash",
    "gemini-3-flash-preview": "gemini 3 flash",
    "gemini-3.5-flash-lite": "gemini 3.5 flash lite",
    "gemini-3.1-flash-lite": "gemini 3.1 flash lite",
    "gemini-2.5-flash-lite": "gemini 2.5 flash lite",
    "gemma-4-31b-it": "gemma 4 31b",
    "gemma-4-26b-a4b-it": "gemma 4 26b",
}
NOT_TEXT = ("tts", "image", "live", "audio", "embedding", "transcribe", "native", "robotics", "computer",
            "translate", "banana", "lyria", "veo", "imagen")

_mem: dict = {"at": 0.0, "map": {}, "models": []}


def _norm(display: str) -> str:
    d = re.sub(r"\(.*?\)", " ", (display or "").lower())
    d = re.sub(r"\b(preview|experimental|exp|latest)\b", " ", d)
    d = re.sub(r"[^a-z0-9.]+", " ", d)
    return re.sub(r"\s+", " ", d).strip()


async def _list(key: str) -> list[list[str]]:
    out, token = [], None
    for _ in range(5):
        params = {"pageSize": 1000}
        if token:
            params["pageToken"] = token
        try:
            resp = await client().get(LIST_URL, params=params, headers={"x-goog-api-key": key}, timeout=20)
        except Exception as exc:  # noqa: BLE001
            logger.info("model list failed: %s", exc)
            return out
        if resp.status_code != 200:
            logger.info("model list -> %s", resp.status_code)
            return out
        body = resp.json()
        for m in body.get("models") or []:
            if "generateContent" in (m.get("supportedGenerationMethods") or []):
                out.append([(m.get("name") or "").split("/", 1)[-1], m.get("displayName") or ""])
        token = body.get("nextPageToken")
        if not token:
            break
    return out


def build_map(models: list[list[str]], wanted: list[str]) -> dict[str, str]:
    ids = {mid for mid, _ in models}
    out: dict[str, str] = {}
    for name in wanted:
        if name in ids or name not in DISPLAY:
            continue
        target = DISPLAY[name]
        exact, prefix = [], []
        for mid, disp in models:
            nd = _norm(disp)
            if any(w in nd or w in mid for w in NOT_TEXT):
                continue
            if "lite" in nd and "lite" not in target:
                continue
            if nd == target:
                exact.append(mid)
            elif nd.startswith(target + " ") or mid.startswith(name):
                prefix.append(mid)
        pick = sorted(exact, key=len) or sorted(prefix, key=len)
        if pick:
            out[name] = pick[0]
    return out


async def refresh(key: str) -> dict[str, str]:
    models = await cache.cached(cache.key("llm-models", key[-6:]), TTL, lambda: _list(key), keep=lambda v: bool(v))
    if models:
        _mem.update(at=time.time(), map=build_map(models, list(DISPLAY)), models=models)
        if _mem["map"]:
            logger.info("LLM model ids mapped: %s", _mem["map"])
    else:
        _mem["at"] = time.time() - TTL + 900        # try again in 15 minutes
    return _mem["map"]


async def real_id(name: str, key: str) -> str:
    """The id to call for one of our model names (the name itself when it is listed, or unknown)."""
    if time.time() - _mem["at"] > TTL:
        await refresh(key)
    return _mem["map"].get(name, name)


def snapshot() -> dict:
    return {"mapped": dict(_mem["map"]), "listed": [m[0] for m in _mem["models"]],
            "checked_at": _mem["at"] or None}
