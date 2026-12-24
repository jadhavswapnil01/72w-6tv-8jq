"""A quick first look at a message (design section 8): what is asked, how long the answer should be, what to look up
before writing it, and which models write it.

Rules decide what is certain: an emergency, a greeting, a photo, "shorter". A small model on our own server reads the rest:
the Reader taught for Saarthi (small/reader.py), which also understands a message that leans on the one before; where it is
not installed, the older one (small/heads.py), which does not. When neither is sure, a free Google model fills in the form.
When that does not answer either, the message gets a normal answer from the smart lane.
"""
from __future__ import annotations

import logging
import re
from dataclasses import replace
from typing import Literal, Optional

from pydantic import BaseModel, Field

from .. import near
from ..common import cache
from ..geo import towns
from ..llm import LLMError
from ..llm import quota
from ..llm.run import run_json
from ..llm.tasks import FLASH, TASKS
from ..small import heads, reader
from .thread import Reply

logger = logging.getLogger(__name__)

DEPTHS = ("line", "short", "normal", "detailed", "plan")
Depth = Literal["line", "short", "normal", "detailed", "plan"]
Lane = Literal["quick", "smart", "best"]
Need = Literal["guide", "near", "trip", "weather", "news", "safety"]

# Someone in danger or hurt now. "Help me plan a day", "emergency contacts" and "the attack on Hampi" are not that.
EMERGENCY = re.compile(
    r"\b(?:help me|please help|madad(?: karo| kijiye| chahiye)?)\b(?=\s*(?:$|[!.,]|now\b|quick|fast\b|someone|somebody|i'?m\b|i am\b|he\b|they\b))|"
    r"^\W*(?:help|sos)\W*$|\b(?:save me|bachao|kidnapp?(?:ed|ing)|mugged|molest\w*|can'?t breathe|heart attack|unconscious|bleeding|"
    r"being followed|stalking me|(?:is|are|'s) following (?:me|us)|got robbed|(?:was|were|been|just) robbed|robbed (?:me|us)|"
    r"harass(?:ed|ing)|assault(?:ed)?|(?:being|been|was|were|got|under) attack(?:ed)?|attack(?:ed|ing) (?:me|us|him|her|my))\b|"
    r"\bemergency\b(?!\s+(?:contacts?|numbers?|profile|exits?|fund|kit|card|list|info))|\baccident\b(?![- ]prone)|"
    r"\b(?:driver|cab|auto|taxi|man|men|guys?|he|she|they)\b.{0,70}\b(?:won'?t|will not|not|doesn'?t|refus\w+ to) "
    r"(?:stop(?! \w+ing)|let (?:me|us) (?:out|go|leave))\b|बचाओ|मदद करो", re.I)

# A message that is only a greeting, thanks or small talk: answered without tools or cards.
SMALL_TALK = re.compile(
    r"^\s*(?:(?:hi+|hello+|hey+|heya|hiya|yo|namaste|namaskar(?:am)?|vanakkam|sat sri akal|salaam|"
    r"good (?:morning|afternoon|evening|night)|gm|gn|thanks?(?: a lot| so much)?|thank you(?: so much)?|thx|ty|"
    r"ok(?:ay)?|okk+|cool|nice|great|awesome|got it|sure|fine|bye|see you|take care|"
    r"(?:that|this|it) (?:was|is) (?:great|nice|good|helpful|perfect)|"
    r"how are you|how r u|what'?s up|sup|who are you|what can you do|what do you do)"
    r"(?:[\s,!.?]+(?:saarthi|bro|dear|there|ji))?[\s,!.?]*)+$", re.I)

_BRIEF = re.compile(r"\b(in short|briefly|short answer|one line|in a word|quickly|tl;?dr)\b", re.I)
_FULL = re.compile(r"\b(in detail|detailed|explain|step by step|everything about|in depth|elaborate|vistar se)\b", re.I)
_PLAN = re.compile(r"\b(plan (?:my|our|the|a|for)|itinerary|\d+[ -]days? (?:in|at|trip|plan)|schedule for)\b", re.I)


class Form(BaseModel):
    """What the small model fills in."""
    intent: Literal["fact", "idea", "near", "way", "plan", "trip", "app", "do", "safety", "trouble", "chat", "other"] = Field(
        "fact", description="fact: a question about a place, rule, price, word or story; idea: what to see, eat or do; near: "
        "the closest shop, service or place of a kind; way: how to get somewhere, how far, what a ride costs; plan: arrange "
        "a day or days; trip: their own journeys, tickets, stays or changing them; app: where or how in this app; do: set a "
        "reminder, call, share, book; safety: is it safe, which area; trouble: something went wrong (missed, cancelled, lost, "
        "cheated, ill, hurt, stuck); chat: greeting or small talk; other: not about travel")
    depth: Depth = Field("normal", description="how much answer they need. line: one fact, a yes or no, a name, a time, the "
                         "closest shop, a thing done in the app. short: a tip, a quick judgement, what to do right now. "
                         "normal: a few options or reasons. detailed: explain, compare, tell a story, or advice where rules, "
                         "money, health or permits matter. plan: steps over hours or days, also after a journey went wrong")
    needs: list[Need] = Field(default_factory=list, description="what must be looked up to answer well. guide: places, "
                              "timings, prices, food, customs of a town; near: places of one kind close to them; trip: their "
                              "own plan; weather; news: closures, strikes, today's events, or prices that change (never "
                              "whether a train is late or a ticket confirmed, nor railway rules: that is known or cannot be "
                              "looked up); safety: risk zones around them")
    query: str = Field("", description="for guide and news: what to look up, in English, a few words, with names instead of "
                       "'there' or 'that place'")
    town: str = Field("", description="the town it is about, only if they named one or it is clear from the chat")
    kind: str = Field("", description="for near: what they look for, one or two words in English, e.g. medical shop, ATM, "
                      "vegetarian food, toilets, EV charging")
    around: str = Field("", description="for near: the landmark, street or station it should be close to, only when they named "
                        "one; empty when it should be close to them")
    hard: bool = Field(False, description="true when several facts must be weighed, or a wrong answer would cost them money, "
                       "a train or their safety")
    means: str = Field("", description="only when the message makes no sense without what was said before (ok, yes, the second one, and "
                       "tomorrow?): what they ask for, as one full request in English with the names it stands for; else empty")


class Look(Form):
    """How to answer one message: the form, and what code decides from it."""
    lane: Lane = "smart"
    own: bool = False                        # read by our own small model, not by Google's
    emergency: bool = False
    talk: bool = False                       # only a greeting or thanks: no tools, no cards
    known: bool = True                       # False: nothing read it for sure, so nothing is ruled out


ASK = """A traveller in India writes to Saarthi, their travel companion. Fill in the form: what kind of answer do they
need? Do not answer them.

{moment}
{before}Their message: {message}{answers}"""
# A yes, a no or a word to a question asks for something only together with what it answers.
ANSWERS = {
    "yes": """
It says yes to what Saarthi offered last: "{offer}"
Fill in the form for what Saarthi has to do now because of that yes, as if they had asked for it in full, and put that into means. If nothing \
is to be done or found, it is chat.""",
    "answer": """
It answers what Saarthi asked last: "{offer}"
Fill in the form for what they want now that this is known, and put that into means.""",
}


def small_talk(message: str) -> bool:
    return bool(SMALL_TALK.match(message or "")) and len(message) <= 80


def lane_of(look: Look) -> Lane:
    if look.depth == "plan" or (look.hard and look.depth != "line" and look.intent in ("trip", "trouble", "plan")):
        return "best"
    if look.emergency or look.talk:
        return "quick"
    if look.intent == "other" or not look.hard and (
            look.depth == "line" or (look.depth == "short" and look.intent in ("near", "app", "do", "chat"))):
        return "quick"
    return "smart"


def rules(message: str, image: bool = False) -> Optional[Look]:
    """What needs no model to know."""
    if EMERGENCY.search(message or ""):
        return Look(**URGENT)
    if image:
        return Look(intent="fact", depth="normal", lane="smart")
    if small_talk(message):
        return Look(intent="chat", depth="line", talk=True, lane="quick")
    return None


URGENT = dict(intent="trouble", depth="short", emergency=True, lane="quick")
# From here on the Reader's word is enough to answer as in an emergency. The words above know English and some Hindi; it
# knows "someone is following me" in every language of the app.
DANGER = 0.95


async def danger(message: str) -> Optional[Look]:
    """An emergency that no word of the list gives away, read by our own Reader before anything else is done."""
    r = await reader.read(" ".join((message or "").split())[:240])
    if r is None or r.flags.get("danger", 0) < DANGER:
        return None
    logger.info("chat: the reader sees danger %.2f", r.flags["danger"])
    return Look(**URGENT, own=True)


def said_length(message: str, look: Look) -> Look:
    """The length they asked for in words beats the model's idea of it."""
    if _BRIEF.search(message):
        look.depth = "short" if look.depth == "plan" else "line"
    elif _FULL.search(message) and look.depth in ("line", "short", "normal"):
        look.depth = "detailed"
    elif _PLAN.search(message) and look.intent in ("plan", "idea", "trip") and look.depth != "plan":
        look.intent, look.depth = "plan", "plan"
    return look


SURE = 0.8                 # our own reading counts from here on: right 99 times in 100 on messages it had not seen
# Words that point back to what was said before; whoever reads the message needs that too.
_POINTS_BACK = re.compile(
    r"^\W*(?:and|or|but|also|then|so|yes|yeah|no|nope|ok|okay|what about|how about|aur|ya|phir|haan|nahi|और|फिर|हाँ|नहीं)\b|"
    r"\b(?:it|its|that|there|those|them|these|they|he|she|him|her|one|ones|same|another|other|others|else|instead|both|either|"
    r"first|second|third|last one|wo|woh|wahi|usme|uska|uske|iska|iske|dusra|dusri|वह|वो|वही|उसका|उसके|इसका|दूसरा|दूसरी)\b", re.I)
_IN_A_TOWN = re.compile(r"\b(?:in|around|near|to|from)\s+(?!the\b|my\b)([A-Z][\w'-]+)")


def _exchange(before: Optional[list[tuple[str, str]]]) -> Optional[tuple[str, str]]:
    """Their last question and the answer to it."""
    answer = ""
    for who, text in reversed(before or []):
        text = " ".join(text.split())
        if who == "user" and answer:
            return text, answer
        answer = answer or (text if who != "user" else "")
    return None


async def _kind(text: str, read: tuple[str, float]) -> str:
    """What they look for close by: the words say it, or the Reader knows it, or the older model does. "" when it is
    something else ("a place to print my ticket"), which then is searched by its words."""
    kind, left = near.kind_of(text)
    if kind and not left:
        return kind
    if read[1] >= SURE:
        return read[0] if read[0] in near.KINDS else ""
    return (await near.kind_in_any_language(text))[0] or ""


# What makes a named place the one to look around: "near the fort", "किले के पास", "fort ke samne".
_CLOSE_TO = re.compile(r"\b(?:near(?:est to)?|around|close to|next to|beside|opposite|behind|outside|at|by|from)\s+(?:the\s+)?\W*$", re.I)
_CLOSE_BY = re.compile(r"^\W*(?:(?:ke|ka|ki|se)\s+(?:\w+\s+)?(?:paas|pass|samne|saamne|nazdeek|kareeb|karib|bagal|bahar)\b|"
                       r"(?:के|का|की|से)\s+(?:पास|आसपास|आस-पास|सामने|नज़दीक|नजदीक|करीब|क़रीब|बगल|बाहर)|च्या\s*(?:जवळ|समोर|आसपास)|जवळ)", re.I)


async def _intents(text: str) -> tuple[dict[str, float], list[tuple[str, float]]]:
    """What the deciding part on the meaning model thinks is asked, and its headings with their chances."""
    chances = await heads.read("first_look", text) or []
    intents: dict[str, float] = {}
    for heading, p in chances:
        intent = heading.split()[0]
        intents[intent] = intents.get(intent, 0) + p
    return intents, chances


def _together(one: dict[str, float], other: dict[str, float], known: bool) -> dict[str, float]:
    """The mean of both readings, for a message the Reader alone is not sure of: they err on different ones, and sure together they
    were right on every one of 230 test messages. [known]: what was said before is known, so nothing stands alone."""
    if known and "follow" in other:
        rest = 1 - other["follow"]
        other = {k: p / rest for k, p in other.items() if k != "follow"} if rest > 0.01 else {}
    return {k: (one.get(k, 0) + other.get(k, 0)) / 2 for k in {*one, *other}} if other else dict(one)


async def _by_reader(text: str, before: Optional[list[tuple[str, str]]]) -> tuple[Optional[Look], bool]:
    said = _exchange(before)
    r = await reader.read(text, said)
    if r is None:
        return None, False
    if r.flags.get("danger", 0) >= DANGER:           # with what was said before in view: "he is still behind us"
        return Look(**URGENT, own=True), True
    if r.asked()[1] < SURE:                          # else its word counts: sure of 78 of 100 test messages, right on each of them
        other, _ = await _intents(text)
        r = replace(r, asks=_together(r.asks, other, bool(said)))
    sure, leans = r.asked()[1] >= SURE, r.flags.get("leans", 0) >= 0.5
    if r.asks.pop("follow", 0) >= 0.5 or (leans and not said):
        sure = False                                 # it points to something that is not here
    intent, p = r.asked()
    town = towns.about(text)
    if town is None and r.marks.get("town"):
        sure = False                                 # a town we do not know the name of: it decides what is looked up
    elif town is None and leans and said:
        town = towns.about(said[0]) or towns.about(said[1])
    needs = sorted(r.sure(r.needs), key=lambda n: -r.needs[n])
    out = Look(intent=intent, depth=r.length, needs=needs, hard=r.flags.get("hard", 0) >= 0.5, own=True,
               query=f"{said[0][:120]} {text}" if leans and said else text, town=town.name if town else "")
    if "near" in needs or intent == "near":
        out.kind = await _kind(text, r.kind)
        for place in r.marks.get("place", []):
            head, _, tail = text.partition(place)
            if _CLOSE_TO.search(head) or _CLOSE_BY.search(tail):
                out.around = place
            elif near.kind_of(place)[1]:             # a name, and not clear whether to look for it or around it
                sure = False
    logger.info("chat: the reader's look %s %.2f%s", intent, p, ", leaning" if leans else "")
    return out, sure


async def _by_heads(text: str, before: Optional[list[tuple[str, str]]]) -> tuple[Optional[Look], bool]:
    sure = not (before and _POINTS_BACK.search(text))
    town = towns.about(text)
    if town is None and (m := _IN_A_TOWN.search(text)) and near.kind_of(m.group(1))[0] is None:
        sure = False
    intents, chances = await _intents(text)
    if not chances:
        return None, False
    if max(intents, key=intents.get) == "follow":
        sure = False
    intents.pop("follow", None)
    intent, p = max(intents.items(), key=lambda v: v[1])
    _, depth, needs, *hard = next(h for h, _ in chances if h.split()[0] == intent).split()
    out = Look(intent=intent, depth=depth, needs=[n for n in needs.split(",") if n != "-"], hard=bool(hard), query=text,
               town=town.name if town else "", own=True)
    if "near" in out.needs:
        out.kind = (await near.kind_in_any_language(text))[0] or ""
    logger.info("chat: own look %s %.2f", intent, p)
    return out, sure and p >= SURE


async def _own(message: str, before: Optional[list[tuple[str, str]]]) -> tuple[Optional[Look], bool]:
    """(what our own small models make of the message, whether that is sure enough to go by)."""
    text = " ".join((message or "").split())
    if not 3 <= len(text) <= 240:
        return None, False
    out, sure = await (_by_reader if reader.ready() else _by_heads)(text, before)
    if out is None or out.emergency:
        return out, out is not None
    if "near" in out.needs and not out.kind:
        if out.intent == "near":
            sure = False
        else:
            out.needs.remove("near")
    return out, sure and text.count("?") <= 1


async def own_look(message: str, before: Optional[list[tuple[str, str]]] = None) -> Optional[Look]:
    """The first look by our own small models, or None when they are not sure. [before]: the last (who, text) pairs."""
    out, sure = await _own(message, before)
    return out if sure else None


# "Is he still following you?" "Yes."
_DANGER_ASKED = re.compile(r"\b(?:following|chasing|threatening|attacking|hurting|stalking) (?:you|both of you)\b[^.!]*\?|"
                           r"\bare you (?:hurt|injured|bleeding|in danger|being followed|trapped)\b|\bis (?:this|it) an emergency\b", re.I)


def _ends(text: str, head: int = 120, tail: int = 220) -> str:
    """The beginning and the end of what was said: what an answer offers or asks stands at its end."""
    text = " ".join(text.split())
    return text if len(text) <= head + tail else f"{text[:head]} … {text[-tail:]}"


async def look(message: str, *, moment: str = "", before: Optional[list[tuple[str, str]]] = None, reply: Optional[Reply] = None) -> Look:
    """[moment]: now, where they are and what is on or next, as lines. [before]: the last (who, text) pairs. [reply]: the message only
    answers what Saarthi offered or asked: it is read together with that."""
    if reply is not None and reply.kind == "no":
        return Look(intent="chat", depth="line", talk=True, lane="quick")
    sure = rules(message) if reply is None else None
    if sure is not None:
        return sure
    if reply is not None and _DANGER_ASKED.search(reply.offer):
        return Look(**URGENT)
    own, clear = await _own(message, before)
    if reply is not None and not (clear and own.emergency):
        own, clear = None, False
    if clear and own.emergency:
        return own
    if clear:
        own = said_length(message, own)
        own.lane = lane_of(own)
        return own
    lines = "".join(f"{'They' if who == 'user' else 'Saarthi'} said before: {_ends(t)}\n" for who, t in (before or [])[-4:])
    answers = ANSWERS[reply.kind].format(offer=reply.offer) if reply else ""
    try:
        res = await run_json("chat_look", ASK.format(moment=moment.strip(), before=lines, message=message.strip()[:900], answers=answers),
                             Form, use_cache=False, deadline_s=8)
        out = Look(**res.data.model_dump())
    except LLMError as exc:
        logger.info("chat: no first look (%s)", str(exc)[:160])
        if reply is not None:                            # what was offered, read as if they had asked for it
            own, clear = await _own(reply.offer, before)
        out = Look(known=False) if own is None else own.model_copy(update={"known": clear and reply is not None, "own": False})
    if reply is not None and EMERGENCY.search(out.means):
        return Look(**URGENT)
    out = said_length(message, out)
    out.lane = lane_of(out)
    return out


def adjust(look: Look, *, moving: bool = False, danger: bool = False, length: float = 0.0) -> Look:
    """The length for this moment and this person. [length]: -1 (likes it short) to 1 (likes it long)."""
    if look.emergency or look.talk:
        return look
    i = DEPTHS.index(look.depth)
    if look.depth != "plan":                              # a plan is as long as the plan is
        i = min(3, max(0, i + (1 if length >= 0.5 else -1 if length <= -0.5 else 0)))
        if danger or (moving and i == 2):
            i = min(i, 1)
    return look.model_copy(update={"depth": DEPTHS[i]})


def step(depth: str, want: str) -> str:
    """One step shorter or longer ("Shorter" and "More" under an answer)."""
    i = DEPTHS.index(depth) if depth in DEPTHS else 2
    return DEPTHS[max(0, i - 1)] if want == "shorter" else DEPTHS[min(3, i + 1)]


FLASH_TURNS = 40           # answers a day one traveller may have from the scarce models


async def models_for(user_id: str, task: str) -> Optional[list[str]]:
    """None: the lane's own models. The rest of a very busy day goes without the scarce ones, so others have them too."""
    chain = TASKS[task].models
    if not set(chain) & set(FLASH):
        return None
    n = await cache.incr_window(f"intel:chat:flash:{user_id}:{quota.pacific_day()}", 26 * 3600)
    return [m for m in chain if m not in FLASH] if n and n > FLASH_TURNS else None
