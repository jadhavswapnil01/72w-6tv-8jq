"""Our own news judge: what a local story says, read on this server in a hundredth of a second by a small model taught for Saarthi
(training/news.py). It answers the questions of signals/reading.py; worth.decide makes of them what the app does.

It says how sure it is of what would be done with the story, now and in the days to come. Whether something is "over" or "no event"
may stay open as long as both mean the same for a traveller. Stories it is not sure about go on to a Google model."""
from __future__ import annotations

import itertools
import json
import logging
from datetime import datetime, timedelta
from typing import NamedTuple, Optional

from ... import switches
from ..models import Event
from ..signals import worth
from . import shelf

logger = logging.getLogger(__name__)

JOB = "news"
NAME = "saarthi-news"                   # as whose reading it is kept
MAX_TOKENS = 192                        # as it was taught (training/news.py)
MEMORY_MB = 620
AT_ONCE = 4                             # more at once are no quicker on a processor and take twice the memory
# What each output says, in this order, and what the server calls it.
STATE = {"going_on": "on", "keeps_happening": "again", "over": "once", "announced": "ahead", "no_event": "talk"}
ADVICE = {"stay_away": "avoid", "take_care": "careful", "good_to_know": "know", "none": "nothing"}
HEADS = {"state": list(STATE), "reach": ["this_place", "anywhere"], "visitor": ["yes", "no"], "advice": list(ADVICE), "who": [*worth.WHO, "everybody"]}
CONCERNS = .3                           # from here on a story concerns one group more than others
LATER = (timedelta(0), timedelta(days=2), timedelta(days=12))       # it must be sure of what is done with the story then, too
_MIX = [(mix, worth.Reading(state=STATE[HEADS["state"][mix[0]]], where="anywhere" if mix[1] else "spot", visitor=mix[2] == 0, do=ADVICE[HEADS["advice"][mix[3]]]))
        for mix in itertools.product(range(5), range(2), range(2), range(4))]


class Judged(NamedTuple):
    outcome: str                        # what the app does with it now
    sure: float
    reading: worth.Reading


def as_text(category: str, place: Optional[str], told: str, heads: list[str]) -> str:
    """A story as the model reads it: the kind, the place, the words, then what other papers wrote, the newest first."""
    return f"{category.replace('_', ' ')}; {(place or '').strip() or 'no place'}; " + " | ".join(x.strip() for x in [told, *heads] if x.strip())


def weigh(ev: Event, p: dict, now: datetime) -> Judged:
    """[p]: the chances of every label, by head. The chances of all mixes of answers are added up by what worth.decide makes of them."""
    sums: dict[tuple, float] = {}
    best: dict[tuple, tuple[float, worth.Reading]] = {}
    for (s, r, v, a), said in _MIX:
        chance = float(p["state"][s] * p["reach"][r] * p["visitor"][v] * p["advice"][a])
        if chance < 1e-4:
            continue
        does = tuple(worth.decide(ev, said, now + t).outcome for t in LATER)
        sums[does] = sums.get(does, 0) + chance
        if chance > best.get(does, (0, None))[0]:
            best[does] = (chance, said)
    does = max(sums, key=sums.get)
    who = [w for w, c in zip(worth.WHO, p["who"]) if c >= CONCERNS]
    return Judged(does[0], sums[does], best[does][1].model_copy(update={"who": who}))


def _load():
    folder = shelf.own_pack(JOB, MEMORY_MB)
    session, tokenizer = shelf.open_model(folder / "model.onnx", folder / "tokenizer.json")
    tokenizer.enable_truncation(MAX_TOKENS)
    meta = json.loads((folder / "labels.json").read_text(encoding="utf-8"))
    if {h: meta[h] for h in HEADS} != HEADS:
        raise shelf.NotNow("news: the pack answers other questions than this server asks")
    tokenizer.enable_padding(pad_id=meta["pad"], pad_token=tokenizer.id_to_token(meta["pad"]))
    return session, tokenizer, float(meta["sure"])


_model = shelf.lazy(_load, JOB, wanted=lambda: False)           # only the news job needs it, in the worker


def here() -> bool:
    return shelf.enabled() and shelf.has_own(JOB) and switches.who("own_news") != "nobody"


def read(stories: list[tuple[Event, str]], now: datetime) -> tuple[list[Judged], float]:
    """Every story ([as_text]) judged, and from how sure on its word counts. Blocking."""
    import numpy as np
    session, tokenizer, sure = _model.get()
    out: list[Judged] = []
    for i in range(0, len(stories), AT_ONCE):
        part = stories[i:i + AT_ONCE]
        enc = tokenizer.encode_batch([text for _, text in part])
        z = session.run(list(HEADS), {"input_ids": np.array([e.ids for e in enc], np.int64), "attention_mask": np.array([e.attention_mask for e in enc], np.int64)})
        p = [np.exp(x - x.max(1, keepdims=True)) for x in z]
        p = [x / x.sum(1, keepdims=True) for x in p]
        out += [weigh(ev, {h: x[k] for h, x in zip(HEADS, p)}, now) for k, (ev, _) in enumerate(part)]
    return out, sure


def in_words(r: worth.Reading) -> str:
    """For the developer's page: this model gives no sentence of its own."""
    state = {"on": "goes on", "again": "happens again and again", "once": "over", "ahead": "still to come", "talk": "no event"}[r.state]
    do = {"avoid": "stay away", "careful": "take care", "know": "good to know", "nothing": "of no use"}[r.do]
    return f"{state}, {'reaches people anywhere, ' if r.where == 'anywhere' else ''}{'' if r.visitor else 'not for visitors, '}{do}"
