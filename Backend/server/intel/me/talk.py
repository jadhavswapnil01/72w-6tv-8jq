"""What a chat message says about the journey itself: "we reached", "missed the train", "the trip is over". It counts like a tap on
an answer, so only plain statements about now are taken; everything else is left alone (nothing noted is better than a wrong note).
Our own Reader hears more of it, in more languages, once it is on the server; both must fit the plan."""
from __future__ import annotations

import re
from typing import Optional

from ..small import reader
from ..trips.plan import Item, Plan, at, has_time
from .state import State

HEARD = 0.9                                     # as sure as the Reader has to be
_VEHICLE = {"train": "train", "gaadi": "train", "gadi": "train", "flight": "flight", "plane": "flight", "bus": "bus", "ferry": "ferry",
            "boat": "ferry", "ट्रेन": "train", "गाड़ी": "train", "गाडी": "train", "बस": "bus", "फ्लाइट": "flight"}
_V = r"(?P<by>train|gaadi|gadi|flight|plane|bus|ferry|boat|ट्रेन|गाड़ी|गाडी|बस|फ्लाइट)"
_WE = r"\b(?:we|i)(?:\s+have|\s*'ve|’ve)?(?:\s+(?:just|finally|now|already|both|all))*\s+"
_SAYS = [
    ("missed", re.compile(_WE + r"missed\s+(?:the|our|my)\s+(?:\w+\s+)?" + _V + r"\b", re.I)),
    ("missed", re.compile(_V + r"\s+(?:chh?o+t|chh?u+t|miss\s+ho)\s*(?:ga?[iy]\w*|chuk\w*)", re.I)),
    ("missed", re.compile(_V + r"\s+(?:छूट|छुट|मिस हो)\s*(?:गई|गयी|गया|चुकी)|" + _V.replace("by", "by2") + r"\s+(?:चुकली|सुटली)")),
    ("aboard", re.compile(_WE + r"(?:boarded|got\s+(?:on|onto|into))\s+(?:the|our|my)\s+(?:\w+\s+)?" + _V + r"\b", re.I)),
    ("aboard", re.compile(r"\b(?:we\s*(?:are|'re|’re)|i\s*(?:am|'m|’m))\s+(?:now\s+|already\s+)?(?:on|in|aboard)\s+(?:the|our|my)\s+(?:\w+\s+)?" + _V + r"\b", re.I)),
    ("arrived", re.compile(_WE + r"(?:reached|arrived|landed)\b", re.I)),
    ("arrived", re.compile(r"^\W*(?:just\s+|finally\s+)?(?:reached|arrived|landed)\b", re.I)),
    ("arrived", re.compile(r"\b(?:pahun?ch|pahuch|poch|pohoch)\s*(?:ga?y\w+|chuk\w+|l[oe])\b", re.I)),
    ("arrived", re.compile(r"पहु[ँं]च\s*(?:गए|गये|गया|गई|चुके)|पो(?:हो)?चलो")),
    ("over", re.compile(r"\b(?:our|my|the)\s+(?:trip|tour|holiday|vacation)\s+(?:is|has)\s+(?:now\s+)?(?:over|ended|finished|done)\b", re.I)),
    ("over", re.compile(r"\btrip\s+(?:khatam|khatm|over)\s+(?:ho\s+ga?y\w*|hua|hui)", re.I)),
]
# Then it is not about now, or not so.
_NOT_SO = re.compile(r"\b(?:when|once|after|if|before|until|till|unless|suppose|how|what|will|would|should|could|might|not|never|"
                     r"haven|hasn|isn|didn|yesterday|last\s+(?:week|month|year|time|night)|ago|jab|agar|nahi+n?|kal)\b|n['’]t\b|"
                     r"जब|अगर|नहीं|कल\b|जर\b|नाही", re.I)


def _sentence(text: str, a: int, b: int) -> str:
    start = max(text.rfind(c, 0, a) for c in ".!?\n") + 1
    ends = [i for c in ".!?\n" if (i := text.find(c, b)) >= 0]
    return text[start:min(ends) + 1 if ends else len(text)]


def says(text: str) -> tuple[Optional[str], Optional[str], str]:
    """(what, the vehicle it is about, the sentence), or three times nothing."""
    for what, pattern in _SAYS:
        if (m := pattern.search(text)) is None:
            continue
        sentence = _sentence(text, *m.span())
        if "?" in sentence or _NOT_SO.search(sentence):
            continue
        by = next((v for k, v in m.groupdict().items() if k.startswith("by") and v), None)
        return what, _VEHICLE.get((by or "").lower()), sentence
    return None, None, ""


def _leg(plan: Plan, st: State, by: Optional[str]) -> Optional[Item]:
    """The journey it is about: the one that matters now, else the only one near this hour that fits."""
    legs = [it for it in plan.items if it.kind == "travel" and it.status != "cancelled" and (by is None or (it.mode or by) == by)]
    if st.leg and (it := next((i for i in legs if i.id == st.leg.item), None)):
        return it
    close = [it for it in legs if has_time(it.start) and -4 * 3600 <= (st.at - at(it.start)).total_seconds() <= 14 * 3600]
    return close[0] if len(close) == 1 else None


def _spelled(text: str) -> str:
    return " ".join(re.findall(r"\w+", text.lower()))


def _named(plan: Plan, st: State, sentence: str) -> Optional[Item]:
    """A sight or stay of today whose name they wrote."""
    said = f" {_spelled(sentence)} "
    for it in plan.items:
        p = it.place
        if it.kind != "travel" and p and it.status != "cancelled" and at(it.start) and at(it.start).date() == st.at.date():
            if len(n := _spelled(p.name)) >= 4 and f" {n} " in said:
                return it
    return None


async def heard(text: str, st: State, plan: Optional[Plan]) -> Optional[dict]:
    """The observation to put down: {"what", "item"?, "name"?, "lat"?, "lng"?}. None: nothing that counts."""
    if plan is None or not plan.items or len(text) > 400:
        return None
    what, by, sentence = says(text)
    if what is None and reader.ready() and "?" not in text and not _NOT_SO.search(text):
        r = await reader.read(text)
        what = next((w for w in ("missed", "arrived") if r and r.said.get(w, 0) >= HEARD), None)
        sentence = text
    if what is None:
        return None
    if what == "over":
        return {"what": "over"}
    if what == "arrived" and (it := _named(plan, st, sentence)) is not None:
        p = it.place
        return {"what": "here", "item": it.id, "name": p.name, **({"lat": p.lat, "lng": p.lng} if p.lat is not None and p.lng is not None else {})}
    leg = _leg(plan, st, by)
    if leg is None or what == "arrived" and has_time(leg.start) and at(leg.start) > st.at:
        return None                              # nobody arrives with a train that has not left
    return {"what": what, "item": leg.id}
