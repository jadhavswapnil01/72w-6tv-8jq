"""Small decisions learned from example sentences: a message goes in, one of a few labels with its certainty comes out.

The meaning model turns every example into numbers once; on top of them a softmax regression is trained in a second. What
was learned is kept in the storage volume and learned again when the examples or the model change. The examples are the
place to improve it: add a sentence it got wrong (examples/*.txt) and measure (python -m server.intel.small.measure).
"""
from __future__ import annotations

import asyncio
import hashlib
import logging
import threading
from pathlib import Path
from typing import NamedTuple, Optional

from . import meaning, shelf

logger = logging.getLogger(__name__)

EXAMPLES = Path(__file__).with_name("examples")
NAMES = ("first_look", "near_kind")
HOW_CLOSE = 3.0                # how closely it follows the examples; the best of 0.3 to 100 on messages it had not seen


class Example(NamedTuple):
    text: str
    label: str


def examples(name: str) -> list[Example]:
    out, label = [], ""
    for line in (EXAMPLES / f"{name}.txt").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("="):
            label = " ".join(line[1:].split())
        elif line and not line.startswith("#"):
            out.append(Example(line, label))
    return out


class Head:
    """Softmax regression. Every label weighs the same, however many examples it has."""

    def __init__(self, labels: list[str], middle, weights, offset):
        self.labels, self.middle, self.weights, self.offset = labels, middle, weights, offset

    @classmethod
    def fit(cls, x, y: list[str], how_close: float = HOW_CLOSE, steps: int = 400) -> "Head":
        import numpy as np
        x = np.asarray(x, np.float64)
        labels = sorted(set(y))
        n, d = x.shape
        target = np.eye(len(labels))[[labels.index(v) for v in y]]
        share = target @ (n / (len(labels) * target.sum(0)))[:, None]
        middle = x.mean(0)
        z = (x - middle) * np.sqrt(d)
        w, b = np.zeros((d, len(labels))), np.zeros(len(labels))
        wp, bp = w, b
        keep_small = 10 / (how_close * n)
        rate = 1 / (0.25 * np.linalg.norm(z, 2) ** 2 / n + keep_small)
        for i in range(1, steps + 1):                       # gradient steps with momentum
            m = (i - 1) / (i + 2)
            wm, bm = w + m * (w - wp), b + m * (b - bp)
            g = share * (_softmax(z @ wm + bm) - target) / n
            wp, bp = w, b
            w, b = wm - rate * (z.T @ g + keep_small * wm), bm - rate * g.sum(0)
        return cls(labels, middle, w * np.sqrt(d), b)

    def chances(self, x):
        return _softmax((x - self.middle) @ self.weights + self.offset)


def _softmax(z):
    import numpy as np
    p = np.exp(z - z.max(1, keepdims=True))
    return p / p.sum(1, keepdims=True)


_heads: dict[str, Head] = {}
_learning = threading.Lock()


def _file(name: str) -> Path:
    mark = hashlib.sha256((EXAMPLES / f"{name}.txt").read_bytes() + shelf.MEANING.version.encode()
                          + f"{HOW_CLOSE}".encode()).hexdigest()[:12]
    return shelf.ROOT / "heads" / f"{name}-{mark}.npz"


def _kept(name: str) -> Optional[Head]:
    if name not in _heads:
        file = _file(name)
        if not file.is_file():
            return None
        import numpy as np
        with np.load(file, allow_pickle=False) as f:
            _heads[name] = Head([str(v) for v in f["labels"]], f["middle"], f["weights"], f["offset"])
    return _heads[name]


def learn(name: str) -> Head:
    """From the examples, unless that was done before."""
    import numpy as np
    with _learning:
        if (head := _kept(name)) is not None:
            return head
        ex = examples(name)
        head = Head.fit(meaning.numbers([e.text for e in ex], "sort"), [e.label for e in ex])
        file = _file(name)
        file.parent.mkdir(parents=True, exist_ok=True)
        for old in file.parent.glob(f"{name}-*.npz"):
            old.unlink(missing_ok=True)
        with open(file, "wb") as out:
            np.savez(out, labels=np.array(head.labels), middle=head.middle.astype(np.float32),
                     weights=head.weights.astype(np.float32), offset=head.offset.astype(np.float32))
        _heads[name] = head
        logger.info("small models: %s learned from %d examples", name, len(ex))
        return head


def learn_all() -> None:
    for name in NAMES:
        try:
            learn(name)
        except Exception as exc:  # noqa: BLE001 - the server works without it
            logger.info("small models: %s not learned: %s", name, str(exc)[:200])


def _read(name: str, text: str) -> list[tuple[str, float]]:
    head = _kept(name)
    if head is None:
        raise shelf.NotNow(f"{name}: not learned yet")
    p = head.chances(meaning.numbers([text], "sort"))[0]
    return sorted(zip(head.labels, map(float, p)), key=lambda v: -v[1])


async def read(name: str, text: str) -> Optional[list[tuple[str, float]]]:
    """Every label with its chance, the likeliest first; None when the models are not here."""
    if not meaning.ready():
        return None
    try:
        return await asyncio.to_thread(_read, name, text)
    except shelf.NotNow as exc:
        logger.info("small models: %s", exc)
    except Exception as exc:  # noqa: BLE001
        logger.warning("small models: %s failed: %s", name, str(exc)[:200])
    return None
