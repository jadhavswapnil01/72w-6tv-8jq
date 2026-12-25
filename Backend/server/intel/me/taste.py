"""What somebody likes, in numbers (design 16).

Forty things somebody can like or be like (`DIMENSIONS`), each from -1 to 1. A value comes from what they did (`Sign`: added a fort to the
trip, went there, "Not my kind"), from what they set themselves on the page "What Saarthi thinks you like", and at the start a little from
the kind of traveller they are. That part is a guess about a person nobody knows yet: small steps, never more than 30 percent, and 5 percent
once twenty things of their own are known. It is never given as a reason.

What they eat and what they cannot do are rules, read from what they told; nothing they tap changes those.

No database and no model here (likes.py has both); the numbers are worked out afresh from the signs every time."""
from __future__ import annotations

import re
from dataclasses import dataclass, field
from datetime import datetime
from typing import Iterable, NamedTuple, Optional, Sequence

HALF_LIFE_DAYS = 120.0
DOUBT = 4.0                                     # so much has to be known before a value is half of what the signs say
SAID = 5.0                                      # what they set themselves weighs as much as so many signs, and does not fade
TYPE_FIRST, TYPE_LAST, OWN_ENOUGH = 0.30, 0.05, 20
KNOWN = 0.25                                    # from here on something is a like, or a dislike below minus that
NEW_EVERY = 8
CLOSE = 1.0                                     # what being like the places they liked adds, against the tastes themselves

WEIGHT = {
    "said": 5.0, "stayed": 3.0, "added": 2.0, "saved": 2.0, "useful": 2.0, "showed": 1.5, "chose": 1.0, "asked": 0.7, "opened": 0.3,
    "not_my_kind": -3.0, "skipped": -1.0, "took_out": -1.0, "dismissed": -0.5,
}


class Dim(NamedTuple):
    title: str                                  # "Forts, palaces and history"
    icon: str                                   # a name the app draws
    group: str                                  # see | eat | way | saarthi
    like: str = ""                              # "You like {like}"
    other: str = ""                             # what a habit is at its other end; an interest has none


DIMENSIONS: dict[str, Dim] = {
    # what they like to see and do
    "history": Dim("Forts, palaces and history", "castle", "see", "history"),
    "temples": Dim("Temples and holy places", "temple_hindu", "see", "holy places"),
    "museums": Dim("Museums", "museum", "see", "museums"),
    "art": Dim("Art and craft", "palette", "see", "art and craft"),
    "views": Dim("Viewpoints and sunsets", "landscape", "see", "viewpoints"),
    "treks": Dim("Treks and climbs", "hiking", "see", "treks"),
    "gardens": Dim("Gardens and parks", "park", "see", "gardens"),
    "wildlife": Dim("Forests and animals", "forest", "see", "wildlife"),
    "water": Dim("Lakes and boats", "water", "see", "lakes and boats"),
    "falls": Dim("Waterfalls", "water", "see", "waterfalls"),
    "beaches": Dim("Beaches", "beach_access", "see", "beaches"),
    "adventure": Dim("Adventure", "paragliding", "see", "adventure"),
    "markets": Dim("Markets and shopping", "shopping_bag", "see", "markets"),
    "nightlife": Dim("Evenings out", "nightlife", "see", "evenings out"),
    "shows": Dim("Shows, music and dance", "celebration", "see", "shows"),
    "festivals": Dim("Festivals and fairs", "celebration", "see", "festivals"),
    "local_life": Dim("Villages and local life", "groups", "see", "local life"),
    "photos": Dim("Places for photos", "photo_camera", "see", "photo spots"),
    "family": Dim("Fun for children", "family_restroom", "see", "places for children"),
    "wellness": Dim("Yoga and wellness", "self_improvement", "see", "yoga and wellness"),
    "rides": Dim("Scenic rides", "train", "see", "scenic rides"),
    # what they like to eat
    "street_food": Dim("Street food", "ramen_dining", "eat", "street food"),
    "restaurants": Dim("Good restaurants", "restaurant", "eat", "good restaurants"),
    "cafes": Dim("Cafes and bakeries", "local_cafe", "eat", "cafes"),
    "spicy": Dim("Spicy food", "local_fire_department", "eat", other="Mild food"),
    "new_food": Dim("Local dishes", "restaurant", "eat", other="Food they know"),
    # how they travel
    "pace": Dim("Full days", "speed", "way", other="Slow days"),
    "early": Dim("Early starts", "wb_twilight", "way", other="Late starts"),
    "late": Dim("Evenings outside", "nights_stay", "way", other="Being back before dark"),
    "walk": Dim("Long walks", "directions_walk", "way", other="Short walks"),
    "spend": Dim("Comfort", "hotel", "way", other="Low prices"),
    "homestay": Dim("Homestays", "cottage", "way", other="Hotels"),
    "transit": Dim("Buses and trains", "directions_bus", "way", other="Cabs or an own vehicle"),
    "hidden": Dim("Quiet, little known places", "explore", "way", other="The famous sights"),
    "planned": Dim("Planning ahead", "event", "way", other="Deciding on the day"),
    "rest": Dim("A break at midday", "weekend", "way", other="No breaks"),
    # how Saarthi should be
    "detail": Dim("Long answers", "notes", "saarthi", other="Short answers"),
    "ask": Dim("Questions are welcome", "help", "saarthi", other="Few questions"),
    "careful": Dim("Warn me early", "shield", "saarthi", other="Only serious warnings"),
    "tips": Dim("Tips along the way", "lightbulb", "saarthi", other="Few tips"),
}
SEEN = tuple(k for k, d in DIMENSIONS.items() if not d.other)          # what a place can be for


@dataclass(frozen=True)
class PersonaType:
    """A kind of traveller, with where somebody of that kind starts."""
    name: str
    start: dict[str, float]


# Where they start (the owner's choice: different from the first day, in taste as well). Safety, stay and evening are well supported: nearly
# nine of ten women asked in 14 Indian cities put safety first. No sound study was found on which sights men and women in India like, so
# those steps are the smallest, and a few signs of their own are stronger.
TYPES = {
    "girl": PersonaType("girl", {"careful": 0.8, "late": -0.5, "spend": 0.4, "transit": -0.3, "planned": 0.3,
                                 "temples": 0.2, "markets": 0.3, "cafes": 0.3, "photos": 0.3, "wellness": 0.2}),
    "boy": PersonaType("boy", {"careful": 0.2, "late": 0.2, "treks": 0.3, "adventure": 0.3, "history": 0.2, "street_food": 0.3, "nightlife": 0.1}),
}


def types_of(profile: dict) -> list[PersonaType]:
    """What their filled profile says; nothing when it does not say."""
    t = {"female": "girl", "male": "boy"}.get(str(profile.get("gender") or "").strip().lower())
    return [TYPES[t]] if t else []


def may_learn(profile: dict) -> bool:
    """Not about children: the law forbids it. Whoever did not give an age is 18 or older by the rules of signing up."""
    m = re.match(r"\s*(under|below)?\s*(\d+)", str(profile.get("age_group") or ""), re.I)
    return m is None or not m.group(1) and int(m.group(2)) >= 18


# ----------------------------------------------------------------------------------------------------- what is known

class Sign(NamedTuple):
    """One thing they did that says something about their taste."""
    at: datetime
    kind: str                                   # one of WEIGHT
    dims: dict[str, float]                      # what it is about, each with its share (0 to 1; below 0 for the other end of a habit)
    name: str = ""                              # "Raigad Fort", for the reason
    place: Optional[int] = None                 # of our guides


@dataclass(frozen=True)
class Belief:
    value: float = 0.0                          # from -1 to 1
    weight: float = 0.0                         # how much of their own stands behind it
    set: bool = False                           # they set it themselves

    @property
    def sure(self) -> float:
        return self.weight / (self.weight + DOUBT)


def faded(sign: Sign, now: datetime) -> float:
    """What a sign still weighs: half after 120 days."""
    return WEIGHT.get(sign.kind, 0.0) * 0.5 ** (max(0.0, (now - sign.at).total_seconds()) / 86400 / HALF_LIFE_DAYS)


def type_share(own: int) -> float:
    """What the kind of traveller counts, after so many signs of their own."""
    return TYPE_LAST + (TYPE_FIRST - TYPE_LAST) * max(0.0, 1 - own / OWN_ENOUGH)


def start(types: Iterable[PersonaType]) -> dict[str, float]:
    """Where somebody begins of whom nothing is known but these."""
    out: dict[str, list[float]] = {}
    for t in types:
        for k, v in t.start.items():
            out.setdefault(k, []).append(v)
    return {k: sum(v) / len(v) for k, v in out.items() if k in DIMENSIONS}


@dataclass(frozen=True)
class Rules:
    """What holds whatever they tap."""
    diet: Optional[str] = None                  # jain | vegan | veg | egg | halal
    gentle: bool = False                        # no climbing
    without: tuple[str, ...] = ()               # what they may not eat


@dataclass
class Taste:
    beliefs: dict[str, Belief] = field(default_factory=dict)
    liked: list[tuple[int, float]] = field(default_factory=list)        # places of our guides, with what they still weigh (also below 0)
    because: dict[str, list[str]] = field(default_factory=dict)         # names behind a value, the strongest first
    rules: Rules = Rules()
    own: int = 0
    told: set[str] = field(default_factory=set)                         # what Saarthi was told to remember speaks of these

    def __getitem__(self, dim: str) -> float:
        b = self.beliefs.get(dim)
        return b.value if b else 0.0

    def theirs(self, dim: str) -> bool:
        """Whether something of their own stands behind it: only that is ever given as a reason."""
        b = self.beliefs.get(dim)
        return b is not None and (b.set or b.weight >= 1.0)

    @property
    def blank(self) -> bool:
        return not any(b.value for b in self.beliefs.values()) and not self.liked


def read(signs: Sequence[Sign], set_: dict[str, tuple[float, datetime]], types: Iterable[PersonaType], now: datetime, rules: Rules = Rules()) -> Taste:
    """All that is known, as it stands now. [set_]: what they set themselves, and when; what they did since then moves it."""
    own = sum(1 for s in signs if abs(WEIGHT.get(s.kind, 0)) >= 0.5)
    first, share = start(types), type_share(own)
    pro, con, names, liked = {}, {}, {}, {}
    for s in signs:
        w = faded(s, now)
        for k, part in s.dims.items():
            if k not in DIMENSIONS or k in set_ and s.at <= set_[k][1]:
                continue
            x = w * part
            (pro if x > 0 else con)[k] = (pro if x > 0 else con).get(k, 0.0) + abs(x)
            if s.name:
                names.setdefault(k, {})
                names[k][s.name] = names[k].get(s.name, 0.0) + x
        if s.place is not None:
            liked[s.place] = liked.get(s.place, 0.0) + w
    beliefs = {}
    for k in DIMENSIONS:
        a, b = pro.get(k, 0.0), con.get(k, 0.0)
        if k in set_:
            beliefs[k] = Belief(round((SAID * set_[k][0] + a - b) / (SAID + a + b), 3), SAID + a + b, True)
        elif a + b or first.get(k):
            beliefs[k] = Belief(round(share * first.get(k, 0.0) + (1 - share) * (a - b) / (a + b + DOUBT), 3), a + b)
    because = {k: [n for n, x in sorted(v.items(), key=lambda i: -abs(i[1])) if x * beliefs[k].value > 0][:3] for k, v in names.items()}
    return Taste(beliefs, sorted(((p, round(w, 3)) for p, w in liked.items() if abs(w) >= 0.2), key=lambda x: -abs(x[1]))[:40], because, rules, own,
                 {k for s in signs if s.kind == "said" for k in s.dims})


# ----------------------------------------------------------------------------------------------------- what fits

@dataclass(frozen=True)
class Thing:
    """Something to choose from."""
    key: str
    serves: dict[str, float]                    # what it is for, each with its share
    base: float = 0.0                           # how good it is for anybody, 0 to 1
    close: float = 0.0                          # how much it is like the places they liked, -1 to 1
    climb: bool = False
    veg: Optional[bool] = None                  # food: whether there is something without meat


@dataclass(frozen=True)
class Fit:
    score: float = 0.0                          # from -1 to 1
    reason: Optional[str] = None                # "You like viewpoints"; only from what they did or said
    new: bool = False                           # put forward to try something else
    never: bool = False                         # against a rule of theirs


def fit(t: Thing, taste: Taste) -> Fit:
    """How well it suits them, and why in a few words."""
    if taste.rules.gentle and t.climb:
        return Fit(-1.0, never=True)
    if taste.rules.diet in ("veg", "vegan", "jain") and t.veg is False:
        return Fit(-1.0, never=True)
    parts = sorted(((taste[k] * part, k) for k, part in t.serves.items() if k in DIMENSIONS), reverse=True)
    likes, against = [x for x in parts if x[0] > 0], [x for x in parts if x[0] < 0]
    score = (likes[0][0] + 0.25 * sum(x for x, _ in likes[1:]) if likes else 0.0) + (against[-1][0] if against else 0.0) + CLOSE * 0.5 * t.close
    why = next((k for x, k in likes if x >= KNOWN and taste.theirs(k) and DIMENSIONS[k].like), None) if score > 0 else None
    return Fit(round(max(-1.0, min(1.0, score)), 3), f"You like {DIMENSIONS[why].like}" if why else None)


def ordered(things: Sequence[Thing], taste: Taste, much: float = 0.5, turn: int = 0) -> list[tuple[Thing, Fit]]:
    """The best for them first. [much]: how far taste moves things against how good they are for anybody. One in eight is something they have
    not shown any liking for yet, so that the list does not become a cage; [turn] (the day, say) decides which."""
    rated = [(t, fit(t, taste)) for t in things]
    out = sorted((x for x in rated if not x[1].never), key=lambda x: -(x[0].base + much * x[1].score))
    if not taste.own:
        return out
    for i in range(NEW_EVERY - 1, len(out), NEW_EVERY):
        if any(f.new for _, f in out[i - NEW_EVERY + 1:i + 1]):
            continue
        fresh = [j for j in range(i, len(out)) if out[j][0].serves and not out[j][1].new and all(
            abs(taste[k]) < KNOWN and not taste.theirs(k) for k in out[j][0].serves)]
        if fresh:
            t, f = out.pop(fresh[:3][turn % len(fresh[:3])])
            out.insert(i - NEW_EVERY // 2, (t, Fit(f.score, "Something new for you", new=True)))
    return out


# ----------------------------------------------------------------------------------------------------- in words

_DIET = (("jain", r"\bjain\b"), ("vegan", r"\bvegan\b"), ("egg", r"egg(?:etarian)?|veg(?:etarian)? (?:and|with|plus|\+) eggs?"),
         ("veg", r"(?<!non)(?<!non[ -])\bveg(?:etarian|gie)?\b|shakahari|no (?:meat|non-?veg)|satvik|शाकाहारी"), ("halal", r"\bhalal\b"))
_NOT_VEG = re.compile(r"non[ -]?veg|not (?:a )?veg|eats? (?:meat|everything|anything)|मांसाहारी", re.I)
_ALLERGY = re.compile(r"(?:allerg(?:y|ic) (?:to|of)|no|without|avoids?|can(?:no|')?t (?:eat|have))\s+([a-z][a-z ]{2,24}?)(?=[,;.]|\s+and\b|$)", re.I)
_GENTLE = re.compile(r"wheel ?chair|knees?|can(?:no|')?t (?:walk|climb)|no (?:climb\w*|steps|stairs)|walking stick|pregnan\w+|back (?:pain|problem)|slow walker|elderly", re.I)


# How people say it, in the words Saarthi writes down ("temples and old forts", "avoids crowds"). The first is the thing itself, the second,
# where a habit has one, its other end.
_SAYS: dict[str, tuple[str, str]] = {
    "history": (r"histor\w*|forts?|palaces?|monuments?|ruins?|heritage|archaeolog\w*|architectur\w*", ""),
    "temples": (r"temples?|mandirs?|spiritual\w*|religio\w*|pilgrim\w*|darshan|church(?:es)?|monaster(?:y|ies)|mosques?|dargahs?", ""),
    "museums": (r"museums?|galler(?:y|ies)", ""), "art": (r"arts?|crafts?|handicrafts?|paint\w*|sculptur\w*|potter\w*", ""),
    "views": (r"view ?points?|views?|sun ?sets?|sun ?rises?|scen(?:ic|ery)|mountains?|hills?", ""), "treks": (r"trek\w*|hik\w*|climb\w*|mountaineer\w*", ""),
    "gardens": (r"gardens?|parks?|flowers?|picnics?", ""), "wildlife": (r"wild ?life|animals?|birds?|bird ?watch\w*|safaris?|jungles?|forests?|nature|tigers?", ""),
    "water": (r"lakes?|rivers?|boat\w*|kayak\w*|backwaters?", ""), "falls": (r"water ?falls?|nature", ""), "beaches": (r"beach(?:es)?|sea|islands?", ""),
    "adventure": (r"adventur\w*|paraglid\w*|raft\w*|scuba|bungee|surf\w*|zip ?lin\w*", ""), "markets": (r"shop\w*|markets?|bazaa?rs?|souvenirs?|sarees?", ""),
    "nightlife": (r"night ?life|clubs?|pubs?|bars?|part(?:y|ies|ying)|drinks?", ""), "shows": (r"music|danc\w*|concerts?|theatre|live shows?|plays?", ""),
    "festivals": (r"festivals?|fairs?|melas?", ""), "local_life": (r"local (?:life|culture|people)|villages?|cultur\w*|traditions?|tribal", ""),
    "photos": (r"photo\w*|instagram\w*|reels?|pictures?|vlog\w*", ""), "family": (r"kids?|child(?:ren)?|toddlers?|theme parks?|zoos?", ""),
    "wellness": (r"yoga|spas?|meditat\w*|ayurved\w*|wellness|massages?", ""), "rides": (r"train (?:rides?|journeys?)|toy trains?|road ?trips?|scenic drives?|ropeways?", ""),
    "street_food": (r"street ?food|chaat|vada ?pav|momos?|snacks?", ""), "restaurants": (r"fine dining|(?:good|nice) restaurants?|foodie|good food|food lover", ""),
    "cafes": (r"caf[eé]s?|coffee|bakery|bakeries", ""), "spicy": (r"spicy|teekha", r"not (?:too )?spicy|less spicy|mild|no spice"),
    "new_food": (r"local (?:food|cuisine|dishes)|try(?:ing)? new (?:food|dishes)", r"(?:only |prefers? )?(?:home|familiar|simple) food"),
    "pace": (r"fast|full|packed|busy|see (?:a lot|everything|as much)", r"slow|relax\w*|easy|leisure\w*|calm|gentle|not (?:too )?(?:rushed|packed)"),
    "early": (r"early (?:riser|starts?|bird|mornings?)|wakes? up early", r"late (?:riser|starts?)|sleeps? (?:in|late)|not a morning"),
    "late": (r"night owl|out late|late nights?", r"back before dark|no late nights?|early nights?"),
    "walk": (r"(?:likes?|loves?|prefers?|enjoys?) (?:to )?walk\w*|by foot|on foot|walks?", r"(?:no|little|less|not much|can(?:no|')?t|hates?|avoids?) (?:long )?walk\w*|wheel ?chair"),
    "spend": (r"luxur\w*|comfort\w*|premium|high|splurg\w*|no limit", r"budget|cheap\w*|low|tight|sav(?:e|ing)|backpack\w*|affordable|student"),
    "homestay": (r"home ?stays?|farm ?stays?|local famil\w*", r"hotels?|resorts?"), "transit": (r"bus(?:es)?|trains?|metro|public transport", r"cabs?|taxis?|own (?:car|bike|vehicle)|drives?|rides? (?:a )?bikes?"),
    "hidden": (r"off ?beat|hidden|unexplored|less (?:crowded|known|touristy)|quiet|peaceful", r"famous|popular|must[- ]sees?"),
    "planned": (r"plans? ahead|planned|itinerar\w*", r"spontaneous\w*|no plans?|go(?:es)? with the flow"), "rest": (r"mid ?day (?:break|rest)|naps?|afternoon rest", ""),
    "detail": (r"details?|detailed|in depth|long answers?", r"short|brief|to the point|quick answers?"),
}
_SAID = {k: tuple(re.compile(rf"(?<!\w)(?:{x})(?!\w)", re.I) if x else None for x in v) for k, v in _SAYS.items()}
_NOT = re.compile(r"\b(?:not|no|never|hates?|dislikes?|avoids?|does ?n[o']?t|do ?n[o']?t|bored? (?:of|by|with)|without)\b", re.I)
_ABOUT = {  # of these only so much can be meant
    "diet": ("spicy", "new_food", "street_food"), "pace": ("pace", "early", "late", "rest"), "budget": ("spend",), "mobility": ("walk", "transit"),
    "travelling_with": ("family",), "health_note": (), "language": ()}


def told(memory: dict[str, str], now: datetime) -> list[Sign]:
    """What Saarthi was told to remember, as signs. It weighs most and does not fade; when they delete it, it is gone here as well."""
    out = []
    for key, value in memory.items():
        for part in re.split(r"[;,.]| but ", value or ""):
            dims = {}
            for k in _ABOUT.get(key, _SAID):
                yes, no = _SAID[k]
                if no is not None and no.search(part):
                    dims[k] = -1.0
                elif yes is not None and yes.search(part):
                    dims[k] = 1.0
            if key == "avoid" or key != "budget" and _NOT.search(part):
                dims = {k: -1.0 for k in dims}
                if re.search(r"crowd|touristy", part, re.I):
                    dims["hidden"] = 1.0
            if dims:
                out.append(Sign(now, "said", dims))
    return out


def rules_of(told: dict[str, str]) -> Rules:
    """From what Saarthi was told to remember (chat/memory.py, by its keys)."""
    diet_text = "; ".join(told.get(k, "") for k in ("diet", "avoid", "other"))
    diet = None if _NOT_VEG.search(told.get("diet", "")) else next((k for k, rx in _DIET if re.search(rx, diet_text, re.I)), None)
    body = "; ".join(told.get(k, "") for k in ("mobility", "health_note", "travelling_with"))
    without = tuple(dict.fromkeys(m.group(1).strip().lower() for m in _ALLERGY.finditer("; ".join(told.get(k, "") for k in ("diet", "avoid", "health_note")))))
    return Rules(diet, bool(_GENTLE.search(body)), without[:6])


def why(taste: Taste, dim: str) -> Optional[str]:
    """What stands behind a value, for the page: never the kind of traveller they are, only that it is a guess."""
    b = taste.beliefs.get(dim)
    if b is None or not b.value and not b.set:
        return None
    if b.set:
        return "You set this"
    if names := taste.because.get(dim):
        return _and(names[:2])
    return "You told Saarthi" if dim in taste.told else "From what you tapped" if b.weight else "A first guess"


def pace_of(taste: Taste) -> Optional[str]:
    """easy | full, when their own signs are clear about it."""
    v = taste["pace"] if taste.theirs("pace") else 0.0
    return "full" if v >= KNOWN else "easy" if v <= -KNOWN else None


def hours_of(taste: Taste) -> tuple[Optional[int], Optional[int]]:
    """When their day begins and ends, in minutes; None as for anybody."""
    early, late = (taste[k] if taste.theirs(k) else 0.0 for k in ("early", "late"))
    return 8 * 60 if early >= KNOWN else 10 * 60 if early <= -KNOWN else None, 21 * 60 + 30 if late >= KNOWN else 18 * 60 + 45 if late <= -KNOWN else None


def manner(taste: Taste) -> str:
    """How Saarthi should answer them, for the model that does; "" as for anybody."""
    detail, tips = (taste[k] if taste.theirs(k) else 0.0 for k in ("detail", "tips"))
    out = ["They like short answers: say the thing itself and stop."] if detail <= -KNOWN else ["They like to know more: add the background that helps."] \
        if detail >= KNOWN else []
    return " ".join(out + (["Leave out tips they did not ask for."] if tips <= -KNOWN else []))


def words(taste: Taste, most: int = 6) -> str:
    """One line for the model that answers: only what is theirs, the clearest first."""
    out = []
    for k, b in sorted(taste.beliefs.items(), key=lambda x: -abs(x[1].value)):
        d = DIMENSIONS[k]
        if d.group == "saarthi" or not taste.theirs(k) or abs(b.value) < KNOWN:
            continue
        out.append(d.title.lower() if b.value > 0 else d.other.lower() if d.other else f"not {d.like}")
    return ", ".join(out[:most])


def shown(taste: Taste) -> list[str]:
    """What the sentence at the top of the page speaks of: three likes, two habits."""
    clear = [k for k, b in sorted(taste.beliefs.items(), key=lambda x: -abs(x[1].value)) if abs(b.value) >= KNOWN and taste.theirs(k)]
    return [k for k in clear if DIMENSIONS[k].like and taste[k] > 0][:3] + [k for k in clear if DIMENSIONS[k].group == "way"][:2]


def sentence(taste: Taste) -> str:
    """What the page says at its top, in one or two short sentences."""
    likes = [DIMENSIONS[k].like for k in shown(taste) if DIMENSIONS[k].like]
    ways = [DIMENSIONS[k].title.lower() if taste[k] > 0 else DIMENSIONS[k].other.lower() for k in shown(taste) if not DIMENSIONS[k].like]
    out = f"You like {_and(likes)}." if likes else ""
    return (out + (f" You prefer {_and(ways)}." if ways else "")).strip()


def _and(xs: Sequence[str]) -> str:
    return xs[0] if len(xs) == 1 else ", ".join(xs[:-1]) + " and " + xs[-1] if xs else ""
