"""The flow of one smart answer (design 17): what was asked, what Saarthi knew, each step it took, what it showed.

A thumb under an answer points to its flow, so "wrong place" can be looked into instead of guessed at. Flows go after 30
days. Names, numbers and keys are hidden before anything is stored. Nothing here may slow an answer down or break it: a flow
is stored once the answer is out, and what goes wrong is only logged."""
from __future__ import annotations

import asyncio
import contextvars
import hashlib
import logging
import math
import re
import secrets
import time
from contextlib import asynccontextmanager
from datetime import datetime, timedelta, timezone
from functools import lru_cache
from pathlib import Path
from typing import Any, AsyncIterator, Iterable, Optional

from sqlalchemy import delete

from . import db as intel_db
from .llm.run import TRAIL
from .models import Trace
from .small import hide

logger = logging.getLogger(__name__)

KEEP = timedelta(days=30)
LONGEST, MOST = 1200, 12                     # letters kept of one text, entries kept of one list
CLOSED = "(not kept: names could not be hidden)"

# ---- the first net: what has a shape ---------------------------------------------------------------------------------
# Digits of the Indian scripts and Arabic ones, each as its Latin digit, so that one pattern finds a number in any script.
_DIGITS = {start + d: str(d) for start in (0x0660, 0x06F0, 0x0966, 0x09E6, 0x0A66, 0x0AE6, 0x0B66, 0x0BE6, 0x0C66, 0x0CE6, 0x0D66)
           for d in range(10)}
_MASKS = [
    (re.compile(r"eyJ[\w-]{8,}\.[\w-]{8,}(?:\.[\w-]*)?|AIza[\w-]{20,}|\b(?:sk|pk|rk|ghp|gho|ghs|hf|glpat|xox[abp])[-_][\w-]{16,}|"
                r"\b[Bb]earer\s+[\w.~+/=-]{12,}|\b[0-9a-f]{32,}\b"), "[key]"),
    (re.compile(r"(?<=[?&](?:key|sig)=)[^&\s\"']+|(?<=[?&]token=)[^&\s\"']+|(?<=[?&]api_key=)[^&\s\"']+|"
                r"(?<=[?&]access_token=)[^&\s\"']+"), "[key]"),
    (re.compile(r"[\w.+-]+@[\w-]+(?:\.[\w-]+)+"), "[mail]"),
    (re.compile(r"(?<!\w)[\w.-]{2,}@[A-Za-z]{2,}\b"), "[id]"),                                # an address to pay to (UPI)
    # A mobile number, one with a country in front, twelve or sixteen digits in fours, a PNR, and any long run of digits.
    # Dates, times, prices, train numbers and positions on the map are none of these.
    (re.compile(r"(?<![\d.,+-])(?:(?:\+?91[ -]?|0)?[6-9]\d{4}[ -]?\d{5}|\+\d{1,3}[ -]?\d(?:[ -]?\d){6,12}|"
                r"\d{4}[ -]\d{4}[ -]\d{4}(?:[ -]\d{4})?|\d{3}-\d{7}|\d{9,18})(?!\d|[.,]\d)"), "[number]"),
    (re.compile(r"\b(?:[A-Z]{5}\d{4}[A-Z]|[A-Z]\d{7}|[A-Z]{3}\d{7})\b"), "[id]"),              # PAN, passport, voter's card
]


def _shapes(text: str) -> str:
    for pattern, label in _MASKS:
        plain, out, at = text.translate(_DIGITS), [], 0                                      # as many letters as [text]
        for m in pattern.finditer(plain):
            out += [text[at:m.start()], label]
            at = m.end()
        if at:
            text = "".join(out) + text[at:]
    return text


def _words(found: Iterable[tuple[str, str]]) -> list[tuple[re.Pattern, str]]:
    """The names a model found, each as a pattern: whole words in Latin letters; endings may be glued on in other scripts."""
    out = []
    for word, kind in sorted({(w.strip(), k) for w, k in found if w.strip()}, key=lambda v: -len(v[0])):
        end = r"(?!\w)" if word[-1].isascii() else ""
        out.append((re.compile(rf"(?<!\w){re.escape(word)}{end}", re.I), f"[{kind}]"))
    return out


def masked(value: Any, words: Iterable[tuple[re.Pattern, str]] = ()) -> Any:
    """[value] as it may be kept: names, numbers and keys hidden, long texts and lists cut."""
    if isinstance(value, str):
        text = value[:LONGEST * 2]
        for pattern, label in words:
            text = pattern.sub(label, text)
        text = _shapes(text)
        return text if len(text) <= LONGEST else text[:LONGEST] + "…"
    if isinstance(value, dict):
        return {str(k)[:60]: masked(v, words) for k, v in list(value.items())[:MOST * 4]}
    if isinstance(value, (list, tuple, set, frozenset)):
        rows = list(value)
        return [masked(v, words) for v in rows[:MOST]] + ([f"and {len(rows) - MOST} more"] if len(rows) > MOST else [])
    if isinstance(value, float):
        return value if math.isfinite(value) else None
    return value if value is None or isinstance(value, (bool, int)) else masked(str(value), words)


def _texts(value: Any) -> list[str]:
    if isinstance(value, str):
        return [value] if value.strip() else []
    inside = value.values() if isinstance(value, dict) else value if isinstance(value, (list, tuple, set)) else ()
    return [t for v in inside for t in _texts(v)]


async def hidden(*values: Any) -> Optional[list[Any]]:
    """[values] as they may be kept; None when names cannot be found now."""
    found = await hide.people(_texts(list(values)))
    return None if found is None else [masked(v, _words(found)) for v in values]


def who(account: str) -> str:
    """Whose rows these are: a hash of the account id, not the id itself."""
    return hashlib.sha256(f"saarthi-chat:{account}".encode()).hexdigest()[:40]


# ---- the flow --------------------------------------------------------------------------------------------------------
class Flow:
    def __init__(self, uid: str, feature: str, asked: Any, app: Optional[str] = None):
        self.id = secrets.token_urlsafe(12)
        self.uid, self.feature, self.asked, self.app = uid, feature, asked, app
        self.at, self._begun = datetime.now(timezone.utc), time.monotonic()
        self.state: dict[str, Any] = {}
        self.steps: list[dict] = []
        self.calls: list[tuple] = []                 # the models that were asked (filled by llm/run.py)
        self._private: list[Any] = []
        self.shown: Any = None
        self.model: Optional[str] = None
        self.took_s = 0.0
        self.keep = True                             # False: nothing was answered, it is asked again at once

    def knew(self, **state) -> None:
        """What was known when it was asked."""
        self.state |= {k: v for k, v in state.items() if v not in (None, "", [], {})}

    def step(self, name: str, data: Any = None, private: Any = None) -> None:
        """[private]: the part of [data] that may name people. What comes from maps, guides and the web is not theirs."""
        self.steps.append({"name": name, "at": round(time.monotonic() - self._begun, 2), "data": data})
        self._private.append(private)

    def out(self, shown: Any, model: Optional[str] = None) -> None:
        self.shown, self.model = shown, model or self.model

    def _asked_models(self) -> list[dict]:
        return [{"for": task, "model": model, "at": round(since - self._begun, 2), "took": round(took, 2), "how": how}
                for task, model, since, took, how in self.calls[:40]]

    async def row(self) -> Trace:
        """As it is stored. Names are looked for in what people wrote, in what is known of them and in the answer, and hidden
        wherever they stand."""
        answer = self.shown.get("text", self.shown) if isinstance(self.shown, dict) else self.shown
        found = await hide.people(_texts([self.asked, self.state, self._private, answer]))
        if found is None:                            # no words then: only what was done, by whom and how long it took
            asked, state, shown = CLOSED, {}, CLOSED
            steps = [{**s, "data": None} for s in self.steps]
        else:
            words = _words(found)
            asked, state, shown = (masked(v, words) for v in (self.asked, self.state, self.shown))
            steps = [{**s, "data": masked(s["data"], words)} for s in self.steps[:60]]
        return Trace(id=self.id, user_id=self.uid, feature=self.feature, at=self.at, took_s=round(self.took_s, 2),
                     input=asked, state=state, steps=steps, models=masked(self._asked_models()), output=shown, model=self.model,
                     version=version(), app_version=(self.app or "")[:24] or None, kept_until=self.at + KEEP)


_HERE: contextvars.ContextVar[Optional[Flow]] = contextvars.ContextVar("flow", default=None)
_STORING: set[asyncio.Task] = set()


def step(name: str, data: Any = None, private: Any = None) -> None:
    """A step of the flow this runs in; nothing where there is none (a measurement, a job of its own)."""
    if (f := _HERE.get()) is not None:
        f.step(name, data, private)


def knew(**state) -> None:
    """What was known, for the flow this runs in."""
    if (f := _HERE.get()) is not None:
        f.knew(**state)


async def _store(f: Flow) -> None:
    try:
        row = await f.row()
        async with intel_db.session() as s:
            s.add(row)
            await s.commit()
    except Exception as exc:  # noqa: BLE001 - the answer is out already
        logger.warning("flow of %s not kept: %s", f.feature, str(exc).splitlines()[0][:200] if str(exc) else type(exc).__name__)


@asynccontextmanager
async def flow(uid: str, feature: str, asked: Any = None, *, app: Optional[str] = None, wait: bool = False) -> AsyncIterator[Flow]:
    """Records what happens inside, for [uid] (a hash, as in chat rows). [app]: the version of the app that asked. [wait]: in
    a job, whose loop ends with it, storing is waited for."""
    f = Flow(uid, feature, asked, app)
    before = _HERE.get(), TRAIL.get()
    _HERE.set(f)
    TRAIL.set(f.calls)
    try:
        yield f
    except BaseException as exc:
        f.step("broke off", type(exc).__name__)
        raise
    finally:
        f.took_s = time.monotonic() - f._begun
        _HERE.set(before[0])
        TRAIL.set(before[1])
        if f.keep:
            task = asyncio.create_task(_store(f))
            _STORING.add(task)
            task.add_done_callback(_STORING.discard)
            if wait:
                await task


@lru_cache(maxsize=1)
def version() -> str:
    """The version of the server that answers (ops/deploy/deploy.sh writes it into the image)."""
    try:
        return (Path(__file__).resolve().parents[1] / "VERSION").read_text(encoding="ascii").strip()[:16] or "dev"
    except OSError:
        return "dev"


async def clean(now: Optional[datetime] = None) -> int:
    """Flows whose time is over go."""
    async with intel_db.session() as s:
        gone = (await s.execute(delete(Trace).where(Trace.kept_until < (now or datetime.now(timezone.utc))))).rowcount
        await s.commit()
    return gone


async def forget(uid: str) -> int:
    """Everything recorded for one person."""
    async with intel_db.session() as s:
        gone = (await s.execute(delete(Trace).where(Trace.user_id == uid))).rowcount
        await s.commit()
    return gone
