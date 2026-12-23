"""A text as 768 numbers that say what it means: alike texts lie close together, whatever the language.

EmbeddingGemma 2, the model the phone uses for its offline guides too. About 0.05 to 0.1 seconds for a message on two
processor cores. [purpose] steers what counts as alike, as the model was trained.
"""
from __future__ import annotations

import asyncio
import logging
import threading
from typing import Iterable, Optional

from . import shelf

logger = logging.getLogger(__name__)

SIZE = 768
MOST_TOKENS = 700                      # longer texts are cut: a guide passage has at most about 400
PURPOSES = {
    "sort": "task: classification | query: ",
    "ask": "task: search result | query: ",
    "same": "task: sentence similarity | query: ",
    "passage": "title: none | text: ",
}
_model = shelf.model(shelf.MEANING, "onnx/model_q4.onnx")
_one_at_a_time = threading.Lock()


def ready() -> bool:
    return shelf.enabled() and shelf.MEANING.ready()


def numbers(texts: Iterable[str], purpose: str, titles: Optional[list[str]] = None):
    """One row per text (numpy, length 1). Raises shelf.NotNow when the model cannot be used."""
    import numpy as np
    session, tokenizer = _model.get()
    empty = np.zeros((0, 512), np.float32)
    rows = []
    for i, text in enumerate(texts):
        before = f"title: {titles[i]} | text: " if purpose == "passage" and titles and titles[i] else PURPOSES[purpose]
        ids = tokenizer.encode(before + " ".join((text or "").split())).ids
        ids = ids if len(ids) <= MOST_TOKENS else ids[:MOST_TOKENS - 1] + ids[-1:]
        a = np.array([ids], np.int64)
        with _one_at_a_time:
            v = session.run(["sentence_embedding"], {
                "input_ids": a, "attention_mask": np.ones_like(a),
                "image_features": empty, "video_features": empty, "audio_features": empty})[0][0]
        rows.append(v / np.linalg.norm(v))
    return np.array(rows, np.float32).reshape(-1, SIZE)


async def of(text: str, purpose: str) -> Optional[list[float]]:
    """The numbers of one text, or None when the model is not here."""
    if not ready():
        return None
    try:
        return (await asyncio.to_thread(numbers, [text], purpose))[0].tolist()
    except shelf.NotNow as exc:
        logger.info("meaning: %s", exc)
    except Exception as exc:  # noqa: BLE001 - a helper, never the reason an answer fails
        logger.warning("meaning: failed: %s", str(exc)[:200])
    return None
