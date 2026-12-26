"""A town's guide as a small vector file, so a phone finds the right words of it by meaning without internet.

    pack (kb/export.py) -> units -> cleaned, repeats out -> filed by meaning (small/meaning.py) -> tried -> city-N-vM.vec.gz

A unit is one statement that stands by itself: what a fact, a key point, a line of a place's card, a stop of a guided tour or one or two
sentences of a section say. Each is filed under its town and its place or section. Small units are what makes a question land on the right
words; how much of them is read out or given to the model on the phone is decided there, by what the question needs.

The phone files only the question (EmbeddingGemma 2, the same model: lib/features/ai/rag/guide_vectors.dart) and compares it with the
numbers in here. They are cut to 256 and kept as whole numbers from -127 to 127: 256 bytes a unit.

Measured on 105 questions in four languages about twelve guides (design document, section 31), right words first / among the first three:
90 / 101 this way; by words 62 / 70; words and meaning mixed 82 / 92; BGE-M3, a model of 2.2 GB, 77 / 89; the best twenty read again by a
reranker of 2.3 GB 86 / 98. With all fields of the tours and the arrival read as well: 92 / 103; what a section says of one sight is filed under that sight, which
changes nothing there and finds prices and hours by the name of the sight. Questions written ahead for each unit and filed with it (HyPE, arXiv 2607.29402) changed nothing: they help
where passages are long, and these are one statement each.
"""
from __future__ import annotations

import asyncio
import base64
import glob
import gzip
import json
import logging
import math
import os
import re
from dataclasses import dataclass, replace
from typing import Callable, Optional

logger = logging.getLogger(__name__)

FORMAT = 1
CUT = 2                                # one more whenever units are cut, cleaned or filed differently: every file is made again
MODEL = "embeddinggemma-2-text-270m"
DIMS = 256
SHORTEST, LONGEST = 18, 320            # letters of a unit
SAME = 0.95                            # from here on two units say the same

# How much a unit is trusted, and which of two that say the same stays.
OFFICIAL, CHECKED, WRITTEN, SAID = 3, 2, 1, 0

# A fact's topic as the part of the guide it belongs to.
PARTS = {
    "weather": "when_to_go", "best_time": "when_to_go", "crowds": "when_to_go", "festivals": "when_to_go", "how_to_reach": "getting_there",
    "getting_around": "getting_around", "food": "food", "shopping": "shopping", "scams": "safety", "safety": "safety", "warnings": "safety",
    "emergency": "health", "health": "health", "dress_code": "etiquette", "etiquette": "etiquette", "money": "practical",
    "connectivity": "practical", "facilities": "practical", "accessibility": "practical", "tickets": "tickets", "hours": "hours",
    "duration": "time_needed", "history": "history", "overview": "overview", "nearby": "overview", "photography": "practical", "tips": "tips",
}
# What people ask for as a kind of place, and how they call it (a place's `for`, serves.py).
KINDS = {
    "views": "Viewpoints and places with a view", "temples": "Temples and holy places", "history": "Historic places, forts and palaces",
    "museums": "Museums", "gardens": "Parks and gardens", "falls": "Waterfalls", "water": "Lakes, boating and places by the water",
    "beaches": "Beaches", "wildlife": "Places for wildlife and birds", "treks": "Treks and hikes", "adventure": "Adventure and water sports",
    "family": "Places for families with children", "markets": "Markets and places to shop", "restaurants": "Restaurants and places to eat",
    "street_food": "Street food", "cafes": "Cafes and bakeries", "nightlife": "Bars, pubs and nightlife", "art": "Art and crafts",
    "shows": "Shows and performances", "wellness": "Yoga, spa and wellness", "photos": "Good places for photos", "rides": "Rides and boat trips",
    "local_life": "Places to see local life", "festivals": "Festivals and fairs",
}
IN_A_LIST = 8
CARD = (("tickets", "Tickets"), ("hours", "Open"), ("time_needed", "Time needed"), ("best_time", "Best time"), ("how_to_reach", "How to reach"))

_SEEN = re.compile(r",?\s*\(?\b(?:when |as |last )?(?:noted|seen|reported)(?: in)? (?:\d+ )?[A-Z][a-z]{2,8} \d{4}\)?")
_ASIDE = re.compile(r"\s*\((?:seen|map data|\d+ sources|sources disagree)[^)]*\)")
_END = re.compile(r"(?<!\bRs\.)(?<!\bSt\.)(?<!\bDr\.)(?<!\bMr\.)(?<!\bMt\.)(?<!\bNo\.)(?<!\bSri\.)(?<!\bapprox\.)(?<!\b[A-Z]\.)(?<=[.!?])\s+(?=[A-Z0-9\"₹])")
# Such a sentence says nothing without the one before it.
_LEANS = re.compile(r"^(?:It|Its|They|Their|This|These|Those|He|She|His|Her|There|However|Also|But|And|So|Both|Here|Another|Additionally|"
                    r"In addition|Meanwhile|Instead|Otherwise|Then)\b")
# What the map knows about every shop and bank, and nobody asks a guide.
_IDLE = re.compile(r"\bis (?:not |limited )?wheelchair accessible|\bwheelchair access(?:ibility)? is limited|above sea level|^Entry to .{3,60} is free \(map data\)", re.I)
# The voice of a guided tour, not what it tells.
_TALK = re.compile(r"\b(?:walk with me|let us|let's|take a moment|imagine|picture (?:this|yourself)|welcome to|look (?:around|up|closely|closer)|"
                   r"(?:we|you) (?:stand|now|begin|start|step|arrive|move|are standing|can almost)|as (?:we|you) (?:walk|step|stand|enter|move|look))\b", re.I)
_DAYS = {"Mo": "Mon", "Tu": "Tue", "We": "Wed", "Th": "Thu", "Fr": "Fri", "Sa": "Sat", "Su": "Sun"}
_MAP_HOURS = re.compile(r"\b(?:(?:Mo|Tu|We|Th|Fr|Sa|Su)(?:-(?:Mo|Tu|We|Th|Fr|Sa|Su))?,? ?)*\b\d\d:\d\d-\d\d:\d\d")
_NUMBERS = re.compile(r"\d+(?:[.,:]\d+)?")
# A capital letter before a sight's name makes it a part of a longer one ("Raja Rose Garden"), unless the sentence only begins there.
_LONGER = re.compile(r"(?<!\w)(?!(?:The|At|In|Near|Inside|Around|Visit|See|Try|Enjoy|Explore|Entry|From)\b)[A-Z][\w.'\u2019]* $")
_ONLY_NAMED_AFTER = re.compile(r"^(?: [A-Z][\w.]*)* (?:Station|Airport|Road|Street|Stand|Hospital|Hotel|Metro|Circle|Nagar|Layout)\b")
_BESIDE = re.compile(r"\b(?:near|by|beside|behind|opposite|outside|next to|close to|from|towards?) (?:the )?$", re.I)


@dataclass
class Unit:
    text: str
    head: str                          # its place or the part of the guide: what the statement is about
    part: str
    place: Optional[int] = None
    trust: int = SAID
    seen: Optional[str] = None         # year and month
    vary: bool = False                 # sources differ
    of: tuple[int, ...] = ()           # the places a list names
    asked: str = ""                    # filed under this question, not under its own words (basics.py)

    def title(self, town: str) -> str:
        return town if self.head == town else f"{town}, {self.head}"


def _clock(m: re.Match) -> str:
    h, mm = int(m[1]) % 24, m[2]
    return f"{h % 12 or 12}{'' if mm == '00' else ':' + mm} {'am' if h < 12 else 'pm'}"


def _said_hours(m: re.Match) -> str:
    """'Tu-Fr 10:00-18:00' of the map as people say it: 'Tue to Fri 10 am to 6 pm'."""
    out = m[0].replace("Mo-Su", "every day")
    out = re.sub(r"\b(Mo|Tu|We|Th|Fr|Sa|Su)-(Mo|Tu|We|Th|Fr|Sa|Su)\b", lambda d: f"{_DAYS[d[1]]} to {_DAYS[d[2]]}", out)
    out = re.sub(r"\b(Mo|Tu|We|Th|Fr|Sa|Su)\b", lambda d: _DAYS[d[1]], out)
    return re.sub(r"(\d\d):(\d\d)", _clock, re.sub(r"(\d\d:\d\d)-(\d\d:\d\d)", r"\1 to \2", out))


def km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    dy, dx = math.radians(lat2 - lat1), math.radians(lng2 - lng1) * math.cos(math.radians((lat1 + lat2) / 2))
    return 6371.0 * math.hypot(dx, dy)


def clean(text: object) -> str:
    out = _MAP_HOURS.sub(_said_hours, _ASIDE.sub("", _SEEN.sub("", str(text or ""))))
    out = re.sub(r"\s+", " ", out).strip(" -•")
    return re.sub(r"\s+([.,;])", r"\1", out)


def sentences(body: str) -> list[str]:
    """One statement each: a sentence, with the next one when that leans on it."""
    out: list[str] = []
    for para in re.split(r"\n\s*\n", body or ""):
        first = True
        for s in _END.split(clean(para)):
            s = s.strip()
            if not s:
                continue
            if not first and _LEANS.match(s) and len(out[-1]) + len(s) < LONGEST:
                out[-1] += " " + s
            else:
                out.append(s)
            first = False
    return out


def units(pack: dict) -> list[Unit]:
    """All a guide says, most trusted first."""
    if basics := pack.get("basics"):
        say = [Unit(text, head, part, trust=OFFICIAL if source[1] else CHECKED) for part, head, text, source in basics]
        return say + [replace(u, asked=q) for u in say for q in pack["asked"].get(u.head, ())]
    town = pack["city"]["name"]
    out: list[Unit] = []

    def add(text, head, part, place=None, trust=SAID, seen=None, vary=False, of=()):
        text = clean(text)
        if len(text) >= SHORTEST:
            out.append(Unit(text, head, part, place, trust, seen, vary, tuple(of)))

    essentials = pack.get("essentials") or {}
    for g in (essentials.get("groups") if isinstance(essentials, dict) else essentials) or []:
        for p in g.get("points") or []:
            add(p.get("text"), g["title"], "rules" if g.get("key") == "rules" else "essentials", trust=OFFICIAL if p.get("official") else CHECKED)
        for t in g.get("tiles") or []:
            add(f"{t.get('label')}: {t.get('value')}", g["title"], "essentials", trust=CHECKED)
    for g in pack.get("sections") or []:
        for p in g.get("points") or []:
            add(p.get("text"), g["title"], g["slug"], trust=CHECKED)
        for s in sentences(g.get("body") or ""):
            add(s, g["title"], g["slug"], trust=WRITTEN)
    arrival = pack.get("arrival") or {}
    for p in (arrival.get("first_steps") or []) + (arrival.get("watch_out") or []) + (arrival.get("good_to_know") or []):
        add(p.get("text"), "Arriving", "getting_there", trust=CHECKED)
    for f in arrival.get("fares") or []:
        add(f"{f.get('label')}: {f.get('value')}", "Fares on arrival", "getting_around", trust=CHECKED)

    # "Rose Garden adult entry 50 INR" stands in a section and is still about the garden: who asks for its price finds it there.
    sight = _sights(pack)
    for u in out:
        if u.part not in ("getting_there", "getting_around") and (p := sight(u.text)):
            u.place, u.head = p["id"], p["name"]

    names = {}
    for p in pack.get("places") or []:
        names[p["id"]] = p["name"]
        card, tour = p.get("card") or {}, p.get("tour") or {}
        name, pid = p["name"], p["id"]
        for s in sentences(card.get("summary") or p.get("summary") or ""):
            add(s, name, "overview", pid, WRITTEN)
        for k, label in CARD:
            if card.get(k):
                add(f"{label} for {name}: {card[k]}" if k in ("tickets", "best_time") else f"{name}, {label.lower()}: {card[k]}", name, k, pid, CHECKED)
        if card.get("highlights"):
            add(f"Highlights of {name}: {', '.join(card['highlights'])}", name, "highlights", pid, CHECKED)
        for t in card.get("tips") or []:
            add(t, name, "tips", pid, CHECKED)
        for t in card.get("warnings") or []:
            add(t, name, "safety", pid, CHECKED)
        if tour.get("time_needed") and not card.get("time_needed"):
            add(f"{name}, time needed: {tour['time_needed']}", name, "time_needed", pid, WRITTEN)
        if tour.get("etiquette"):
            add(f"Good manners at {name}: {' '.join(str(t).strip().rstrip('.') + '.' for t in tour['etiquette'])}", name, "etiquette", pid, WRITTEN)
        for t in tour.get("did_you_know") or []:
            add(t, name, "history", pid, WRITTEN)
        if p.get("hours_osm") and not card.get("hours"):
            add(f"{name}, open: {p['hours_osm']}", name, "hours", pid, SAID)
        for stop in tour.get("stops") or []:
            for s in sentences(stop.get("story") or ""):
                if not _TALK.search(s):
                    add(s, name, "history", pid, WRITTEN)
            for t in stop.get("points") or []:
                add(t, name, "history", pid, WRITTEN)
            if stop.get("look_for"):
                add(f"At {name}, look for: {stop['look_for']}", name, "highlights", pid, WRITTEN)
    by_id = {p["id"]: p for p in pack.get("places") or []}
    for w in pack.get("walks") or []:
        stops = [names[i] for i in w.get("places") or [] if i in names]
        if len(stops) > 1:
            add(f"{w['title']}: a walk of {w.get('metres', 0) / 1000:.1f} km past {', '.join(stops[:6])}", "Walks", "walks", trust=CHECKED,
                of=[i for i in w["places"] if i in names][:6])
    _lists(add, pack)

    differ: dict[tuple, dict] = {}
    for f in pack.get("facts") or []:
        pid, text = f.get("place_id"), f.get("text") or ""
        # Banks, clinics and stations are found by "near me", not in the guide.
        if (pid is not None and pid not in by_id) or _IDLE.search(text):
            continue
        if f.get("status") == "conflicting":
            k = (pid, f.get("key"))
            rank = lambda x: (x.get("sources") or 0, x.get("seen") or "", x.get("confidence") or 0)  # noqa: E731
            if k not in differ or rank(f) > rank(differ[k]):
                differ[k] = f
            continue
        _fact(add, f, names, town)
    for f in differ.values():
        _fact(add, f, names, town, vary=True)
    out.sort(key=lambda u: -u.trust)
    return out


def _sights(pack: dict) -> Callable[[str], Optional[dict]]:
    """The one place a sentence is about: its whole name stands there, and no other's."""
    known = sorted((p for p in pack.get("places") or [] if len(re.findall(r"\w{3,}", p["name"])) > 1 or len(p["name"]) > 6 and (p.get("popularity") or 0) >= 0.3),
                   key=lambda p: (-len(p["name"]), -(p.get("popularity") or 0)))

    def find(text: str) -> Optional[dict]:
        low, left, about = text.lower(), text.lower(), []
        for p in known:
            name = p["name"].lower()
            if name not in left or not (m := re.search(rf"(?<!\w){re.escape(name)}(?!\w)", left)):
                continue
            left = left.replace(name, "\0" * len(name))   # "Lake View Point" is not the lake as well
            about.append((p, m.start(), m.end()))
        if len({p["name"].lower() for p, _, _ in about}) != 1 or len(low) != len(text):
            return None
        p, at, end = about[0]
        return None if _LONGER.search(text[:at]) or _BESIDE.search(text[:at]) or _ONLY_NAMED_AFTER.search(text[end:]) else p

    return find


def _far(km: float) -> str:
    return f"{max(round(km * 10), 1) * 100} m" if km < 0.95 else f"{km:.1f} km" if km < 3 else f"{km:.0f} km"


def _lists(add: Callable, pack: dict) -> None:
    """What no single statement says: which places of a kind there are, how far they lie, what is close by, whom to call."""
    city = pack["city"]
    town, centre = city["name"], (city.get("lat"), city.get("lng"))

    def away(p) -> Optional[float]:
        return km(*centre, p["lat"], p["lng"]) if None not in (*centre, p.get("lat"), p.get("lng")) else None

    # "Garden" or "Park" alone names nothing.
    places = sorted((p for p in pack.get("places") or [] if len(re.findall(r"\w{3,}", p["name"])) > 1 or (p.get("popularity") or 0) >= 0.3),
                    key=lambda p: -(p.get("popularity") or 0))
    said = lambda p: p["name"] + (f" ({_far(d)})" if (d := away(p)) is not None and d >= 1 else "")  # noqa: E731
    if len(places) > 2:
        top = places[:IN_A_LIST]
        add(f"Best known places to see in {town}, with how far they are from the centre: {', '.join(said(p) for p in top)}", "Top sights",
            "top_sights", trust=CHECKED, of=[p["id"] for p in top])
    for kind, label in KINDS.items():
        some = [p for p in places if kind in (p.get("for") or ())][:IN_A_LIST]
        if some:
            add(f"{label} in and around {town}: {', '.join(said(p) for p in some)}", label, "kinds", trust=CHECKED, of=[p["id"] for p in some])
    free = [p for p in places if re.match(r"\s*(?:free\b|no (?:entry )?fee)", str((p.get("card") or {}).get("tickets") or ""), re.I)][:IN_A_LIST]
    if len(free) > 1:
        add(f"Free to enter in {town}: {', '.join(p['name'] for p in free)}", "Free places", "kinds", trust=CHECKED, of=[p["id"] for p in free])
    told = {f.get("place_id") for f in pack.get("facts") or []}
    for i, p in enumerate(places):
        d = away(p)
        # A park of a large town of which nothing but its place is known is on the map, and nobody asks after it.
        if d is None or (i >= 40 and not (p.get("card") or p.get("summary") or p.get("tour") or p["id"] in told)):
            continue
        near = sorted(((n, q) for q in places if q is not p and q.get("lat") is not None
                       and (n := km(p["lat"], p["lng"], q["lat"], q["lng"])) <= 1.5), key=lambda x: x[0])[:3]
        where = f"{p['name']} is about {_far(d)} from the centre of {town} in a straight line" if d >= 0.3 else f"{p['name']} is in the centre of {town}"
        by = ", ".join(q["name"] + f" ({_far(n)})" for n, q in near)
        add(where + (f"; close by: {by}" if by else ""), p["name"], "where", p["id"], CHECKED, of=[q["id"] for _, q in near])
    help_ = pack.get("services") or []
    for kind, label in (("hospital", "Hospitals"), ("police", "Police stations"), ("information", "Tourist information")):
        some = [x for x in help_ if x["category"] == kind and len(x["name"].split()) > 1 and "quarters" not in x["name"].lower()]
        # Hospitals somebody looked at come first: the map calls many a clinic a hospital.
        some.sort(key=lambda x: (not x.get("urgent"), not x.get("checked"), not x.get("phone"), away(x) or 0))
        if some[:1]:
            add(f"{label} in {town}: " + ", ".join(x["name"] + (f" (phone {x['phone']})" if x.get("phone") else "") for x in some[:5]),
                label, "health" if kind == "hospital" else "safety" if kind == "police" else "practical", trust=CHECKED)


def _fact(add: Callable, f: dict, names: dict, town: str, vary: bool = False) -> None:
    pid = f.get("place_id")
    part = PARTS.get(f.get("topic"), "tips")
    head = names.get(pid) or part.replace("_", " ").capitalize()
    add(f["text"], head, part, pid, CHECKED if (f.get("sources") or 0) > 1 else SAID, (f.get("seen") or "")[:7] or None, vary)


def thin(us: list[Unit], vecs) -> list[int]:
    """Which units stay: of those that say the same about the same thing with the same numbers, the most trusted one."""
    import numpy as np
    keep: list[int] = []
    for i, u in enumerate(us):
        if keep:
            near = np.array(keep)[vecs[keep] @ vecs[i] >= SAME]
            mine = set(_NUMBERS.findall(u.text))
            if any((us[j].place == u.place or None in (us[j].place, u.place)) and mine <= set(_NUMBERS.findall(us[j].text)) for j in near):
                continue
        keep.append(i)
    return keep


def small(vecs):
    """The first [DIMS] numbers, which this model puts the most into, as whole numbers."""
    import numpy as np
    v = vecs[:, :DIMS]
    v = v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)
    return np.clip(np.round(v * 127), -127, 127).astype(np.int8)


def made(pack: dict, file_by_meaning: Callable[[list[str], list[str]], object], before: Optional[dict] = None,
         file_questions: Optional[Callable[[list[str]], object]] = None) -> dict:
    """The file of one guide. [file_by_meaning] turns texts and their titles into rows of numbers, [file_questions] questions (basics.py
    only); what [before] (the last file) has is taken over."""
    import numpy as np
    town = pack["city"]["name"]
    us = list({(u.head, u.text, u.asked): u for u in reversed(units(pack))}.values())[::-1]
    same = before and (before.get("model"), before.get("dims"), before.get("cut"), before["city"]["name"]) == (MODEL, DIMS, CUT, town)
    had = {(before["heads"][u[1]], u[0], u[8] if len(u) > 8 else ""): row for u, row in zip(before["units"], rows(before))} if same else {}
    vecs = np.zeros((len(us), DIMS), np.float32)
    fresh = []
    for i, u in enumerate(us):
        if (old := had.get((u.head, u.text, u.asked))) is not None:
            vecs[i] = old
        else:
            fresh.append(i)
    for some, numbers in (([i for i in fresh if not us[i].asked], lambda of: file_by_meaning([u.text for u in of], [u.title(town) for u in of])),
                          ([i for i in fresh if us[i].asked], lambda of: file_questions([u.asked for u in of]))):
        if some:
            got = np.asarray(numbers([us[i] for i in some]), np.float32)[:, :DIMS]
            vecs[some] = got / np.maximum(np.linalg.norm(got, axis=1, keepdims=True), 1e-9)
    said = [i for i, u in enumerate(us) if not u.asked]
    stay = [said[i] for i in thin([us[i] for i in said], vecs[said])] + [i for i, u in enumerate(us) if u.asked]
    us, vecs = [us[i] for i in stay], vecs[stay]
    heads = list(dict.fromkeys(u.head for u in us))
    parts = list(dict.fromkeys(u.part for u in us))
    return {
        "format": FORMAT, "model": MODEL, "dims": DIMS, "cut": CUT, "version": pack.get("version"), "stamp": stamp(pack.get("version") or 0),
        "city": {k: pack["city"].get(k) for k in ("id", "name", "state", "lat", "lng", "bbox", "aliases")},
        "heads": heads, "parts": parts,
        # text, head, part, place, trust, seen, whether sources differ, the places a list names; the question it is filed under, if it is
        "units": [[u.text, heads.index(u.head), parts.index(u.part), u.place, u.trust, u.seen, int(u.vary), list(u.of), *([u.asked] if u.asked else [])]
                  for u in us],
        "vectors": base64.b64encode(small(vecs).tobytes()).decode(),
    }


def rows(file: dict):
    """The numbers of a file, each row of length 1."""
    import numpy as np
    v = np.frombuffer(base64.b64decode(file["vectors"]), np.int8).reshape(-1, file["dims"]).astype(np.float32)
    return v / np.maximum(np.linalg.norm(v, axis=1, keepdims=True), 1e-9)


def packed(file: dict) -> bytes:
    return gzip.compress(json.dumps(file, ensure_ascii=False, separators=(",", ":")).encode(), 6)


def tried(file: dict, file_questions: Callable[[list[str]], object], most: int = 60) -> tuple[int, int]:
    """Asks the finished file what its own places cost, when they open and how to get there: how many of the questions find it, of how many."""
    import numpy as np
    ask = {"tickets": "entry fee of {}", "hours": "when is {} open", "how_to_reach": "how do I get to {}"}
    parts, heads = file["parts"], file["heads"]
    seen, qs, want = set(), [], []
    for text, h, p, place, *_ in file["units"]:
        if place is None or parts[p] not in ask or (place, p) in seen:
            continue
        seen.add((place, p))
        qs.append(ask[parts[p]].format(heads[h]))
        want.append((place, p))
    qs, want = qs[:most], want[:most]
    if not qs:
        return 0, 0
    q = np.asarray(file_questions(qs), np.float32)[:, :file["dims"]]
    q = q / np.maximum(np.linalg.norm(q, axis=1, keepdims=True), 1e-9)
    top = np.argsort(-(q @ rows(file).T), axis=1)[:, :3]
    us = file["units"]
    return sum(any((us[j][3], us[j][2]) == w for j in t) for t, w in zip(top, want)), len(qs)


# ---- where the files are

INDIA = 0                              # the file of basics.py stands among the towns' under this number


def stamp(version: int) -> str:
    return f"v{version}c{CUT}"


def path(city_id: int, version: int) -> str:
    from . import export
    return os.path.join(export.PACK_DIR, f"city-{city_id}-{stamp(version)}.vec.gz")


_NAME = re.compile(r"-v(\d+)c(\d+)\.vec\.gz$")


def _all(city_id: int) -> list[str]:
    from . import export
    return [p for p in glob.glob(os.path.join(export.PACK_DIR, f"city-{city_id}-v*.vec.gz")) if _NAME.search(p)]


def stamp_of(file: str) -> str:
    return "v{}c{}".format(*_NAME.search(file).groups())


def newest(city_id: int) -> Optional[str]:
    """The last file made for this town, which may still be of the guide's version before: old words found by meaning beat none."""
    return max(_all(city_id), key=lambda p: [int(x) for x in _NAME.search(p).groups()], default=None)


def basics_stamp() -> Optional[str]:
    """Which file of basics.py there is, for the phone's plan."""
    last = newest(INDIA)
    return stamp_of(last) if last else None


def remove(city_id: int, but: Optional[str] = None) -> None:
    for p in _all(city_id):
        if p != but:
            os.remove(p)


# So few of its own prices and opening hours found again means that something is wrong with the file: the last one stays.
LEAST_FOUND, ENOUGH_ASKED = 0.6, 8


def write(city_id: int, version: int) -> Optional[dict]:
    """Makes the file of the guide's [version] and tries it. None when there is nothing to do or the model is not here (takes up to
    some minutes for a large guide the first time, seconds later: run it in a thread)."""
    from . import basics, export
    from ..small import meaning
    out, pack = path(city_id, version), export.pack_path(city_id, version)
    if os.path.exists(out) or not (city_id == INDIA or os.path.exists(pack)) or not meaning.ready():
        return None
    if city_id == INDIA:
        data = basics.pack()
    else:
        with gzip.open(pack, "rt", encoding="utf-8") as fh:
            data = json.load(fh)
    before = None
    if last := newest(city_id):
        try:
            with gzip.open(last, "rt", encoding="utf-8") as fh:
                before = json.load(fh)
        except (OSError, ValueError) as exc:
            logger.warning("guide vectors: the last file of city %s cannot be read: %s", city_id, exc)
    ask = lambda qs: meaning.numbers(qs, "ask")  # noqa: E731
    file = made(data, lambda texts, titles: meaning.numbers(texts, "passage", titles), before, ask)
    found, asked = tried(file, ask)
    told = {"units": len(file["units"]), "found": found, "asked": asked, "stamp": file["stamp"]}
    if asked >= ENOUGH_ASKED and found < LEAST_FOUND * asked:
        logger.warning("guide vectors: city %s kept back, only %d of %d found", city_id, found, asked)
        return {**told, "kept_back": True}
    raw = packed(file)
    with open(out + ".tmp", "wb") as fh:
        fh.write(raw)
    os.replace(out + ".tmp", out)
    remove(city_id, but=out)
    logger.info("guide vectors: city %s, %d units, %d KB, %d of %d found", city_id, len(file["units"]), len(raw) // 1024, found, asked)
    return {**told, "bytes": len(raw)}


async def publish(s, city) -> Optional[dict]:
    """The vector file of the guide there is now. A helper: the guide stands without it."""
    from . import export
    from ..cities import note
    from ..small.shelf import NotNow
    version = export.written(city)
    if not version:
        return None
    try:
        told = await asyncio.to_thread(write, city.id, version)
    except NotNow as exc:
        logger.info("guide vectors: %s", exc)
        return None
    except Exception as exc:  # noqa: BLE001
        logger.warning("guide vectors: city %s failed: %s", city.id, str(exc)[:200])
        told = {"failed": str(exc)[:160], "stamp": stamp(version)}
    if told:
        await note(s, city, kb_vec=told)
        await s.commit()
    return told


async def catch_up(s, most: int = 1) -> int:
    """Files for guides that have none of their version (written before there were any, or while the model was not here)."""
    from sqlalchemy import select
    from . import export
    from ..models import City
    from ..small import meaning
    if not meaning.ready():
        return 0
    from . import basics
    try:
        await asyncio.to_thread(write, INDIA, basics.EDITION)
    except Exception as exc:  # noqa: BLE001
        logger.warning("guide vectors: the basics failed: %s", str(exc)[:200])
    done = 0
    for city in (await s.execute(select(City).where(City.kb_version > 0).order_by(City.kb_refreshed_at.desc()))).scalars().all():
        v = export.written(city)
        last = (city.meta or {}).get("kb_vec") or {}
        # Kept back or failed once: not again before the guide or the cutting changes.
        if os.path.exists(path(city.id, v)) or (last.get("stamp") == stamp(v) and not last.get("bytes")):
            continue
        if await publish(s, city):
            done += 1
        if done >= most:
            break
    return done
