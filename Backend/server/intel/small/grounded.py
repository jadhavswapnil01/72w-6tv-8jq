"""The words of an answer that its facts do not support: a wrong price, a closing time that belongs to another place,
"closed on Mondays" for a place that is open.

A small checker reads the facts and the answer together and marks doubtful words. Code writes the facts for it in the way
people say them ("14:00" also as "2 pm"), and decides which doubts count: those about numbers, times and open or closed.
What the answer knows from general knowledge ("carry water") is not its business.
"""
from __future__ import annotations

import asyncio
import logging
import re
from typing import NamedTuple

from . import shelf

logger = logging.getLogger(__name__)

DOUBT = 0.9
MOST_TOKENS = 1100
_model = shelf.model(shelf.GROUNDED, "onnx/model_quantized.onnx", "onnx/tokenizer.json")
_CLOCK = re.compile(r"(?<![\d:.])([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?(?!\d|\s*[ap]\.?m)", re.I)


def ready() -> bool:
    return shelf.enabled() and shelf.GROUNDED.ready()


def said(clock: str) -> str:
    """"14:00" as people say it: "2 pm"."""
    h, m = int(clock.split(":")[0]), clock.split(":")[1][:2]
    return f"{h % 12 or 12}{'' if m == '00' else ':' + m} {'am' if h < 12 else 'pm'}"


def spoken(text: str) -> str:
    """The facts with every time in both ways, so "2 pm" is not taken for something new."""
    return _CLOCK.sub(lambda m: f"{m.group()} ({said(m.group())})", text or "")


_WORD = re.compile(r"[^\W_]{3,}|\d+")


def _relevant(facts: str, answer: str) -> str:
    """The lines of the facts that share words or numbers with the answer, in their order, up to what the checker reads."""
    want = {w.lower() for w in _WORD.findall(answer)}
    lines = [x.strip() for x in re.split(r"\n+|(?<=\})\s*,\s*(?=\{)", facts) if x.strip()]
    scored = sorted(range(len(lines)), key=lambda i: -len(want & {w.lower() for w in _WORD.findall(lines[i])}) / (len(lines[i]) + 80) ** 0.35)
    keep, room = [], 3000
    for i in scored:
        part = lines[i][:1500]
        if not want & {w.lower() for w in _WORD.findall(part)} or len(part) > room:
            continue
        keep.append(i)
        room -= len(part)
    return "\n".join(lines[i][:1500] for i in sorted(keep))


class Doubt(NamedTuple):
    words: str
    start: int
    end: int
    chance: float


def _doubts(facts: str, question: str, answer: str) -> list[Doubt]:
    import numpy as np
    session, tokenizer = _model.get()
    source = f"{spoken(_relevant(facts, answer))}\n\nQuestion: {question}"
    e = tokenizer.encode(source, answer)
    ids = e.ids
    if len(ids) > MOST_TOKENS:
        cut = source[: int(len(source) * (MOST_TOKENS - 60) / len(ids))]
        e = tokenizer.encode(cut, answer)
        ids = e.ids
    a = np.array([ids], np.int64)
    logits = session.run(None, {"input_ids": a, "attention_mask": np.ones_like(a)})[0][0]
    p = 1 / (1 + np.exp(logits[:, 0] - logits[:, 1]))
    out: list[tuple[int, int, float]] = []
    for i, part in enumerate(e.sequence_ids):
        if part != 1 or p[i] < DOUBT:
            continue
        start, end = e.offsets[i]
        if out and start <= out[-1][1] + 1:
            out[-1] = (out[-1][0], end, max(out[-1][2], float(p[i])))
        else:
            out.append((start, end, float(p[i])))
    return [Doubt(answer[s:t].strip(), s, t, c) for s, t, c in out if answer[s:t].strip()]


async def doubts(facts: str, question: str, answer: str) -> list[Doubt]:
    """The words of the answer the facts do not support; empty when the checker is not here."""
    if not ready() or not facts.strip() or not answer.strip():
        return []
    try:
        return await asyncio.to_thread(_doubts, facts, question, answer)
    except shelf.NotNow as exc:
        logger.info("grounded: %s", exc)
    except Exception as exc:  # noqa: BLE001 - a helper, never the reason an answer fails
        logger.warning("grounded: failed: %s", str(exc)[:200])
    return []


# Numbers with what they count, as people write them.
_NUMBER = re.compile(
    r"(?P<money>(?:₹|\brs\.?|\binr)\s?)?(?<![\w.,:/-])(?P<n>\d[\d,]*(?:[:.]\d+)?)(?:\s?(?P<unit>[ap]\.?m\b\.?|km\b|k?m\b|met(?:er|re)s?\b|"
    r"min(?:ute)?s?\b|h(?:ou)?rs?\b|days?\b|rupees?\b|rs\b|/-|%|baje\b|बजे|रुपये|रुपए|मिनट|घंटे))?", re.I)
_ABOUT = re.compile(r"(?:\b(?:about|around|roughly|approximately|approx\.?|usually|often|typically|nearly|almost|up to|at least|under|over|"
                    r"between|lagbhag|karib|kareeb|say)|लगभग|क़रीब|करीब|~)\s*(?:₹|rs\.?|\d[\d,.:]*\s*(?:to|-|–|and)\s*)?\s*$", re.I)
_OPEN_OR_NOT = re.compile(r"\b(?:closed|shut|open|free|allowed|banned|prohibited|forbidden)\b|बंद|खुला|खुली|मुफ़्त|मना", re.I)
_NOT_THAT = re.compile(r"\bnot (?:allowed|open|permitted|needed|required|closed|free)\b", re.I)
_TOLD = {1e6} | {float(n) for n in (100, 101, 102, 103, 108, 112, 139, 181, 1033, 1070, 1077, 1078, 1091, 1098, 1363, 1930)}   # helplines


def _values(m: re.Match) -> set[float]:
    """What a number can mean: "2:30 pm" is the minute of the day, "1.2 km" is metres, "₹1,200" is 1200."""
    n, unit = m["n"].replace(",", ""), (m["unit"] or "").lower().replace(".", "")
    clock = unit in ("am", "pm", "baje", "बजे") or ":" in n
    if clock:
        h, _, rest = n.replace(".", ":").partition(":")
        minute = int(h or 0) * 60 + int((rest or "0")[:2].ljust(2, "0"))
        if unit == "am":
            return {1e6 + minute % 720}
        if unit == "pm":
            return {1e6 + minute % 720 + 720}
        return {1e6 + minute % 1440} | ({1e6 + (minute + 720) % 1440} if minute < 780 else set())
    try:
        v = float(n)
    except ValueError:
        return set()
    if unit == "km":
        return {v, v * 1000}
    if unit.startswith(("h", "घ")):
        return {v, v * 60}
    return {v}


def _counts(m: re.Match) -> bool:
    """A price, a time of day, a distance or a longer number. "2 cafes" is only counting, "30 minutes before" advice."""
    unit = (m["unit"] or "").lower()
    if re.match(r"min|h|day|मि|घ", unit):
        return False
    return bool(m["money"] or unit or ":" in m["n"]) or len(m["n"].replace(",", "")) >= 3


def _same(a: float, have: set[float]) -> bool:
    """Times exactly, everything else as people round it."""
    return any(a == b if a >= 1e6 or b >= 1e6 else abs(a - b) <= 0.08 * max(abs(b), 1) for b in have)


async def wrong(facts: str, question: str, answer: str) -> list[str]:
    """Numbers and "open", "closed", "free" of the answer that the checker doubts and the facts do not have. Numbers said
    as an estimate ("about 150 rupees") are not meant as facts."""
    plain = answer.replace("*", "")
    have = _TOLD | {v for m in _NUMBER.finditer(f"{facts}\n{question}") for v in _values(m)}
    new = [m for m in _NUMBER.finditer(plain) if _counts(m) and not any(_same(v, have) for v in _values(m))
           and not _ABOUT.search(plain[max(0, m.start() - 40):m.start()])]
    if not new and not _OPEN_OR_NOT.search(plain) and not _NOT_THAT.search(plain):
        return []                                       # nothing in it that would count: the checker need not read it
    found = await doubts(facts, question, plain)
    if not found:
        return []
    out = [m.group().strip(" .") for m in new if any(d.start < m.end() and d.end > m.start() for d in found)]
    for d in found:
        near = plain[max(0, d.start - 4):d.end + 12]
        if not re.search(r"\d", d.words) and (_OPEN_OR_NOT.search(d.words) or d.words.lower() == "not" and _NOT_THAT.search(near)):
            out.append(_NOT_THAT.search(near).group() if d.words.lower() == "not" else d.words)
    return list(dict.fromkeys(out))
