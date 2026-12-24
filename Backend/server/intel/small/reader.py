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
import re
from dataclasses import dataclass, field
from typing import Optional

from ... import switches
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


_model = shelf.lazy(_load, "reader", wanted=lambda: shelf.enabled() and shelf.has_own(JOB) and switches.who("own_reader") != "nobody")


def ready() -> bool:
    """For the one who asks (server/switches.py)."""
    return shelf.enabled() and shelf.has_own(JOB) and switches.on("own_reader")


def _keep(parts: list[Optional[int]], most: int) -> list[int]:
    """Which tokens are read when there are too many: first the end of what was said before goes, then that of the message."""
    over, drop = len(parts) - most, set()
    for part in (1, 0):
        if over > len(drop):
            mine = [i for i, p in enumerate(parts) if p == part]
            drop |= set(mine[max(0, len(mine) - (over - len(drop))):])
    return [i for i in range(len(parts)) if i not in drop]


_WORD = re.compile(r"[^\s,;:!?।()\"“”/-]+")


def _spans(message: str, scores, places: list[tuple[int, int]], names: list[str]) -> dict[str, list[str]]:
    """The marked words by kind. scores: one row for each piece of the message, one column for each of [names] (O, B-town,
    I-town ...). The pieces of a word are judged together, for a name in an Indian script is many of them; what is only
    glued to the end of such a name ("जवळ", "க்கு") is left off."""
    import numpy as np
    p = np.exp(scores - scores.max(-1, keepdims=True))
    p /= p.sum(-1, keepdims=True)
    none = p[:, names.index("O")]
    begins = {n[2:]: p[:, i] for i, n in enumerate(names) if n.startswith("B-")}
    goes_on = {n[2:]: p[:, i] for i, n in enumerate(names) if n.startswith("I-")}
    found: list[tuple[str, int, int]] = []
    for w in _WORD.finditer(message):
        mine = [i for i, (start, end) in enumerate(places) if start < w.end() and end > w.start()]
        kind = max(begins, key=lambda k: float((begins[k] + goes_on[k])[mine].sum())) if mine else ""
        if not mine or (begins[kind] + goes_on[kind])[mine].sum() <= none[mine].sum():
            continue
        start, end = w.span()
        if not w.group().isascii():
            last = max(i for i in mine if begins[kind][i] + goes_on[kind][i] >= none[i])
            end = min(end, places[last][1]) if places[last][1] - start >= 3 else end
        first = mine[0]
        if found and found[-1][0] == kind and start <= found[-1][2] + 1 and goes_on[kind][first] >= begins[kind][first]:
            found[-1] = (kind, found[-1][1], end)
        else:
            found.append((kind, start, end))
    out: dict[str, list[str]] = {}
    for kind, start, end in found:
        words = message[start:end].strip(" .'")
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
    many = {name: dict(zip(labels[name], map(float, 1 / (1 + np.exp(-out[name][0])))))
            for name in labels["outputs"] if name not in ONE_OF and name != "marks"}
    return Reading(asks=asks, length=max(length, key=length.get), kind=max(kind.items(), key=lambda v: v[1]),
                   marks=_spans(message, out["marks"][0][mine], [e.offsets[keep[i]] for i in mine], labels["marks"]), **many)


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
