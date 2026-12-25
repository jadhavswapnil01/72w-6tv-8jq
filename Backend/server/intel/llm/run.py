"""Calling models: one async entry point for every task, structured output, escalation, caching, budgets.

    result = await run_json("extract_signals", prompt, ExtractionBatch, priority="batch")
    result.data       # validated pydantic object
    result.model      # which model answered; result.cached; result.escalated

Model chains come from the task registry (tasks.py). A model that is cooling down, over its minute or day budget,
or failing is skipped; a parse failure retries once on the same model and then moves on; an answer whose
`confidence` is below the task's threshold is checked once by the next model up.
"""
from __future__ import annotations

import asyncio
import base64
import contextvars
import hashlib
import json
import logging
import os
import re
import time
from dataclasses import dataclass, field
from typing import Any, Callable, Optional, Type, TypeVar

import httpx
from pydantic import BaseModel, ConfigDict, ValidationError

from ..common import cache
from ..common.http import client
from . import catalog, quota
from .tasks import TASKS, TaskSpec

logger = logging.getLogger(__name__)

API_ROOT = "https://generativelanguage.googleapis.com/v1beta/models"
T = TypeVar("T", bound=BaseModel)


class LLMError(RuntimeError):
    """No model in the chain could answer."""


def quota_hit(exc: Exception) -> bool:
    """True when a task failed only because every model was busy, rate limited or out of today's quota: the
    work should wait and run again, not be recorded as failed."""
    m = str(exc)
    return any(w in m for w in ("busy", "daily budget", " 429 ", "no model available", "out of time"))


@dataclass
class LLMResult:
    data: Any
    text: str
    model: str
    cached: bool = False
    escalated: bool = False
    tokens_in: int = 0
    tokens_out: int = 0
    raw: dict = field(default_factory=dict)


MAX_KEYS = 9


def api_keys() -> list[tuple[str, str]]:
    """Every AI Studio key, in order of use: GEMINI_API_KEY, then GEMINI_API_KEY_2 ... GEMINI_API_KEY_9, then any
    in GEMINI_API_KEYS (comma separated). Each with its slot: a short hash that names its counters (never the key).
    Keys from different Google Cloud projects add up; keys of one project share that project's quota."""
    raw = [os.getenv("GEMINI_API_KEY") or os.getenv("GOOGLE_API_KEY") or ""]
    raw += [os.getenv(f"GEMINI_API_KEY_{i}") or "" for i in range(2, MAX_KEYS + 1)]
    raw += (os.getenv("GEMINI_API_KEYS") or "").split(",")
    out: list[tuple[str, str]] = []
    for k in (r.strip() for r in raw):
        if k and all(k != have for _, have in out):
            out.append((hashlib.sha256(k.encode()).hexdigest()[:8], k))
    return out


def api_key() -> str:
    """The first key (model listing, health checks)."""
    keys = api_keys()
    return keys[0][1] if keys else ""


# ------------------------------------------------------------------------------------------- model capabilities
# Learned per model (kept a day in Redis): a 400 that names a feature turns that feature off for the model.
_CAP_TTL = 24 * 3600


async def _cap_off(model: str, feature: str) -> None:
    await cache.set_json(f"intel:llm:capoff:{model}:{feature}", True, _CAP_TTL)


async def _cap_on(model: str, feature: str) -> bool:
    return not await cache.get_json(f"intel:llm:capoff:{model}:{feature}")


def _family(model: str) -> str:
    if model.startswith("gemma-4"):
        return "gemma4"
    if model.startswith("gemma"):
        return "gemma"
    if model.startswith("gemini-2"):
        return "gemini2"
    return "gemini3"


# What each level is called, by family (ai.google.dev/gemini-api/docs/thinking, December 2026). "off" is as little as
# the model allows: 3.8 Flash and the 4 models always think and answer "minimal" with an error.
_ALWAYS_THINKS = ("gemini-3.8", "gemini-4")
_BUDGET = {"off": 0, "low": 1024, "medium": 4096, "high": 8192}


def _thinking(model: str, level: str) -> Optional[dict]:
    """level: off | low | medium | high. Thinking tokens count against tokens-per-minute, so batch work turns it off."""
    fam = _family(model)
    if fam == "gemma4":
        return {"thinkingLevel": "high" if level == "high" else "minimal"}
    if fam == "gemini3":
        if level == "off":
            return {"thinkingLevel": "low" if model.startswith(_ALWAYS_THINKS) else "minimal"}
        return {"thinkingLevel": level}
    if fam == "gemini2":
        return {"thinkingBudget": _BUDGET[level]}
    return None


def _room_to_think(model: str, level: str) -> int:
    """Thoughts are paid from the same output limit as the answer: without room for them the answer is cut off."""
    if _family(model) not in ("gemini3", "gemini2"):
        return 0
    if level == "off":
        return 1024 if model.startswith(_ALWAYS_THINKS) else 0
    return _BUDGET[level]


# ------------------------------------------------------------------------------------------------ payloads

def text_part(text: str) -> dict:
    return {"text": text}


def image_part(data: bytes, mime: str = "image/jpeg") -> dict:
    return {"inlineData": {"mimeType": mime, "data": base64.b64encode(data).decode()}}


def video_url_part(url: str, start_s: Optional[int] = None, end_s: Optional[int] = None, fps: Optional[float] = None) -> dict:
    part: dict = {"fileData": {"fileUri": url, "mimeType": "video/*"}}
    meta = {}
    if start_s is not None:
        meta["startOffset"] = f"{int(start_s)}s"
    if end_s is not None:
        meta["endOffset"] = f"{int(end_s)}s"
    if fps:
        meta["fps"] = fps
    if meta:
        part["videoMetadata"] = meta
    return part


def _estimate_tokens(contents: list[dict], system: Optional[str], tools: Optional[list] = None) -> int:
    n = (len(system or "") + (len(json.dumps(tools)) if tools else 0)) // 4
    for c in contents:
        for p in c.get("parts", []):
            if "text" in p:
                n += len(p["text"]) // 4
            elif "inlineData" in p:
                n += 260
            elif "fileData" in p:
                n += 2000            # video: counted against TPM by Google after the fact; reserve some
            else:
                n += len(json.dumps(p)) // 4
    return n + 1


async def _payload(model: str, contents: list[dict], system: Optional[str], spec: TaskSpec,
                   schema: Optional[dict], tools: Optional[list], tool_config: Optional[dict],
                   max_tokens: Optional[int], thinking: Optional[str], strict: bool = True,
                   show_thoughts: bool = False) -> dict:
    level = thinking or spec.thinking
    gen: dict = {"maxOutputTokens": (max_tokens or spec.max_tokens) + _room_to_think(model, level)}
    if _family(model) != "gemini3":                # Gemini 3 and newer: its own settings are the best, others are refused
        gen["temperature"] = spec.temperature
    if schema is not None and await _cap_on(model, "json"):
        gen["responseMimeType"] = "application/json"
        # strict=False: plain JSON mode (the schema is in the prompt); the answer is still validated here.
        if strict and await _cap_on(model, "schema"):
            gen["responseJsonSchema"] = schema
    th = _thinking(model, level)
    if th and await _cap_on(model, "thinking"):
        # A summary of its thoughts comes while it thinks: the sign that it is at work and does not hang.
        thinks = th.get("thinkingBudget") or th.get("thinkingLevel", "minimal") != "minimal"
        shown = show_thoughts and thinks and _family(model) != "gemma4" and await _cap_on(model, "thoughts")
        gen["thinkingConfig"] = {**th, "includeThoughts": True} if shown else th
    if spec.media_resolution and _family(model) in ("gemini3", "gemini2"):
        gen["mediaResolution"] = spec.media_resolution
    payload: dict = {"contents": contents, "generationConfig": gen}
    if system:
        if await _cap_on(model, "system"):
            payload["systemInstruction"] = {"parts": [{"text": system}]}
        else:
            first = json.loads(json.dumps(contents))
            for c in first:
                if c.get("role", "user") == "user":
                    c["parts"] = [{"text": system + "\n\n"}] + c["parts"]
                    break
            payload["contents"] = first
    if tools:
        payload["tools"] = tools
        if tool_config:
            payload["toolConfig"] = tool_config
    if spec.safety_off:
        payload["safetySettings"] = [{"category": c, "threshold": "BLOCK_ONLY_HIGH"} for c in (
            "HARM_CATEGORY_HARASSMENT", "HARM_CATEGORY_HATE_SPEECH", "HARM_CATEGORY_SEXUALLY_EXPLICIT",
            "HARM_CATEGORY_DANGEROUS_CONTENT")]
    return payload


def _retry_delay(error: dict) -> Optional[float]:
    for d in error.get("details", []) or []:
        if str(d.get("@type", "")).endswith("RetryInfo"):
            m = re.match(r"^\s*([\d.]+)s\s*$", str(d.get("retryDelay", "")))
            if m:
                return float(m.group(1))
    return None


def _daily(error: dict) -> bool:
    for d in error.get("details", []) or []:
        for v in d.get("violations", []) or []:
            if "perday" in str(v.get("quotaId", "")).lower():
                return True
    return "per day" in str(error.get("message", "")).lower()


def parse_json(text: str) -> Any:
    """JSON from a model answer: tolerates code fences and prose around one object or array."""
    t = text.strip()
    if t.startswith("```"):
        t = re.sub(r"^```[a-zA-Z]*\s*", "", t)
        t = re.sub(r"\s*```\s*$", "", t)
    try:
        return json.loads(t)
    except ValueError:
        pass
    starts = [i for i in (t.find("{"), t.find("[")) if i >= 0]
    if not starts:
        raise ValueError("no JSON in answer")
    start = min(starts)
    closer = "}" if t[start] == "{" else "]"
    end = t.rfind(closer)
    if end <= start:
        raise ValueError("unterminated JSON")
    return json.loads(t[start:end + 1])


def _text_of(body: dict) -> tuple[str, list[dict], Optional[str]]:
    """(answer text without thoughts, function calls, finish reason)."""
    cands = body.get("candidates") or []
    if not cands:
        return "", [], (body.get("promptFeedback") or {}).get("blockReason")
    cand = cands[0]
    parts = (cand.get("content") or {}).get("parts") or []
    text = "".join(p.get("text", "") for p in parts if not p.get("thought"))
    calls = [p["functionCall"] for p in parts if "functionCall" in p]
    return text.strip(), calls, cand.get("finishReason")


# --------------------------------------------------------------------------------------------- one call

async def _call(model: str, payload: dict, timeout: float, key: str) -> tuple[int, dict]:
    if not key:
        return 401, {"error": {"message": "GEMINI_API_KEY is not set"}}
    try:
        rid = await catalog.real_id(model, key)
        resp = await client().post(f"{API_ROOT}/{rid}:generateContent", json=payload, timeout=timeout,
                                   headers={"x-goog-api-key": key})
    except (httpx.HTTPError, OSError) as exc:
        return 599, {"error": {"message": f"network: {exc}"}}
    try:
        return resp.status_code, resp.json()
    except ValueError:
        return resp.status_code, {"error": {"message": resp.text[:300]}}


# (task, model) pairs whose schema the API still found too complex to enforce ("too many states") even in its lean
# wire form: asked in JSON mode there instead, with the schema in the prompt and the answer fitted and validated as
# usual. Kept for the life of the process; another model may still enforce the schema.
_LOOSE: set[tuple[str, str]] = set()


def _schema_too_big(message: str) -> bool:
    m = message.lower()
    return "too many states" in m or ("schema" in m and "constraint" in m) or "schema is too complex" in m


async def _feature_rejected(model: str, message: str) -> bool:
    """On a 400, turns off the feature the message names and says whether a retry makes sense."""
    m = message.lower()
    if any(w in m for w in ("function calling", "function_calling", "functioncalling", "function declaration",
                            "tools are not", "tool use is not", "tool_use")):
        # No retry without tools: the task needs them. The chain moves on, and skips this model for tool calls.
        if await _cap_on(model, "tools"):
            await _cap_off(model, "tools")
            logger.info("LLM: %s does not take tools; skipped for tool calls", model)
        return False
    for feature, words in (("thoughts", ("include_thoughts", "includethoughts", "include thoughts")),
                           ("schema", ("response_json_schema", "responsejsonschema", "json schema")),
                           ("json", ("json mode", "response_mime_type", "responsemimetype", "mime type")),
                           ("thinking", ("thinking",)),
                           ("system", ("system instruction", "developer instruction", "systeminstruction"))):
        if any(w in m for w in words) and await _cap_on(model, feature):
            await _cap_off(model, feature)
            logger.info("LLM: %s does not take %s; turned off", model, feature)
            return True
    return False


SECOND_WALK_S = 5               # how long someone who waits is made to wait for room
_FULL = " (full)"
AT_ONCE = 3                     # models asked beside each other, when the first one is silent

# When set to a list: who was asked, when, for how long and what came of it (the measuring in chat/evaluate.py).
TRAIL: contextvars.ContextVar[Optional[list]] = contextvars.ContextVar("llm_trail", default=None)


@dataclass
class _Racer:
    model: str
    since: float
    alive: bool = False         # something came from it: thoughts, words or a call. It is at work, not hanging


async def _stream(model: str, payload: dict, timeout: float, key: str, sink: Callable[[str], None],
                  alive: Callable[[], None]) -> tuple[int, dict]:
    """Like _call, with every piece of the answer handed to [sink] as it arrives, and [alive] called at the first sign that
    the model is at work. The body returned is the whole answer."""
    if not key:
        return 401, {"error": {"message": "GEMINI_API_KEY is not set"}}

    async def run() -> tuple[int, dict]:
        rid = await catalog.real_id(model, key)
        async with client().stream("POST", f"{API_ROOT}/{rid}:streamGenerateContent", params={"alt": "sse"},
                                   json=payload, timeout=timeout, headers={"x-goog-api-key": key}) as resp:
            if resp.status_code != 200:
                raw = await resp.aread()
                try:
                    body = json.loads(raw)
                    return resp.status_code, body[0] if isinstance(body, list) else body
                except (ValueError, IndexError):
                    return resp.status_code, {"error": {"message": raw[:300].decode("utf-8", "replace")}}
            parts, usage, finish, grounding, feedback, begun = [], {}, None, None, None, False
            async for line in resp.aiter_lines():
                if not line.startswith("data:"):
                    continue
                chunk = json.loads(line[5:])
                if "error" in chunk:
                    return int(chunk["error"].get("code") or 500), chunk
                usage = chunk.get("usageMetadata") or usage
                feedback = chunk.get("promptFeedback") or feedback
                cand = (chunk.get("candidates") or [{}])[0]
                got = (cand.get("content") or {}).get("parts") or []
                if got and not begun:
                    begun = True
                    alive()
                # As sent: thought signatures go back unchanged in the next round. Summaries of thoughts do not.
                parts += [p for p in got if not p.get("thought") or p.get("thoughtSignature")]
                finish = cand.get("finishReason") or finish
                grounding = cand.get("groundingMetadata") or grounding
                for p in got:
                    if p.get("text") and not p.get("thought"):
                        sink(p["text"])
            if parts and finish is None:        # the line was closed before the model was done: half an answer
                return 599, {"error": {"message": "network: the answer broke off"}, "usageMetadata": usage}
            return 200, {"candidates": [{"content": {"parts": parts}, "finishReason": finish,
                                         "groundingMetadata": grounding}],
                         "usageMetadata": usage, "promptFeedback": feedback}

    try:
        async with asyncio.timeout(timeout):          # in this task, so [sink] knows whose words these are
            return await run()
    except TimeoutError:
        return 599, {"error": {"message": "network: timed out"}}
    except (httpx.HTTPError, OSError, ValueError) as exc:
        return 599, {"error": {"message": f"network: {exc}"}}


async def generate(task: str, contents: list[dict], *, system: Optional[str] = None, schema: Optional[dict] = None,
                   tools: Optional[list] = None, tool_config: Optional[dict] = None, priority: Optional[str] = None,
                   max_tokens: Optional[int] = None, thinking: Optional[str] = None,
                   models: Optional[list[str]] = None, deadline_s: Optional[float] = None,
                   skip: tuple[str, ...] = (), on_text: Optional[Callable[[str], None]] = None,
                   on_restart: Optional[Callable[[], Optional[str]]] = None, words_s: Optional[float] = None) -> LLMResult:
    """Raw generation for a task (text or function calls), walking its model chain. Someone who waits for the answer
    ([deadline_s], interactive) gets a second walk after a few seconds when every model was full.

    A task with [hedge_s] does not wait for a silent model: the next one is asked beside it, one that rests after an
    overload when nobody else is left, and the first to answer counts. One that is seen thinking is waited for, until
    [words_s] (else the task's own) are over without a word: then a sure model is asked too. [on_text] gets the answer
    piece by piece, from one model only; when that model breaks off and another takes over, [on_restart] is called first
    and may say what that one has to know. Raises LLMError."""
    spec = TASKS[task]
    prio = priority or spec.priority
    keys = api_keys()
    if not keys:
        raise LLMError(f"{task}: GEMINI_API_KEY is not set")
    if spec.daily_limit:
        # The task's share of the day grows with the keys (each brings its own free tier).
        limit = spec.daily_limit * len(keys)
        used = await cache.incr_window(f"intel:llm:task:{task}:{quota.pacific_day()}", 26 * 3600)
        if used and used > limit:
            raise LLMError(f"{task}: daily budget of {limit} calls used")
    est = _estimate_tokens(contents, system, tools) + (max_tokens or spec.max_tokens) // 3
    errors: list[str] = []
    started = time.monotonic()
    chain = [m for m in models or spec.models if m not in skip]
    waits = prio == "interactive" and deadline_s is not None
    hedge = spec.hedge_s if prio == "interactive" else 0
    words = (spec.words_s if words_s is None else words_s) if prio == "interactive" else 0
    used: set[tuple[str, str]] = set()      # (model, key slot) asked already in this walk
    no_room: set[tuple[str, str]] = set()   # those of them that were not asked: resting, or their minute or day is full
    dropped: set[str] = set()               # models another key would not help
    walk, asked = 0, False

    async def pick(busy: set[str], among: tuple[str, ...] = (), tired_too: bool = False):
        """The next model and key to ask: the same model on the next key before a weaker model (quality first, the keys
        only add room). [busy]: models being waited for now, so one beside them must be another one. [among]: only these.
        [tired_too]: also those that were overloaded a moment ago."""
        nonlocal walk
        if tired_too:
            used.difference_update(no_room)
            no_room.clear()
        while True:
            for model in [m for m in chain if not among or m in among]:
                if model in dropped or model in busy or (tools and not await _cap_on(model, "tools")):
                    continue
                for n, (slot, key) in enumerate(keys, 1):
                    if (model, slot) in used:
                        continue
                    if deadline_s is not None and time.monotonic() - started > deadline_s - 4:
                        if busy:
                            return None
                        errors.append("out of time")
                        raise LLMError(f"{task}: " + "; ".join(errors))
                    used.add((model, slot))
                    if not await quota.acquire(model, est, prio, slot, spec.day_share, tired_too=tired_too or walk > 0):
                        no_room.add((model, slot))
                        errors.append(f"{model} (key {n}): busy" + _FULL)
                        continue
                    return model, n, slot, key
            # Full for a moment, not wrong: the minute's room comes back, an overloaded model answers again.
            if busy or walk or not waits or deadline_s - (time.monotonic() - started) < SECOND_WALK_S + 8 \
                    or not all(e.endswith(_FULL) for e in errors):
                return None
            walk = 1
            used.clear()
            dropped.clear()
            if asked or not [m for m in chain if await quota.tired(m)]:     # else those who rest are asked at once
                await asyncio.sleep(max(0.0, SECOND_WALK_S - (time.monotonic() - started)))

    async def attempt(model: str, n: int, slot: str, key: str, sink, alive) -> tuple[str, Optional[LLMResult]]:
        """("ok", the answer), ("model", None) when this model is done with, or ("key", None): try its next key."""
        for tries in range(3):                 # feature-rejection retries on the same model
            payload = await _payload(model, contents, system, spec, schema, tools, tool_config, max_tokens,
                                     thinking, strict=(task, model) not in _LOOSE, show_thoughts=sink is not None)
            timeout = spec.timeout_s
            if deadline_s is not None:
                timeout = max(4.0, min(timeout, deadline_s - (time.monotonic() - started)))
            status, body = await (_stream(model, payload, timeout, key, sink, alive) if sink else
                                  _call(model, payload, timeout, key))
            if status == 400 and tries < 2 and schema is not None and (task, model) not in _LOOSE and \
                    _schema_too_big(str((body.get("error") or {}).get("message", ""))):
                _LOOSE.add((task, model))
                logger.warning("LLM %s: schema too complex for %s; asking in JSON mode there", task, model)
                continue
            if status == 400 and tries < 2 and await _feature_rejected(
                    model, str((body.get("error") or {}).get("message", ""))):
                continue
            break
        usage = body.get("usageMetadata") or {}
        t_in = int(usage.get("promptTokenCount") or 0)
        t_out = int(usage.get("candidatesTokenCount") or 0) + int(usage.get("thoughtsTokenCount") or 0)
        await quota.settle_tokens(model, est, t_in + t_out, slot)
        if status == 200:
            text, calls, finish = _text_of(body)
            if finish in ("SAFETY", "PROHIBITED_CONTENT", "BLOCKLIST", "SPII") and not text:
                await quota.record_usage(task, model, t_in, t_out, False)
                errors.append(f"{model}: blocked ({finish})")
                return "model", None
            if text or calls:
                await quota.record_usage(task, model, t_in, t_out, True)
                # The model's parts exactly as sent (function calls carry thought signatures that must go
                # back unchanged in the next request of the same turn).
                cand = (body.get("candidates") or [{}])[0]
                parts = ((cand.get("content") or {}).get("parts")) or []
                return "ok", LLMResult(data=calls or None, text=text, model=model, tokens_in=t_in, tokens_out=t_out,
                                       raw={"finish": finish, "calls": calls, "parts": parts,
                                            "grounding": cand.get("groundingMetadata")})
            await quota.record_usage(task, model, t_in, t_out, False)
            errors.append(f"{model}: empty ({finish})")
            return "model", None
        error = body.get("error") or {}
        msg = str(error.get("message", ""))[:200]
        errors.append(f"{model} (key {n}): {status} {msg}" + (_FULL if status == 429 or status >= 500 else ""))
        await quota.record_usage(task, model, t_in, t_out, False)
        low = msg.lower()
        verdict = "key"
        if status == 429:
            # This key's quota for the model: the next key may still have room.
            if _daily(error):
                await quota.exhaust_day(model, slot)
                await quota.cool_down(model, quota.seconds_to_pacific_midnight(), "daily quota", slot)
            else:
                await quota.cool_down(model, _retry_delay(error) or 60, "rate limited", slot)
        elif status in (401, 403) or (status == 400 and "api key" in low):
            if "api key" in low or "api_key" in low or status == 401:
                await quota.cool_key(slot, 3600, "key refused")
                logger.warning("LLM: key %s refused (%s); the other keys serve", n, status)
            else:
                await quota.cool_down(model, 600, "not allowed", slot)
        elif status == 404:
            # "No longer available to new users": retired for this key, not a hiccup.
            gone = "no longer available" in low
            await quota.cool_down(model, 7 * 86400 if gone else 6 * 3600, "model retired" if gone
                                  else "model not found", slot)
        elif status >= 500:
            await quota.overloaded(model, slot if status < 599 else None)     # 599: ours, it broke off or never answered
            verdict = "model"
        else:
            verdict = "model"                  # a 400 about the request: another key would say the same
        logger.info("LLM %s: %s on key %s failed (%s %s)", task, model, n, status, msg[:120])
        return verdict, None

    running: dict[asyncio.Task, _Racer] = {}
    writer: Optional[asyncio.Task] = None                        # the one whose words are being passed on
    slow: list[str] = []                                         # models that were overtaken by one asked later

    def stop_others(winner: asyncio.Task) -> None:
        mine = running[winner].since if winner in running else float("inf")
        for other, racer in list(running.items()):
            if other is not winner:
                other.cancel()
                running.pop(other)
                if racer.since < mine and not racer.alive:
                    slow.append(racer.model)

    async def rest_the_slow() -> None:
        while slow:                             # on every key: a model that hangs does so at Google, not on our side
            await quota.slow(slow.pop())

    def start(choice) -> None:
        nonlocal asked
        asked = True
        model, n, slot, key = choice
        racer = _Racer(model, time.monotonic())

        def alive() -> None:
            racer.alive = True

        def sink(piece: str) -> None:
            nonlocal writer
            me = asyncio.current_task()
            if writer is None:
                writer = me
                stop_others(me)
            if writer is me:
                on_text(piece)

        async def timed() -> tuple[str, Optional[LLMResult]]:
            what = "stopped"
            try:
                verdict, result = await attempt(model, n, slot, key, sink if on_text else None, alive)
                what = "answered" if verdict == "ok" else errors[-1][-90:]
                return verdict, result
            finally:
                if (trail := TRAIL.get()) is not None:
                    trail.append((task, model, racer.since, time.monotonic() - racer.since,
                                  what + (", was thinking" if what == "stopped" and racer.alive else "")))

        running[asyncio.create_task(timed())] = racer

    try:
        while True:
            if not running:
                choice = await pick(set())
                if choice is None:
                    break
                start(choice)
            now, patience, for_words = time.monotonic(), None, False
            if writer is None:
                if hedge and len(running) < AT_ONCE and not any(r.alive for r in running.values()):
                    patience = max(0.0, max(r.since for r in running.values()) + hedge - now)
                if words and (patience is None or started + words - now < patience):
                    patience, for_words = max(0.0, started + words - now), True
            done, _ = await asyncio.wait(set(running), timeout=patience, return_when=asyncio.FIRST_COMPLETED)
            await rest_the_slow()
            if not done:
                if writer is not None:
                    continue
                busy, choice = {r.model for r in running.values()}, None
                silent = not any(r.alive for r in running.values())
                if for_words:
                    words = 0
                    if not busy & set(spec.sure):
                        choice = (await pick(busy, spec.sure) or await pick(busy, spec.sure, tired_too=True)
                                  or await pick(busy))
                    if choice is None and silent:           # a full model may answer; one that hangs will not
                        choice = await pick(busy, tired_too=True)
                elif silent:
                    # One that was overloaded a moment ago answers or refuses at once; one that hangs does neither.
                    # Two that say nothing are enough: the third is one that is seldom full.
                    third = len(running) > 1 and not busy & set(spec.sure)
                    choice = (third and await pick(busy, spec.sure) or await pick(busy) or await pick(busy, spec.sure, tired_too=True)
                              or await pick(busy, tired_too=True))
                    if choice is None:
                        hedge = 0                       # nobody is left to be asked beside them
                if choice:
                    logger.info("LLM %s: %s after %.0f s, asking %s beside", task, "no word" if for_words else "silence",
                                time.monotonic() - started, choice[0])
                    start(choice)
                continue
            for task_done in done:
                if task_done not in running:
                    continue                      # stopped a moment ago
                verdict, result = task_done.result()
                if verdict == "ok":
                    stop_others(task_done)
                    running.pop(task_done)
                    await rest_the_slow()
                    return result
                racer = running.pop(task_done)
                if verdict == "model":
                    dropped.add(racer.model)
                if writer is task_done:           # the one being shown broke off
                    writer = None
                    if on_restart and (more := on_restart()):
                        system = f"{system}\n\n{more}" if system else more
    finally:
        for left in running:
            left.cancel()
    raise LLMError(f"{task}: " + ("; ".join(errors) or "no model available"))


def _user(prompt: str | list[dict]) -> list[dict]:
    parts = [text_part(prompt)] if isinstance(prompt, str) else prompt
    return [{"role": "user", "parts": parts}]


# ------------------------------------------------------------------------------------- output schemas
#
# Constrained decoding turns the schema into a state machine, and the API refuses one with "too many states". The
# states come from limits (a 200-character maximum is 200 states per field, an 80-item maximum multiplies the whole
# item), from `anyOf [X, null]` on every optional field, and from references expanded at each use. None of these
# shape the answer: the model sends the same fields either way. So the API gets the lean "wire" schema (same fields,
# types, enums, nesting, required keys and descriptions, no limits), and the limits are applied here, by trimming
# (`_fit`), before the full pydantic model validates. A long note is shortened instead of losing the whole answer.

_DROP = {"maxLength", "minLength", "maxItems", "minItems", "pattern", "default", "title", "format",
         "minimum", "maximum", "exclusiveMinimum", "exclusiveMaximum", "examples"}
_WIRE: dict[type, dict] = {}


def _deref(node: Any, defs: dict, path: tuple = ()) -> Any:
    if isinstance(node, dict):
        if "$ref" in node:
            name = node["$ref"].rsplit("/", 1)[-1]
            if name in path:                    # a model that contains itself: stop at an open object
                return {"type": "object"}
            return _deref(defs[name], defs, path + (name,))
        return {k: _deref(v, defs, path) for k, v in node.items() if k != "$defs"}
    if isinstance(node, list):
        return [_deref(v, defs, path) for v in node]
    return node


def _lean(node: Any) -> Any:
    if isinstance(node, list):
        return [_lean(v) for v in node]
    if not isinstance(node, dict):
        return node
    any_of = node.get("anyOf")
    if isinstance(any_of, list):
        kept = [v for v in any_of if v != {"type": "null"}]
        if len(kept) == 1:                      # Optional[X]: not being required is enough, no null branch
            return _lean({**kept[0], **{k: v for k, v in node.items() if k != "anyOf"}})
    out: dict = {}
    for k, v in node.items():
        if k in _DROP:
            continue
        if k == "properties":                   # keys here are field names, never keywords
            out[k] = {name: _lean(p) for name, p in v.items()}
        elif k == "description" and isinstance(v, str):
            out[k] = v[:300]
        else:
            out[k] = _lean(v)
    return out


def wire_schema(model_cls: Type[BaseModel]) -> dict:
    """The schema the API enforces: the model's own, without the limits that only add states."""
    hit = _WIRE.get(model_cls)
    if hit is None:
        full = model_cls.model_json_schema()
        hit = _WIRE[model_cls] = _lean(_deref(full, full.get("$defs", {})))
    return hit


def _fit(value: Any, node: dict, defs: dict) -> Any:
    """Trims [value] to the full schema's length and item limits, so they never fail the whole answer."""
    if "$ref" in node:
        node = defs.get(node["$ref"].rsplit("/", 1)[-1], {})
    if "anyOf" in node:
        for option in node["anyOf"]:
            opt = defs.get(option["$ref"].rsplit("/", 1)[-1], {}) if "$ref" in option else option
            if (isinstance(value, dict) and opt.get("type") == "object") or \
                    (isinstance(value, list) and opt.get("type") == "array") or \
                    (isinstance(value, str) and opt.get("type") == "string"):
                return _fit(value, opt, defs)
        return value
    if isinstance(value, str) and node.get("maxLength"):
        return value[: node["maxLength"]].rstrip()
    if isinstance(value, list) and node.get("type") == "array":
        items = value[: node["maxItems"]] if node.get("maxItems") else value
        return [_fit(v, node.get("items", {}), defs) for v in items]
    if isinstance(value, dict) and "properties" in node:
        props = node["properties"]
        return {k: (_fit(v, props[k], defs) if k in props else v) for k, v in value.items()}
    return value


def fit(model_cls: Type[BaseModel], data: Any) -> Any:
    full = model_cls.model_json_schema()
    return _fit(data, full, full.get("$defs", {}))


def asks_for(*fields: str) -> ConfigDict:
    """For a form whose [fields] have a default in the code: the model is still told to answer them. What it leaves out would
    count as said otherwise."""
    return ConfigDict(json_schema_extra=lambda schema: schema.update(required=list(fields)))


def whole(form: Type[T], items: Any) -> list[T]:
    """Those of [items] that are a whole [form]: one odd answer does not spoil the others. Raises ValueError when none is."""
    out = []
    for x in items if isinstance(items, list) else []:
        try:
            out.append(form.model_validate(x))
        except ValidationError:
            continue
    if items and not out:
        raise ValueError("no whole answer among them")
    return out


def _schema_hint(model_cls: Type[BaseModel]) -> str:
    return ("\n\nReply with one JSON object only, no prose, matching this JSON schema:\n"
            + json.dumps(wire_schema(model_cls), separators=(",", ":"), ensure_ascii=False)[:9000])


async def run_json(task: str, prompt: str | list[dict], output: Type[T], *, system: Optional[str] = None,
                   priority: Optional[str] = None, max_tokens: Optional[int] = None,
                   cache_key_extra: Any = None, use_cache: bool = True, deadline_s: Optional[float] = None) -> LLMResult:
    """A validated `output` object. Caches by task + input; escalates on parse failure or low confidence."""
    spec = TASKS[task]
    ck = None
    if use_cache and spec.cache_ttl and isinstance(prompt, str):
        ck = cache.key("llm", task, spec.version, system, prompt, cache_key_extra)
        hit = await cache.get_json(ck)
        if hit is not None:
            try:
                await quota.record_usage(task, hit.get("model", "?"), 0, 0, True, cached=True)
                return LLMResult(data=output.model_validate(hit["data"]), text="", model=hit.get("model", "?"),
                                 cached=True)
            except ValidationError:
                pass
    contents = _user(prompt)
    if isinstance(prompt, str):
        contents = _user(prompt + _schema_hint(output))
    else:
        contents = _user(prompt + [text_part(_schema_hint(output))])
    schema = wire_schema(output)
    tried: list[str] = []
    result: Optional[LLMResult] = None
    escalated = False
    for _round in range(len(spec.models)):
        try:
            res = await generate(task, contents, system=system, schema=schema, priority=priority,
                                 max_tokens=max_tokens, deadline_s=deadline_s, skip=tuple(tried))
        except LLMError:
            break
        tried.append(res.model)
        try:
            data = output.model_validate(fit(output, parse_json(res.text)))
        except (ValueError, ValidationError) as exc:
            logger.info("LLM %s: %s gave unusable JSON (%s)", task, res.model, str(exc)[:160])
            continue
        res.data, res.escalated = data, escalated
        conf = getattr(data, "confidence", None)
        if result is None and spec.escalate_below and conf is not None and conf < spec.escalate_below \
                and len(tried) < len(spec.models):
            result = res                 # keep it; ask the next model up once
            escalated = True
            continue
        result = res
        break
    if result is None:
        raise LLMError(f"{task}: no usable answer from {', '.join(tried) or 'any model'}")
    if ck and result.data is not None:
        await cache.set_json(ck, {"data": result.data.model_dump(mode="json"), "model": result.model}, spec.cache_ttl)
    return result


async def run_text(task: str, prompt: str | list[dict], *, system: Optional[str] = None,
                   priority: Optional[str] = None, max_tokens: Optional[int] = None,
                   use_cache: bool = True, deadline_s: Optional[float] = None) -> LLMResult:
    spec = TASKS[task]
    ck = None
    if use_cache and spec.cache_ttl and isinstance(prompt, str):
        ck = cache.key("llmt", task, spec.version, system, prompt)
        hit = await cache.get_json(ck)
        if hit:
            return LLMResult(data=None, text=hit["text"], model=hit["model"], cached=True)
    res = await generate(task, _user(prompt), system=system, priority=priority, max_tokens=max_tokens,
                         deadline_s=deadline_s)
    if ck and res.text:
        await cache.set_json(ck, {"text": res.text, "model": res.model}, spec.cache_ttl)
    return res
