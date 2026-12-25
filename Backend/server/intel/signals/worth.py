"""What a report is worth to a traveller: an area to mind, something that is over, something good to know, or nothing.

Two steps (design 13). First somebody reads the story and answers five plain questions: does it go on, come back, or is it
over; is it tied to this spot; could a visitor meet it; what can be done. A model does that (reading.py); the word lists here
answer only while no model has. Then decide() draws the conclusion, always in the same way:

  zone     goes on or comes back at a spot where a visitor can meet it, or an authority keeps people away
  past     happened once and is over: a small mark and a line under "Good to know", never an area to avoid
  note     no place to keep away from (a phone scam reaches people anywhere): a line under "Good to know", no mark
  nothing  no event at all, or nobody who visits could meet it
"""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime, timedelta
from typing import Literal, Optional
from zoneinfo import ZoneInfo

from geoalchemy2.shape import to_shape
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from ..geo import shapes
from ..models import Event

IST = ZoneInfo("Asia/Kolkata")
RULE = 1                                        # one more when the rules here change: every town is judged once more by them
CRIME = {"violent_crime", "street_crime", "harassment"}
FRESH, FRESH_GRAVE = timedelta(hours=6), timedelta(hours=24)      # right after violence the place may still be unsafe
GRAVE = 0.85
JAMMED, BLOCKED = timedelta(hours=3), timedelta(hours=12)         # how long a crash holds up a road: unknown, or "blocked"
PATTERN = 3                                     # this many different cases of a kind ...
PATTERN_M, PATTERN_FOR = 500.0, timedelta(days=90)                # ... this close together, within this time
PATTERN_M2 = 2e6                                # a place known less exactly than this shows no pattern

BAD_SPOT = timedelta(days=60)                   # so long after the last accident a place that has them again and again asks for care
# How long something that is over is still told (a kind that is not listed is simply gone).
DAY = timedelta(days=1)
TOLD_FOR = timedelta(days=7)
TOLD = {**dict.fromkeys(CRIME, TOLD_FOR), "road_hazard": TOLD_FOR, "nature": TOLD_FOR, "scam": TOLD_FOR,
        "fire_collapse": DAY, "wildlife": DAY, "flood": 2 * DAY, "landslide": 2 * DAY}
CLEARED = DAY                                   # a crash on the road is no news after a day
# How long a lasting risk is believed without a new report of it. The others end by their own timetable.
KEPT = {"scam": 45 * DAY, "street_crime": 60 * DAY, "harassment": 60 * DAY, "violent_crime": 30 * DAY,
        "wildlife": 14 * DAY, "nature": 14 * DAY, "road_hazard": 14 * DAY, "landslide": 7 * DAY}
# Told in words even where it goes on: nobody walks around an illness or a bus that leaves from another stand.
IN_WORDS = {"health", "transport"}


WHO = ("night", "alone", "women", "foreigners", "children", "two-wheelers", "drivers", "walkers", "swimmers")


class Reading(BaseModel):
    """What a story says, answered by a model or, until then, by the word lists below."""
    state: Literal["on", "again", "once", "ahead", "talk"] = Field(
        "on", description="on: goes on until somebody mends, clears or ends it; again: happens there again and again; "
                          "once: happened and is over; ahead: announced for later; talk: no event")
    where: Literal["spot", "anywhere"] = "spot"
    visitor: bool = Field(True, description="a stranger who walks, drives or stays there could meet it")
    do: Literal["avoid", "careful", "know", "nothing"] = "avoid"
    who: list[str] = Field(default_factory=list, description="whom it concerns most: " + ", ".join(WHO))
    why: str = ""

    @field_validator("who", mode="before")
    @classmethod
    def _known(cls, v):
        said = [str(x).strip().lower() for x in ([v] if isinstance(v, str) else v or [])]
        return [x for x in dict.fromkeys(said) if x in WHO][:6]

    @field_validator("why", mode="before")
    @classmethod
    def _short(cls, v):
        return str(v or "")[:160]


@dataclass(frozen=True)
class Worth:
    outcome: Literal["zone", "past", "note", "nothing"]
    until: Optional[datetime] = None            # over by then, whatever the kind's usual timetable says
    mild: bool = False                          # asks for care, never for a detour
    failed: Optional[str] = field(default=None, compare=False)  # which of TESTS keeps it from being an area


# What a story must be to become an area, in the order in which it is asked, and what is said when it is not.
TESTS = {"event": ("Something happened", "Nothing happened there"), "visitor": ("A visitor can meet it", "No visitor can meet it"),
         "use": ("There is something to do about it", "Nothing to do about it"), "place": ("It belongs to one place", "It belongs to no place"),
         "lasts": ("It goes on, or comes back", "It is over"), "spot": ("The place is known well enough", "The place is not known well enough")}


def _nothing(failed: str) -> Worth:
    return Worth("nothing", failed=failed)


# ----------------------------------------------------------------------------------------- the word lists

def _words(*parts: str) -> re.Pattern:
    return re.compile(rf"\b(?:{'|'.join(parts)})", re.I)


_KIN = (r"(?:husband|wife|spouse|son|daughter|brother|sister|father|mother|uncle|nephew|cousin|relatives?|in-laws?|lover|partner|"
        r"(?:boy|girl)?friends?|room-?mates?|neighbou?rs?|colleagues?|co-?workers?|class-?mates?)\b")
_HARM = r"(?:kill(?:s|ed)?|stab(?:s|bed)?|attack(?:s|ed)?|murder(?:s|ed)?|beat(?:s|en)?|strangle[sd]?|hack(?:s|ed)?|cheat(?:s|ed)?)"
_PRIVATE = _words(rf"by (?:his |her |their )?(?:\w+ )?{_KIN}", rf"{_KIN} (?:kills?|stabs?|attacks?|murders?|strangles?|held|arrested|booked)\b",
                  rf"{_HARM} (?:his|her|their) (?:\w+ )?{_KIN}", r"dowry", r"domestic (?:violence|dispute)",
                  r"family (?:feud|dispute|quarrel)", r"(?:old|personal|past|previous) (?:rivalry|enmity|feud|grudge|dispute)",
                  r"rival gangs?", r"gang ?war", r"(?:property|land|money|business) (?:dispute|deal)", r"builder",
                  r"at (?:his|her|their) (?:home|house|flat|residence|apartment|office)", r"burgl",
                  r"(?:broke|break|broken) into (?:\w+ ){0,3}(?:house|flat|home|shop|office|apartment)",
                  r"(?:hostel|school|college|factory|construction site|under construction|mess)\b", r"workers? (?:dies?|died|killed|falls?)")
# "Near the school gate" only says where it is.
_BESIDE = _words(r"(?:near|outside|opposite|behind|beside|next to|in front of|close to) (?:[\w-]+ ){0,3}(?:hostel|school|college|factory|mess)")
_WHILE = r"(?:in|within|this|since) (?:\w+ ){0,2}(?:hours?|days?|weeks?|fortnight|months?)\b"
_SERIES = _words(rf"(?:third|fourth|fifth|sixth|seventh|eighth|ninth|tenth|\d+th) (?:[\w-]+ ){{1,9}}{_WHILE}",
                 rf"(?:three|four|five|six|seven|eight|nine|ten|a dozen|\d+) (?:[\w-]+ ){{0,3}}(?:thefts|robberies|snatchings|burglaries|assaults|"
                 rf"attacks|muggings|cases|incidents|complaints) (?:[\w-]+ ){{0,3}}?{_WHILE}",
                 r"every (?:day|night|evening|morning|week|weekend)\b", r"daily\b(?! wage)", r"nightly\b", r"often\b", r"frequent(?:ly)?\b",
                 r"regularly\b", r"repeated (?:thefts?|robber|snatch|incidents?|cases?|attacks?)", r"(?:series|spate|string|wave) of\b",
                 r"(?:rise|surge|spurt) in\b", r"(?:second|third|fourth|fifth|sixth|seventh|tenth|\d+(?:rd|th)) "
                 r"(?:crash|accident|death|drowning|tourist|visitor|victim|case|incident|attack)")
_REMOTE = _words(r"digital arrest", r"online\b", r"cyber", r"phone\b", r"(?:video|voice|what'?s ?app)[ -]?calls?\b", r"callers?\b", r"what'?s ?app",
                 r"telegram", r"sms\b", r"text messages?", r"otp\b", r"upi\b", r"phishing", r"links?\b", r"web ?(?:site|page)s?\b", r"apps?\b",
                 r"apk\b", r"sim (?:card|swap)", r"kyc\b", r"net ?banking", r"bank account", r"(?:credit|debit) card", r"parcel", r"courier",
                 r"electricity bill", r"social media", r"instagram", r"facebook", r"e-?mails?\b")
_MONEY = _words(r"invest", r"trad(?:er|ing)", r"share (?:market|trading)", r"stocks?\b", r"crypto", r"loan", r"matrimon", r"lottery", r"insurance",
                r"(?:\w+ )?job (?:offers?|racket|scam|fraud)", r"fake jobs?", r"part-?time (?:job|work)", r"chit fund", r"admission")
_MET = _words(r"tout", r"taxi", r"cabs?\b", r"autos?\b", r"rickshaw", r"guides?\b", r"tickets?\b", r"parking", r"overcharg", r"fleec", r"meters?\b",
              r"hotels?\b", r"lodges?\b", r"shops?\b", r"vendors?\b", r"hawkers?\b", r"stalls?\b", r"gem", r"handicraft", r"souvenir", r"tourists?\b",
              r"visitors?\b", r"pilgrims?\b", r"passengers?\b", r"travell?ers?\b", r"devotees?\b", r"temple", r"station\b", r"airport", r"bus stand",
              r"entry (?:fee|ticket)", r"donation", r"priest", r"money ?chang", r"currency exchange", r"fake police", r"toll\b")
_CRASH = _words(r"accident", r"crash", r"collision", r"collid", r"overturn", r"pile-?up", r"run over", r"mowed down", r"knocked down", r"hit by",
                r"hit-and-run", r"ramm?(?:ed|s|ing)\b", r"skid", r"topples?\b")
_HURT = _words(r"fell\b", r"falls? (?:from|into|off)", r"plung", r"drown", r"swept away", r"washed away", r"electrocut", r"slipped", r"dies?\b",
               r"died\b", r"dead\b", r"death", r"killed", r"injured", r"hurt\b", r"missing\b", r"bod(?:y|ies) (?:found|recovered)", r"rescued\b")
_HAS_WATER = _words(r"river", r"lake\b(?! road)", r"dam\b", r"weir", r"canal", r"waterfall", r"sea\b", r"beach", r"gorge", r"cliff", r"well\b")
_STAYS = _words(r"pothole", r"under repair", r"repair work", r"dug\b", r"cave[sd]?[ -]?in", r"sinkhole", r"black ?spot", r"blind (?:curve|turn)",
                r"unlit", r"no (?:street ?)?lights?", r"accident[- ]prone", r"strong currents?", r"high waves?", r"red flags?", r"banned",
                r"unsafe", r"damaged", r"loose (?:rocks?|boulders?|stones?)", r"oil (?:spill|slick)", r"debris", r"slippery")
_FORBIDDEN = _words(r"red flags?", r"banned\b", r"ban on\b", r"clos(?:ed|es)\b", r"prohibit")
_SHUT = _words(r"block(?:s|ed)\b", r"clos(?:ed|es|ure)\b", r"divert", r"diversion", r"another way", r"jam\b", r"stranded", r"traffic (?:hit|held)")
_BEAST = r"(?:leopard|tiger|elephant|tusker|bear|bison|gaur|boar|crocodile|snake|cobra|python|viper|monkey|animal)s?\b"
_TAKEN = r"(?:captur|caught|trapp|tranquil|rescu|relocat|releas|driven (?:back|away))\w*"
_OVER = _words(r"call(?:s|ed)? off", r"withdrawn", r"cancell?ed", r"postponed", r"re-?open(?:s|ed)?\b", r"open again", r"restored", r"resum(?:es|ed)",
               r"cleared\b", r"lifted\b", r"(?:has|have|had) been (?:repaired|fixed|mended)", r"reced", r"dous", r"extinguish", r"put out", r"contained",
               r"under control", r"back to normal", r"normalcy", r"hoax", r"false alarm", rf"{_BEAST}(?: \w+){{0,4}} {_TAKEN}",
               rf"{_TAKEN}(?: \w+){{0,3}} {_BEAST}")
_ENDS = {"fire_collapse", "wildlife"}           # these are told for a day when they are over; a road that is open again is not
_CAUGHT = _words(r"arrest", r"nabbed", r"nab\b", r"caught", r"busted", r"bust\b", r"detained", r"held\b")
_TALK = _words(r"court\b", r"sentence[sd]?\b", r"convict", r"acquit", r"verdict", r"charge ?sheet", r"bail\b", r"tribunal", r"per ?cent\b", r"statistics",
               r"data shows?", r"survey", r"awareness", r"inaugurat", r"anniversary", r"mock drill", r"opposition", r"minister", r"leaders? (?:warns?|says?)",
               r"(?:last|a) year\b(?! ago today)", r"demand(?:s|ed)? (?:action|answers|justice)")


def told(ev: Event) -> str:
    """The story in its own words: what was read from it, and what the papers wrote over it since."""
    heads = [x.get("title") or "" for x in (ev.sources or [])[-4:]]
    return " ".join([(ev.recurrence or {}).get("recurring") or "", ev.subtype or "", ev.summary or "", *heads])


def by_words(ev: Event, now: datetime) -> Reading:
    """The word lists' answer, for a story that no model has read yet."""
    text, cat = told(ev), ev.category
    story, private = ev.summary or "", _PRIVATE.search(_BESIDE.sub(" ", text))
    if (ev.time_start or now) > now:
        return Reading(state="ahead")
    if _TALK.search(story) and not _SERIES.search(story):
        return Reading(state="talk", visitor=False, do="nothing")
    if cat == "scam":
        if _MONEY.search(text):
            return Reading(state="once", where="anywhere", visitor=False, do="nothing")
        if _REMOTE.search(text):
            return Reading(state="again", where="anywhere", do="know")
        if private or not _MET.search(text):
            return Reading(state="once", visitor=False, do="nothing")
        return Reading(state="once" if _CAUGHT.search(text) else "again", do="careful")
    if private:
        return Reading(state="once", visitor=False, do="nothing")
    if cat in CRIME:
        return Reading(state="again" if _SERIES.search(text) and not _CAUGHT.search(text) else "once")
    if _OVER.search(text):
        return Reading(state="once", do="know")
    lasting = _STAYS.search(text) or _SERIES.search(text)
    if cat in ("road_hazard", "nature") and not lasting and (_CRASH.search(text) or _HURT.search(text)):
        return Reading(state="once", do="careful")
    mild = cat in ("road_hazard", "crowd") or (cat == "nature" and not _FORBIDDEN.search(text))
    return Reading(state="again" if _SERIES.search(text) else "on", do="careful" if mild else "avoid")


def was_a_crash(ev: Event) -> bool:
    """Vehicles on a road: gone with the wreck, while the water somebody fell into is still there."""
    text = told(ev)
    return ev.category == "road_hazard" and bool(_CRASH.search(text)) and not _HAS_WATER.search(text)


# ----------------------------------------------------------------------------------------- the conclusion

def reading_of(ev: Event) -> Optional[Reading]:
    """What a model read in this event, the newest first; None when none has yet."""
    for e in reversed(ev.evidence or []):
        if e.get("kind") == "worth":
            return Reading.model_validate({k: e[k] for k in Reading.model_fields if k in e})
    return None


def _told_for(outcome: str, start: datetime, span: timedelta, now: datetime, failed: str) -> Worth:
    return Worth(outcome, start + span, failed=failed) if now < start + span else _nothing(failed)


def decide(ev: Event, r: Reading, now: datetime, others: int = 0, wide: bool = False, newest: bool = True) -> Worth:
    """From what the story says to what the app does with it. [wide]: it concerns the whole town at once. [newest]: of the
    [others] and this one, this is the last."""
    start = ev.time_start or now
    last = max(start, ev.time_end or start)
    again = others + 1 >= PATTERN and newest
    if r.state == "talk":
        return _nothing("event")
    if not r.visitor:
        return _nothing("visitor")
    if r.do == "nothing" and not again:
        return _nothing("use")
    if r.where == "anywhere":
        return _told_for("note", start, TOLD_FOR, now, "place")
    if ev.category in IN_WORDS and not wide:
        return _told_for("note", last if r.state != "once" else start, TOLD_FOR, now, "place")
    if start > now:
        return Worth("zone")
    mild = r.do in ("careful", "know")
    if ev.category in CRIME:
        # One theft is no pattern, whoever says so: it takes the words of the story or three cases close together.
        if again or (r.state == "again" and _SERIES.search(told(ev))):
            return Worth("zone", last + KEPT[ev.category])
        fresh = start + (FRESH_GRAVE if ev.severity >= GRAVE else FRESH)
        if ev.category == "violent_crime" and now < fresh:
            return Worth("zone", fresh)
        return _told_for("past", start, TOLD_FOR, now, "lasts")
    if r.state == "once":
        held_up = start + (BLOCKED if _SHUT.search(told(ev)) else JAMMED)
        crash = was_a_crash(ev) and not _OVER.search(told(ev))
        if crash and now < held_up:
            return Worth("zone", held_up, mild)
        if again and case_of(ev) in ("crash", "fall"):
            return Worth("zone", last + BAD_SPOT, True)     # a bend, a ledge, a fall: the place itself is the reason
        if crash:
            return _told_for("past", start, CLEARED, now, "lasts")
        ended = bool(_OVER.search(told(ev)))
        if ended and ev.category not in _ENDS:
            return _nothing("lasts")            # the road is open, the water is gone: as if nothing had been
        if ev.category == "fire_collapse" and not ended and now < start + FRESH:
            return Worth("zone", start + FRESH)  # smoke, gas or a loose wall may still be there
        return _told_for("past", start, TOLD.get(ev.category, timedelta(0)), now, "lasts")
    keep = KEPT.get(ev.category)
    if keep and now >= last + keep:
        return _nothing("lasts")
    return Worth("zone", last + keep if keep else None, mild or ev.category == "scam")


def judge(ev: Event, now: datetime, by_authority: bool = False, others: int = 0, wide: bool = False, newest: bool = True) -> Worth:
    """[by_authority]: an official alert, or the police say so. [others]: different crimes of this kind close by lately."""
    if by_authority:
        return Worth("zone")
    return decide(ev, reading_of(ev) or by_words(ev, now), now, others, wide, newest)


# Papers file a mugging now under theft, now under violence: both are one kind here.
_ROBBED = _words(r"robb", r"snatch", r"loot", r"mugg", r"stole", r"steal", r"theft", r"thie", r"pickpocket", r"purse", r"wallet")
_KINDS = {"street_crime": ("street_crime", "violent_crime"), "violent_crime": ("street_crime", "violent_crime")}


CASES = {"theft": "thefts", "attack": "attacks", "harassment": "cases of harassment", "crash": "accidents", "fall": "accidents"}


def case_of(ev: Event) -> Optional[str]:
    """What it is a case of, when three of them in one place would say something about the place; None for everything else."""
    if ev.category in CRIME:
        return "harassment" if ev.category == "harassment" else "attack" if ev.category == "violent_crime" and not _ROBBED.search(told(ev)) else "theft"
    if was_a_crash(ev) or not _HURT.search(told(ev)):
        return "crash" if was_a_crash(ev) else None
    return {"road_hazard": "crash", "nature": "fall"}.get(ev.category)


@dataclass(frozen=True)
class Pattern:
    """Different cases of one kind in one place."""
    others: int = 0
    newest: bool = True                         # this one is the last of them: it carries the area, or three thefts were three areas
    first: Optional[datetime] = None
    case: Optional[str] = None

    @property
    def shown(self) -> bool:
        return self.case is not None and self.others + 1 >= PATTERN

    def in_words(self, now: datetime) -> str:
        """3 thefts reported here since October"""
        first = (self.first or now).astimezone(IST)
        days = (now - first).days + 1
        since = f"in {days} days" if 1 < days <= 21 else "today" if days <= 1 else \
            f"since {first:%B}" if first.month != now.astimezone(IST).month else f"since {first.day} {first:%B}"
        return f"{self.others + 1} {CASES[self.case]} reported here {since}"


def alike_near(ev: Event, near: list[Event], now: datetime) -> Pattern:
    """Those close by that are of the kind of [ev] and such that a visitor could meet them."""
    case, start = case_of(ev), ev.time_start or now
    same = [e for e in near if case_of(e) == case and (r := reading_of(e) or by_words(e, now)).visitor and r.state != "talk"]
    return Pattern(len(same), all((e.time_start or now, e.id or 0) <= (start, ev.id or 0) for e in same),
                   min([start, *(e.time_start or now for e in same)]), case)


async def others_near(s: AsyncSession, ev: Event, now: datetime) -> Pattern:
    """alike_near() over what was reported within PATTERN_M of [ev] in the last three months, over or not."""
    case = case_of(ev) if ev.geom is not None else None
    if case is None or shapes.area_m2(place := to_shape(ev.geom)) > PATTERN_M2:
        return Pattern()
    close = (Event.id != ev.id, Event.category.in_(_KINDS.get(ev.category, (ev.category,))), Event.status != "refuted",
             func.coalesce(Event.place_kind, "") != "city", Event.time_start > now - PATTERN_FOR, Event.time_start <= now,
             func.ST_DWithin(func.Geography(Event.geom), func.Geography(func.ST_GeomFromText(place.wkt, 4326)), PATTERN_M))
    n = int((await s.execute(select(func.count(Event.id)).where(*close))).scalar_one())
    if n + 1 < PATTERN:                          # the usual case: nothing to read
        return Pattern()
    return alike_near(ev, list((await s.execute(select(Event).where(*close).limit(60))).scalars().all()), now)
