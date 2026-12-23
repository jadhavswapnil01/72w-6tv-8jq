"""What a message says, read in one go by a small model taught for Saarthi (training/): what is asked, how long the answer
should be, what to look up, what is looked for close by, danger, moods, what has happened to them, what they like, and the
words that name a town, a place, a time or an amount. It takes about a hundredth of a second and sees the exchange before,
so "and on Sunday?" is clear to it.

The model comes to the server as a pack of our own (shelf.own_pack), not from Hugging Face. Without it every function here
returns None and the older way stays (heads.py).
"""
from __future__ import annotations

import asyncio
import json
import logging
from dataclasses import dataclass, field
from typing import Optional

from . import shelf

logger = logging.getLogger(__name__)

JOB = "reader"
MAX_TOKENS = 160                        # as it was taught (training/teach.py): the message and what was said before it
MEMORY_MB = 420
ONE_OF = ("asks", "length", "kind")     # outputs that choose one label; the others give each label its own chance


@dataclass
class Reading:
    asks: dict[str, float]
    length: str = "normal"
    kind: tuple[str, float] = ("none", 0.0)
    needs: dict[str, float] = field(default_factory=dict)
    flags: dict[str, float] = field(default_factory=dict)           # hard, danger, leans (on what was said before)
    feels: dict[str, float] = field(default_factory=dict)
    said: dict[str, float] = field(default_factory=dict)            # arrived, missed, booked ...
    likes: dict[str, float] = field(default_factory=dict)
    marks: dict[str, list[str]] = field(default_factory=dict)       # town, place, when, vehicle, who, amount: their words

    def asked(self) -> tuple[str, float]:
        return max(self.asks.items(), key=lambda v: v[1])

    def sure(self, chances: dict[str, float], at: float = 0.5) -> list[str]:
        return [k for k, p in chances.items() if p >= at]


def before_text(question: str, answer: str) -> str:
    """What was said before, as the model was taught to read it (training/teach.py builds the same)."""
    return f"{question[:200]}\n{answer[:160]}"


def _load():
    folder = shelf.own_pack(JOB, MEMORY_MB)
    session, tokenizer = shelf.open_model(folder / "model.onnx", folder / "tokenizer.json")
    tokenizer.no_truncation()                       # it is cut below: which end, depends on what was given
    tokenizer.no_padding()
    return session, tokenizer, json.loads((folder / "labels.json").read_text(encoding="utf-8"))


_model = shelf.LazyModel(_load, idle_s=shelf.IDLE_S, name="reader")


def ready() -> bool:
    return shelf.enabled() and shelf.has_own(JOB)


def _keep(parts: list[Optional[int]], most: int) -> list[int]:
    """Which tokens are read when there are too many: first the end of what was said before goes, then that of the message."""
    over, drop = len(parts) - most, set()
    for part in (1, 0):
        if over > len(drop):
            mine = [i for i, p in enumerate(parts) if p == part]
            drop |= set(mine[max(0, len(mine) - (over - len(drop))):])
    return [i for i in range(len(parts)) if i not in drop]


def _spans(message: str, best: list[str], places: list[tuple[int, int]]) -> dict[str, list[str]]:
    """The marked words, joined: B- begins one, I- goes on with it."""
    found: list[tuple[str, int, int]] = []
    for label, (start, end) in zip(best, places):
        if label == "O" or start == end:
            continue
        kind = label[2:]
        # A name in an Indian script is many tokens; a gap of one letter or a space still belongs to it.
        if found and found[-1][0] == kind and label[0] == "I" and start <= found[-1][2] + 1:
            found[-1] = (kind, found[-1][1], end)
        elif label[0] == "B" or not found or found[-1][0] != kind or start > found[-1][2] + 1:
            found.append((kind, start, end))
    out: dict[str, list[str]] = {}
    for kind, start, end in found:
        words = message[start:end].strip(" ,.;:!?।")
        if words and words not in out.setdefault(kind, []):
            out[kind].append(words)
    return {k: v for k, v in out.items() if v}


def _read(message: str, before: Optional[tuple[str, str]]) -> Reading:
    import numpy as np
    session, tokenizer, labels = _model.get()
    e = tokenizer.encode(message, before_text(*before)) if before else tokenizer.encode(message)
    keep = _keep(e.sequence_ids, MAX_TOKENS)
    parts = [e.sequence_ids[i] for i in keep]
    ids = np.array([[e.ids[i] for i in keep]], np.int64)
    out = dict(zip(labels["outputs"], session.run(None, {
        "input_ids": ids, "attention_mask": np.ones_like(ids), "message": np.array([[int(p == 0) for p in parts]], np.int64)})))

    def one_of(name: str, z) -> dict[str, float]:
        z = z / labels["temperature"] if name == "asks" else z
        p = np.exp(z - z.max())
        return dict(zip(labels[name], map(float, p / p.sum())))

    asks = one_of("asks", out["asks"][0])
    if before and asks.pop("follow", 0) < 1:            # what was said before is known: the message never stands alone
        whole = sum(asks.values())
        asks = {k: p / whole for k, p in asks.items()}
    length, kind = one_of("length", out["length"][0]), one_of("kind", out["kind"][0])
    mine = [i for i, p in enumerate(parts) if p == 0]
    best = [labels["marks"][int(out["marks"][0][i].argmax())] for i in mine]
    many = {name: dict(zip(labels[name], map(float, 1 / (1 + np.exp(-out[name][0])))))
            for name in labels["outputs"] if name not in ONE_OF and name != "marks"}
    return Reading(asks=asks, length=max(length, key=length.get), kind=max(kind.items(), key=lambda v: v[1]),
                   marks=_spans(message, best, [e.offsets[keep[i]] for i in mine]), **many)


async def read(message: str, before: Optional[tuple[str, str]] = None) -> Optional[Reading]:
    """[before]: their last question and the answer to it. None when the model is not here."""
    if not ready() or not message.strip():
        return None
    try:
        return await asyncio.to_thread(_read, message, before)
    except shelf.NotNow as exc:
        logger.info("small models: %s", exc)
    except Exception as exc:  # noqa: BLE001 - a helper, never the reason an answer fails
        logger.warning("small models: the reader failed: %s", str(exc)[:200])
    return None
