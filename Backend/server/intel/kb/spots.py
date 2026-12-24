"""Where the stops of a guided tour are: the gates, towers, shrines and ponds the map names inside a fort, a temple or a garden.
With their positions a story begins by itself at its stop; a stop the map does not know follows the one before it.
"""
from __future__ import annotations

import re
from typing import Optional

from ..geo import osm
from ..geo.names import _KIND, _alike, telling
from ..models import Place

# What a name on the map must be to be a stop: something one looks at, not a shop or a stand.
_THINGS = "historic|tourism|building|natural|leisure|man_made|barrier|memorial|artwork_type|waterway|water|attraction|tomb|place_of_worship"
_NOT = {"shop", "highway", "office", "public_transport", "railway"}
_NOT_AMENITY = {"parking", "atm", "bank", "restaurant", "cafe", "fast_food", "toilets", "pharmacy", "school", "fuel", "taxi", "bus_station", "police"}
_SAME = {"darwaza": "gate", "darwaja": "gate", "dwar": "gate", "darwazas": "gate"}
_LEFT_OUT = {"pavilion", "building", "complex", "monument", "main", "ancient"}        # "Bala Hissar" is the Bala Hissar Pavilion
_BUILT = {"temple", "mosque", "church", "chapel", "cathedral", "shrine", "palace", "castle", "fort", "gatehouse", "tower", "ruins", "pavilion", "monument"}
MOST = 40


def reach_m(p: Place) -> int:
    """How far from its middle a place goes."""
    box = (p.details or {}).get("box")
    if not box:
        return 200
    s, w, n, e = box
    return int(min(400, max(90, max((n - s) * 111_000, (e - w) * 105_000) / 2 + 40)))


async def around(p: Place) -> Optional[list[dict]]:
    """The named things in and at a place; None when the map did not answer."""
    if p.lat is None:
        return []
    found = await osm.overpass_or_none(
        f'[out:json][timeout:25];nwr(around:{reach_m(p)},{p.lat:.5f},{p.lng:.5f})[name][~"^({_THINGS})$"~"."];out center tags {MOST * 3};', ttl=60 * 86400)
    if found is None:
        return None
    out, seen = [], {(p.name or "").lower(), *((a or "").lower() for a in p.aliases or [])}
    for el in found:
        t = el.get("tags") or {}
        name = (t.get("name:en") or t.get("name") or "").strip()
        lat, lng = el.get("lat") or (el.get("center") or {}).get("lat"), el.get("lon") or (el.get("center") or {}).get("lon")
        if lat is None or not re.search(r"[A-Za-z]{3}", name) or name.lower() in seen or _NOT & t.keys() or t.get("amenity") in _NOT_AMENITY:
            continue
        if t.get("natural") == "tree" or not (t.keys() - {"building", "building:levels", "addr:street"}) & set(_THINGS.split("|")) and t.get("building") not in _BUILT:
            continue                                   # a tree with a sign, an office block
        seen.add(name.lower())
        what = next((t[k] for k in ("historic", "tourism", "natural", "man_made", "leisure", "barrier", "building") if t.get(k) not in (None, "yes")), "")
        out.append({"name": name[:80], "what": what.replace("_", " "), "lat": round(float(lat), 6), "lng": round(float(lng), 6)})
    return out[:MOST]


def _said(text: str, drop: set[str]) -> set[str]:
    return {_SAME.get(w) or _KIND.get(w, w) for w in telling(text, drop | _LEFT_OUT)}


def match(title: str, spots: list[dict], place: str = "") -> Optional[dict]:
    """The spot a stop's title names: all words of the spot's own name are in it, a gate may be called a darwaza."""
    drop, best = telling(place), None
    title_words = _said(title, set())
    for sp in spots:
        own = _said(sp["name"], drop)
        if not own - {*_KIND.values(), "gate", "tower", "pond", "well", "tank", "garden", "wall"} or not all(any(_alike(w, x, 0.88) for x in title_words) for w in own):
            continue                                   # "the lake" could be any
        if best is None or len(own) > best[0]:
            best = (len(own), sp)
    return best[1] if best else None


def place_stops(tour: dict, spots: list[dict], place: str = "") -> dict:
    """The [tour] with the position of every stop the map knows. No spot is used twice."""
    left, stops = list(spots), []
    for st in tour.get("stops") or []:
        if st.get("lat") is None and (sp := match(st["title"], left, place)):
            st, left = {**st, "lat": sp["lat"], "lng": sp["lng"]}, [x for x in left if x is not sp]
        stops.append(st)
    return {**tour, "stops": stops, "placed": True}
