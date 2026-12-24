"""Where the traveller is, said together with its age: a position is a fact about a moment, not about now."""
from __future__ import annotations

from datetime import date
from typing import Optional

from ..geo import names

HERE_S = 3600              # up to an hour old, a position still says where they are
TOWN_S = 3 * 3600          # up to three hours old, a town still answers "here"
SHARP_M, SHARP_S = 150, 600        # as sharp and as fresh as it takes to say which shop is the nearest


def ago(seconds: float) -> str:
    """4 minutes, 1 hour, 9 hours, 2 days"""
    m = int(max(0, seconds) // 60)
    n, unit = (m, "minute") if m < 60 else (m // 60, "hour") if m < 48 * 60 else (m // 1440, "day")
    return "less than a minute" if m < 1 else f"{n} {unit}{'' if n == 1 else 's'}"


def _metres(m: int) -> str:
    return f"{m} m" if m < 1000 else f"{m / 1000:.1f} km"


def where_text(ctx, city_hint: Optional[str] = None) -> str:
    """The line about the place in Saarthi's instructions. Never a town without its age."""
    town = ctx.city.name if ctx.city else city_hint
    if ctx.lat is not None:
        town = town or "an area not in the city list"
        if ctx.pos_age_s is None:                       # app versions before 3.1
            return f"The traveller is in {town} (location shared)."
        if ctx.pos_age_s <= HERE_S:
            exact = f", {_metres(ctx.accuracy_m)}" if ctx.accuracy_m else ""
            return f"The traveller is in {town}, position {ago(ctx.pos_age_s)} old{exact}."
        return _last_seen(town, ctx.pos_age_s)
    if town:
        if ctx.city_age_s is None:
            return (f"The phone last knew them in {town}; when is not known, so check with them before you rely"
                    " on it.")
        if ctx.city_age_s <= HERE_S:
            return f"The traveller is in {town} (the town only, seen {ago(ctx.city_age_s)} ago)."
        return _last_seen(town, ctx.city_age_s)
    return "Where they are is not known; ask if it matters."


def _last_seen(town: str, age_s: float) -> str:
    return (f"They were last seen in {town} {ago(age_s)} ago; where they are now is not known. Do not take {town} for"
            " where they are: go by their plan for today, or ask.")


def _today(trip: list[dict], today: date) -> Optional[str]:
    for t in trip:
        start, end = (t.get("start") or "")[:10], (t.get("end") or t.get("start") or "")[:10]
        if start and start <= today.isoformat() <= end:
            return t.get("city") or t.get("name")
    return None


def town_is_current(ctx) -> bool:
    """Whether ctx.city still says where they are (an app before 3.1 sends no age: believed, as before)."""
    age = ctx.pos_age_s if ctx.lat is not None else ctx.city_age_s
    return ctx.city is not None and (age is None or age <= TOWN_S)


def _is_their_town(ctx, name: str) -> bool:
    return ctx.city is not None and names.plain(name) in {names.plain(n) for n in [ctx.city.name, *(ctx.city.aliases or [])]}


def is_here(ctx, place: str) -> bool:
    """Whether a model's words for a place only mean where they are: "me", "current location", the town they are in."""
    place = place.partition(",")[0].strip()
    return not place or names.means_here(place) or (town_is_current(ctx) and _is_their_town(ctx, place))


def missing(ctx, look) -> Optional[str]:
    """How well the phone should say where it is before this is answered: "exact" for what is nearest, "rough" for a way or the
    safety around them. None when that is known, does not matter, or the message is about somewhere else. The words of a
    message alone do not show it: "I prefer veg" goes on from "dinner near me"; so whoever read the message decides."""
    if look.talk or look.emergency or not look.known:
        return None
    if look.town.strip() and not _is_their_town(ctx, look.town):
        return None
    if look.intent == "near" or "near" in look.needs:
        sharp = ctx.lat is not None and (ctx.pos_age_s or 0) <= SHARP_S and (ctx.accuracy_m or 0) <= SHARP_M
        return None if sharp or not is_here(ctx, look.around) else "exact"
    if look.intent == "way" or ("safety" in look.needs and not look.town.strip()):
        return None if ctx.lat is not None and (ctx.pos_age_s or 0) <= HERE_S else "rough"
    return None


def missing_for(ctx, tool: str, args: dict) -> Optional[str]:
    """The same for a tool the model chose by itself: the first look did not see that the answer would depend on where they are."""
    if not ctx.can_locate:
        return None
    if tool == "nearby" and is_here(ctx, args.get("around") or ""):
        sharp = ctx.lat is not None and (ctx.pos_age_s or 0) <= SHARP_S and (ctx.accuracy_m or 0) <= SHARP_M
        return None if sharp else "exact"
    if tool == "safe_route" and not (args.get("origin") or "").strip():
        return None if ctx.lat is not None and (ctx.pos_age_s or 0) <= HERE_S else "rough"
    return None


def here_name(ctx, today: date) -> Optional[str]:
    """The town "here" stands for: where the phone is, else where the plan says they are today."""
    return ctx.city.name if town_is_current(ctx) else _today(ctx.trip, today)
