"""Which cards belong under an answer (design section 8, step 5). Tools make a card of whatever they looked up; it is shown
only when it answers this question: something done or waiting for a tap, the place the answer names, the list asked for.
At most three, and not the same one again within a few messages unless it is asked about again."""
from __future__ import annotations

import re
from typing import Iterable, Optional

from ..cities import km, norm
from . import blocks
from .route import Look

KEEP = ("did", "ask", "trip_change", "profile_change", "checklist", "phrase_card")      # results of what was asked for
ORDER = ("day_timeline", "route_compare", "fare_check", "price_check", "place_list", "safety_brief", "place_card", "tour_card",
         "weather_strip", "map_preview")
_COMMON = set("""the and for near temple fort palace museum lake park garden gardens beach market falls waterfall point view
viewpoint hotel hostel restaurant cafe church mosque station road street city national old new shri sri shree gate hill hills
dam bridge caves cave tower bazaar chowk ghat government railway junction bus stand""".split())
_WEATHER = re.compile(r"\b(?:rain\w*|sunny|weather|cloud\w*|temperature|umbrella|degrees|storm\w*|wind\w*|fog\w*|humid|heat|"
                      r"jacket|warm|chilly|cold)\b|°", re.I)
_SAFETY = re.compile(r"\b(?:safe\w*|unsafe|zones?|avoid|risk\w*|danger\w*|careful)\b", re.I)


def named(name: Optional[str], text: str) -> bool:
    """Whether [text] speaks of this place ("the palace" is not enough, "Badi Lake" or "Badi" for Badi Lake is)."""
    if not name or not text:
        return False
    whole = norm(name)
    if len(whole) >= 4 and whole in norm(text):
        return True
    low = text.lower()
    own = [w for w in re.findall(r"[a-z]{3,}", name.lower()) if w not in _COMMON]
    return bool(own) and all(re.search(rf"\b{w}", low) for w in own[:3])


def _fits(c: dict, look: Look, text: str, asked: str) -> bool:
    t = c["type"]
    if look.talk or look.emergency or look.intent in ("chat", "app", "other"):
        return False
    if t in ("place_card", "tour_card"):
        # An answer in another script names the place its own way: then the question decides.
        return named(c.get("name"), text) or (not re.search(r"[A-Za-z]{4}", text) and named(c.get("name"), asked))
    if t == "place_list":
        return look.intent in ("near", "idea", "way", "plan", "safety", "trouble") or any(
            named(i.get("name"), text) for i in c.get("items") or [])
    if t == "map_preview":
        return look.intent in ("safety", "way", "plan")
    if t == "safety_brief":
        return look.intent == "safety" or (c.get("level") not in (None, "clear") and bool(_SAFETY.search(text)))
    if t == "weather_strip":
        return bool(_WEATHER.search(text)) or ("weather" in look.needs and not text.isascii())
    return True                                             # made by a tool that is only called on purpose


def _as_rows(places: list[dict], at: Optional[tuple[float, float]]) -> dict:
    """Several places in one answer: one list with a row each instead of a pile of cards."""
    rows = []
    for p in places[:6]:
        d = int(km(at[0], at[1], p["lat"], p["lng"]) * 1000) if at and p.get("lat") is not None else None
        rows.append({k: v for k, v in {**{f: p.get(f) for f in ("place_id", "name", "category", "icon", "lat", "lng", "hours")},
                                       "distance_m": d if d is not None and d < 60_000 else None}.items() if v is not None})
    return blocks.place_list("Places in this answer", rows)


def pick(cards: list[dict], look: Look, text: str, *, message: str = "", shown: Iterable[str] = (),
         at: Optional[tuple[float, float]] = None, limit: int = 3) -> list[dict]:
    """[shown]: ids of the cards of the last messages; [at]: where the traveller is, for the distances in a list."""
    asked, shown = f"{message} {look.query}", set(shown)
    kept = [c for c in cards if c["type"] in KEEP]
    fit = [c for c in cards if c["type"] in ORDER and _fits(c, look, text, asked)
           and (c["id"] not in shown or named(c.get("name") or "", message))]
    places = [c for c in fit if c["type"] == "place_card"]
    if len(places) > 1:
        fit = [c for c in fit if c["type"] != "place_card"]
        if not any(c["type"] in ("place_list", "day_timeline") for c in fit):
            fit.append(_as_rows(places, at))
    fit.sort(key=lambda c: ORDER.index(c["type"]))
    return kept + fit[:max(0, limit - len(kept))] + [c for c in cards if c["type"] == "source_list"][:1]
