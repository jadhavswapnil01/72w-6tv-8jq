"""A day planned in the chat (plans/draft.py works it out): which town and day they mean, whether they change the plan on their
screen, and what the model hears of it. The card is Saarthi's own work, the model writes the few sentences above it.

Most requests can be read by rules, so the plan is ready before the model writes its first word ([asked]). What needs a head
("swap the fort and the museum") is left to the model, which knows the plan on their screen ([on_screen]) and calls the tool."""
from __future__ import annotations

import logging
import re
from dataclasses import dataclass, field, replace
from datetime import date as Date
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace
from typing import Any, Iterable, Optional

from sqlalchemy import select

from ..cities import km, norm
from ..geo import names, towns
from ..kb import pictures
from ..me.taste import Taste
from ..me.taste import pace_of as learned_pace
from ..models import City
from ..plans import draft
from ..plans.day import Stop
from ..plans.when import MOST_DAYS, When, pace_of, time_of_one, when_of
from ..plans.when import wishes as wishes_of
from ..trips.plan import Item, Plan, Spot, has_time, moment, town_at
from ..trips.towns import day_towns
from . import blocks, whereabouts

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))

_DAY = re.compile(r"\b(?:plan(?:s|ned|ning)?|itinerar\w*|schedule|days?|mornings?|afternoon|evening|tonight|today|tomorrow|weekend|hours?|yojana|din)\b|"
                  r"योजना|प्लान|प्लॅन|दिन|दिवस", re.I)
# Not a day in one town: a journey through several, or something that went wrong.
_WIDER = re.compile(r"\b(?:road ?trip|day ?trips?|get ?aways?|trip (?:to|from)|from (?!\d|morning|noon|evening|now\b|here\b)\w+ (?:to|till)|routes?|circuit|backpack\w*|honeymoon|cities|budget|weeks?|"
                    r"months?|outside|near(?! (?:me|by|us|here)\b) \w+|around(?! (?:me|here|us|noon|\d))\s\w+)\b", re.I)
_LOST = re.compile(r"\b(?:cancel\w*|missed|delay\w*|stolen|lost|refund|stranded|stuck|must be there)\b|रद्द|छूट गई|चुकली", re.I)
# One entry of their trip, or a look at it.
_ONE_THING = re.compile(r"^\W*(?:please |pls |can you |could you )?(?:add|put|remove|delete|cancel|book|remind|set|mark|note|save)\b(?!.*\b(?:plan|itinerary|day)\b)", re.I)
_READS = re.compile(r"\b(?:what(?:'?s| is| are)?|how is|show|check|review|is|are|tell)\s+(?:me |us )?(?:my|our)\s+(?:\w+ )?(?:plans?|schedule|itinerary|trip)\b|"
                    r"\bwhat(?:'?s| is) (?:planned|next)\b", re.I)
_MEAL = re.compile(r"\b(?:dinner|lunch|breakfast|brunch|restaurants?|cafes?|hotels?|movies?|party|drinks)\b", re.I)
# All of their trip, town by town: "Plan my trip to A (20 to 22 Dec) and B, day by day".
_WHOLE = re.compile(r"\bplan\w*\b.{0,24}\b(?:my|our|the|whole|entire|full|complete) (?:whole |entire |full |complete )?(?:trip|journey|itinerary|holidays?|vacation)\b|"
                    r"\b(?:whole|entire|full|complete) (?:trip|journey|itinerary)\b.{0,24}\bplan|\bday[ -](?:by|wise)[ -]?(?:day)?\b.{0,30}\b(?:trip|itinerary)\b", re.I)
TRIP_DAYS = 10                                          # so many days one card holds
_HALF_DAY = re.compile(r"\b(?:days?|morning|afternoon|evening|weekend|hours?|itinerar\w*)\b", re.I)

_FRESH = re.compile(r"\bplan (?:a|an|my|the|our|\d|today|tomorrow|this|something|for)\b|\bplan (?:mon|tues|wednes|thurs|fri|satur|sun)day\b", re.I)
# Naming a day and nothing else, said to a plan: "No, on Sunday" moves it, "What about Sunday?" asks for one more.
_AS_WELL = re.compile(r"\b(?:too|also|as well|both|bhi|suddh?a)\b|\b(?:what|how) about\b|^\W*(?:and|aur|ani)\b|\b(?:one|something) for\b|भी|सुद्धा|पण", re.I)
_JUST = re.compile(r"\b(?:no|nope|not|yes|ok(?:ay)?|sorry|actually|rather|instead|better|fine|leave|keep|save|push|postpone|shift|move|as well|too|well|maybe|rest|"
                   r"same|hmm+|nahi|nako|haan|chalo|bhi|suddh?a)\b", re.I)
_NOT_THEN = re.compile(r"\b(?:not|instead of|rather than)\s+(?:on |for )?(?:today|tomorrow|(?:this |next )?(?:mon|tues|wednes|thurs|fri|satur|sun)day|the \d+(?:st|nd|rd|th))\b", re.I)
_TELLS = re.compile(r"\b(?:is|was|are|will be)\b(?! (?:better|fine|good|ok))", re.I)
_NEXT_DAY = re.compile(r"\b(?:another|next|following|second|one more) day\b|\bday (?:2|two)\b|अगला दिन|दूसरा दिन|पुढचा दिवस", re.I)
_CHANGE = re.compile(r"\b(?:make (?:it|this|the day)|slow\w*|relax\w*|eas(?:y|ier)|faster|quicker|fuller|packed|more|fewer|less|short\w*|longer|add|include|remove|drop|"
                     r"skip|without|except|replace|swap|move|instead|change|another|different|others?|earlier|later|start|begin|end|finish|cheaper|aur|kam|hata\w*|"
                     r"jod\w*|badal\w*|dheere)\b|और|कम|धीरे|आराम|जोड़|हटा|बदल|कमी|वगळ", re.I)
_OTHERS = re.compile(r"\b(?:different|other|others|new) (?:places?|ones?|sights?|spots?|things?|plan)\b|\bsomething else\b|\b(?:dusr[ie]|aur|alag) jaga?h?\w*\b|दूसरी जगह", re.I)
_ADD = re.compile(r"\b(?:add|include|squeeze in|one more|jod\w*)\b|जोड़|और एक", re.I)
_KEEP = re.compile(r"\b(?:add|put|save|keep|include|copy)\b(?=.{0,40}\b(?:to|in|into|on) (?:my|the|our) (?:trip|itinerary|plan|calendar)\b)|"
                   r"\btrip (?:me|mein|mai) (?:add|daal|jod|dal)\w*|ट्रिप में (?:जोड़|डाल)|यात्रा में जोड़", re.I)
# A change that only a head can place: which one, before what, in which order.
_NEEDS_HEAD = re.compile(r"\b(?:swap|move|before|order|first|last|lunch|dinner|breakfast|cheaper|longer at|shorter at|time at)\b|\bafter (?!\d)", re.I)
_PLACED = re.compile(r"\b(?:put|do|see|visit|go|have|be)\b.*\b(?:first|last|before|after|at the end|at|in the (?:morning|afternoon|evening))\b", re.I)
_SWAP = re.compile(r"\b(?:swap|switch|exchange|replace)\s+(?:out )?(?P<a>.{3,40}?)\s+(?:and|with|for|by)\s+(?P<b>[^,.;!?]{3,40})", re.I)
_BESIDE = re.compile(r"(?P<a>[^,.;!?]{3,60}?)\s+(?P<how>before|after)\s+(?P<b>[^,.;!?]{3,40})", re.I)
_FIRST = re.compile(r"\b(?P<where>start|begin|end|finish)\s+(?:the day |it )?(?:with|at)\s+(?P<what>[^,.;!?]{3,40})", re.I)
_LAST = re.compile(r"(?P<what>[^,.;!?]{3,60}?)\s+(?:(?:at|to) the (?:very )?)?(?P<where>first|last|end|start|beginning)\b", re.I)
_BACK = re.compile(r"\b(?:bring|put|add|take|want|have)\b(?: [^\W\d_]+){0,4} back\b|\bbring back\b|वापस|परत", re.I)
_MOVE = re.compile(r"\b(?:move|shift|push|put|have|do|make|see|visit|go to|be at)\s+(?P<what>.{3,40}?)\s+(?:to|at|around|by)\s+(?=\d)", re.I)

# How long they want to be somewhere: "2 hours at the museum", "stay at the fort for an hour and a half", "more time in the market",
# and on the day itself "another half an hour here".
_SPAN = (r"(?P<add>another\s+|an extra\s+)?\b(?P<n>\d+(?:[.,]\d+)?|half an|an?|one|two|three|four|five|six|another) ?(?P<plus>more\s+|extra\s+)?"
         r"(?P<u>hours?|hrs?|h|min(?:ute)?s?)\b(?P<half> and a half)?(?P<on>\s+(?:more|longer|extra))?")
_SPENT = re.compile(rf"(?:\b(?:spend|stay|want|have|give me|only|just)\s+)*\b{_SPAN}\s+(?:(?:at|in|for|on|with|inside)\s+(?P<what>[^,.;!?]{{3,40}})|(?P<here>here)\b)", re.I)
_STAYED = re.compile(rf"\b(?:stay|remain|spend|be|keep)\s+(?:at |in |inside )?(?P<what>[^,.;!?]{{3,40}}?)\s+(?:for\s+)?{_SPAN}", re.I)
_LONGER = re.compile(r"\b(?P<how>more|extra|longer|less|shorter)\s+(?:time\s+|stay\s+|visit\s+)?(?:at|in|for|on|to|with|inside)\s+(?P<what>[^,.;!?]{3,40})", re.I)
_MAKE_IT = re.compile(r"\b(?:make|keep|stay|be)\s+(?:at\s+|in\s+)?(?P<what>[^,.;!?]{3,40}?)\s+(?P<how>longer|shorter)\b", re.I)
_WORDS = {"half an": 0.5, "a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "another": 1}
_ONLY_ASKS = re.compile(r"^\s*(?:is|are|how|what|why|when|where|which|who|do(?! (?:it|that|this|the)\b)|does|did|will|would|should)\b", re.I)

# What stands around the name of a place in such a wish.
_AROUND = frozenset("the a an our my we i you visit to put do see go have be move shift make can could please want let lets first then day trip place back bring and so".split())

_CUT = re.compile(r"\b(?:without|except(?: for)?|skip(?:ping)?|leave out|leaving out|remove|drop|instead of|other than|anything but|"
                  r"(?:don'?t|do not) (?:want|like)(?: to (?:see|visit|go to))?|(?:already |just )(?:seen|been to|visited|done|saw|went to|had)|"
                  r"no(?=\s+(?:lunch|dinner|meals?|food stops?)\b))\s+"
                  r"(?:the |a |any |to |going to )?(?P<what>[^,.;!?&]{3,60}?)(?=\s+(?:and|but|because|since|so|please|in|for|on|with|today|tomorrow|this|again|"
                  r"instead|from|at|yesterday|already|plan)\b|\s*[,.;!?&]|\s*$)", re.I)
_AND_ALSO = re.compile(r"(?:\s*,\s*(?:and\s+)?|\s+(?:and|or)\s+|\s*&\s*)(?:the\s+)?([A-Z][\w'’-]*(?:\s+[A-Z][\w'’-]*)*)")
_CUT_AFTER = re.compile(r"(\S+(?:\s\S+)?)\s+(?:ke bina|chh?od ?kar|chh?od ke|sodun|के बिना|छोड़कर|छोड़ कर|सोडून|शिवाय)", re.I)
_RAINS = re.compile(r"\b(?:it(?:'s| is| has| started)?|started|heavy|its)\b.{0,16}\b(?:rain\w*|pour\w*|drizzl\w*)\b|बारिश हो|पाऊस (?:पड|चालू)", re.I)
_GENTLE = re.compile(r"\b(?:elderly|senior|old(?:er)? (?:parents?|people|mother|father)|grand(?:ma|pa|mother|father|parents?)|parents?|mother|father|wheel ?chair|"
                     r"walking stick|knees?|toddlers?|infants?|bab(?:y|ies)|pregnan\w*|small (?:kids|children)|stroller|mumm?y|papa|dad[ai]|nan[ai]|ghutn\w*|bu[zj]urg)\b|"
                     r"घुटन|गुडघ|बुज़ुर्ग|बुजुर्ग|वृद्ध|दादी|नानी|मम्मी|आजी", re.I)
# Hindi or Marathi in Latin letters, or any script but the Latin one.
_FOREIGN = re.compile(r"[\u0600-\u0dff]|\b(?:hai|hain|ka|ki|ke|ko|mein|karo|banao|bana|chahiye|aur|nahi|saath|mera|meri|mujhe|humein|hum|ahe|aahe|pahije|sobat|chya)\b",
                      re.I)


# ----------------------------------------------------------------------------------------------- what is asked

@dataclass
class Reading:
    days: tuple[Date, ...]
    start: Optional[int] = None
    end: Optional[int] = None
    said: bool = False                                  # they said which day
    pace: Optional[str] = None
    wishes: str = ""
    without: list[str] = field(default_factory=list)
    before: set[str] = field(default_factory=set)       # places of the plan on their screen that may stay
    more: int = 0
    rest: str = ""                                      # the message without what they do not want
    no: list[str] = field(default_factory=list)         # what they said they do not want, for good; [without] is what stays out now
    seen: list[str] = field(default_factory=list)       # places of plans they did not take: only when nothing else is left
    elsewhere: list[str] = field(default_factory=list)  # what the days hold that are not made anew
    back: bool = False                                  # one of those is wanted after all
    orders: Optional[list[list[str]]] = None            # the steps of the plan on their screen in a new order, day by day, by key
    at: dict[str, int] = field(default_factory=dict)    # a new time for one of them
    stays: dict[str, int] = field(default_factory=dict)         # how long they want to be somewhere, in minutes, by key
    longer: str = ""                                    # the one they say it of now
    moved: bool = False                                 # the plan goes to another day, it is not one more


def without(message: str) -> tuple[list[str], str]:
    """The places they do not want or have seen, and the message without them."""
    out, text = [], message or ""
    while m := _CUT.search(text):
        out.append(m.group("what").strip())
        end = m.end()
        while more := _AND_ALSO.match(text, end):
            out.append(more.group(1))
            end = more.end()
        text = f"{text[:m.start()]} , {text[end:]}"
    while m := _CUT_AFTER.search(text):
        out.append(m.group(1).strip())
        text = f"{text[:m.start()]} , {text[m.end():]}"
    return out, text


def _steps(card: Optional[dict]) -> list[dict]:
    """The places of a day card, of all its days, without meals and what the trip itself holds."""
    days = (card or {}).get("days") or [card or {}]
    return [s for d in days for s in d.get("stops") or [] if not s.get("kind") and not s.get("fixed") and s.get("name")]


def _like(said: str, steps: list[dict]) -> list[dict]:
    words = set(re.findall(r"[^\W_]+", said.lower())) - _AROUND
    return [s for s in steps if words and words <= set(re.findall(r"[^\W_]+", s["name"].lower()))]


def _called(said: str, *days: list[dict]) -> Optional[dict]:
    """The step they mean: "the fort" is the Old Fort when the plan has one fort."""
    found = [s for d in days for s in _like(said, d)]
    return found[0] if len(found) == 1 else None


def _key(step: dict) -> str:
    return step.get("key") or (f"p{step['place_id']}" if step.get("place_id") else step["name"])


def _by_day(card: dict) -> list[list[dict]]:
    return [[s for s in d.get("stops") or [] if s.get("name")] for d in card.get("days") or [card]]


def _lengths(said: str, days: list[list[dict]], here: Optional[dict] = None) -> tuple[dict[str, int], str]:
    """How long they want to be at steps of the plan on their screen, and the message without it. [here]: the step they are at now."""
    if _ONLY_ASKS.search(said):
        return {}, said
    for pattern in (_SPENT, _STAYED, _LONGER, _MAKE_IT):
        m = pattern.search(said)
        g = m.groupdict() if m else {}
        step = here if g.get("here") or (g.get("what") or "").strip().lower() == "here" else _called(m["what"], *days) if m else None
        if step is None or step.get("fixed"):
            continue
        a, b = (_minute(step.get(k), 0) for k in ("start", "end"))
        now, how = (b - a) % 1440 or 60, g.get("how")
        if how is None:
            n = _WORDS.get(m["n"].lower()) or float(m["n"].replace(",", "."))
            more = m["add"] or m["plus"] or m["on"] or m["n"].lower() == "another"
            long = round(n * 60 if m["u"][0] in "hH" else n) + (30 if m["half"] else 0) + (now if more else 0)
        elif how.lower() in ("less", "shorter"):
            long = min(now - 15, round(now * 0.6 / 15) * 15)
        else:
            long = max(now + 30, round(now * 1.5 / 15) * 15)
        return {_key(step): max(15, min(long, 600))}, f"{said[:m.start()]} , {said[m.end():]}"
    return {}, said


def _reordered(said: str, days: list[list[dict]]) -> Optional[list[list[str]]]:
    """The steps in the order they ask for, day by day; None when they ask for none or it is not clear which ones they mean."""
    every, keys = [s for d in days for s in d], [[_key(s) for s in d] for d in days]

    def two(m: re.Match) -> tuple[Optional[dict], Optional[dict]]:
        """Two steps: when several could be meant by one name, the one on the day of the other."""
        a, b = _called(m["a"], *days), _called(m["b"], *days)
        near = next((d for d in days if (a or b) in d), []) if a or b else []
        return a or _called(m["a"], near), b or _called(m["b"], near)
    if m := _SWAP.search(said):
        a, b = two(m)
        to = {_key(a): _key(b), _key(b): _key(a)} if a and b else {}
        return [[to.get(k, k) for k in d] for d in keys] if to else None
    m = _BESIDE.search(said)
    a, b = two(m) if m else (None, None)
    if a is None or b is None:
        m, b = _FIRST.search(said) or _LAST.search(said), None
        a = _called(m["what"], *days) if m else None
    if a is None or a is b:
        return None
    moved = _key(a)
    day = next(d for d in keys if (_key(b) if b else moved) in d)
    for d in keys:
        d[:] = [k for k in d if k != moved]
    if b is not None:
        day.insert(day.index(_key(b)) + (m["how"].lower() == "after"), moved)
    elif m["where"].lower() in ("first", "start", "begin", "beginning"):
        day.insert(0, moved)
    else:                                               # the last of the places: dinner and the train home still come after it
        closing = {_key(s) for s in every if s.get("key") == "dinner" or s.get("kind") == "leave"}
        while (at := len(day) - 1) >= 0 and day[at] in closing:
            closing.discard(day.pop(at))
        rest = [k for k in (_key(s) for d in days for s in d) if k not in {x for y in keys for x in y} and k != moved]
        day += [moved, *rest]
    return keys


def _today(card: Optional[dict], now: datetime) -> list[dict]:
    """The steps of a card that have begun by now, when one of its days is today."""
    day = next((d for d in (card or {}).get("days") or [card or {}] if d.get("date") == now.date().isoformat()), {})
    rows = [s for s in day.get("stops") or [] if s.get("name") and _minute(s.get("start"), None) is not None and _minute(s.get("end"), None) is not None]
    n = max((i for i, s in enumerate(rows, 1) if _minute(s["start"], 0) <= now.hour * 60 + now.minute), default=0)
    return rows[:n]


def _here(card: Optional[dict], now: datetime) -> Optional[dict]:
    """The step of the plan on their screen that they are at now."""
    rows = _today(card, now)
    return rows[-1] if rows and _minute(rows[-1]["end"], 0) > now.hour * 60 + now.minute else None


def under_way(card: Optional[dict], r: Reading, now: datetime) -> Optional[dict]:
    """Today's plan on their screen as far as it has begun: it stays as it is, the rest is planned again. Where they are now they
    may stay longer, or leave. None when nothing has begun, or when the plan moves to another day."""
    rows = _today(card, now) if now.date() in r.days else []
    if not rows:
        return None
    day = next(d for d in card.get("days") or [card] if d.get("date") == now.date().isoformat())
    if (at := _here(card, now)) is not None and r.longer == _key(at):
        long = r.stays[r.longer]
        until = max(_minute(at["start"], 0) + long, now.hour * 60 + now.minute)
        rows = [*rows[:-1], {**{k: v for k, v in at.items() if k != "usual"}, "end": f"{until // 60 % 24:02d}:{until % 60:02d}", "stay": long}]
    return {"stops": rows, **({"from": day["from"]} if day.get("from") else {})}


def too_late(begun: Optional[dict], no: Iterable[str]) -> list[str]:
    """What they do not want, but it is over or they are there."""
    return [s["name"] for s in (begun or {}).get("stops", []) if any(_like(w, [s]) or names.same_place(w, s["name"]) for w in no)]


def dates_of(card: dict) -> tuple[Date, ...]:
    out = []
    for d in card.get("days") or [card]:
        try:
            out.append(Date.fromisoformat(d.get("date") or ""))
        except ValueError:
            continue
    return tuple(out)


def reading(message: str, last: Optional[dict] = None, now: Optional[datetime] = None, town: Iterable[str] = ()) -> Reading:
    """What a message asks of a plan; [last]: the plan it changes."""
    now = now or datetime.now(IST).replace(tzinfo=None)
    cut, rest = without(_NOT_THEN.sub(" ", message) if last else message)
    stays, rest = _lengths(rest, _by_day(last), _here(last, now)) if last else ({}, rest)
    when = when_of(rest, now)
    out = Reading(when.days, when.start, when.end, when.said, pace_of(rest), wishes_of(_JUST.sub(" ", _CHANGE.sub(" ", rest)) if last else rest, *town), cut,
                  rest=rest)
    if last is None:
        return out
    asked, steps, days = last.get("asked") or {}, _steps(last), tuple(d for d in dates_of(last) if d >= now.date())
    known = [s["name"] for s in steps]
    out.stays, out.longer = {**{_key(s): int(n) for d in _by_day(last) for s in d if 10 <= (n := s.get("stay") or 0) <= 600}, **stays}, next(iter(stays), "")
    if _BACK.search(rest) and (wanted := [x for k in ("without", "seen") for x in asked.get(k) or [] if names.telling(x) & names.telling(rest)]):
        out.back, out.rest = True, f"{rest} ({', '.join(wanted)})"                  # by its whole name, so that it is found
        rest = out.rest
    cut = out.no = out.without = cut + [x for x in asked.get("without") or [] if x not in cut and norm(x) not in norm(rest)]     # until they want it back
    out.seen = [x for x in asked.get("seen") or [] if x not in cut and norm(x) not in norm(rest)]
    other = bool(when.said and days and not set(when.days) & set(days))
    if days and (_NEXT_DAY.search(rest) or other and _AS_WELL.search(rest)):               # one more day, with places they have not seen in it
        out.days, out.said = when.days if other else (max(days) + timedelta(days=1),), True
        return replace(out, seen=list(dict.fromkeys([*out.seen, *known])), pace=out.pace or asked.get("pace"))
    if not when.said and days:
        out.days = days
    out.moved = other
    if other and len(out.days) == 1 < len(days):        # all the days of it move along
        out.days = tuple(out.days[0] + (d - days[0]) for d in days)
    made = {d.isoformat() for d in out.days}
    if len(last.get("days") or []) > 1 and made < {d.get("date") for d in last["days"]}:
        steps, others = ([s for d in last["days"] if (d.get("date") in made) is here for s in _steps(d)] for here in (True, False))
        known, out.elsewhere = [s["name"] for s in steps], [s["name"] for s in others]
    if _OTHERS.search(rest):
        out.without = cut + known
    else:
        out.before = {_key(s) for s in steps}
    if now.date() not in out.days:                      # what they have seen today is not planned for another day
        out.elsewhere = [*out.elsewhere, *(s["name"] for s in _today(last, now) if not s.get("kind"))]
        out.before -= {_key(s) for s in _today(last, now)}
    out.pace = out.pace or asked.get("pace")
    out.wishes = " ".join(dict.fromkeys(f"{out.wishes} {asked.get('wishes') or ''}".split()))
    out.start = out.start if out.start is not None else asked.get("start")
    out.end = out.end if out.end is not None else asked.get("end")
    out.more = int(out.back or bool(_ADD.search(rest)))
    every = _by_day(last)
    if (m := _MOVE.search(rest)) and (step := _called(m["what"], *every)) and (t := time_of_one(rest[m.start("what"):].replace(" to ", " at "))) is not None:
        out.at = {_key(step): t}
    else:
        out.orders = _reordered(rest, every)
    if out.orders is None and (m := _SWAP.search(rest)) and (a := _called(m["a"], *every)) and not any(_like(m["b"], d) for d in every):     # one for another
        out.without = out.no = cut + [a["name"]]
        out.before.discard(_key(a))
    if out.orders or out.at or out.back or out.longer or _NEEDS_HEAD.search(rest):                   # the words are about the plan, no wish of its own
        out.wishes = asked.get("wishes") or ""
    return out


def is_change(message: str, town: str, last: Optional[dict], now: Optional[datetime] = None) -> bool:
    """Whether a message is about the plan on their screen and not a new one."""
    if not last or (town and norm(town) != norm(last.get("city") or "") and norm(town) in norm(message)):
        return False
    m = (message or "").strip()
    if _NEXT_DAY.search(m):
        return True
    if len(m.split()) > 14 or _FRESH.search(m):
        return False
    if _CHANGE.search(m) or _BACK.search(m) or without(m)[0] or _only_a_day(m, last, now):
        return True
    if _lengths(m, _by_day(last), _here(last, now) if now else None)[0]:
        return True
    named = names.telling(m)                             # "do the fort last", "put the museum before lunch"
    return bool(_PLACED.search(m) and any(names.telling(s["name"]) & named or norm(s["name"]) in norm(m) for s in _steps(last)))


def _only_a_day(m: str, last: dict, now: Optional[datetime]) -> bool:
    """A message that names a day and nothing else, right after the plan: "No, on Sunday"."""
    m = _NOT_THEN.sub(" ", m)
    if not last.get("newest", True) or _READS.search(m) or _TELLS.search(m) or (_ONLY_ASKS.search(m) and not _AS_WELL.search(m)):
        return False
    return when_of(m, now or datetime.now(IST).replace(tzinfo=None)).said and not wishes_of(_JUST.sub(" ", m))


def wants_kept(message: str, last: Optional[dict]) -> bool:
    """"Add it to my trip", said of the plan on their screen."""
    return bool(last and _steps(last) and _KEEP.search(message or "") and len(message.split()) <= 14)


def asked(ctx, look, message: str) -> Optional[dict]:
    """The call that works a plan out before the model writes; None when no day in a town is asked for, or only a head can tell
    what they mean."""
    m = (message or "").strip()
    if _LOST.search(m):
        return None
    if _WHOLE.search(m) and not _READS.search(m) and ctx.plan is not None and ctx.use_trip and len(day_towns(ctx.plan.items, ctx.now.date())) > 1:
        return {"whole_trip": True}
    if is_change(m, look.town, ctx.last_day, ctx.now.replace(tzinfo=None)):
        r = reading(m, ctx.last_day, ctx.now.replace(tzinfo=None))
        if r.orders or r.at or r.back or r.longer or _SWAP.search(r.rest) and r.no or _only_a_day(m, ctx.last_day, ctx.now.replace(tzinfo=None)):
            return {}
        clear = pace_of(r.rest) or without(m)[0] or r.more or r.said or _OTHERS.search(m) or _NEXT_DAY.search(m) or \
            when_of(r.rest, ctx.now.replace(tzinfo=None)).start is not None
        return {} if clear and not _NEEDS_HEAD.search(r.rest) else None
    if look.intent != "plan" or _WIDER.search(m) or _ONE_THING.search(m) or _READS.search(m) or (_MEAL.search(m) and not _HALF_DAY.search(m)):
        return None
    if not (_DAY.search(m) or when_of(m, ctx.now.replace(tzinfo=None)).said):
        return None
    return {"city": look.town.strip()} if look.town.strip() else {}


def is_drawn(ctx, look, message: str) -> bool:
    """Whether the answer hands over a plan that this app draws, so that the text need not hold it."""
    return ctx.draws_plan and not look.emergency and (
        asked(ctx, look, message) is not None or look.intent not in ("fact", "near", "way", "safety", "trouble") and
        is_change(message, look.town, ctx.last_day, ctx.now.replace(tzinfo=None)))


# --------------------------------------------------------------------------------------- the plan on their screen

def last_card(rows: Iterable[Any]) -> Optional[dict]:
    """The newest day plan of a chat, as they changed it (the stored card is kept up to date by routers/intel_v2.py), and whether
    it is the "newest" answer too."""
    answers = [r for r in reversed(list(rows)) if r.role == "assistant"]
    return next(({**b, "newest": r is answers[0]} for r in answers for b in reversed(r.blocks or [])
                 if b.get("type") == "day_timeline" and b.get("stops")), None)


def of_other_days(last: Optional[dict], town: Any, days: Iterable[Date]) -> list[str]:
    """What the plan on their screen has for other days in this town: a new plan brings something else."""
    if not last or set(days) & set(dates_of(last)) or norm(last.get("city") or "") not in {norm(n) for n in _names(town)}:
        return []
    return [*(s["name"] for s in _steps(last)), *((last.get("asked") or {}).get("seen") or [])]


def in_trip(card: dict, plan: Optional[Plan]) -> bool:
    """Whether its steps are in their trip already."""
    ids = {i for d in dates_of(card) for i in (f"day_{d.isoformat()}_",)}
    return any(it.id.startswith(tuple(ids)) for it in plan.items) if plan is not None and ids else False


def on_screen(card: dict, plan: Optional[Plan]) -> str:
    """One line for the model about the plan they see."""
    out = []
    for d in card.get("days") or [card]:
        day = next(iter(dates_of(d)), None)
        steps = "; ".join(f"{s.get('start', '')} {s['name']}".strip() for s in d.get("stops") or [] if s.get("name"))
        out.append((f"{day:%A} {day.day} {day:%B}{', ' + d['town'] if d.get('town') else ''}: " if day else "") + steps)
    state = "in their trip now" if in_trip(card, plan) else "not in their trip, unless they tap Add to my trip on it"
    return f"The day plan on their screen ({card.get('city') or 'their town'}; {state}): " + " / ".join(out) + "."


def items_of(card: dict) -> list[Item]:
    """The steps of a day card as items of their trip, under the names the phone uses for them too."""
    out = []
    for d in card.get("days") or [card]:
        day = next(iter(dates_of(d)), None)
        for s in d.get("stops") or [] if day else []:
            if s.get("fixed") or s.get("kind") or not s.get("name"):
                continue
            spot = Spot(name=s["name"][:160], city=d.get("town") or card.get("city"), lat=s.get("lat"), lng=s.get("lng"), place_id=s.get("place_id"),
                        gplace=s.get("gplace"), category=s.get("category"))
            out.append(Item(id=f"day_{day.isoformat()}_{_key(s)}"[:64], kind="visit", place=spot, start=f"{day.isoformat()}T{s['start']}",
                            end=f"{day.isoformat()}T{s['end']}", source="saarthi"))
    return out


def makes_way(last: Optional[dict], r: Reading, now: datetime) -> list[str]:
    """What else leaves the trip with a change to this plan: the days it moves from, as far as they have not begun."""
    if not last or not (r.moved or set(r.days) & set(dates_of(last))):
        return []
    left = [i.id for i in items_of(last) if i.start > now.isoformat()[:16]] if r.moved else []
    return list(dict.fromkeys([*(i for d in last.get("days") or [last] for i in d.get("replaces") or []), *left]))


def _same_sight(a: Item, b: Item) -> bool:
    x, y = a.place, b.place
    if x is None or y is None:
        return False
    if x.place_id and x.place_id == y.place_id:
        return True
    if None in (x.lat, x.lng, y.lat, y.lng) or (far := km(x.lat, x.lng, y.lat, y.lng)) > 0.25:
        return False
    p, q = set(re.findall(r"\w+", x.name.lower())), set(re.findall(r"\w+", y.name.lower()))
    return far <= 0.1 or 2 * len(p & q) >= max(len(p), len(q))


def into_trip(items: Iterable[Item], card: dict, now: datetime) -> list[Item]:
    """Their trip with this plan in it, and without what it leaves out. An earlier plan for these days, and the days this one has
    moved from, go as far as they have not begun."""
    old, new, days = tuple(f"day_{d.isoformat()}_" for d in dates_of(card)), items_of(card), card.get("days") or [card]
    gone, way = {i.id for i in new} | {x.get("item_id") for d in days for x in d.get("instead") or []}, {i for d in days for i in d.get("replaces") or []}

    def goes(it: Item) -> bool:
        if it.sight and not has_time(it.start) and it.state is None and any(_same_sight(it, n) for n in new):
            return True                                  # the must-see without a time has got one
        return it.id in gone or (it.id in way or bool(old) and it.id.startswith(old)) and (it.start or "9") > now.isoformat()[:16]
    return [it for it in items if not goes(it)] + new


# What a day card may carry when a phone sends it back, with the longest text each field needs.
_ROW = {"key": 90, "start": 5, "end": 5, "name": 160, "kind": 12, "icon": 40, "note": 200, "category": 32, "closes": 5, "ticket": 20,
        "item_id": 64, "gplace": 200, "mode": 12, "warn": 60, "at": 5}
_HEAD = {"title": 160, "date": 10, "city": 120, "credit": 40, "why": 12, "town": 120}


def clean(card: Any) -> Optional[dict]:
    """A day card as a phone sent it back after a change, with nothing in it that a day card does not have; None when it is none."""
    def text(d: dict, fields: dict[str, int]) -> dict:
        return {k: re.sub(r"\s+", " ", v).strip()[:n] for k, n in fields.items() if isinstance(v := d.get(k), str) and v.strip()}

    def numbers(d: dict, *fields: str) -> dict:
        return {k: v for k in fields if isinstance(v := d.get(k), (int, float)) and not isinstance(v, bool) and abs(v) < 1e12}

    def listed(d: dict, field_: str, most: int) -> list[dict]:
        return [x for x in (d.get(field_) if isinstance(d.get(field_), list) else [])[:most] if isinstance(x, dict)]

    def picture(d: dict) -> dict:
        return {"picture": p} if (p := pictures.ours(d.get("picture"))) else {}

    def day(d: dict) -> dict:
        rows = []
        for r in [r for r in d.get("stops") or [] if isinstance(r, dict)][:24]:
            row = {**text(r, _ROW), **numbers(r, "lat", "lng", "travel_min", "km", "wait_min", "place_id", "usual", "stay"), **({"fixed": True} if r.get("fixed") is True else {}),
                   **picture(r)}
            if row.get("name") and re.fullmatch(r"\d\d:\d\d", row.get("start", "")) and re.fullmatch(r"\d\d:\d\d", row.get("end", "")):
                rows.append(row)
        lists = {"tips": [t for x in listed(d, "tips", 8) if (t := text(x, {"icon": 40, "text": 200})).get("text")],
                 "more": [{**t, **numbers(x, "lat", "lng", "place_id"), **picture(x)} for x in listed(d, "more", 8) if (t := text(x, {"key": 90, "name": 160, "category": 32})).get("name")],
                 "instead": [t for x in listed(d, "instead", 6) if (t := text(x, {"item_id": 64, "name": 160})).get("item_id")],
                 "replaces": [x[:64] for x in (d.get("replaces") if isinstance(d.get("replaces"), list) else [])[:24] if isinstance(x, str)]}
        return {**text(d, _HEAD), **numbers(d, "town_id"), "stops": rows, **{k: v for k, v in lists.items() if v}, **({"weather": {**text(w, {"icon": 40, "text": 60}), **numbers(w, "min_c", "max_c", "rain_pct")}}
                                                    if isinstance(w := d.get("weather"), dict) else {}),
                **({"totals": numbers(t, "places", "km", "travel_min", "cost")} if isinstance(t := d.get("totals"), dict) else {})}
    if not isinstance(card, dict) or card.get("type") != "day_timeline":
        return None
    out = day(card)
    days = [x for d in card.get("days") or [] if isinstance(d, dict) and (x := day(d))["stops"]][:TRIP_DAYS]
    if not out["stops"] or not dates_of(out):
        return None
    asked = card.get("asked") if isinstance(card.get("asked"), dict) else {}
    kept = {**text(asked, {"pace": 8, "wishes": 200}), **numbers(asked, "start", "end"),
            **{k: [str(x).strip()[:160] for x in asked.get(k) or [] if str(x).strip()][:40] for k in ("without", "seen") if isinstance(asked.get(k), list)}}
    return {**out, **numbers(card, "city_id"), **({"days": days} if len(days) > 1 else {}), "asked": {k: v for k, v in kept.items() if v not in ("", [])}}


def with_card(blocks_: list, block_id: str, card: dict) -> Optional[list]:
    """The stored cards of a turn with the changed plan in the place of the old one; None when it is not among them."""
    if not any(b.get("id") == block_id and b.get("type") == "day_timeline" for b in blocks_ or []):
        return None
    return [{**blocks.day_timeline(**{**card, "title": card.get("title") or b.get("title") or "Day plan", "date": card.get("date")}), "id": block_id}
            if b.get("id") == block_id else b for b in blocks_]


# ----------------------------------------------------------------------------------------------------- the tool

WRITE_CARD = ("They see this as a card under your text, with times, ways, tickets, a map and a button that puts it into their trip. Hand it "
               "over in two or three sentences: what makes it a good day for them, with two or three of its places in bold, then what to know or "
               "decide now. No times of steps, no list, nothing about the card.")
WRITE_TEXT = "These are the steps and their times: write the plan with them, one line per step."
_NO_CARD = " No card was made: write the plan yourself, one line per step with its time in bold, under 200 words, from what you know or look up."


async def make(ctx, places: Optional[list] = None, city: Optional[str] = None, date: Optional[str] = None, days: Optional[float] = None,
               start: Optional[str] = None, end: Optional[str] = None, pace: Optional[str] = None, wishes: Optional[str] = None,
               without: Optional[list] = None, keep_order: bool = False, stay: Optional[list] = None, whole_trip: bool = False) -> dict:
    """The tool plan_day. Everything they did not say is chosen for them."""
    message, now = (ctx.heard[-1] if ctx.heard else ""), ctx.now.replace(tzinfo=None)
    last = ctx.last_day if is_change(message, ctx.about, ctx.last_day, now) else None
    r, all_days = reading(message, last, now), last
    if last and any(d.get("town") for d in last.get("days") or []):          # a plan of the whole trip: one of its days changes, or all
        touched = _touched(last, r) if len(r.days) > 1 and not date else next((d for d in last["days"] if d.get("date") == (date or r.days[0].isoformat())[:10]), None)
        if touched is None and not city:
            whole_trip = True
        elif touched:
            last = {**last, "days": [touched], "city": touched.get("town"), "city_id": touched.get("town_id")}
            r, city = reading(message, last, now), city or touched.get("town")
    if whole_trip and (out := await _whole(ctx, r, now, message, pace, wishes, without)) is not None:
        return out
    town = await _town(ctx, city, last, r, now)
    if isinstance(town, dict):
        return town
    said = ctx.in_english if ctx.in_english and _FOREIGN.search(message) else message       # the first look put it into English
    own = reading(message, last, now, _names(town)).wishes if said is message else wishes_of(said, *_names(town))
    r = replace(r, wishes=" ".join(dict.fromkeys(f"{own} {(wishes or '').strip()[:160]}".split())))
    if last is None and not r.said and ctx.last_day and not _FRESH.search(message) and _same_town(town, ctx.city):       # said while a plan is on the screen
        r.days = tuple(d for d in dates_of(ctx.last_day) if d >= now.date())[:1] or r.days
    r.days, r.start, r.end = _when(ctx, town, r, last, date, days, start, end, now)
    r.seen = list(dict.fromkeys([*r.seen, *(of_other_days(ctx.last_day, town, r.days) if last is None else [])]))
    more = [str(x).strip() for x in without or [] if str(x).strip()]
    r.no, r.without = r.no + more, r.without + more
    found, others, missing, keys = await _named(ctx, places or [], town)
    for name, minutes in _said_lengths(stay):
        step = _called(name, *_by_day(last or {}))
        if key := _key(step) if step else next((f"p{p.id}" for p in found if names.same_place(name, p.name)), ""):
            r.stays, r.longer = {**r.stays, key: minutes}, key
    begun = under_way(last, r, now)
    over = [_key(x) for x in begun["stops"]] if begun else []
    if r.longer and r.longer not in [*keys, *over]:     # it stays in the day, whatever else has to go for it
        found += await draft.by_keys(ctx.s, [r.longer])
    needs = needs_of(ctx.about_them, [message, ctx.in_english, *(ctx.health or [])], ctx.taste)
    needs["pace"] = pace = pace if pace in draft.PACE else r.pace or needs["pace"]
    ask = draft.Ask(When(r.days, r.start, r.end, True), wishes=r.wishes, without=r.without + r.seen + r.elsewhere, before=r.before - {*keys, *over}, more=r.more, begun=begun,
                    wet=bool(_RAINS.search(message)), at=r.at, stays=r.stays, named_at=None if r.at else time_of_one(r.rest), **needs)
    here = (ctx.lat, ctx.lng) if ctx.lat is not None and (ctx.pos_age_s or 0) <= whereabouts.HERE_S else None
    if begun and (here is None or _here(last, now) is not None):         # from where they are by the plan
        here = next(((x["lat"], x["lng"]) for x in reversed(begun["stops"]) if x.get("lat") is not None and x.get("lng") is not None), here)
    plan, way = ctx.plan if ctx.use_trip else None, makes_way(last, r, now)
    if plan is not None and way:                        # what leaves the trip with it is free for the new day
        plan = plan.model_copy(update={"items": [i for i in plan.items if i.id not in way]})
    where = {"now": now, "here": here, "plan": plan}
    ours = [Stop(s["key"], s["name"], s["lat"], s["lng"], value=0.8, open=((9 * 60, 19 * 60),)) for s in _steps(last)
            if str(s.get("key", ""))[:2] in ("g:", "n:") and s.get("lat") is not None and not any(names.same_place(w, s["name"]) for w in r.without)]
    if last and (r.orders or r.at) and len(dates_of(last)) == len(_by_day(last)):
        t, made = await _reworked(ctx, town, ask, r, last, others=ours, **where)
    elif keep_order and len(keys) > 1:                                                # exactly these, as they want them
        t, made = await draft.rework(ctx.s, town, replace(ask, when=replace(ask.when, days=r.days[:1]), order=keys), keys, others=others, **where)
    else:
        t, made = await draft.draft(ctx.s, town, ask, said=r.rest, named=found, others=others + ours, **where)
        if r.seen and sum(v.stop.kind != "meal" for m in made for v in m.plan.visits) < 2 * len(made):
            t, made = await draft.draft(ctx.s, town, replace(ask, without=r.without + r.elsewhere), said=r.rest, named=found, others=others + ours, **where)
    fields = draft.card(t, made, diet=ask.diet)
    if not fields:
        why = [n["text"] for m in made for n in m.notes]
        return {"error": "No plan could be made for that time." if why else f"Nothing to see in {town.name} is known.", "notes": why, "note": _NO_CARD.strip()}
    fields = into(all_days if last else last, fields)
    for d in (fields, *(fields.get("days") or [])[:1]) if way else ():
        d["replaces"] = list(dict.fromkeys([*(d.get("replaces") or []), *way]))
    seen = r.seen + [x for x in r.without if x not in r.no]                # the plan they did not take is not offered again soon
    fields["asked"] = {k: v for k, v in {"pace": pace, "wishes": r.wishes, "without": r.no, "seen": list(dict.fromkeys(seen))[-40:],
                                         "start": r.start, "end": r.end}.items() if v not in (None, "", [])}
    _show(ctx, fields)
    for m in made:
        ctx.places.update({p.id: p for a in m.about.values() if (p := a.get("place")) is not None})
    out = draft.told(t, made)
    if last and set(r.days) <= set(dates_of(last)):
        was, now_in = ({s["name"] for d in _by_day(c) for s in d if not s.get("fixed")} for c in (last, fields))
        out["changed"] = {k: v for k, v in {"taken_out": sorted(was - now_in), "new": sorted(now_in - was)}.items() if v} or \
            ("the order" if r.orders else "only the times")
        if r.longer:
            out["changed_length"] = next((f"{s['name']} {s['start']} to {s['end']}" for d in _by_day(fields) for s in d if _key(s) == r.longer), None)
    if missing:
        out["not_found"] = missing
    if late := too_late(begun, set(r.no) - set(((last or {}).get("asked") or {}).get("without") or [])):
        out["over_already"] = late
    return {**out, "note": WRITE_CARD if ctx.draws_plan else WRITE_TEXT}


def _touched(card: dict, r: Reading) -> Optional[dict]:
    """The day of a plan for several towns that a change is about, when it names one of its steps."""
    for i, d in enumerate(card["days"]):
        steps = [s for s in d.get("stops") or [] if s.get("name")]
        if r.orders and i < len(r.orders) and r.orders[i] != [_key(s) for s in steps] or {*r.at, r.longer} & {_key(s) for s in steps} or any(_like(n, steps) for n in r.no):
            return d
    return None


WRITE_TRIP = ("They see this as one card under your text, a tab for each day with its town, times, ways and a map, and one button that puts all of it into "
              "their trip. Hand it over in three or four sentences: how the days go from town to town with one or two highlights in bold, then what "
              "is still open: a way between two towns that is not in their trip yet, days on the way. No times of steps, no list, nothing about the card.")


async def _whole(ctx, r: Reading, now: datetime, message: str, pace: Optional[str], wishes: Optional[str], without: Optional[list]) -> Optional[dict]:
    """Every day of their trip in the town it is spent in; None when their trip does not say where that is."""
    from ..trips.towns import called, legs
    from . import tools
    if ctx.plan is None or not ctx.use_trip:
        return None
    by_day = dict(list(day_towns(ctx.plan.items, now.date()).items())[:TRIP_DAYS])
    here = (ctx.lat, ctx.lng) if ctx.lat is not None and (ctx.pos_age_s or 0) <= whereabouts.HERE_S else None
    found: dict[str, Any] = {}
    todo: dict[str, list[Date]] = {}
    far, unknown = None, []
    for day, name in by_day.items():
        if name not in found:
            found[name] = await tools.find_city(ctx, name) or any_town(name)
        town = found[name]
        if town is None:
            unknown.append(name)
        elif day == now.date() and here and km(*here, town.lat, town.lng) > 60:
            far = f"They are {round(km(*here, town.lat, town.lng))} km away from {name} now: the way there comes first, so today is not planned"
        else:
            todo.setdefault(name, []).append(day)
    if not todo:
        return None
    needs = needs_of(ctx.about_them, [message, ctx.in_english, *(ctx.health or [])], ctx.taste)
    needs["pace"] = pace = pace if pace in draft.PACE else r.pace or needs["pace"]
    r.without = r.without + [str(x).strip() for x in without or [] if str(x).strip()]
    wish, days, lines, notes, credit = (wishes or "").strip()[:160], [], [], [], None
    whole = ("title", "city", "city_id", "credit", "notes", "days")
    for name, dates in todo.items():
        ask = draft.Ask(When(tuple(dates), r.start, r.end, True), wishes=wish, without=r.without, **needs)
        t, made = await draft.draft(ctx.s, found[name], ask, now=now, here=here if dates[0] == now.date() else None, plan=ctx.plan, said=message, limit_s=2.0)
        card = draft.card(t, made, diet=ask.diet)
        credit = credit or card.get("credit")
        days += [{**{k: v for k, v in d.items() if k not in whole}, "town": name, **({"town_id": found[name].id} if found[name].id else {})}
                 for d in (card.get("days") or [card] if card else [])]
        for m in made:
            ctx.places.update({p.id: p for a in m.about.values() if (p := a.get("place")) is not None})
            if m.plan.visits:
                told = draft.told(t, [m])
                lines.append((m.day, f"{m.day:%A %d %B}, {name}: " + "; ".join(told.get("plan") or [])))
                notes += told.get("notes") or []
    if not days:
        return None
    days.sort(key=lambda d: d["date"])
    one = len(days) == 1
    fields = {**days[0], "title": f"Day in {days[0]['town']}" if one else "Your trip, day by day", "notes": [n["text"] for n in days[0].get("tips", [])],
              **({"city": days[0]["town"], "city_id": days[0].get("town_id")} if one else {"days": days}), **({"credit": credit} if credit else {})}
    fields["asked"] = {k: v for k, v in {"pace": pace, "wishes": wish, "without": r.no, "start": r.start, "end": r.end}.items() if v not in (None, "", [])}
    _show(ctx, fields)
    order, comes = list(dict.fromkeys(by_day.values())), {norm(x) for w in legs(ctx.plan.items) for x in (called(w.to), w.to.name if w.to else None) if x}
    no_way = [b for a, b in zip([None, *order], order) if norm(b) not in comes and (a or far)]
    first, last_day = min(by_day), max(by_day)
    away = [f"{d:%A %d %B}" for i in range((last_day - first).days + 1) if (d := first + timedelta(days=i)) not in by_day]
    return {k: v for k, v in {"trip": [text for _, text in sorted(lines)], "notes": list(dict.fromkeys(notes))[:8], "today": far, "no_way_in_their_trip_to": no_way[:4],
                              "days_on_the_way": away, "towns_not_known": unknown, "note": WRITE_TRIP if ctx.draws_plan else WRITE_TEXT}.items() if v}


def _said_lengths(stay: Optional[list]) -> Iterable[tuple[str, int]]:
    """"Old Fort 120" as the model gives it."""
    for x in (stay or [])[:12]:
        if m := re.match(r"\s*(.{3,80}?)\W+(\d{2,3})\b", str(x)):
            yield m[1], max(10, min(int(m[2]), 600))


async def _reworked(ctx, town: Any, ask: draft.Ask, r: Reading, last: dict, **more) -> tuple[Any, list]:
    """The places of the plan on their screen in the order they ask for, or around the new time of one of them."""
    t, made = None, []
    over = {_key(s) for s in ask.begun["stops"]} if ask.begun else set()
    for i, (d, steps) in enumerate(zip(dates_of(last), _by_day(last))):
        ahead = [s for s in steps if not (over and d == more["now"].date() and _key(s) in over)]
        still = {_key(s) for s in steps} - {_key(s) for s in ahead}
        keys = [k for k in (r.orders[i] if r.orders else [_key(s) for s in steps]) if k not in still]
        around = bool(set(r.at) & set(keys))
        begins = _minute(ahead[0].get("start"), None) if ahead and not around else None
        begins = 0 if still and not around else begins if begins is None else begins - int(ahead[0].get("travel_min") or 0)
        t, m = await draft.rework(ctx.s, town, replace(ask, when=When((d,), begins if begins is not None else r.start, r.end, True), order=None if around else keys,
                                                       on_time=bool(ahead and keys[:1] == [_key(ahead[0])])), keys, **more)
        made += m
    return t, made


def into(last: Optional[dict], fields: dict) -> dict:
    """One day of a plan for several, made anew: the others stay as they were."""
    was = (last or {}).get("days") or []
    new = {d.get("date"): d for d in fields.get("days") or [fields]}
    several = any(d.get("town") for d in was)            # each day has its own town
    if several:
        new = {k: {**d, "town": fields.get("city"), "town_id": fields.get("city_id")} for k, d in new.items()}
    if len(was) < 2 or not set(new) < {d.get("date") for d in was}:
        return fields
    whole = ("title", "city", "city_id", "credit", "asked", "notes", "days")
    days = [{k: v for k, v in new.get(d.get("date"), d).items() if k not in whole} for d in was]
    return {**{k: fields[k] for k in ("city", "city_id") if k in fields and not several}, **{k: v for x in (last, fields) for k, v in x.items() if k == "credit"},
            **days[0], "title": last.get("title") or fields["title"], "notes": [t["text"] for t in days[0].get("tips", [])], "days": days}


def needs_of(about: Optional[dict[str, str]], said: Iterable[str] = (), taste: Optional[Taste] = None) -> dict:
    """What a day has to respect, from what Saarthi remembers of them, what they [said] and what they like: fields of draft.Ask."""
    about = about or {}
    gentle = bool(_GENTLE.search(" ".join([*said, *(about.get(k, "") for k in ("mobility", "travelling_with", "health_note"))])))
    return {"likes": about.get("interests", ""), "diet": about.get("diet", ""), "gentle": gentle,
            "pace": pace_of(about.get("pace", "")) or ("easy" if gentle else learned_pace(taste) if taste else None), **({"taste": taste} if taste else {})}


def _show(ctx, fields: dict) -> None:
    """One plan under an answer, the newest. Apps before 3.3.8 draw one day on a card and need a map of its own."""
    ctx.blocks[:] = [b for b in ctx.blocks if b["type"] not in ("day_timeline", "map_preview")]
    if ctx.draws_plan:
        ctx.offered.add("add_to_trip")
        ctx.add_block(blocks.day_timeline(**fields))
        return
    days = fields.get("days") or [fields]
    for d in days[:3]:
        title = fields["title"] if len(days) == 1 else f"{Date.fromisoformat(d['date']):%A %d %B}, {d.get('town') or fields.get('city')}"
        ctx.add_block(blocks.day_timeline(**{**fields, **d, "title": title, "days": None, "notes": [n["text"] for n in d.get("tips", [])]}))
    pins = [{"lat": s["lat"], "lng": s["lng"], "label": f"{i}. {s['name']}", "icon": s.get("icon", "place")}
            for i, s in enumerate((s for s in days[0]["stops"] if s.get("lat") is not None), 1)]
    if pins:
        ctx.add_block(blocks.map_preview((pins[0]["lat"], pins[0]["lng"]), pins, line=[[p["lat"], p["lng"]] for p in pins], title=fields["title"]))


def _names(town: Any) -> list[str]:
    return [town.name, *(town.aliases or [])]


async def _town(ctx, city: Optional[str], last: Optional[dict], r: Reading, now: datetime) -> Any:
    """The town to plan in, or what to tell the model when it is not known."""
    from . import tools
    if city:
        found = await tools.find_city(ctx, city) or any_town(city)
        return found or {"error": f"{city} is not a town Saarthi can plan a day in.", "note": _NO_CARD.strip()}
    if last and last.get("city_id") and (found := await ctx.s.get(City, last["city_id"])) is not None:
        return found
    if last and last.get("city") and (found := await tools.find_city(ctx, last["city"]) or any_town(last["city"])) is not None:
        return found
    if ctx.plan is not None and ctx.use_trip and r.days[0] != now.date():             # where their trip has them on that day
        name = town_at(ctx.plan, moment(ctx.plan, datetime.combine(r.days[0], datetime.min.time()).replace(hour=9)))
        if name and (found := await tools.find_city(ctx, name) or any_town(name)) is not None:
            return found
    return await tools.find_city(ctx, None) or {"error": "The town is not known. Ask them which town, nothing else."}


# Names in the table of towns that are no town: a day plan from their middle would mean nothing.
_REGIONS = frozenset(norm(x) for x in """Andhra Pradesh|Arunachal Pradesh|Assam|Bihar|Chhattisgarh|Gujarat|Haryana|Himachal Pradesh|Himachal|Jharkhand|Karnataka|Kerala|
Madhya Pradesh|Maharashtra|Manipur|Meghalaya|Mizoram|Nagaland|Odisha|Punjab|Rajasthan|Sikkim|Tamil Nadu|Telangana|Tripura|Uttar Pradesh|Uttarakhand|
West Bengal|Ladakh|Jammu and Kashmir|Kashmir|Lakshadweep|Andaman and Nicobar Islands|Konkan|Malabar|India""".replace("\n", "").split("|"))


def any_town(name: str) -> Optional[Any]:
    """A town without a guide of ours, from the table of India's towns: what to see there comes from Google."""
    found = next((t for _, t in towns.named(name.strip().title() if name.isascii() else name)), None)
    if found is None or norm(found.name) in _REGIONS:
        return None
    return SimpleNamespace(id=None, name=found.name, aliases=[], lat=found.lat, lng=found.lng, state=None)


async def town_called(s, name: Optional[str]) -> Optional[Any]:
    """A town by its name, outside a chat: one with a guide, else any town of India."""
    if not (n := norm(name or "")):
        return None
    rows = (await s.execute(select(City).where(City.kind != "destination_area"))).scalars().all()
    ours = [c for c in rows if n in {norm(a) for a in [c.name, *(c.aliases or [])]}]
    return max(ours, key=lambda c: (c.kb_version or 0, c.trip_count or 0)) if ours else any_town(name)


def _when(ctx, town: Any, r: Reading, last: Optional[dict], date: Optional[str], days: Optional[float], start: Optional[str], end: Optional[str],
          now: datetime) -> tuple[tuple[Date, ...], Optional[int], Optional[int]]:
    """What the model says about the day counts when it said something, else their own words, else when their trip has them there."""
    out, many = r.days, int(min(MOST_DAYS, max(1, days or len(r.days))))
    first = None
    try:
        first = Date.fromisoformat((date or "")[:10])
    except ValueError:
        pass
    if first is not None and now.date() <= first <= now.date() + timedelta(days=400):
        out = tuple(first + timedelta(days=i) for i in range(many))
    elif not r.said and last is None and ctx.plan is not None and ctx.use_trip and not _same_town(town, ctx.city):
        out = _their_days(ctx.plan, town, now, many) or out
    if len(out) < many:
        out = tuple(out[0] + timedelta(days=i) for i in range(many))
    return out, _minute(start, r.start), _minute(end, r.end)


def _minute(v: Optional[str], default: Optional[int]) -> Optional[int]:
    m = re.match(r"^\s*(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm)?\s*$", str(v or ""), re.I)
    if not m or int(m.group(1)) > 23:
        return default
    h = int(m.group(1)) % 12 + (12 if (m.group(3) or "").lower() == "pm" else 0) if m.group(3) else int(m.group(1))
    return h * 60 + int(m.group(2) or 0)


def _same_town(a: Any, b: Any) -> bool:
    return a is not None and b is not None and (a.id == b.id if a.id and b.id else norm(a.name) == norm(b.name))


def _their_days(plan: Plan, town: Any, now: datetime, many: int) -> tuple[Date, ...]:
    """The first days on which their trip has them in this town."""
    names, out = {norm(n) for n in _names(town)}, []
    noon = now.replace(hour=12, minute=0, second=0, microsecond=0)
    for i in range(120):
        d = noon + timedelta(days=i)
        if norm(town_at(plan, moment(plan, d)) or "") in names:
            out.append(d.date())
        elif out:
            break
        if len(out) == many:
            break
    return tuple(out)


async def _named(ctx, said: list, town: Any) -> tuple[list, list[Stop], list[str], list[str]]:
    """The places the model passes on: from our map, else wherever Google's map has them, those nobody knows, and the keys of all in
    the order they came."""
    from . import tools
    found, others, missing, keys, asked_google = [], [], [], [], 0
    for name in dict.fromkeys(str(x).strip() for x in said[:12] if str(x).strip()):
        if norm(name) in ("lunch", "dinner"):
            keys.append(norm(name))
            continue
        p = await tools.find_place(ctx, name, town if town.id else None, sure=True)
        if p is not None and p.lat is not None and km(p.lat, p.lng, town.lat, town.lng) <= draft.AROUND_KM * 1.5:
            if p.id not in {x.id for x in found}:
                found.append(p)
                keys.append(f"p{p.id}")
            continue
        spot = await tools._named_point(ctx, name, town.name) if (asked_google := asked_google + 1) <= 3 else None
        if spot is not None and not spot[3] and km(spot[0], spot[1], town.lat, town.lng) <= draft.AROUND_KM * 1.5:
            others.append(Stop(f"n:{norm(name)[:40]}", name, spot[0], spot[1], value=0.9, open=((9 * 60, 19 * 60),), must=True))
            keys.append(others[-1].key)
        else:
            missing.append(name)
    return found, others, missing, keys
