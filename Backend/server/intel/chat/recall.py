"""What was said earlier in a chat that has grown long, found again by its meaning.

The model reads the last messages word for word and a short summary of the rest (agent.py). This brings back the few exchanges out of that
rest which bear on the message: a question is filed together with its answer (chat_marks), by the same model and in the same words as the
phone files them while it is offline (chat_memory.dart). Measured with a chat of 40 exchanges and 42 questions that look back: by meaning
alone the right exchange came first for 35, with a small share for the words both have in common for 39, and always among the first three;
by words alone 35 and 37 (design, section 31.2). More of the old chat than that makes answers worse, not better."""
from __future__ import annotations

import asyncio
import logging
import math
import re
from dataclasses import dataclass
from typing import Iterable, Optional

from sqlalchemy import select, text
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..models import ChatMark, ChatTurn
from ..small import meaning

logger = logging.getLogger(__name__)
FROM = 0.70                    # below, nothing was said about it: 15 of 30 new questions came over it, none over 0.77
ELSEWHERE = 0.75               # out of another chat only what surely fits, and only when they ask for it
SHARE = 0.1
MOST = 3                       # exchanges brought back
_ROWS = 800                    # the newest messages that are looked through
_FILED = 700                   # letters of an answer that are filed: more of a long one blurs what it is about

_STOP = set("""a an the and or but if then than to of in on at for from by with about into over after before is are was were be been being am do
does did have has had i you he she it we they me my your our their this that these those there here what which who whom whose when where why
how can could would should will shall may might must not no yes ok okay please tell told say said show give gave get go going want need like
just also so very much many more some any all one near us them its let lets again earlier mentioned talked suggest suggested saarthi hi hello
hey thanks thank kya ka ki ke tha thi the hai ko se mein kitna kitne kitni kab aapne tumne maine mera mere meri bataya batayi bola kaha wala wale
wali aur hi क्या का की के है था थी को से में आपने मैंने बताया मेरा मेरी और आहे""".split())
_WORD = re.compile(r"[^\W_]+(?:[\u0900-\u0dff]+[^\W_]*)*")
_MARKS = re.compile(r"\*\*|__|`|^\s*(?:[-*•+]|\d+[.)]|#+|>)\s+", re.M)
_CAPTION = re.compile(r"^\s*_[^_\n]+_\s*$", re.M)
_LINK = re.compile(r"\[([^\]]+)\]\([^)]+\)")

# They ask for something out of a chat itself (follow_up.dart keeps the same list for the phone).
_BACK = re.compile(
    r"\b(?:did|have|had) (?:you|i|we)\b.{0,40}\b(?:say|said|tell|told|suggest\w*|recommend\w*|mention\w*|talk\w*|discuss\w*|decided?|plan(?:ned)?|"
    r"agreed?|choose|chose|pick(?:ed)?|ask(?:ed)?|give|gave)\b|"
    r"\byou (?:just |had |have |already )?(?:said|told|suggested|recommended|mentioned|gave|wrote|listed|advised|explained)\b|"
    r"\b(?:i|we) (?:just |had |have |already )?(?:told you|mentioned|asked (?:you|about)|talked|discussed|decided|agreed|spoke)\b|"
    r"\b(?:earlier|before|last|other|previous) (?:in (?:this|the|our) )?(?:chat|conversation)\b|\byou remember\b|\bremind me what\b|"
    r"\b(?:bata(?:ya|yi|ye)|bola|boli|kaha|suggest kiya|recommend kiya) (?:tha|thi|the)\b|\b(?:pehle|pahle) (?:bata|kaha|bola)\w*|"
    r"(?:बताय[ाी]|बताए|बताई|कहा|बोला) (?:था|थी|थे)|सांगितल\S* (?:होत|हो)", re.I)


@dataclass(frozen=True)
class Said:
    id: int                    # of the answer
    asked: str
    answered: str
    close: Optional[float] = None      # to the question, by meaning; None while it is not filed
    phone: bool = False                # the phone answered by itself, without internet


def plain(answer: str, between: str = " ") -> str:
    """An answer without its marks and captions; [between]: what stands where a line ended."""
    lines = _MARKS.sub("", _LINK.sub(r"\1", _CAPTION.sub("", answer or ""))).splitlines()
    return between.join(x for line in lines if (x := " ".join(line.split())))


def filed(asked: str, answered: str) -> str:
    asked = " ".join((asked or "").split())
    if len(asked) > 600:            # of a page they pasted its beginning and its end say what it is about
        asked = f"{asked[:400]} {asked[-200:]}"
    return f"{asked} {plain(answered)[:_FILED]}"


def looks_back(message: str) -> bool:
    return bool(_BACK.search(message or ""))


def _words(t: str) -> set[str]:
    """Beginnings of words: "tickets" and "ticket"."""
    return {w[:5] for w in _WORD.findall((t or "").lower()) if len(w) > 1 and w not in _STOP}


def best(message: str, said: list[Said], least: float = FROM, most: int = MOST) -> list[Said]:
    """Those of [said] (oldest first) that bear on [message], the best first."""
    asked, docs = _words(message), [_words(filed(x.asked, x.answered)) for x in said]
    weigh = {w: math.log(1 + len(docs) / (sum(w in d for d in docs) + 0.5)) for w in asked}
    whole, out = sum(weigh.values()), []
    for i, (x, d) in enumerate(zip(said, docs)):
        share = sum(weigh[w] for w in asked & d) / whole if whole else 0.0
        score = x.close + SHARE * share if x.close is not None else 0.64 + 0.2 * share if share >= 0.45 else 0.0
        out.append((score + 0.01 * i / len(said), i))         # of two that fit alike the later one: what was changed counts
    return [said[i] for score, i in sorted(out, reverse=True) if score >= least][:most]


async def of(s: AsyncSession, user_id: str, conv: str, message: str, before_id: int) -> list[Said]:
    """Exchanges of this chat older than message [before_id] that bear on [message]."""
    return best(message, await _said(s, message, "c.conversation_id = :c AND c.id < :b", {"u": user_id, "c": conv, "b": before_id}))


async def elsewhere(s: AsyncSession, user_id: str, conv: str, message: str) -> list[Said]:
    """The same out of their other chats, for a message that asks for it."""
    return best(message, await _said(s, message, "c.conversation_id <> :c", {"u": user_id, "c": conv}), ELSEWHERE, 2) if looks_back(message) else []


async def _said(s: AsyncSession, message: str, which: str, given: dict) -> list[Said]:
    if not _words(message):
        return []
    numbers = await meaning.of(message, "ask")
    try:
        async with s.begin_nested():
            rows = (await s.execute(text(
                "SELECT c.id, c.conversation_id, c.role, c.text, c.model, "
                + ("1 - (m.embedding <=> CAST(:q AS vector))" if numbers else "NULL") +
                f" FROM chat_turns c LEFT JOIN chat_marks m ON m.turn_id = c.id WHERE c.user_id = :u AND {which} "
                "AND c.role IN ('user', 'assistant') ORDER BY c.id DESC LIMIT :n"),
                {**given, "n": _ROWS, **({"q": str(numbers)} if numbers else {})})).all()
    except Exception as exc:  # noqa: BLE001 - a bonus, never a failure
        logger.info("chat: nothing recalled: %s", str(exc)[:200])
        return []
    return _pairs(reversed(rows))


def _pairs(rows: Iterable) -> list[Said]:
    out, open_ = [], {}
    for id_, conv, role, body, model, close in rows:
        if role == "user":
            open_[conv] = body
        elif (asked := open_.pop(conv, None)) and (body or "").strip():
            out.append(Said(id_, asked, body, close, model == PHONE))
    return out


PHONE = "phone"                # ChatTurn.model of what the phone answered by itself


async def file(user_id: str, conv: str) -> None:
    """Files the answers of a chat that are not filed yet (in the background)."""
    from .. import db as intel_db
    if not meaning.ready():
        return
    try:
        async with intel_db.session() as s:
            rows = (await s.execute(select(ChatTurn.id, ChatTurn.conversation_id, ChatTurn.role, ChatTurn.text, ChatTurn.model, ChatMark.turn_id)
                                    .outerjoin(ChatMark, ChatMark.turn_id == ChatTurn.id)
                                    .where(ChatTurn.conversation_id == conv, ChatTurn.user_id == user_id, ChatTurn.role.in_(("user", "assistant")))
                                    .order_by(ChatTurn.id.desc()).limit(160))).all()
        for x in [x for x in _pairs(reversed(rows)) if x.close is None]:
            numbers = (await asyncio.to_thread(meaning.numbers, [filed(x.asked, x.answered)], "passage"))[0].tolist()
            async with intel_db.session() as s:
                await s.execute(insert(ChatMark).values(turn_id=x.id, embedding=numbers).on_conflict_do_nothing())
                await s.commit()
    except Exception as exc:  # noqa: BLE001 - words find it until the next time
        logger.info("chat: not filed: %s", str(exc)[:200])


def told(found: list[Said], clip) -> list[str]:
    """For the model that answers: the best one in full, the others shorter."""
    return [f'They asked: "{clip(x.asked, 200)}" You said{" (their phone, without internet)" if x.phone else ""}: "{clip(plain(x.answered, " / "), 800 if i == 0 else 350)}"'
            for i, x in enumerate(found)]
