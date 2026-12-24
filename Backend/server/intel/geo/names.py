"""Names of places as people write them: whether two spellings are one place, and whether a message names a place at all.
A model fills in a place by itself as well, and a list around that point calls places close that are an hour away."""
from __future__ import annotations

import re
from difflib import SequenceMatcher
from typing import Iterable, Optional

from ..cities import norm
from . import towns as known_towns

_NO_NAMES = frozenset("the my our your a an at in of near to and for".split())
# What a place is, not which one.
LOOSE = _NO_NAMES | frozenset("hotel hostel resort stay room station railway junction airport terminal bus stand stop platform place "
                              "gate".split())
COMMON = frozenset("""the and for near temple fort palace museum lake park garden gardens beach market falls waterfall point view
viewpoint hotel hostel restaurant cafe church mosque station road street city national old new shri sri shree gate hill hills
dam bridge caves cave tower bazaar chowk ghat government railway junction bus stand""".split())
ANY_PLACE = LOOSE | COMMON | frozenset("""food foods veg pure vegetarian family dinner lunch breakfast dining bhojanalay dhaba mess khana
shop store stores mall centre center corner house kitchen bakery sweets juice tea coffee bar bank medical medicals pharmacy chemist
clinic hospital petrol pump nagar peth colony area main central international domestic east west north south good best cheap fresh
fast late night day morning evening open time world phone mobile charger laptop water wine cake music book books family people home
house green blue red black white royal grand hot cold spicy sweet south indian chinese punjabi thali snack snacks cash money
mala amhala mujhe hame kahi kuch khau khaye khane jevan bhuk pet pani""".split())
# A town mostly has one of these: "near the airport" says which.
_HUBS = frozenset("station airport railway junction terminal terminus stand".split())
_STAYS = frozenset("hotel hostel resort stay room lodge homestay guesthouse airbnb".split())
# Short words that are also the first letters of some street: "in" is not Indira Nagar.
_LITTLE = frozenset("""in me my is at to on of or am pm an as be by do go he if it no so up us we ok hi rs km hr ac tv ka ke ki ko se ya ek jo
ho na hu""".split())

_ME = re.compile(r"(?:near |around |close to |at )?(?:me|us|them|here|(?:my|their|the)? ?(?:(?:current|exact|present) )?"
                 r"(?:location|position|whereabouts|surroundings?|place|area)|(?:the )?(?:user|travell?er)(?:'s (?:location|position))?)", re.I)
_NEAR_ME = re.compile(
    r"\b(?:near(?:est)? (?:to )?me|nearby|around (?:me|here)|close (?:to me|by)|near here|aas ?paas|mere paas|yahan|idhar|ithe|ikde)\b"
    r"|मेरे (?:पास|आसपास)|यहाँ|यहां", re.I)
# Words that point to a place named before. "Is there a chemist" does not.
_POINTS = re.compile(
    r"\b(?:near|around|close to|next to|beside|opposite|behind|outside)\s+(?!this (?:place|area|location|spot|side))"
    r"(?:it|that|this|them|the (?:first|second|third|last|other))\b"
    r"(?!\s+(?:time|hour|evening|morning|afternoon|night|weekend|week))"
    r"|(?<!\bis )(?<!\bare )(?<!\bwas )(?<!\bwere )(?<!\bbe )(?<!n't )(?<!\bhi )(?<!\bhey )(?<!\bhello )\bthere\b"
    r"(?!['’]s|\s+(?:is|are|was|were|will|any|a|an|some|something|somewhere)\b)"
    r"|\b(?:wahan|vahan|udhar|tithe|tikde|uske paas|iske paas)\b", re.I)


def _words(text: str) -> list[str]:
    return re.findall(r"[a-z]{2,}", (text or "").lower())


def _sound(word: str) -> str:
    """One spelling for the many of an Indian name: Bazar and Bazaar, Ashwem and Ashvem, Kazipet and Kajipet."""
    for a, b in (("w", "v"), ("ph", "f"), ("z", "j"), ("ck", "k"), ("q", "k"), ("ee", "i"), ("oo", "u"), ("y", "i")):
        word = word.replace(a, b)
    return re.sub(r"(.)\1", r"\1", re.sub(r"(?<=[bcdgjkpst])h", "", word))


def _alike(a: str, b: str, at_least: float) -> bool:
    if a == b:
        return True
    if min(len(a), len(b)) < 4:
        return False
    x, y = _sound(a), _sound(b)
    return x == y or (x[0] == y[0] and SequenceMatcher(None, x, y).ratio() >= at_least)


def _joined(words: list[str]) -> list[str]:
    """The words, and each two that follow each other as one: people write "vimannagar" and "swar gate"."""
    return [*words, *(a + b for a, b in zip(words, words[1:]))]


def _initials(short: str, words: list[str]) -> bool:
    """MG of Mahatma Gandhi Road, CST of Chhatrapati Shivaji Maharaj Terminus."""
    letters = "".join(w[0] for w in words)
    if not 2 <= len(short) <= 4 or (len(short) > 2 and re.search(r"[aeiou]", short)):
        return False
    rest = iter(letters[1:])
    return letters.startswith(short) or (len(short) > 2 and letters[:1] == short[0] and all(c in rest for c in short[1:]))


def plain(name: Optional[str]) -> str:
    """A name to compare by: its Latin letters; of a town written in another script its Latin name."""
    name = (name or "").strip()
    if name and not norm(name) and " " not in name and (town := known_towns.about(name)):
        name = town.name
    return norm(name) or name.lower()


def means_here(place: str) -> bool:
    """Whether a model's words for a place only say "where they are"."""
    return bool(_ME.fullmatch(place.strip()))


def near_me(text: str) -> bool:
    return bool(_NEAR_ME.search(text))


def points_back(text: str) -> bool:
    """Whether a message speaks of a place named before: "near it", "what can I eat there"."""
    return bool(_POINTS.search(text))


def names_it(said: str, place: str, kind: str = "", towns: Iterable[str] = ()) -> bool:
    """Whether [said] names this place: one word of its name is enough, also spelled another way or as first letters. Not
    enough is a word any place could have ("restaurant"), one of what they look for ([kind]), and the town itself."""
    if len(place.strip()) > 2 and place.strip().lower() in said.lower() or len(norm(place)) > 3 and norm(place) in norm(said):
        return True
    drop = _NO_NAMES | set(_words(kind)) | {w for t in towns for w in _words(t)}
    words = [w for w in _words(place) if w not in drop]
    own = [w for w in words if w not in ANY_PLACE]
    own += [a + b for a, b in zip(words, words[1:]) if a in own or b in own]
    tokens = _joined([t for t in _words(said) if t not in drop])
    if words and all(w in LOOSE for w in words):          # "my hotel" has no name of its own: what it is, is enough
        return any(w in tokens for w in words) or bool(_STAYS & {*words} and _STAYS & {*tokens})
    return (any(w in _HUBS and w in tokens for w in words)
            or any(_alike(t, w, 0.85) for w in own for t in tokens)
            or any(_initials(t, words) for t in tokens if t not in _LITTLE))


# Says nothing about which place it is, in names of sights.
_GENERIC = frozenset("the and near government govt sri shri new old of".split())


def telling(name: str, drop: Iterable[str] = ()) -> set[str]:
    """The words of a sight's name that tell it from others, one form for one and many ("garden", "gardens")."""
    words = {w[:-1] if w.endswith("s") and len(w) > 4 else w for w in re.findall(r"[a-z]{3,}", (name or "").lower())}
    return words - _GENERIC - set(drop)


def similar(a: str, b: str, town_words: Iterable[str] = ()) -> bool:
    """One sight under two spellings: "Ooty Botanical Gardens" and "Government Botanical Garden"."""
    na, nb = norm(a), norm(b)
    if not na or not nb:
        return False
    if na == nb or ((na in nb or nb in na) and min(len(na), len(nb)) >= 8):
        return True
    ta, tb = telling(a, town_words), telling(b, town_words)
    return bool(ta and tb) and len(ta & tb) / len(ta | tb) >= 0.6


def spelt_alike(a: str, b: str) -> bool:
    """One name written in two ways, the same word for word by its sound: Dashashwamedh Ghat and Dasaswamedh Ghat."""
    if plain(a) == plain(b):
        return bool(plain(a))
    x, y = ([w[:-1] if w.endswith("s") and len(w) > 4 else w for w in _words(n) if w not in _GENERIC] for n in (a, b))
    return (len(x) == len(y) and bool({*x} - ANY_PLACE) and bool({*y} - ANY_PLACE)
            and all(_sound(p) == _sound(q) or _alike(p, q, 0.88) for p, q in zip(x, y)))


# What a sight is, whatever word its name uses for it.
_KIND = {w: kind for kind, words in {
    "temple": "temple temples mandir mandira kovil koil devasthan devasthanam", "church": "church cathedral basilica chapel",
    "mosque": "mosque masjid", "dargah": "dargah tomb maqbara mausoleum", "synagogue": "synagogue", "gurdwara": "gurdwara gurudwara",
    "fort": "fort forts fortress gad garh gadh qila kila killa", "palace": "palace mahal wada haveli",
    "hill": "hill hills peak parvat dongar tekdi betta mount mountain point viewpoint view", "cave": "cave caves leni lena",
    "fall": "fall falls waterfall waterfalls", "lake": "lake talav talao sarovar sagar reservoir", "ghat": "ghat ghats", "beach": "beach",
    "park": "park garden gardens bagh baug udyan sanctuary zoo", "museum": "museum gallery", "market": "market bazaar bazar mandai mall",
    "station": "station junction terminus stand depot stop railway bus airport", "road": "road street marg chowk", "jail": "jail prison",
    "school": "school college university institute academy", "hospital": "hospital clinic", "hotel": "hotel resort restaurant cafe hostel",
    "bridge": "bridge", "dam": "dam", "statue": "statue putla memorial", "office": "office centre center", "stadium": "stadium",
    "library": "library", "theatre": "theatre theater auditorium", "cemetery": "cemetery graveyard crematorium"}.items() for w in words.split()}
# What only bears the name of a sight: Tiger Hill cemetery is not Tiger Hill.
_NAMESAKES = frozenset("cemetery road school hospital hotel station office jail library".split())
_OFTEN_LEFT_OUT = frozenset("temple fort palace hill cave fall ghat".split())


def kind_of(name: str) -> Optional[str]:
    """What a sight is by the last telling word of its name: "Lamb's Rock" says nothing, "Catherine Falls" a fall."""
    return next((_KIND[w] for w in reversed(_words(name)) if w in _KIND), None)


def namesakes(a: str, b: str) -> bool:
    """Whether one of the two is a road, a school or a hotel that is only called after the other."""
    x, y = ({_KIND[w] for w in _words(n) if w in _KIND} for n in (a, b))
    return bool((x ^ y) & _NAMESAKES)


def same_sight(a: str, b: str, km: float, town_words: Iterable[str] = ()) -> bool:
    """Whether two names this far from each other mean one sight. Strict, for a link and a picture hang on it: Kamalgad is Kamalgad
    Fort, but the jail of Fort Kochi is not Fort Kochi, and two temples of Hanuman are two."""
    drop = _GENERIC | set(town_words)
    x, y = ([w for w in _words(n) if w not in drop] for n in (a, b))
    own, more = ([w for w in ws if w not in _KIND] for ws in (x, y))
    kinds, others = ({_KIND[w] for w in ws if w in _KIND} for ws in (x, y))
    if not own or not more:
        return False
    extra, found = 0, len(own)
    if _sound("".join(x)) != _sound("".join(y)):
        apart = kinds ^ others
        if (kinds and others and not kinds & others) or apart - _OFTEN_LEFT_OUT:
            return False
        short, long = sorted((own, more), key=len)
        rest = list(long)
        for w in short:
            hit = next((r for r in rest if _sound(r) == _sound(w) or _alike(r, w, 0.88)), None)
            if hit is None:
                rest = [] if _sound("".join(short)) == _sound("".join(long)) else None
                break
            rest.remove(hit)
        if rest is None:
            return False
        extra, found = len(rest) + len(apart), len(short)
    holy = (kinds | others) & {"temple", "church", "mosque", "dargah", "gurdwara"}
    return extra <= min(2, found) and km <= ((0.5 if holy else 2.0), 0.4, 0.15)[extra]


def same_place(said: str, found: str, *towns: Optional[str]) -> bool:
    """Whether the place found is the one they named: every word that names it is there, not just "station"."""
    drop = LOOSE | {w for t in towns if t for w in _words(t)}
    want = [w for w in _words(said) if w not in drop]
    have, words = norm(found), re.findall(r"[a-z]+", found.lower())
    if want:
        return all(w in have or _initials(w, words) or (len(w) > 4 and any(_alike(w, h, 0.88) for h in _joined(words))) for w in want)
    named = [w for w in _words(said) if w not in _NO_NAMES]
    return bool(named) and any(t and norm(t) in norm(said) for t in towns) and all(w in have for w in named)
