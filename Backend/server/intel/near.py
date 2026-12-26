"""What is really nearest (design section 9): one service for the chat, the map, Home and Help.

Google knows the shops of India best. Our own table (OpenStreetMap and the city guides) knows toilets and what Google
misses, and still answers when Google does not. Both are asked from the exact position and joined by name and distance,
then the first few get their real walk. Google's texts are passed on, never stored.
"""
from __future__ import annotations

import logging
import math
import re
from dataclasses import asdict, dataclass, field
from datetime import datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.ext.asyncio import AsyncSession

from .cities import km
from .geo import google
from .geo.names import similar
from .kb import medical, pictures, serves
from .kb.guide import SERVICE
from .me.taste import DIMENSIONS, Taste, Thing, fit
from .models import Place
from .small import heads

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))


@dataclass(frozen=True)
class Kind:
    label: str                       # over the list: "Medical shops"
    icon: str                        # a name the app draws (cardIcon)
    says: str                        # what people call it (regex)
    google: tuple[str, ...] = ()     # Google's place types; without any it is searched by [ask]
    own: tuple[str, ...] = ()        # categories of our own table
    ask: str = ""
    full: bool = False               # whether it is open, its phone or its rating decides
    good: bool = False               # a good one close by is wanted, not simply the closest
    far_m: int = 5000


_FOOD = r"(?: (?:food|restaurants?|meals?|thalis?|hotels?|places?|eatery|lunch|dinner|breakfast))*"
KINDS: dict[str, Kind] = {
    "pharmacy": Kind("Medical shops", "local_pharmacy", r"medical(?:s| shops?| stores?)?|medicines?|pharmac(?:y|ies)|chemists?|drug ?stores?",
                     ("pharmacy", "drugstore"), ("pharmacy",), full=True),
    "hospital": Kind("Hospitals", "local_hospital", r"(?:emergency |govt |government )?hospitals?(?: with emergency)?|emergency (?:ward|room|care)|casualty",
                     ("hospital", "general_hospital"), ("hospital",), full=True, far_m=15000),
    "clinic": Kind("Doctors and clinics", "medical_services", r"(?:medical |health )?(?:clinics?|centres?|centers?)|doctors?|physicians?",
                   ("medical_clinic", "medical_center", "doctor"), ("clinic",), full=True, far_m=8000),
    "police": Kind("Police", "local_police", r"police(?: stations?| chowkis?| posts?| booths?)?|cops?", ("police",), ("police",), full=True, far_m=15000),
    "atm": Kind("ATMs", "local_atm", r"atms?|cash ?(?:machines?|points?)|cash", ("atm",), ("atm",)),
    "exchange": Kind("Money exchange", "currency_rupee", r"(?:currency|money|foreign|forex) ?(?:exchange|changers?)?|forex", ask="currency exchange", full=True, far_m=10000),
    "toilets": Kind("Toilets", "wc", r"(?:public |clean )?(?:toilets?|washrooms?|bathrooms?|rest ?rooms?|loos?|wc|urinals?)", ("public_bathroom",), ("toilets",)),
    "shop": Kind("Shops for water and snacks", "storefront", r"(?:drinking )?water(?: bottles?)?|grocer(?:y|ies)|super ?markets?|kirana|general|provisions?|marts?|snacks?|convenience",
                 ("convenience_store", "grocery_store", "supermarket", "general_store"), full=True),
    "fuel": Kind("Petrol pumps", "local_gas_station", r"petrol|diesel|cng|fuel|gas(?: stations?)?|pumps?|filling stations?", ("gas_station",), ("fuel",), full=True, far_m=15000),
    "ev": Kind("EV charging", "local_gas_station", r"ev|electric (?:vehicle|car|scooter)|charging(?: stations?| points?)?|chargers?", ("electric_vehicle_charging_station",), far_m=15000),
    "repair": Kind("Vehicle repair", "speed", r"(?:car|bike|scooter|vehicle|tyre|tire|puncture)? ?(?:repairs?|mechanics?|garages?|punctures?)|service (?:centre|center)", ("car_repair",), full=True, far_m=10000),
    "veg": Kind("Vegetarian food", "restaurant", rf"(?<!non )(?<!non-)(?:pure |jain |satvik |only )?(?:veg|vegetarian|vegan|veggie|jain)\b{_FOOD}",
                ("vegetarian_restaurant", "vegan_restaurant"), full=True, good=True),
    "food": Kind("Places to eat", "restaurant", r"restaurants?|food(?: places?| courts?)?|eat(?:ing)?|eater(?:y|ies)|lunch|dinner|breakfast|meals?|dhabas?|thalis?", ("restaurant",), full=True, good=True),
    "tea": Kind("Tea and coffee", "restaurant", r"tea|chai|coffee|caf[eé]s?|stalls?", ("tea_house", "cafe", "coffee_shop"), full=True, good=True),
    "bakery": Kind("Bakeries and sweets", "restaurant", r"baker(?:y|ies)|cakes?|sweets?|desserts?|ice ?creams?|mithai", ("bakery", "dessert_shop", "ice_cream_shop"), full=True, good=True),
    "phone": Kind("Mobile shops", "phone_android", r"(?:mobile|cell|phone|sim)(?: cards?| phones?| recharge| repairs?| chargers?)?|recharge|power ?banks?", ("cell_phone_store",), full=True),
    "hotel": Kind("Places to stay", "hotel", r"hotels?|lodges?|lodging|guest ?houses?|rooms?|resorts?|home ?stays?|(?:place to )?stay", ("lodging",), ("accommodation",), full=True, good=True),
    "hostel": Kind("Hostels", "hotel", r"hostels?|dorm(?:s|itor(?:y|ies))?|backpackers?", ("hostel",), full=True, good=True, far_m=8000),
    "luggage": Kind("Luggage storage", "shopping_bag", r"(?:left )?luggage(?: storage| lockers?| rooms?)?|cloak ?rooms?|lockers?|bags?(?: storage)?", ask="luggage storage cloak room", full=True, far_m=10000),
    "laundry": Kind("Laundry", "storefront", r"laundr(?:y|ies)|laundromats?|dry ?clean(?:ers?|ing)?|dhobis?|wash(?:ing)? clothes", ("laundry",), full=True),
    "bus": Kind("Bus stops", "directions_bus", r"bus(?:es)?(?: stands?| stops?| stations?| depots?)?", ("bus_station", "bus_stop"), ("transport",)),
    "taxi": Kind("Auto and taxi stands", "directions_bus", r"(?:auto|taxi|cab|rickshaw)s?(?: rickshaws?| stands?)?", ("taxi_stand",)),
    "station": Kind("Stations", "directions_bus", r"(?:railway |train |metro )?stations?|trains?|railways?|metro", ("train_station", "subway_station"), ("transport",), far_m=30000),
    "parking": Kind("Parking", "straighten", r"(?:car |bike )?parking(?: lots?)?", ("parking",)),
    "information": Kind("Tourist information", "info", r"tourist (?:offices?|info(?:rmation)?(?: cent(?:re|er)s?)?|help ?desks?)|information(?: cent(?:re|er)s?| desks?)?",
                        ("tourist_information_center", "visitor_center"), ("information",), full=True, far_m=10000),
    "sight": Kind("Places to see", "place", r"sights?|sight ?seeing|attractions?|monuments?|tourist (?:spots?|attractions?)|(?:things|places) to (?:see|visit|do)|visit",
                  ("tourist_attraction", "museum", "historical_landmark", "monument"), full=True, good=True, far_m=6000),
    "view": Kind("Viewpoints", "landscape", r"view ?points?|views?|look ?outs?|sun ?(?:sets?|rises?)(?: points?| views?)?|(?:photo|scenic)(?: spots?| points?)?",
                 ("scenic_spot", "observation_deck"), ("viewpoint",), full=True, good=True, far_m=15000),
    "market": Kind("Markets", "storefront", r"(?:local |street |night |flea )?(?:markets?|bazaars?|haats?|mandis?)|souvenirs?", ("market", "farmers_market", "flea_market"),
                   ("market",), full=True, good=True, far_m=8000),
}
_OLD = {"transport": "station"}                     # the names used before 3.2
_WORDS = {k: re.compile(rf"\b(?:{v.says})(?!\w)", re.I) for k, v in KINDS.items()}
_FILLER = re.compile(r"\b(?:the|a|an|any|some|near(?:est|by)?|closest|close|around|here|me|my|us|to|in|of|for|and|or|with|open|now|still|late|night|"
                     r"24|hours?|hrs?|good|best|nice|decent|cheap\w*|clean|local|shops?|stores?|places?|stands?|stops?|where|is|are|there|"
                     r"find|get|need|buy|i|can|small|big)\b|[^\w\s]", re.I)


def kind_of(what: str) -> tuple[Optional[str], str]:
    """(one of our kinds, the words to search with when the kind alone does not say it): "medical shop" is
    ("pharmacy", ""), "masala dosa" (None, "masala dosa"), "biryani restaurant" ("food", "biryani restaurant")."""
    w = " ".join((what or "").split())
    low = w.lower()
    if _OLD.get(low, low) in KINDS:
        return _OLD.get(low, low), ""
    best: Optional[str] = None
    left_over = 99
    for k, rx in _WORDS.items():
        if rx.search(low):
            n = len(_FILLER.sub(" ", rx.sub(" ", low)).split())
            if n < left_over:
                best, left_over = k, n
    return best, "" if best and left_over == 0 else w


SURE_KIND = 0.55


async def kind_in_any_language(what: str) -> tuple[Optional[str], str]:
    """kind_of for "दवा की दुकान", "chai ki tapri" or "ಎಟಿಎಂ" too: the small model knows what is meant."""
    kind, words = kind_of(what)
    if kind or not words:
        return kind, words
    chances = await heads.read("near_kind", words)
    if chances and chances[0][1] >= SURE_KIND and chances[0][0] in KINDS:
        return chances[0][0], ""
    return None, words


@dataclass
class Near:
    name: str
    lat: float
    lng: float
    distance_m: Optional[int]              # from where they are, on foot or as streets go; None: not known
    walk_min: Optional[int] = None
    from_m: Optional[int] = None           # from the place they asked to look around
    from_min: Optional[int] = None
    open_now: Optional[bool] = None
    opens: Optional[str] = None            # ISO, local time
    closes: Optional[str] = None
    hours: Optional[str] = None            # as our own table has them
    phone: Optional[str] = None
    rating: Optional[float] = None
    ratings: Optional[int] = None
    price: Optional[int] = None            # 0 free, 1 cheap to 4 very expensive
    address: Optional[str] = None
    gid: Optional[str] = None              # Google's id
    place_id: Optional[int] = None         # ours: a card with the guide's facts
    category: Optional[str] = None
    emergency: bool = False
    picture: Optional[dict] = None         # a free one from our guide, with who took it
    source: str = "google"                 # google | own
    why: Optional[str] = None              # "You like street food"

    def json(self) -> dict:
        return {k: v for k, v in asdict(self).items() if v not in (None, False, "") or k == "open_now" and v is False or k == "price" and v == 0}


@dataclass
class Found:
    kind: Optional[str]
    label: str
    icon: str
    places: list[Near] = field(default_factory=list)
    within_m: int = 0
    google: bool = False                   # Google answered; else these are only the places of our own map
    closest: bool = True                   # sorted by the way there, not by how good they are


def distance_text(metres: int, walk_min: Optional[int] = None) -> str:
    """180 m, 3 min walk · 1.4 km, 18 min walk · 13 km"""
    if metres < 995:
        d = f"{max(10, round(metres, -1))} m"
    else:
        d = f"{metres / 1000:.1f}".removesuffix(".0") + " km" if metres < 10_000 else f"{round(metres / 1000)} km"
    return f"{d}, {walk_min} min walk" if walk_min and walk_min <= 45 else d


IN_TIME = 25                               # so many minutes a meal or a look around needs before they close; a shop needs five


def too_late(p: Near, now: datetime, quick: bool = False) -> bool:
    """Open now, and shut before they have got there and had something of it."""
    if not p.open_now or not p.closes:
        return False
    way = p.walk_min if p.walk_min is not None and p.walk_min <= 45 else round((p.distance_m or 0) / 400) + 5       # else in an auto
    left = datetime.fromisoformat(p.closes) - now          # over already, and still said to be open: that hour says nothing
    return timedelta(0) < left < timedelta(minutes=way + (5 if quick else IN_TIME))


def open_text(p: Near, now: datetime) -> str:
    """open until 22:30 · closed, opens Fri 09:00 · open 24 hours"""
    def clock(v: Optional[str]) -> str:
        t = datetime.fromisoformat(v) if v else None
        if t is None:
            return ""
        return f"{t:%H:%M}" if t.date() == now.date() else f"{t:%a %H:%M}"
    if p.open_now is None:
        return "open 24 hours" if p.hours == "24/7" else f"hours: {p.hours}" if p.hours else ""
    if p.open_now:
        return f"open until {clock(p.closes)}{', too late to go now' if too_late(p, now, not (p.category in KINDS and KINDS[p.category].good)) else ''}" \
            if p.closes else "open now"
    return f"closed, opens {clock(p.opens)}" if p.opens else "closed now"


def local(v: Optional[str]) -> Optional[str]:
    """Google writes UTC; a traveller in India reads local time."""
    try:
        return datetime.fromisoformat(v.replace("Z", "+00:00")).astimezone(IST).replace(tzinfo=None).isoformat(timespec="minutes") if v else None
    except ValueError:
        return None


def reach_of(town) -> Optional[int]:
    """How far from its middle a town is looked through, in metres; None for the usual distance of the kind."""
    if not town:
        return None
    s, w, n, e = town.bbox if town.bbox and len(town.bbox) == 4 else (0, 0, 0, 0)
    return int(min(max(km(s, w, n, e) * 500, 3000), 15_000))


STREETS = 1.3                              # how much longer a way is than the straight line
ON_FOOT_M = 3500                           # as the crow flies; beyond that nobody asks how long the walk is


def walk_min(straight_m: float) -> Optional[int]:
    """Minutes for a way of which only the straight line is known, at 4.5 km an hour."""
    return max(1, math.ceil(straight_m * STREETS / 75)) if straight_m <= ON_FOOT_M else None


async def _own(s: AsyncSession, kind: Optional[Kind], key: Optional[str], words: str, lat: float, lng: float, far_m: int) -> list[Near]:
    me = func.ST_SetSRID(func.ST_MakePoint(lng, lat), 4326)
    dist = func.ST_Distance(func.Geography(Place.geom), func.Geography(me))
    q = select(Place, dist.label("d")).where(Place.status == "active", Place.geom.isnot(None),
                                             func.ST_DWithin(func.Geography(Place.geom), func.Geography(me), far_m))
    if key == "sight":
        q = q.where(Place.category.notin_((*SERVICE, "accommodation", "food", "shopping", "market")))
    elif kind and kind.own:
        q = q.where(Place.category.in_(kind.own))
        if key in ("bus", "station"):
            q = q.where(Place.name.ilike("%bus%") if key == "bus" else Place.name.notilike("%bus%"))
    else:
        longest = max((w for w in _FILLER.sub(" ", words).split()), key=len, default="")
        if len(longest) < 4:
            return []
        q = q.where(Place.name.ilike(f"%{longest}%"))
    order = Place.popularity.desc() if key == "sight" else dist
    out = []
    for p, d in (await s.execute(q.order_by(order).limit(20))).all():
        dd = p.details or {}
        out.append(Near(p.name, p.lat, p.lng, int(d), hours=dd.get("opening_hours"), phone=dd.get("phone"), place_id=p.id,
                        open_now=True if dd.get("opening_hours") == "24/7" else None, category=p.category,
                        emergency=dd.get("emergency") in (True, "yes"), picture=pictures.shown(p), source="own"))
    return out


def join(theirs: list[Near], ours: list[Near]) -> list[Near]:
    """One entry for one place: Google's name and hours, our phone, emergency ward and guide card."""
    out = list(theirs)
    for o in ours:
        twin = next((t for t in theirs if (d := km(t.lat, t.lng, o.lat, o.lng) * 1000) <= 35
                     or (d <= 150 and similar(t.name, o.name))), None)
        if twin is None:
            out.append(o)
            continue
        twin.place_id = twin.place_id or o.place_id
        twin.phone, twin.hours = twin.phone or o.phone, twin.hours or o.hours
        twin.emergency, twin.picture = twin.emergency or o.emergency, twin.picture or o.picture
    return out


def _worth(p: Near, whole: bool = False) -> float:
    """How good a choice it is for someone on foot: its rating (few ratings count little), less for every metre. One that nobody ever
    rated is less sure than one that hundreds call decent."""
    n = p.ratings or 0
    rating = ((p.rating or 4.0) * n + 4.0 * 40) / (n + 40) if n else 3.5
    return rating if whole else rating - 0.6 * p.distance_m / 1000


# Snack stalls and shops that somebody put on the map as a hotel, unless the name says that people sleep there.
_NO_STAY = re.compile(r"\b(?:bh?ajj?i|angadi|stores?|provisions?|tiffins?|canteen|darshini|bakery|chaats?|juice|tea stall|hardware|medicals?|wines?|"
                      r"saloon|tailors?|mobiles?|chicken|mutton)\b", re.I)
_A_STAY = re.compile(r"stay|lodg|resid|resort|\binns?\b|rooms?|guest|hostel|cottage|boarding|dormitor|villa|retreat|suites?|\bpg\b", re.I)
_HOME = re.compile(r"home ?stay|farm ?stay|guest ?house|cottage", re.I)
_TASTE = {"hotel": "accommodation", "food": "food", "veg": "food", "tea": "cafe", "bakery": "cafe", "sight": "sight", "view": "viewpoint", "market": "market"}
_ALL_VEG = re.compile(r"\b(?:(?:pure|shuddha?|sudh) veg|veg(?:etarian)? (?:restaurant|food|treat)|udupi|udipi|satvik|jain|bhojanalay)\b", re.I)
_MEAT = re.compile(r"\b(?:non[ -]?veg|chicken|mutton|kebabs?|kababs?|fish|biryani house|steak|butcher)\b", re.I)


def _nudge(p: Near, key: Optional[str], taste: Optional[Taste]) -> float:
    """What their taste adds to a rating: at most as much as a few hundred metres, so that near stays near."""
    if taste is None or key not in _TASTE:
        return 0.0
    f = fit(Thing(p.name, serves.by_words(p.name, _TASTE[key])), taste)
    # The kind they asked for is no reason: only what is special about this one.
    asked = set(serves.KIND.get(_TASTE[key], ()))
    p.why = f.reason if f.reason and not any(f.reason == f"You like {DIMENSIONS[k].like}" for k in asked) else None
    add = 0.3 * f.score
    if key in ("food", "tea", "bakery") and taste.rules.diet in ("veg", "vegan", "jain"):
        add += 0.35 if _ALL_VEG.search(p.name) else -0.5 if _MEAT.search(p.name) else 0
        p.why = "Vegetarian, as you eat" if _ALL_VEG.search(p.name) else p.why
    if key == "hotel" and taste.theirs("homestay"):
        add += 0.4 * taste["homestay"] * (1 if _HOME.search(p.name) else -0.3)
    if p.price is not None and taste.theirs("spend"):
        add += 0.1 * max(-1.0, min(1.0, taste["spend"] * 2)) * (p.price - 2)
    return add


async def _ways(rows: list[Near], lat: float, lng: float) -> None:
    """The real walk to the first few. The others get the straight line and what streets add to it, so that all of them can be
    compared and none looks closer than it is."""
    first = [p for p in rows[:6] if p.distance_m <= ON_FOOT_M]
    ways = await google.walks((lat, lng), [(p.lat, p.lng) for p in first]) if first else []
    real = {id(p): way for p, way in zip(first, ways) if way and way[0] >= p.distance_m * 0.8}
    for p in rows:
        if way := real.get(id(p)):
            p.distance_m, p.walk_min = way[0], max(1, math.ceil(way[1] / 60))
        else:
            p.distance_m, p.walk_min = int(p.distance_m * STREETS), walk_min(p.distance_m)


async def find(s: AsyncSession, lat: float, lng: float, what: str, *, limit: int = 8, closest: Optional[bool] = None,
               far_m: Optional[int] = None, language: str = "en", whole: bool = False, taste: Optional[Taste] = None) -> Found:
    """[closest]: sorted by the way there; left out, food, stays and sights are sorted by how good they are as well.
    [whole]: a town as a whole, of which lat, lng is only the middle: no way from there says anything, so none is given."""
    now = datetime.now(IST).replace(tzinfo=None)
    if not _FILLER.sub(" ", what or "").strip():         # "places still open near me" names no kind: it is where people go at that hour
        key, words = "food" if now.hour >= 19 or now.hour < 5 else "sight", ""
    else:
        key, words = await kind_in_any_language(what)
    kind = KINDS.get(key) if key else None
    closest = not whole and (not (kind and kind.good) if closest is None else closest)
    reach = min(max(far_m or (kind.far_m if kind else 5000), 300), 50_000)
    theirs: Optional[list[dict]] = None
    for r in dict.fromkeys((reach if closest or whole else min(reach, 1500), reach)):
        got = await google.places_near(lat, lng, r, types=() if words or not kind else kind.google,
                                       words=words or (kind.ask if kind else ""), full=kind.full if kind else True,
                                       by_distance=closest, language=language)
        if got is None:
            break
        theirs = got
        if len(got) >= 5:
            break
    rows = [Near(p["name"], p["lat"], p["lng"], int(km(lat, lng, p["lat"], p["lng"]) * 1000), open_now=p["open_now"],
                 opens=local(p["opens"]), closes=local(p["closes"]), phone=p["phone"], rating=p["rating"], ratings=p["ratings"], price=p.get("price"),
                 address=p["address"], gid=p["gid"], category=key) for p in theirs or []]
    rows = join([p for p in rows if p.distance_m <= reach * 1.5], await _own(s, kind, key, words, lat, lng, reach))
    if key in ("hospital", "clinic") and not words:       # no scan centre for somebody who is hurt, no eye clinic for a hospital
        rows = [p for p in rows if medical.kind(p.name, said=key) in ((key,) if key == "hospital" else ("hospital", "clinic"))]
    if key in ("hotel", "hostel"):
        rows = [p for p in rows if not _NO_STAY.search(p.name) or _A_STAY.search(p.name)]

    adds = {id(p): _nudge(p, key, taste) for p in rows}

    def best(p: Near):
        return p.open_now is False, too_late(p, now, closest), p.distance_m if closest else -_worth(p, whole) - adds[id(p)]
    rows = sorted(rows, key=best)[:limit]
    if whole:
        for p in rows:
            p.distance_m = None
    else:
        await _ways(rows, lat, lng)
        rows.sort(key=best)                          # the straight line is not the way: a river or a railway lies between
    label = kind.label if kind and not words else words[:1].upper() + words[1:]
    return Found(key, label, kind.icon if kind else "place", rows, reach, theirs is not None, closest)
