"""Which town, region or well-known spot of India a text names, in English, Hinglish or an Indian script, without asking
anybody: a table of about 1,500 names in ten languages (towns.tsv, from Wikidata, CC0).

Indian languages glue endings to a name ("மதுரைக்கு", "মুন্নারে"), so there a word may start with it; in Latin letters it
must stand alone. Names that are also everyday words ("gaya", "Puri") count only when written with a capital letter.
"""
from __future__ import annotations

import math
import re
from dataclasses import dataclass
from functools import lru_cache
from pathlib import Path
from typing import Optional

TABLE = Path(__file__).with_name("towns.tsv")


@dataclass(frozen=True, order=True)
class Town:
    name: str
    lat: float
    lng: float


@lru_cache(maxsize=1)
def _table() -> tuple[dict[str, Town], set[str], dict[str, list[tuple[str, Town]]]]:
    """(names in Latin letters, those that are everyday words too, names in Indian scripts by their first two letters)."""
    latin: dict[str, Town] = {}
    words: set[str] = set()
    script: dict[str, list[tuple[str, Town]]] = {}
    for line in TABLE.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        name, lat, lng, others = line.split("\t")
        plain = name.rstrip("*")
        town = Town(plain, float(lat), float(lng))
        if plain != name:
            words.add(plain.lower())
        for other in [plain, *others.split("|")]:
            if not other:
                continue
            if other[0].isascii():
                latin.setdefault(other.lower(), town)
            else:
                script.setdefault(other[:2], []).append((other, town))
    for names in script.values():
        names.sort(key=lambda n: -len(n[0]))
    return latin, words, script


_LATIN_WORD = re.compile(r"[A-Za-z][A-Za-z']*")
_SCRIPT_WORD = re.compile(r"[\u0900-\u0D7F\u200c\u200d]+")
# What stands last in a name changes when an ending follows: "மதுரை" and "மதுரையில்", "ബേക്കൽ" and "ബേക്കലിൽ".
_ENDING = re.compile(r"[\u093e-\u094d\u09be-\u09cd\u0a3e-\u0a4d\u0abe-\u0acd\u0bbe-\u0bcd\u0c3e-\u0c4d\u0cbe-\u0ccd\u0d3e-\u0d4d\u0902\u0982\u0a02\u0a82\u0c02\u0c82\u0d02]+$|ம்$")
_CHILLU = str.maketrans("ൺൻർൽൾൿ", "ണനരലളക")


# States and regions of the table: one is never "in" them when the question is which town it is.
_WIDE = {"kerala", "maharashtra", "tamil nadu", "goa", "west bengal", "gujarat", "assam", "karnataka", "odisha", "andhra pradesh",
         "uttar pradesh", "rajasthan", "madhya pradesh", "bihar", "arunachal pradesh", "sikkim", "himachal pradesh", "haryana", "punjab", "manipur",
         "chhattisgarh", "uttarakhand", "tripura", "jharkhand", "nagaland", "telangana", "andaman and nicobar islands", "mizoram", "meghalaya",
         "jammu and kashmir", "lakshadweep", "ladakh", "sundarbans", "kashmir valley", "salsette"}


KNOWN = 700                 # so many names from the top of the table are destinations of their own


@lru_cache(maxsize=1)
def _spread() -> list[tuple[Town, float]]:
    """Every town with how far it reaches, in km: the table begins with the best known ones, and those are the large ones."""
    latin, _, _ = _table()
    known = list(dict.fromkeys(t for t in latin.values() if t.name.lower() not in _WIDE))
    return [(t, 22.0 if i < 70 else 12.0 if i < 350 else 6.0) for i, t in enumerate(known)]


def at(lat: float, lng: float, stretch: float = 1.0) -> Optional[Town]:
    """The town somebody at this position would say they are in; None in the open country. [stretch] 2: the one they would say it is near."""
    east = 111.3 * math.cos(math.radians(lat))
    off, town = min((math.hypot((t.lat - lat) * 111.3, (t.lng - lng) * east) / reach, t) for t, reach in _spread())
    return town if off <= stretch else None


def well_known(town: Town) -> bool:
    """People travel to it for itself, as to Matheran or Hampi; the later names of the table are villages beside such towns."""
    return next((i for i, (t, _) in enumerate(_spread()) if t == town), KNOWN) < KNOWN


def _starts(word: str, name: str) -> bool:
    """Is [word] the name, with or without an ending?"""
    if word == name:
        return True
    stem = _ENDING.sub("", name) if len(name) >= 5 else name
    if len(stem) < 4 or len(word) > len(name) + 6:
        return False
    return word.startswith(stem[:-1] + stem[-1].translate(_CHILLU) if "\u0d7a" <= stem[-1] <= "\u0d7f" else stem)


def named(text: str) -> list[tuple[int, Town]]:
    """Every town the text names, with where it stands, longest names first when they overlap."""
    latin, everyday, script = _table()
    out: list[tuple[int, Town]] = []
    found = [(m.start(), m.group()) for m in _LATIN_WORD.finditer(text or "")]
    i = 0
    while i < len(found):
        for n in (4, 3, 2, 1):
            part = found[i:i + n]
            if len(part) < n:
                continue
            town = latin.get(" ".join(w for _, w in part).lower())
            if town is None:
                continue
            if n == 1 and town.name.lower() in everyday and (i == 0 or not part[0][1][0].isupper()):
                continue
            out.append((part[0][0], town))
            i += n - 1
            break
        i += 1
    words = [(m.start(), m.group()) for m in _SCRIPT_WORD.finditer(text or "")]
    for k, (at, word) in enumerate(words):
        rest = " ".join(w for _, w in words[k:k + 4])
        for name, town in script.get(word[:2], []):
            if rest.startswith(name) if " " in name else _starts(word, name):
                out.append((at, town))
                break
    return sorted(out, key=lambda x: x[0])


_TO = re.compile(r"\b(?:to|towards|for|reach|visit)\s+$", re.I)


def about(text: str) -> Optional[Town]:
    """The one town a message is about: where they want to go when they name two, else the first."""
    hits = named(text)
    if not hits:
        return None
    for at, town in reversed(hits):
        if _TO.search(text[:at]):
            return town
    return hits[0][1]


def near(lat: float, lng: float, within_km: float) -> Optional[Town]:
    """The known town or spot closest to a point."""
    def off(t: Town) -> float:
        return math.hypot((t.lat - lat) * 111.0, (t.lng - lng) * 111.0 * math.cos(math.radians(lat)))
    best = min({*_table()[0].values()}, key=off, default=None)
    return best if best is not None and off(best) <= within_km else None
