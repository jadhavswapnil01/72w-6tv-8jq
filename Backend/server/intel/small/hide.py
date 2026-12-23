"""Names, addresses and numbers of people in what a traveller wrote, so that they can be hidden (intel/trace.py).

Kavach reads 22 Indian languages, also in Latin letters. On training/tests/hide.tsv (72 messages in 14 languages) it found
all 49 of them and took 5 other things for one, places named after people among them ("Mahatma Gandhi Road") left alone; the
two smaller models that were compared took 22 and 26. 14 ms for a message."""
from __future__ import annotations

import asyncio
import json
import logging
import re
from typing import Iterator, Optional

from . import shelf

logger = logging.getLogger(__name__)

SURE = 0.5
PIECE = 700                                 # letters read at once: it takes 512 tokens, some scripts need one for two letters
# What is hidden, and as what. Dates, prices, booking numbers, firms and web addresses may stay; so may an age.
KINDS = {"PERSON": "name", "USERNAME": "name", "ADDRESS": "address", "EMAIL": "mail", "PHONE": "number", "AADHAAR": "number",
         "BANK_ACCOUNT": "number", "PAYMENT_CARD": "number", "NATIONAL_ID": "number", "PAN": "id", "TAX_ID": "id",
         "VOTER_ID": "id", "PASSPORT": "id", "PASSPORT_MRZ": "id", "DRIVING_LICENSE": "id", "VEHICLE_REG": "id",
         "RATION_CARD": "id", "IFSC": "id", "UPI_ID": "id", "SECRET": "id", "DATE_OF_BIRTH": "birthday", "DEVICE_ID": "id"}


def _load():
    session, tokenizer = shelf.load(shelf.PEOPLE, "onnx/model_int8.onnx", "onnx/tokenizer.json")
    tokenizer.no_truncation()
    tokenizer.no_padding()
    with open(shelf.PEOPLE.path("config.json"), encoding="utf-8") as f:
        names = json.load(f)["id2label"]
    return session, tokenizer, [KINDS.get(names[str(i)].partition("-")[2], "") for i in range(len(names))]


_model = shelf.LazyModel(_load, idle_s=shelf.IDLE_S, name="kavach")


def ready() -> bool:
    return shelf.enabled() and shelf.PEOPLE.ready()


def _pieces(text: str) -> Iterator[str]:
    """[text] in parts short enough to read, cut where a sentence or at least a word ends."""
    while len(text) > PIECE:
        cut = max((m.end() for m in re.finditer(r"[\n.!?।۔]\s", text[:PIECE])), default=0) or text.rfind(" ", 1, PIECE) + 1 or PIECE
        yield text[:cut]
        text = text[cut:]
    if text.strip():
        yield text


def _read(text: str) -> list[tuple[str, str]]:
    import numpy as np
    session, tokenizer, kinds = _model.get()
    got = tokenizer.encode(text)
    ids = np.array([got.ids[:512]], dtype=np.int64)
    feed = {"input_ids": ids, "attention_mask": np.ones_like(ids), "token_type_ids": np.zeros_like(ids)}
    logits = session.run(None, {i.name: feed[i.name] for i in session.get_inputs()})[0][0]
    chances = np.exp(logits - logits.max(-1, keepdims=True))
    chances /= chances.sum(-1, keepdims=True)
    found: list[list] = []                                          # [kind, start, end]
    for (start, end), row, own in zip(got.offsets, chances, got.special_tokens_mask):
        if own or end <= start:
            continue
        by: dict[str, float] = {}
        for kind, p in zip(kinds, row):
            by[kind] = by.get(kind, 0) + float(p)
        kind = max(by, key=by.get)
        if not kind or by[kind] < SURE:
            continue
        if found and found[-1][0] == kind and start - found[-1][2] <= 1:
            found[-1][2] = end
        else:
            found.append([kind, start, end])
    words = [(text[a:b].strip(" .,:;!?\"'()"), kind) for kind, a, b in found]
    return [w for w in words if not re.fullmatch(r"\d{5}", w[0])]    # a train number


async def people(texts: list[str]) -> Optional[list[tuple[str, str]]]:
    """(the words, what they are) for everything in [texts] that belongs to a person; None when they cannot be read now."""
    if not texts:
        return []
    if not ready():
        return None
    try:
        return await asyncio.to_thread(lambda: [f for t in dict.fromkeys(texts) for part in _pieces(t) for f in _read(part) if f[0]])
    except shelf.NotNow as exc:
        logger.info("small models: %s", exc)
    except Exception as exc:  # noqa: BLE001 - the flow is then kept without words
        logger.warning("small models: names not found: %s", str(exc)[:200])
    return None
