"""Are two stories about the same thing? (design section 13)

Two thefts in one market are two events; one crash in four papers is one. Nearness in place and time alone never
joins two stories: their words must tell the same story, and another amount, age or animal speaks against it.
"""
from __future__ import annotations

import math
import re
from dataclasses import dataclass
from datetime import datetime
from functools import lru_cache
from typing import NamedTuple, Optional

from shapely.geometry.base import BaseGeometry

from ..geo import shapes

JOIN_AT = 0.55
NEAR_M, FAR_M = 300.0, 5000.0
SOON_H = 12.0

# How many hours apart two stories may be and still tell of one happening (papers follow a crime for a week, an
# animal stays around for two). Anything else is over within a day or two.
SPAN_H = {"violent_crime": 168, "street_crime": 168, "harassment": 168, "scam": 168, "wildlife": 336, "nature": 336,
          "health": 336, "landslide": 168, "road_hazard": 120, "fire_collapse": 72}
SPAN_DEFAULT_H = 36

# Of these there is hardly ever a second one at the same spot at the same time, however differently it is told.
SINGLE = {"landslide", "flood", "fire_collapse", "crowd", "nature", "road_hazard", "weather", "air"}

VICTIMS = {"violent_crime", "street_crime", "harassment", "scam"}


@dataclass(frozen=True)
class Story:
    texts: tuple[str, ...]                 # the first two tell it (summary, headline); later headlines count less
    category: str
    start: Optional[datetime] = None
    end: Optional[datetime] = None
    geom: Optional[BaseGeometry] = None    # None when only the town is known
    place: str = ""
    town: str = ""                         # the town's names: words every story there shares


_GROUPS = """
dead: dead die dies died kill kills killed killing death deaths fatal fatally succumbs succumbed deceased toll
hurt: hurt injured injures injure injury injuries wounded
crash: crash crashes crashed collision collides collided ram rams rammed hit hits accident accidents mishap pileup
truck: truck trucks lorry lorries tipper
bike: bike bikes biker bikers motorcycle motorcycles motorcyclist scooter scooterist twowheeler
auto: auto autos autorickshaw rickshaw
elephant: elephant elephants tusker tuskers jumbo jumbos makhna
leopard: leopard leopards panther panthers
gaur: gaur gaurs bison bisons
tiger: tiger tigers tigress
bear: bear bears
snake: snake snakes python cobra
monkey: monkey monkeys macaque macaques
dog: dog dogs stray strays
theft: theft thefts thief thieves steal steals stole stolen stealing burglary burgled burglars robbery robberies rob
 robbed robbing robber robbers loot looted looting snatch snatched snatching snatcher snatchers pickpocket pickpockets
cheat: cheat cheated cheating cheats dupe duped dupes duping fraud frauds fraudster fraudsters scam scams scammed
 scammer scammers swindle swindled con conned lose loses lost losing
arrest: arrest arrested arrests arresting held nab nabs nabbed booked detained custody
murder: murder murdered murders stab stabbed stabbing hacked
police: police cop cops policeman policemen
protest: protest protests protesters protestors protesting agitation demonstration dharna rally march procession
strike: strike strikes bandh hartal shutdown
rain: rain rains rainfall downpour showers rainy
flood: flood floods flooded flooding inundated inundation inundates waterlogging waterlogged submerged
slide: landslide landslides landslip landslips mudslide mudslides rockfall rockslide
closed: closed close closes closure shut blocked block blocks suspended suspend cancelled canceled cancels ban banned
fire: fire fires blaze inferno gutted
crowd: crowd crowds crowded rush
electrocute: electrocuted electrocution electrocute electrocutes
wed: wedding weddings marriage marriages married marry marries wed
us: us american americans
man: man men male youth youths boy boys
woman: woman women female girl girls
tourist: tourist tourists visitor visitors traveller travellers traveler travelers
"""
_SAME = {w: head.strip() for line in _GROUPS.replace("\n ", " ").strip().splitlines()
         for head, words in [line.split(":")] for w in words.split()}
ANIMALS = {"elephant", "leopard", "gaur", "tiger", "bear", "snake", "monkey", "dog", "crocodile", "boar"}
DISEASES = {"dengue", "cholera", "nipah", "malaria", "typhoid", "chikungunya", "covid", "mpox", "rabies", "measles",
            "jaundice", "hepatitis", "influenza", "h1n1"}
# Words that every story of a kind shares: they hardly tell one from another.
_COMMON = set("""dead hurt crash theft cheat arrest murder police protest strike rain flood slide closed fire crowd man
woman tourist person people persons local locals resident residents victim victims case cases incident incidents alert
alerts warning road roads highway street traffic vehicle vehicles town city village district area areas state tamil
nadu kerala karnataka maharashtra india indian government govt official officials department night morning evening
daily several many injuries family report reports reported probe search team wild animal""".split())
_STOP = set("""a an the of in on at to for from by with and or as is are was were be been being has have had it its
this that these those after before during over under near into out off up down amid against who whom which while when
where how why what will would can could may might set say says said new more most another one also not no than their
his her him they he she we our you your via due about between around across yet still again all some any other others
then there here just only very vs per via old year years month months week weeks day days hour hours today tomorrow
yesterday monday tuesday wednesday thursday friday saturday sunday lakh lakhs crore crores rs inr""".split())
_NUMBERS = {w: str(n) for n, w in enumerate("two three four five six seven eight nine ten eleven twelve".split(), 2)}
_MONTH = r"(?:jan|feb|mar|apr|may|jun|jul|aug|sep|sept|oct|nov|dec)[a-z]*"
_DATE = re.compile(rf"\b\d{{1,2}}(?:st|nd|rd|th)?\s+{_MONTH}\b|\b{_MONTH}\.?\s+\d{{1,2}}(?:st|nd|rd|th)?\b", re.I)
_MONEY = re.compile(r"(?:(?:\brs\.?|\binr|\u20b9)\s*)([\d,]*\.?\d+)\s*(crores?|cr|lakhs?|k)?\b"
                    r"|\b([\d,]*\.?\d+)\s*(crores?|lakhs?)\b", re.I)
_AGE = re.compile(r"\b(\d{1,2})[- ]?(?:years?|yrs?)[- ]?old\b|\baged\s+(\d{1,2})\b", re.I)
_SPLIT = re.compile(r"[\s,;:!?()\[\]{}\"'“”‘’|/\\\-–—…&]+|\.(?=\s|$)|(?<=\D)\.(?=\D)")


class _Told(NamedTuple):
    words: dict[str, float]
    amounts: frozenset
    ages: frozenset


def _rupees(n: str, unit: Optional[str]) -> float:
    v = float(n.replace(",", "") or 0)
    u = (unit or "").lower()
    return v * (1e7 if u.startswith("cr") else 1e5 if u.startswith("lakh") else 1e3 if u == "k" else 1)


def _plain(w: str) -> str:
    if w in _SAME:
        return _SAME[w]
    if len(w) >= 6 and w.isascii():
        return re.sub(r"(ing|ed|es|s)$", "", w)
    return w


@lru_cache(maxsize=8192)
def _told(text: str) -> _Told:
    t = _DATE.sub(" ", (text or "").lower().replace("u.s.", "us"))
    amounts = frozenset(_rupees(m[1] or m[3], m[2] or m[4]) for m in _MONEY.finditer(t))
    t = _MONEY.sub(" ", t)
    ages = frozenset(int(m[1] or m[2]) for m in _AGE.finditer(t))
    t = _AGE.sub(" ", t)
    words: dict[str, float] = {}
    for raw in _SPLIT.split(t):
        w = _NUMBERS.get(raw, raw).strip(".")
        if not w or w in _STOP or (len(w) < 3 and not w.isdigit() and w != "us"):
            continue
        w = _plain(w)
        # "2 killed" is in many stories, "16 men" in one.
        words[w] = (0.8 if int(w) >= 5 else 0.3) if w.isdigit() else 0.2 if w in _COMMON else 1.0
    for a in ages:
        words[f"age {a}"] = 1.0
    return _Told(words, amounts, ages)


def _alike_words(a: dict[str, float], b: dict[str, float], skip: set[str]) -> float:
    wa, wb = ({k: v for k, v in x.items() if k not in skip} for x in (a, b))
    sa, sb = sum(wa.values()), sum(wb.values())
    shared = sum(v for k, v in wa.items() if k in wb)
    if not shared:
        return 0.0
    low = min(sa, sb)
    # Two telling words at least, before sharing them means much.
    return (0.6 * shared / low + 0.4 * shared / (sa + sb - shared)) * min(1.0, low / 2.0)


def _wide(g: BaseGeometry) -> bool:
    x0, y0, x1, y1 = g.bounds
    return math.hypot((x1 - x0) * math.cos(math.radians(y0)), y1 - y0) * 111_320 > 1500


def place_score(a: Story, b: Story) -> float:
    """1 at the same spot, 0 from 5 km; a third when one of them names only the town."""
    if a.geom is None or b.geom is None:
        return 0.35
    d = shapes.distance_m(a.geom, b.geom)
    if d >= FAR_M:
        return 0.0
    p = 1.0 if d <= NEAR_M else 1.0 - math.log(d / NEAR_M) / math.log(FAR_M / NEAR_M)
    return p * (0.75 if _wide(a.geom) or _wide(b.geom) else 1.0)


def time_score(a: Story, b: Story) -> float:
    """1 within half a day, falling to 0 where papers stop telling of the same happening."""
    if a.start is None or b.start is None:
        return 0.5
    gap = max((b.start - (a.end or a.start)).total_seconds(), (a.start - (b.end or b.start)).total_seconds(), 0) / 3600
    limit = max(SPAN_H.get(a.category, SPAN_DEFAULT_H), SPAN_H.get(b.category, SPAN_DEFAULT_H))
    return 1.0 if gap <= SOON_H else max(0.0, 1.0 - (gap - SOON_H) / (limit - SOON_H))


def _names(text: str) -> set[str]:
    return {k for k in _told(text).words if not k.isdigit()}


def _clash(a: Story, b: Story) -> float:
    """What speaks against one story: another amount, age or victim (1 = nothing does)."""
    ta, tb = ([_told(t) for t in s.texts[:2]] for s in (a, b))
    f = 1.0
    ma, mb = (set().union(*(t.amounts for t in x)) for x in (ta, tb))
    if ma and mb and not any(abs(x - y) <= 0.12 * max(x, y) for x in ma for y in mb):
        f *= 0.55
    aa, ab = (set().union(*(t.ages for t in x)) for x in (ta, tb))
    if aa and ab and not aa & ab:
        f *= 0.7
    if a.category in VICTIMS and b.category in VICTIMS:
        who = [{w for t in x for w in ("man", "woman") if w in t.words} for x in (ta, tb)]
        if len(who[0]) == len(who[1]) == 1 and who[0] != who[1]:
            f *= 0.8
    return f


def alike(a: Story, b: Story) -> float:
    """0 to 1: how surely two stories tell of the same happening. They are joined at JOIN_AT."""
    t = time_score(a, b)
    if t <= 0:
        return 0.0
    skip = _names(a.town) | _names(b.town)
    if a.geom is not None and b.geom is not None:
        skip |= _names(a.place) | _names(b.place)      # the place is counted by its distance
    w = max((_alike_words(_told(x).words, _told(y).words, skip) * (1.0 if i < 2 and j < 2 else 0.85)
             for i, x in enumerate(a.texts) if x for j, y in enumerate(b.texts) if y), default=0.0)
    p = place_score(a, b)
    if a.category == b.category:
        kinds = ANIMALS if a.category == "wildlife" else DISEASES if a.category == "health" else None
        if kinds:
            ka, kb = ({k for x in s.texts for k in _told(x).words if k in kinds} for s in (a, b))
            if ka and kb and not ka & kb:
                return 0.0                             # an elephant is not the leopard
            if ka & kb and p >= 0.4:
                w = max(w, 0.6)
        elif a.category in SINGLE and p >= 0.6 and t >= (0.5 if a.category == "landslide" else 1.0):
            w = max(w, 0.45)
    s = 0.5 * w + 0.3 * p + 0.2 * t
    if w < 0.2:
        s = min(s, 0.5)
    return round(min(1.0, s * _clash(a, b)), 3)
