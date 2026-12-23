"""A quick first look at a message (design section 8): what is asked, how long the answer should be, what to look up
before writing it, and which models write it.

Rules decide what is certain: an emergency, a greeting, a photo, "shorter". The small model on our own server reads the
rest in about a tenth of a second (small/heads.py). When it is not sure, or the message leans on what was said before, a
free Google model fills in the form. When that does not answer either, the message gets a normal answer from the smart lane.
"""
from __future__ import annotations

import logging
import re
from typing import Literal, Optional

from pydantic import BaseModel, Field

from .. import near
from ..common import cache
from ..geo import towns
from ..llm import LLMError
from ..llm import quota
from ..llm.run import run_json
from ..llm.tasks import FLASH, TASKS
from ..small import heads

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
    hard: bool = Field(False, description="true when several facts must be weighed, or a wrong answer would cost them money, "
                       "a train or their safety")


class Look(Form):
    """How to answer one message: the form, and what code decides from it."""
    lane: Lane = "smart"
    own: bool = False                        # read by our own small model, not by Google's
    emergency: bool = False
    talk: bool = False                       # only a greeting or thanks: no tools, no cards
    known: bool = True                       # False: nothing read the message, so nothing is ruled out


ASK = """A traveller in India writes to Saarthi, their travel companion. Fill in the form: what kind of answer do they
need? Do not answer them.

{moment}
{before}Their message: {message}"""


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
        return Look(intent="trouble", depth="short", emergency=True, lane="quick")
    if image:
        return Look(intent="fact", depth="normal", lane="smart")
    if small_talk(message):
        return Look(intent="chat", depth="line", talk=True, lane="quick")
    return None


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


async def own_look(message: str, talked: bool = False) -> Optional[Look]:
    """The first look by our own small model, or None when it is not sure. [talked]: something was said before."""
    text = " ".join((message or "").split())
    if not 3 <= len(text) <= 240 or text.count("?") > 1 or (talked and _POINTS_BACK.search(text)):
        return None
    town = towns.about(text)
    if town is None and (m := _IN_A_TOWN.search(text)) and near.kind_of(m.group(1))[0] is None:
        return None                                  # a town we do not know the name of: it decides what is looked up
    chances = await heads.read("first_look", text)
    if not chances:
        return None
    intents: dict[str, float] = {}
    for heading, p in chances:
        intent = heading.split()[0]
        intents[intent] = intents.get(intent, 0) + p
    intent, p = max(intents.items(), key=lambda v: v[1])
    if p < SURE or intent == "follow":
        return None
    _, depth, needs, *hard = next(h for h, _ in chances if h.split()[0] == intent).split()
    out = Look(intent=intent, depth=depth, needs=[n for n in needs.split(",") if n != "-"], hard=bool(hard), query=text,
               town=town.name if town else "", own=True)
    if "near" in out.needs:
        out.kind = (await near.kind_in_any_language(text))[0] or ""
        if not out.kind and intent == "near":
            return None
        if not out.kind:
            out.needs.remove("near")
    logger.info("chat: own look %s %.2f", intent, p)
    return out


async def look(message: str, *, moment: str = "", before: Optional[list[tuple[str, str]]] = None) -> Look:
    """[moment]: now, where they are and what is on or next, as lines. [before]: the last (who, text) pairs."""
    sure = rules(message)
    if sure is not None:
        return sure
    own = await own_look(message, talked=bool(before))
    if own is not None:
        own = said_length(message, own)
        own.lane = lane_of(own)
        return own
    lines = "".join(f"{'They' if who == 'user' else 'Saarthi'} said before: {' '.join(t.split())[:220]}\n"
                    for who, t in (before or [])[-3:])
    try:
        res = await run_json("chat_look", ASK.format(moment=moment.strip(), before=lines, message=message.strip()[:900]),
                             Form, use_cache=False, deadline_s=8)
        out = Look(**res.data.model_dump())
    except LLMError as exc:
        logger.info("chat: no first look (%s)", str(exc)[:160])
        out = Look(known=False)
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
