"""What holds everywhere in India (basics.py) for an answer written with internet: a snake bite, a stolen wallet, a missed train. The
phone finds these statements by the meaning of the question (vectors.py); the chat gets the same ones, so a model need not remember what
was looked up and checked by hand."""
from __future__ import annotations

import asyncio
import gzip
import json
import logging
from functools import lru_cache

from . import vectors

logger = logging.getLogger(__name__)
# Close to a question filed for a statement, and to its own words. Only what the phone calls sure (guide_vectors.dart): "how far is it"
# is 0.82 from a question about drowning, "will I be hungry" 0.84 from one about fever.
ASKED, OWN_WORDS = 0.84, 0.80
NEAR = 0.03                            # behind the best one, else it is about something else
MOST = 3
WAIT_S = 1.5
_LIVE = "online"                       # "I can look it up when you have internet": here there is


@lru_cache(maxsize=1)
def _read(path: str):
    with gzip.open(path, "rt", encoding="utf-8") as fh:
        file = json.load(fh)
    return file, vectors.rows(file)


def found(question: list[float]) -> list[str]:
    """The statements that answer it, the closest first; none when nothing is close enough."""
    import numpy as np
    path = vectors.newest(vectors.INDIA)
    if path is None:
        return []
    file, rows = _read(path)
    q = np.asarray(question, np.float32)[:file["dims"]]
    close = rows @ (q / max(float(np.linalg.norm(q)), 1e-9))
    order = np.argsort(-close)[:40]
    best, out = close[order[0]], []
    if file["parts"][file["units"][order[0]][2]] == _LIVE:
        return []
    for i in order:
        text, _, part, *rest = file["units"][i]
        by_question = len(rest) > 5
        if close[i] >= max(best - NEAR, ASKED if by_question else OWN_WORDS) and file["parts"][part] != _LIVE and text not in out:
            out.append(text)
    return out[:MOST]


async def told(message: str) -> list[str]:
    """For [message] in any language. A helper: an answer never waits long for it and never fails with it."""
    from ..small import meaning
    said = " ".join((message or "").split())
    if len(said) < 4 or not vectors.basics_stamp():
        return []
    try:
        numbers = await asyncio.wait_for(meaning.of(said[:400], "ask"), WAIT_S)
        return await asyncio.to_thread(found, numbers) if numbers else []
    except asyncio.TimeoutError:
        return []
    except Exception as exc:  # noqa: BLE001
        logger.warning("the basics were not asked: %s", str(exc)[:160])
        return []
