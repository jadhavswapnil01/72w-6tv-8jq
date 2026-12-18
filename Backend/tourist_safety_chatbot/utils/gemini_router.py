"""Quota-aware Gemini / Gemma fallback router.

Walks a chain of free-tier models, best first. Each model has a local
requests-per-minute and requests-per-day budget so exhausted models are skipped
without a network round trip; a 429 from Google cools a model down for the
server's retry delay (per-minute quota) or until the quota resets at midnight
Pacific time (per-day quota). 5xx, timeouts and empty answers fall through to the
next model. Gemma models get the system prompt inlined (they reject
systemInstruction) and are skipped for prompts too large for their 16K TPM.
"""
from __future__ import annotations

import logging
import os
import re
import threading
import time
from collections import deque
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Callable, Optional
from zoneinfo import ZoneInfo

import httpx

logger = logging.getLogger(__name__)

API_ROOT = "https://generativelanguage.googleapis.com/v1beta/models"
PACIFIC = ZoneInfo("America/Los_Angeles")
SAFETY_MESSAGE = ("I can't help with that request. Please rephrase it or ask about "
                  "something else related to your trip and safety.")

Transport = Callable[[str, dict, float], "tuple[int, dict]"]

# With a deadline, a model is not started with less time than this left: it could not answer.
MIN_ATTEMPT_SECONDS = 5.0


class LLMUnavailable(RuntimeError):
    """Every model in the chain is exhausted, cooling down or failing."""


@dataclass(frozen=True)
class ModelQuota:
    model: str
    rpm: int
    rpd: int
    tpm: int


# Free-tier limits for this project's key (user-provided table, 2026-12-02).
DEFAULT_CHAIN: list[ModelQuota] = [
    ModelQuota("gemini-3.8-flash", rpm=5, rpd=20, tpm=250_000),
    ModelQuota("gemini-4-hydrogen", rpm=5, rpd=20, tpm=250_000),
    ModelQuota("gemini-3.6-flash", rpm=5, rpd=20, tpm=250_000),
    ModelQuota("gemini-3-flash-preview", rpm=5, rpd=20, tpm=250_000),
    ModelQuota("gemini-2.5-flash", rpm=5, rpd=20, tpm=250_000),
    ModelQuota("gemini-3.5-flash-lite", rpm=15, rpd=500, tpm=250_000),
    ModelQuota("gemini-3.1-flash-lite", rpm=15, rpd=500, tpm=250_000),
    ModelQuota("gemini-2.5-flash-lite", rpm=10, rpd=20, tpm=250_000),
    ModelQuota("gemma-4-31b-it", rpm=30, rpd=14_400, tpm=16_000),
    ModelQuota("gemma-4-26b-a4b-it", rpm=30, rpd=14_400, tpm=16_000),
]


def next_pacific_midnight(now: float) -> float:
    """Unix time of the next 00:00 America/Los_Angeles after `now` (daily quota reset)."""
    local = datetime.fromtimestamp(now, PACIFIC)
    tomorrow = (local + timedelta(days=1)).date()
    return datetime(tomorrow.year, tomorrow.month, tomorrow.day, tzinfo=PACIFIC).timestamp()


def _estimate_tokens(*texts: Optional[str]) -> int:
    return sum(len(t) for t in texts if t) // 4 + 1


def _retry_delay_seconds(error: dict) -> Optional[float]:
    for detail in error.get("details", []) or []:
        if str(detail.get("@type", "")).endswith("RetryInfo"):
            m = re.match(r"^\s*([\d.]+)s\s*$", str(detail.get("retryDelay", "")))
            if m:
                return float(m.group(1))
    return None


def _is_daily_quota(error: dict) -> bool:
    for detail in error.get("details", []) or []:
        for violation in detail.get("violations", []) or []:
            if "perday" in str(violation.get("quotaId", "")).lower():
                return True
    return "per day" in str(error.get("message", "")).lower()


def _http_transport(api_key: str) -> Transport:
    client = httpx.Client(timeout=60.0)

    def send(model: str, payload: dict, timeout: float) -> tuple[int, dict]:
        resp = client.post(f"{API_ROOT}/{model}:generateContent", json=payload, timeout=timeout,
                           headers={"x-goog-api-key": api_key})
        try:
            return resp.status_code, resp.json()
        except ValueError:
            return resp.status_code, {"error": {"message": resp.text[:300]}}

    return send


@dataclass
class _ModelState:
    quota: ModelQuota
    minute: deque = field(default_factory=deque)   # timestamps of calls in the last 60 s
    day_count: int = 0
    day_reset_at: float = 0.0
    cooldown_until: float = 0.0
    last_error: str = ""
    send: Optional[Transport] = None                # this key's transport (None: the router's own)
    key_no: int = 1


def env_keys() -> list[str]:
    """GEMINI_API_KEY, GEMINI_API_KEY_2 ... _9, then GEMINI_API_KEYS (comma separated), without repeats. Google
    counts the free tier per Cloud project, so keys from different projects each bring their own quota."""
    raw = [os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or ""]
    raw += [os.getenv(f"GEMINI_API_KEY_{i}") or "" for i in range(2, 10)]
    raw += (os.getenv("GEMINI_API_KEYS") or "").split(",")
    out: list[str] = []
    for k in (r.strip() for r in raw):
        if k and k not in out:
            out.append(k)
    return out


class GeminiRouter:
    def __init__(self, api_key: Optional[str] = None, chain: Optional[list[ModelQuota]] = None,
                 transport: Optional[Transport] = None, clock: Callable[[], float] = time.time,
                 request_timeout: float = 45.0):
        self._clock = clock
        self._timeout = request_timeout
        chain = chain or DEFAULT_CHAIN
        if transport is not None or api_key:
            self._transport = transport or _http_transport(api_key or "")
            self._states = [_ModelState(q) for q in chain]
        else:
            # Every key from the environment: each model is tried on each key before the next model.
            keys = env_keys() or [""]
            self._transport = _http_transport(keys[0])
            self._states = [_ModelState(q, send=_http_transport(k), key_no=i + 1)
                            for q in chain for i, k in enumerate(keys)]
        self._lock = threading.Lock()

    # -- budget bookkeeping -------------------------------------------------
    def _available(self, st: _ModelState, now: float, prompt_tokens: int) -> bool:
        if now < st.cooldown_until:
            return False
        if now >= st.day_reset_at:
            st.day_count, st.day_reset_at = 0, next_pacific_midnight(now)
        while st.minute and now - st.minute[0] >= 60:
            st.minute.popleft()
        if len(st.minute) >= st.quota.rpm or st.day_count >= st.quota.rpd:
            return False
        # keep headroom: never send a prompt larger than 75% of the per-minute token budget
        return prompt_tokens <= st.quota.tpm * 0.75

    def _reserve(self, st: _ModelState, now: float) -> None:
        st.minute.append(now)
        st.day_count += 1

    # -- request building ---------------------------------------------------
    @staticmethod
    def _payload(model: str, prompt: str, system: Optional[str], max_output_tokens: int,
                 temperature: float) -> dict:
        text = prompt
        payload: dict = {"generationConfig": {"maxOutputTokens": max_output_tokens,
                                              "temperature": temperature}}
        if system:
            if model.startswith("gemma"):
                text = f"{system}\n\n{prompt}"
            else:
                payload["systemInstruction"] = {"parts": [{"text": system}]}
        payload["contents"] = [{"role": "user", "parts": [{"text": text}]}]
        return payload

    @staticmethod
    def _extract_text(body: dict) -> tuple[Optional[str], bool]:
        """Returns (text, blocked_for_safety)."""
        if (body.get("promptFeedback") or {}).get("blockReason"):
            return None, True
        candidates = body.get("candidates") or []
        if not candidates:
            return None, False
        cand = candidates[0]
        if cand.get("finishReason") == "SAFETY":
            return None, True
        parts = (cand.get("content") or {}).get("parts") or []
        text = "".join(p.get("text", "") for p in parts if not p.get("thought"))
        return (text.strip() or None), False

    # -- public API -----------------------------------------------------------
    def generate(self, prompt: str, system: Optional[str] = None, max_output_tokens: int = 1024,
                 temperature: float = 0.7, deadline: Optional[float] = None,
                 attempt_timeout: Optional[float] = None) -> str:
        """The first model's answer. [deadline] caps the whole chain in seconds: no model is
        started once it has passed, and the last one tried gets only the time that is left.
        [attempt_timeout] caps each model (an overloaded one can take ~30 s just to refuse)."""
        prompt_tokens = _estimate_tokens(prompt, system)
        errors: list[str] = []
        started = self._clock()
        for st in self._states:
            timeout = min(self._timeout, attempt_timeout) if attempt_timeout else self._timeout
            if deadline is not None:
                left = deadline - (self._clock() - started)
                if left < MIN_ATTEMPT_SECONDS:
                    errors.append(f"out of time after {deadline:.0f} s")
                    break
                timeout = min(timeout, left)
            with self._lock:
                now = self._clock()
                if not self._available(st, now, prompt_tokens):
                    continue
                self._reserve(st, now)
            model = st.quota.model
            send = st.send or self._transport
            try:
                status, body = send(model, self._payload(model, prompt, system, max_output_tokens, temperature),
                                    timeout)
            except (httpx.HTTPError, OSError) as exc:
                st.last_error = f"network: {exc}"
                st.cooldown_until = self._clock() + 20
                errors.append(f"{model}: {st.last_error}")
                continue

            if status == 200:
                text, blocked = self._extract_text(body)
                if blocked:
                    return SAFETY_MESSAGE
                if text:
                    st.last_error = ""
                    if ((body.get("candidates") or [{}])[0]).get("finishReason") == "MAX_TOKENS":
                        logger.warning("Gemini router: %s stopped at MAX_TOKENS (max_output_tokens=%d, usage %s)",
                                       model, max_output_tokens, body.get("usageMetadata"))
                    return text
                st.last_error = "empty response"
                errors.append(f"{model}: empty")
                continue

            error = body.get("error") or {}
            st.last_error = f"{status}: {str(error.get('message', ''))[:160]}"
            errors.append(f"{model}: {st.last_error}")
            now = self._clock()
            if status == 429:
                if _is_daily_quota(error):
                    st.cooldown_until = max(next_pacific_midnight(now), now + (_retry_delay_seconds(error) or 0))
                    st.day_count = st.quota.rpd
                else:
                    st.cooldown_until = now + (_retry_delay_seconds(error) or 60)
            elif status == 404:
                st.cooldown_until = now + 6 * 3600     # model id gone or not enabled for this key
            elif status in (401, 403):
                st.cooldown_until = now + 600
            else:                                       # 400 / 5xx / unexpected: brief back-off
                st.cooldown_until = now + 20
            logger.warning("Gemini router: %s failed (%s); trying next model", model, st.last_error)

        raise LLMUnavailable("; ".join(errors) or "all models are cooling down or over quota")

    def status(self) -> list[dict]:
        now = self._clock()
        with self._lock:
            return [{
                "model": st.quota.model,
                "key": st.key_no,
                "available": self._available(st, now, 0),
                "requests_last_minute": len(st.minute),
                "requests_today": st.day_count,
                "cooldown_seconds": max(0, int(st.cooldown_until - now)),
                "last_error": st.last_error,
            } for st in self._states]


_router: Optional[GeminiRouter] = None
_router_lock = threading.Lock()


def get_router() -> GeminiRouter:
    """Process-wide router (shared quota bookkeeping)."""
    global _router
    with _router_lock:
        if _router is None:
            _router = GeminiRouter()
        return _router
