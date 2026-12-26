"""Which cards belong under an answer (design section 8, step 5). Tools make a card of whatever they looked up; it is shown
only when it answers this question: something done or waiting for a tap, the place the answer names, the list asked for.
At most three, and not the same one again within a few messages unless it is asked about again."""
from __future__ import annotations

import re
from typing import Iterable, Optional

from ..cities import km, norm
from ..geo.names import COMMON
from . import blocks
from .route import Look

KEEP = ("did", "ask", "make_media", "trip_change", "profile_change", "checklist", "phrase_card")      # results of what was asked for
ORDER = ("day_timeline", "best_plans", "route_compare", "fare_check", "price_check", "place_list", "safety_brief", "place_card", "tour_card",
         "weather_strip", "map_preview")
_WEATHER = re.compile(r"\b(?:rain\w*|sunny|weather|cloud\w*|temperature|umbrella|degrees|storm\w*|wind\w*|fog\w*|humid|heat|"
                      r"jacket|warm|chilly|cold)\b|°", re.I)
# "Guide me", "guide karo", "show me around": the tour with its voice, not only an answer.
GUIDE_ME = re.compile(r"\b(?:guide|tour) (?:me|us|kar\w*|kijiye|do|dijiye|chahiye|pahije|kara)\b|\bshow (?:me|us) around\b|\bstart (?:the |a |my )?tour\b"
                      r"|\b(?:audio|guided) (?:guide|tour)\b", re.I)
_SAFETY = re.compile(r"\b(?:safe\w*|unsafe|zones?|avoid|risk\w*|danger\w*|careful)\b", re.I)


def named(name: Optional[str], text: str) -> bool:
    """Whether [text] speaks of this place ("the palace" is not enough, "Badi Lake" or "Badi" for Badi Lake is)."""
    if not name or not text:
        return False
    whole = norm(name)
    if len(whole) >= 4 and whole in norm(text):
        return True
    low = text.lower()
    own = _own_words(name)
    return bool(own) and all(re.search(rf"\b{w}", low) for w in own[:3])


def _own_words(name: str) -> list[str]:
    return [w for w in re.findall(r"[a-z]{3,}", name.lower()) if w not in COMMON]


def _first_word(name: Optional[str], text: str) -> int:
    """Where [text] begins to speak of this place; behind its end when it does not."""
    if not named(name, text):
        return len(text)
    low = text.lower()
    return min((m.start() for w in _own_words(name) or name.lower().split() if (m := re.search(rf"\b{re.escape(w)}", low))),
               default=len(text))


def _spoken_of(lists: list[dict], text: str) -> dict:
    """Of several searches the one the answer was written from (when it cannot be told, the last), the places it names
    on top, in its order."""
    best = max(enumerate(lists), key=lambda x: (sum(named(i.get("name"), text) for i in x[1].get("items") or []), x[0]))[1]
    items = best.get("items") or []
    top = sorted((i for i in items if named(i.get("name"), text)), key=lambda i: _first_word(i.get("name"), text))
    order = top + [i for i in items if all(i is not t for t in top)]
    if all(a is b for a, b in zip(order, items)):
        return best
    return {**best, "items": order, **({} if order[0] is items[0] else {"closest": False})}       # the first is not the nearest now


def _fits(c: dict, look: Look, text: str, asked: str) -> bool:
    t = c["type"]
    if look.talk or look.emergency or look.intent in ("chat", "app", "other"):
        return False
    if t == "tour_card" and GUIDE_ME.search(asked):          # what they asked for, however the answer calls the place
        return True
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
    from ..near import STREETS
    rows, seen = [], set()
    for p in places[:8]:
        if norm(p.get("name") or "") in seen:           # the map has some places twice
            continue
        seen.add(norm(p.get("name") or ""))
        d = int(km(at[0], at[1], p["lat"], p["lng"]) * 1000 * STREETS) if at and p.get("lat") is not None else None
        rows.append({k: v for k, v in {**{f: p.get(f) for f in ("place_id", "name", "category", "icon", "lat", "lng", "hours", "picture")},
                                       **({"distance_m": d, "rough": True} if d is not None and d < 60_000 else {})}.items()
                     if v is not None})
    return blocks.place_list("Places in this answer", rows[:6])


def pick(cards: list[dict], look: Look, text: str, *, message: str = "", shown: Iterable[str] = (),
         at: Optional[tuple[float, float]] = None, limit: int = 3) -> list[dict]:
    """[shown]: ids of the cards of the last messages; [at]: where the traveller is, for the distances in a list."""
    asked, shown = f"{message} {look.query}", set(shown)
    kept = [c for c in cards if c["type"] in KEEP]
    fit = [c for c in cards if c["type"] in ORDER and _fits(c, look, text, asked)
           and (c["id"] not in shown or c["type"] in ("day_timeline", "best_plans") or named(c.get("name") or "", message))]
    if days := [c for c in fit if c["type"] == "day_timeline"]:       # a plan has its places, the weather and the map on it
        fit = days + [c for c in fit if c["type"] == "map_preview"]
    if GUIDE_ME.search(message) and any(c["type"] == "tour_card" for c in fit):      # the tour opens with the place itself
        fit = [c for c in fit if c["type"] != "place_card"]
    places = [c for c in fit if c["type"] == "place_card"]
    if len(places) > 1:
        fit = [c for c in fit if c["type"] != "place_card"]
        if not any(c["type"] in ("place_list", "day_timeline") for c in fit):
            fit.append(_as_rows(places, at))
    if lists := [c for c in fit if c["type"] == "place_list"]:
        fit = [c for c in fit if c["type"] != "place_list"] + [_spoken_of(lists, text)]
    fit.sort(key=lambda c: ORDER.index(c["type"]))
    return kept + fit[:max(0, limit - len(kept))] + [c for c in cards if c["type"] == "source_list"][:1]
