"""What somebody wants made of their trip, said in their own words: "a 15 second story of today, no faces" (chat tool make_media).

Here it is only worked out what the wish is about: which trip, day, town or place of their plan, as far as it is behind them, and whether
the look they asked for can be made of it. The phone makes it from the photos on it (features/flex/); nothing is posted by itself."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta
from typing import Any, Optional

from ..cities import norm
from ..geo.names import same_place
from ..plans.when import _TODAY, _TOMORROW, _WEEKDAYS, _words
from ..trips.plan import Item, at, day_of, has_time
from ..trips.split import Trip, called, ends

KINDS = ("story", "post", "film", "book")
# The templates of the app, by the word a model chooses them by. film and beat only exist as films.
STYLES = {
    "clean": "one large photo with the name", "four": "four photos", "pile": "prints thrown on a table", "strip": "photo booth strips",
    "cover": "magazine cover", "postcard": "postcard", "route": "their way on a map", "numbers": "the trip in numbers",
    "film": "map film: the way draws itself, photos come up", "beat": "fast cuts of many photos", "pass": "boarding pass", "stamps": "passport stamps",
    "tickets": "torn tickets of the places", "scrap": "scrapbook page",
}
FILMS = ("film", "beat")
PEOPLE = ("any", "us", "none")
FOCUS = ("views", "people", "food", "details", "road")
MOODS = ("bright", "dark", "warm", "old")
PACES = ("now", "soon", "best")
SHORTEST, LONGEST = 6, 30                                # seconds of a film


# ---- what the words themselves say ------------------------------------------------------------------------
# A quick model forgets half of a wish now and then, or adds to it. What is said plainly counts, whatever it made of it.

_BEFORE = re.compile("(?:" + _words("yesterday yday last_night बीता_कल காலை_நேற்று நேற்று నిన్న ನಿನ್ನೆ ഇന്നലെ গতকাল গতকালের ગઈકાલ ਬੀਤੇ_ਕੱਲ੍ਹ ଗତକାଲି காலையில்_நேற்று") + "|"
                     # In Hindi, Urdu, Punjabi and Gujarati one word is both days; what is to be shown lies behind them.
                     + _words("kal कल काल ਕੱਲ੍ਹ ਕੱਲ کل") + ")", re.I)
_THIS = re.compile(_TODAY, re.I)
_AHEAD = re.compile(_TOMORROW, re.I)
_POSTED = re.compile(r"\b(?:post|share|upload|send|put)(?:ing)? (?:it|this|them) (?:up )?(?:today|tonight|on \w+day)\b", re.I)
_FACELESS = re.compile(r"\b(?:no|without|w/o|hide|minus|not any)(?: (?:any|the|our|my|showing|of|other))* (?:faces?|people|persons?|humans?|selfies?)\b|\bfaceless\b|"
                       r"\b(?:chehr[ae]|face|faces|log)\w* (?:nahi+n?|mat|na)\b|\bbina (?:chehr|face|log)\w*|(?:बिना|विना) (?:चेहर|लोग|फेस)|(?:चेहर|फेस)\S* (?:नहीं|नको|मत|नाही)|முகம் (?:இல்லாமல்|வேண்டாம்)", re.I)
_LONG = re.compile(r"\b(\d{1,3})\s*[- ]?(?:s|secs?|seconds?|सेकंड|सेकेंड|வினாடி|సెకన్ల?)(?![a-z])", re.I)
_MOVES = re.compile(r"\b(?:reels?|videos?|films?|movies?|clips?|shorts?)\b|वीडियो|विडियो|व्हिडि|रील|வீடியோ|ரீல்|వీడియో|ವೀಡಿಯೊ|വീഡിയോ|ভিডিও", re.I)
_BOOK = re.compile(r"\b(?:trip|travel|photo|picture|memor(?:y|ies)|holiday|journey)s? ?(?:book|album)s?\b|\b(?:book|album|pdf) (?:of|from|out of|with) (?:my|our|the|this|all)\b|"
                   r"\b(?:in|into|as|like) (?:an? )?(?:book|album)\b|फ़?ोटो ?बुक|एल्बम|अल्बम|ஆல்பம்|ఆల్బమ్|ആൽബം|অ্যালবাম|આલ્બમ", re.I)
_PATIENT = re.compile(r"\bno (?:hurry|rush)\b|\btake your time\b|\b(?:really|very|super|extra) (?:nice|good|great|beautiful)\b|\bthe best\b|\bwhenever\b|\baa?ram se\b|आराम से", re.I)
_QUICK = re.compile(r"\b(?:quick(?:ly)?|asap|right now|fast|jaldi|in a hurry)\b|जल्दी|लवकर", re.I)
# What somebody says who has a look in mind.
_LOOKS = {k: re.compile(v, re.I) for k, v in {
    "clean": r"\b(?:one|single|1|big|large|simple|minimal|clean)\b", "four": r"\b(?:four|4|collage|grid)\b|कोलाज", "pile": r"\b(?:polaroids?|prints?|pile|instant|scattered|table)\b",
    "strip": r"\b(?:strips?|booth)\b", "cover": r"\b(?:magazine|cover)\b", "postcard": r"\bpost ?cards?\b", "route": r"\b(?:maps?|route|way|path|naksha)\b|नक्श|नकाशा|வரைபட",
    "numbers": r"\b(?:numbers?|stats?|statistics|km|kilomet\w+|how (?:far|many|much))\b", "film": r"\b(?:maps?|route|way|path|naksha)\b|नक्श|नकाशा|வரைபட",
    "beat": r"\b(?:beat|cuts?|fast|trendy|music|many photos|all photos)\b", "pass": r"\b(?:boarding|pass)\b", "stamps": r"\b(?:stamps?|passport)\b",
    "tickets": r"\btickets?\b", "scrap": r"\b(?:scrap ?(?:book)?|journal|diary|hand ?made)\b"}.items()}
_SURE = ("four", "pile", "cover", "postcard", "pass", "stamps", "scrap")


_MAKE = re.compile(r"\b(?:make|create|build|put (?:\w+ ){0,5}together|prepare|generate|design|turn|want|need|give me|ban(?:a|va|wa)\w*)\b|बना|बनव|உருவாக்|செய்|తయారు|చేయ|చెయ్|ಮಾಡ|ഉണ്ടാക്ക|বানা|"
                   r"তৈরি|બનાવ|ਬਣਾ", re.I)
_MEDIA = re.compile(r"\b(?:stor(?:y|ies)|(?:whats ?app|insta\w*|wa|my) status|reels?|videos?|films?|movie|clips?|shorts|collage|scrap ?book|post ?card|insta\w* post|photo dump|travel dump)\b|"
                    r"स्टोरी|रील|वीडियो|विडियो|व्हिडि|ஸ்டோரி|ரீல்|வீடியோ|స్టోరీ|రీల్|వీడియో|ಸ್ಟೋರಿ|ರೀಲ್|ವಿಡಿಯೋ|ವೀಡಿಯೊ|സ്റ്റോറി|റീൽ|വീഡിയോ|স্টোরি|রিল|ভিডিও|સ્ટોરી|રીલ|વિડિયો|વીડિયો|ਸਟੋਰੀ|ਰੀਲ|ਵੀਡੀਓ", re.I)
# Questions, tales, calls, and trips only a model can tell apart.
_OTHER = re.compile(r"\bhow (?:do|does|can|could|should|to)\b|\btell me\b|\bstor(?:y|ies) (?:behind|about an?\b)|\bvideo call|\byou ?tube\b|\bwatch\b|\b(?:buy|purchase|shop)\b|\b(?:see|catch|book) (?:a|the|some) (?:movie|film|reel|video)|\bwhich\b|\bwhat\b|\bcan i\b|\bpermi(?:t|ssion)|"
                    r"\b(?:last|previous|earlier|old|pichh?l\w+) (?:trip|tour|holiday|journey|vacation)\b|पिछल|मागच्या", re.I)


def plain(said: str) -> bool:
    """Whether a message can only mean that something is to be made: then the card is ready before a model writes about it."""
    return bool(_MAKE.search(said) and (_MEDIA.search(said) or _BOOK.search(said)) and not _OTHER.search(said))


def named(said: str, trips: list[tuple[Trip, bool]]) -> Optional[str]:
    """The sight or town of their trips that stands in the message, the longest name first."""
    text = norm(said)
    names = {x for t, _ in trips for it in t.items for x in ([it.place.name] if it.kind == "visit" and it.place else []) + _towns(it)}
    return next((x for x in sorted(names, key=len, reverse=True) if len(norm(x)) > 3 and norm(x) in text), None)


def heard(said: str, english: str, now: datetime, got: dict[str, Any], before: str = "") -> dict[str, Any]:
    """What a model made of the wish, [got], put right by the words of it: [said] as they wrote it, [english] what the first look read,
    [before] their messages before it, to which "and 20 seconds long" belongs."""
    out, text = dict(got), f"{said} {english}"
    wider = f"{before} {text}"
    if not said.strip():
        return out
    days = _POSTED.sub(" ", said)
    if not out.get("day") and not out.get("trip"):
        if _THIS.search(days):
            out["day"] = now.date().isoformat()
        elif _BEFORE.search(days):
            out["day"] = (now.date() - timedelta(days=1)).isoformat()
        elif (i := next((i for i, rx in enumerate(_WEEKDAYS) if rx.search(days)), None)) is not None and not _AHEAD.search(days):
            out["day"] = (now.date() - timedelta(days=(now.weekday() - i) % 7)).isoformat()
    if _FACELESS.search(text):
        out["people"] = "none"
    if m := _LONG.search(text):
        out["seconds"] = float(m[1])
    elif not re.search(r"\d|minute|second", wider):
        out["seconds"] = None
    if _MOVES.search(text):
        out["kind"] = "film"
    elif _BOOK.search(text):
        out["kind"] = "book"
    if said.isascii() or english:                       # else the look may have been named in a word that stands on no list here
        if out.get("style") in _LOOKS and not _LOOKS[out["style"]].search(wider):
            out["style"] = None
        if not out.get("style") and len(named := [k for k in _SURE if _LOOKS[k].search(text)]) == 1:
            out["style"] = named[0]
        out["pace"] = "best" if _PATIENT.search(text) else "now" if _QUICK.search(text) else None
    return out


class Nothing(Exception):
    """There is nothing to make it of; says why, for the model that answers."""


@dataclass
class About:
    trip: Trip
    label: str
    items: list[Item] = field(default_factory=list)      # what is behind them of it, in order
    whole: bool = True
    closed: bool = False

    @property
    def places(self) -> list[str]:
        return list(dict.fromkeys(it.place.name for it in self.items if it.kind == "visit" and it.place))

    @property
    def days(self) -> tuple[Optional[date], Optional[date]]:
        days = [d for d in map(_day, self.items) if d]
        return (min(days), max(days)) if days else (None, None)

    @property
    def when(self) -> str:
        a, b = self.days
        if a is None:
            return ""
        if a == b:
            return f"{a:%a} {a.day} {a:%b}"
        return f"{a.day} to {b.day} {b:%b}" if a.month == b.month else f"{a.day} {a:%b} to {b.day} {b:%b}"


def _day(it: Item) -> Optional[date]:
    return day_of(it.actual_start or it.start) or day_of(it.end)


def _been(it: Item, now: datetime, here: bool = False) -> bool:
    """[here]: also where they are right now."""
    if it.status == "cancelled" or it.state in ("skipped", "missed"):
        return False
    since = at(it.start)
    if it.state == "done" or here and has_time(it.start) and since is not None and since <= now:
        return True
    return (end := ends(it)) is not None and end <= now


def _behind(items: list[Item], now: datetime, here: bool = False) -> list[Item]:
    return [it for it in items if _been(it, now, here)]


def _towns(it: Item) -> list[str]:
    return [t for s in (it.place, it.to) if s for t in (s.city, s.name if it.kind == "travel" else None) if t]


def _is_town(said: str, it: Item) -> bool:
    return any(norm(said) == norm(t) for t in _towns(it))


def about(trips: list[tuple[Trip, bool]], now: datetime, *, trip: Optional[str] = None, day: Optional[str] = None,
          place: Optional[str] = None) -> About:
    """What they mean. [trips]: those of the plan, then the closed ones, the newest first, each with whether it is closed."""
    ready = [(t, closed) for t, closed in trips if closed or _behind(t.items, now, here=True)]
    if not ready:
        soon = next((it for t, _ in trips for it in t.items if it.kind == "visit" and it.place and not _been(it, now)), None)
        raise Nothing("Nothing on their plan is behind them yet, so there are no photos of it." +
                      (f" Next is {soon.place.name}: photo ideas for it are on its card in the trip." if soon else
                       " The trip has to hold the places they went to; offer to add them."))
    if trip and (named := [x for x in ready if _is_trip(trip, x[0])]):
        ready = named
        place = None if place and norm(place) == norm(trip) else place
    elif trip and not place:
        place, trip = trip, None                         # "the Ooty trip" of a longer one: the days there
    if place:
        return _at_place(ready, now, place, day_of(day), [it for t, closed in trips if not closed for it in t.items])
    if when := day_of(day):
        for t, closed in ready:
            if items := [it for it in _behind(t.items, now, here=True) if _day(it) == when and it.kind != "stay"]:
                a = About(t, f"{when:%a} {when.day} {when:%b}", items, whole=False, closed=closed)
                return a
        raise Nothing(f"Nothing on their plan was on {when:%A}, {when.day} {when:%B}. The days there are: {_days(ready, now)}.")
    t, closed = ready[0]
    return About(t, called(t), _behind(t.items, now, here=True), closed=closed)


def _is_trip(said: str, t: Trip) -> bool:
    name = re.sub(r"\b(?:the|my|our|last|trip|to|holiday|vacation|tour)\b", " ", said.lower())
    return bool(norm(name)) and (norm(name) == norm(called(t)) or bool(t.title) and norm(name) in norm(t.title))


def _at_place(ready: list[tuple[Trip, bool]], now: datetime, said: str, day: Optional[date], plan: list[Item]) -> About:
    def meant(it: Item) -> bool:
        return it.kind == "visit" and it.place is not None and same_place(said, it.place.name, it.place.city)
    for t, closed in ready:
        there = [it for it in _behind(t.items, now, here=True) if day is None or _day(it) == day]
        # "Ooty" is the town, not the lake that is named after it.
        if town := [it for it in there if it.kind != "stay" and _is_town(said, it)]:
            whole = day is None and len({norm(x) for it in there for x in _towns(it)}) == 1
            return About(t, called(t) if whole else said.strip()[:60], there if whole else town, whole=whole, closed=closed)
        if it := next((it for it in reversed(there) if meant(it)), None):
            return About(t, it.place.name, [it], whole=False, closed=closed)
    if ahead := next((it for it in plan if meant(it) and it.state is None), None):
        raise Nothing(f"{ahead.place.name} is still ahead of them" + (f" ({_day(ahead):%A})" if _day(ahead) else "") +
                      ", so there are no photos of it. Photo ideas for it are on its card in the trip.")
    raise Nothing(f"They have not been to {said} on any trip in the app. Places that are behind them: "
                  + ", ".join([p for t, _ in ready for p in About(t, "", _behind(t.items, now, here=True)).places][:10]) + ".")


def _days(ready: list[tuple[Trip, bool]], now: datetime) -> str:
    days = sorted({d for t, _ in ready[:2] for it in _behind(t.items, now, here=True) if it.kind != "stay" and (d := _day(it))}, reverse=True)
    return ", ".join(f"{d:%a} {d.day} {d:%b}" for d in days[:8]) or "none"


def style(said: Optional[str], kind: str, a: About) -> tuple[Optional[str], Optional[str]]:
    """The template that can really be made of it, and what to say when it is another one than they asked for."""
    if said not in STYLES:
        return None, None
    rides = [it for it in a.items if it.kind == "travel" and it.origin and it.to]
    points = [it for it in a.items if it.kind == "visit" and it.place and it.place.lat is not None]
    if said == "pass" and not rides:
        return None, "A boarding pass needs a journey in it; another look is used."
    if said in ("stamps", "tickets", "numbers") and len(a.places) < 2:
        return None, "That look needs two places or more; another one is used."
    if said in ("route", "film") and len(points) + len(rides) < 2:
        return None, "A map needs two places or more; another look is used."
    if said in FILMS and kind != "film":
        return said, "This look is always a film."
    return said, None


def seconds(said: Optional[float], kind: str) -> tuple[Optional[int], Optional[str]]:
    if not said or kind != "film":
        return None, None
    n = max(SHORTEST, min(LONGEST, round(said)))
    return n, None if n == round(said) else f"Films here are {SHORTEST} to {LONGEST} seconds long, so it will be {n}."
