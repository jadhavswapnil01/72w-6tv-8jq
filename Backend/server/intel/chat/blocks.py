"""UI blocks the chat can show (plan section 13.2). A whitelisted catalogue: each block is plain JSON with a
`type`, a version `v` and an `id`; the app renders the types and versions it knows and shows the rest as text
(`fallback`). Blocks are built from tool results by the server, never written by the model, so what a card says
is what the data says.
"""
from __future__ import annotations

import hashlib
import json
import uuid
from typing import Any, Optional

from ..kb import pictures

CATALOGUE = {
    "place_card": 1, "place_list": 1, "map_preview": 1, "safety_brief": 1, "weather_strip": 1,
    "day_timeline": 1, "checklist": 1, "phrase_card": 1, "source_list": 1, "trip_change": 1,
    "profile_change": 1, "tour_card": 1, "fare_check": 1, "route_compare": 1,
    "price_check": 1, "did": 1, "ask": 1, "best_plans": 1,
    "make_media": 1,
}

CATEGORY_ICONS = {
    "hospital": "local_hospital", "clinic": "medical_services", "police": "local_police", "pharmacy": "local_pharmacy",
    "atm": "local_atm", "toilets": "wc", "fuel": "local_gas_station", "information": "info",
    "transport": "directions_bus", "market": "storefront", "religious": "temple_hindu", "viewpoint": "landscape",
    "museum": "museum", "zoo": "pets", "park": "park", "nature": "forest", "heritage": "account_balance",
    "activity": "attractions", "sight": "place", "accommodation": "hotel",
}


def _id(kind: str, payload: Any) -> str:
    h = hashlib.sha1(json.dumps(payload, sort_keys=True, default=str).encode()).hexdigest()[:10]
    return f"{kind}:{h}"


def _block(kind: str, fallback: str, /, **data) -> dict:
    data = {k: v for k, v in data.items() if v not in (None, [], {}, "")}
    return {"type": kind, "v": CATALOGUE[kind], "id": _id(kind, data), "fallback": fallback, **data}


def place_card(p, facts: Optional[list] = None) -> dict:
    d = p.details or {}
    c = d.get("card") or {}
    hours = c.get("hours") or d.get("opening_hours")
    summary = c.get("summary") or p.summary
    return _block(
        "place_card", f"{p.name}: {summary or p.category}",
        place_id=p.id, name=p.name, category=p.category, icon=CATEGORY_ICONS.get(p.category, "place"),
        lat=p.lat, lng=p.lng, summary=summary, tickets=c.get("tickets"), hours=hours,
        time_needed=c.get("time_needed"), best_time=c.get("best_time"), how_to_reach=c.get("how_to_reach"),
        tips=(c.get("tips") or [])[:3], warnings=(c.get("warnings") or [])[:2], phone=d.get("phone"), picture=pictures.shown(p),
        facts=[{"text": f.text, "seen": f.observed_at.strftime("%b %Y") if f.observed_at else None,
                "sources": f.n_sources, "conflicting": f.status == "conflicting"} for f in (facts or [])[:6]],
    )


def place_list(title: str, items: list[dict]) -> dict:
    """items: {place_id, name, category, lat, lng, distance_m, phone, hours}."""
    for it in items:
        it.setdefault("icon", CATEGORY_ICONS.get(it.get("category"), "place"))
    lines = "; ".join(f"{i['name']} ({i['distance_m'] / 1000:.1f} km)" if i.get("distance_m") is not None
                      else i["name"] for i in items[:6])
    return _block("place_list", f"{title}: {lines}", title=title, items=items)


def near_list(found, around: Optional[dict] = None, rough: bool = False) -> dict:
    """What near.find found, nearest or best first. Google's texts are shown with its name (its terms ask for that).
    [around]: the place they asked to look around, {"name", "town"}; without it the ways are from where they are. [rough]: how far
    the places are from them is only known about right."""
    from ..near import distance_text
    title = f"{found.label} {'in' if around['town'] else 'near'} {around['name']}" if around else found.label
    items = [{**p.json(), "icon": found.icon, **({"rough": True} if rough else {})} for p in found.places]
    lines = "; ".join(p.name + (f" ({distance_text(p.distance_m)})" if p.distance_m is not None else "") for p in found.places[:6])
    return _block("place_list", f"{title}: {lines}", title=title, items=items, kind=found.kind, closest=found.closest,
                  around=around,
                  credit="Google Maps" if any(p.source == "google" for p in found.places) else None)


def map_preview(center: tuple[float, float], pins: list[dict], zone_ids: Optional[list[int]] = None,
                line: Optional[list[list[float]]] = None, title: Optional[str] = None) -> dict:
    """pins: {lat, lng, label, icon}; line: [[lat, lng], ...] (a route); zones are drawn from the phone's
    synced zones by id."""
    return _block("map_preview", title or "Map", title=title, center={"lat": center[0], "lng": center[1]},
                  pins=pins[:20], zone_ids=zone_ids or [], line=line)


def safety_brief(level: str, headline: str, points: list[dict], zones: list[dict]) -> dict:
    """level: clear | caution | avoid | danger; points: {icon, text}; zones: {id, level, title, when, distance_m}."""
    return _block("safety_brief", headline, level=level, headline=headline, points=points[:5], zones=zones[:6])


def weather_strip(place: str, w: dict, aqi: Optional[dict] = None) -> dict:
    now = w.get("now") or {}
    bits = [now.get("text"), f"{now['temp_c']} C" if now.get("temp_c") is not None else None]
    fb = f"{place}: " + ", ".join(b for b in bits if b)
    return _block("weather_strip", fb.strip(), place=place, now=now, hours=(w.get("hours") or [])[:12], aqi=aqi)


def day_timeline(title: str, date: Optional[str], stops: list[dict], notes: Optional[list[str]] = None, **more) -> dict:
    """A day as plans/draft.card made it. stops: {key, start, end, name, place_id, lat, lng, category, icon, travel_min, mode, km,
    closes, ticket, picture, note, fixed, kind, usual, stay, at}; minutes: [usual] how long people stay where the day has them longer,
    [stay] how long they chose; [at] when something booked begins that they would reach late. Editable on the phone; changes come back as block events."""
    fb = "; ".join(f"{s['start']} {s['name']}" for s in stops)
    return _block("day_timeline", f"{title}: {fb}", title=title, date=date, stops=stops, notes=notes or [], **more,
                  editable=True)


def best_plans(city: dict, plans: list[dict], holiday: Optional[dict] = None) -> dict:
    """Ready plans of a town as plans/shelf.py lists them; each opens with its map, times and how to arrange it."""
    kept = [{**{k: p[k] for k in ("id", "title", "icon", "start", "end", "km", "from", "verdict", "why") if p.get(k) is not None},
             "stops": [{k: x[k] for k in ("place_id", "name", "category", "picture", "lat", "lng") if x.get(k) is not None} for x in p["stops"][:6]],
             "places": len(p["stops"])} for p in plans]
    return _block("best_plans", f"Ready plans for {city['name']}: " + "; ".join(p["title"] for p in plans), city=city, plans=kept, holiday=holiday)


def make_media(kind: str, label: str, when: str, places: list[str], **wish) -> dict:
    """A story, post, film or book of pages their phone makes from the photos on it (flex/wish.py). wish: trip, closed, items (ids of the plan), whole,
    style, mood, people, focus, seconds, title, words, pace."""
    what = {"story": "Story", "post": "Post", "film": "Film", "book": "Trip book"}[kind]
    return _block("make_media", f"{what}: {label}" + (f", {when}" if when and when != label else ""), kind=kind, label=label, when=when,
                  places=len(places), names=places[:3], **wish)


def checklist(title: str, items: list[str]) -> dict:
    return _block("checklist", f"{title}: " + "; ".join(items), title=title,
                  items=[{"text": t, "done": False} for t in items[:30]], editable=True)


def phrase_card(english: str, local: str, language: str, transliteration: Optional[str] = None) -> dict:
    """Big text to show a driver, a shopkeeper or a guard; the app can read it aloud."""
    return _block("phrase_card", f"{local} ({english})", english=english, local=local, language=language,
                  transliteration=transliteration)


def source_list(sources: list[dict]) -> dict:
    """sources: {title, url, kind, seen}."""
    seen, out = set(), []
    for x in sources:
        if x.get("url") and x["url"] not in seen:
            seen.add(x["url"])
            out.append({k: x.get(k) for k in ("title", "url", "kind", "seen", "at") if x.get(k)})
    return _block("source_list", "Sources: " + ", ".join(o.get("title") or o["url"] for o in out[:5]),
                  sources=out[:8])


def trip_change(title: str, base_rev: int, changes: list[dict], plan: dict, notes: Optional[list[dict]] = None) -> dict:
    """A proposed change to the trip plan: one row per item added, changed or removed (with before and after), and
    the whole plan as it would become, which the phone keeps with one tap (PUT /v2/trip with base_rev)."""
    fb = f"{title}: " + "; ".join(f"{c['op']} {c['title']}" for c in changes[:6])
    return _block("trip_change", fb, title=title, base_rev=base_rev, changes=changes[:120], plan=plan,       # only what is listed is kept
                  notes=(notes or [])[:4])


def profile_change(title: str, rows: list[dict]) -> dict:
    """A proposed change to the emergency profile (contacts and health notes). The phone applies it to the profile
    it holds when the traveller taps Keep, and can undo it."""
    def line(r: dict) -> str:
        what = f"{r['name']} {r['phone']}".strip() if r["what"] == "contact" else r["text"]
        return f"{r['op']} {r['what']} {what}"
    fb = f"{title}: " + "; ".join(line(r) for r in rows[:6])
    return _block("profile_change", fb, title=title, changes=rows[:10])


def did(kind: str, title: str, note: str, **params) -> dict:
    """Something Saarthi did at once because the traveller asked for it and it is only theirs (a reminder in their own
    list). The phone carries it out when the card arrives and shows it with Undo; `uid` tells one from the next, so a
    card that arrives twice is still one reminder."""
    return _block("did", f"{title}: {note}", kind=kind, title=title, note=note, uid=uuid.uuid4().hex, **params)


def ask(question: str, options: list[dict]) -> dict:
    """One question with buttons; options: {label, do: share_ticket | add_trip_item | open_screen | reply, params}."""
    return _block("ask", f"{question} ({' / '.join(o['label'] for o in options)})", question=question, options=options)


def tour_card(p, t: Optional[dict]) -> dict:
    """Saarthi's guided tour of a place, opened from chat; [t] is None while it is still to be written."""
    stops = [s["title"] for s in (t or {}).get("stops", [])]
    fb = f"Guided tour of {p.name}" + (f": {', '.join(stops[:6])}" if stops else "")
    return _block("tour_card", fb, place_id=p.id, name=p.name, category=p.category,
                  icon=(t or {}).get("icon") or CATEGORY_ICONS.get(p.category, "museum"), hook=(t or {}).get("hook"),
                  stops=stops[:8], time_needed=(t or {}).get("time_needed"), era=(t or {}).get("era"),
                  picture=pictures.shown(p), ready=t is not None)


def fare_check(r: dict, origin: str, dest: str, tips: list[dict]) -> dict:
    """A ride's fair price: the range for the distance, the quote against it and what to do."""
    words = {"fair": "fair", "a_bit_high": "a bit high", "too_high": "too high", "low": "lower than usual"}
    verdict = f"; \u20b9{r['quoted']} is {words[r['verdict']]}" if r.get("verdict") else ""
    return _block("fare_check", f"{origin} to {dest}, {r['km']} km by {r['mode'].replace('_', ' ')}: fair is "
                  f"\u20b9{r['low']} to {r['high']}{verdict}.", origin=origin, dest=dest, mode=r["mode"], km=r["km"],
                  low=r["low"], high=r["high"], meter=r["meter"], quoted=r.get("quoted"), verdict=r.get("verdict"),
                  night=r["night"] or None, basis=r["basis"], estimate=None if r["notified"] else True, tips=tips)


def route_compare(origin: dict, dest: dict, mode: str, when: str, routes: list[dict]) -> dict:
    """Ways to go, safest first: each with time, distance, the zones it passes and the line to draw.
    origin and dest: {lat, lng, label}."""
    first = routes[0]
    note = f", passes {first['zones'][0]['title']}" if first["zones"] else ", no risk zones on the way"
    return _block("route_compare", f"{first['label']}: {first['minutes']} min, {first['km']} km{note}.",
                  origin=origin, dest=dest, mode=mode, when=when, routes=routes)


def price_check(kind: str, venue: Optional[str], rows: list[dict], summ: dict, tips: list[dict],
                official: Optional[str] = None) -> dict:
    """Prices read from a photo, each against the usual range there, with a verdict and what to do."""
    words = {"fair": "look fair", "a_bit_high": "are a bit high", "too_high": "are high"}
    head = f"Prices {words.get(summ.get('overall') or '', 'checked')}"
    flagged = [f"{r['name']} \u20b9{r['price']} (usual \u20b9{r['low']} to {r['high']})" for r in rows
               if r.get("verdict") in ("a_bit_high", "too_high")]
    return _block("price_check", head + (": " + "; ".join(flagged[:4]) if flagged else "") + ".",
                  kind=kind, venue=venue, rows=rows, overall=summ.get("overall"), high=summ.get("high"),
                  judged=summ.get("judged"), over=summ.get("over"), official=official, tips=tips)
