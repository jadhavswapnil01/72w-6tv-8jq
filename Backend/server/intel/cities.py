"""City registry: every unique destination tourists picked, once (plan section 5).

A destination (name + point) resolves to the town or city that contains it, keyed by Google's locality place ID
(or the OSM object, or a normalised name), so "Bangalore", "Bengaluru" and a hotel in Indiranagar are one city.
Small places more than 25 km from any town become their own "destination area". No user ids are stored: trip
counts come from a nightly recount over all itineraries.
"""
from __future__ import annotations

import asyncio
import logging
import math
import re
import unicodedata
from datetime import date, datetime, timedelta, timezone
from typing import Iterable, Optional

from sqlalchemy import Text, case, func, literal, select, text, update
from sqlalchemy.dialects.postgresql import ARRAY, JSONB, insert
from sqlalchemy.ext.asyncio import AsyncSession
from sqlalchemy.orm.attributes import set_committed_value

from . import db
from .geo import google, osm, towns as table
from .models import City
from .web import wiki

logger = logging.getLogger(__name__)

# Old and new names that people still type. Each group is one city.
ALIAS_GROUPS = [
    ["Bengaluru", "Bangalore", "Bengalooru", "Blr"], ["Mumbai", "Bombay"], ["Chennai", "Madras"],
    ["Kolkata", "Calcutta"], ["Gurugram", "Gurgaon"], ["Ooty", "Udhagamandalam", "Ootacamund", "Udagamandalam"],
    ["Thiruvananthapuram", "Trivandrum"], ["Kochi", "Cochin"], ["Puducherry", "Pondicherry", "Pondy"],
    ["Mysuru", "Mysore"], ["Mangaluru", "Mangalore"], ["Pune", "Poona"], ["Varanasi", "Benares", "Banaras", "Kashi"],
    ["Vadodara", "Baroda"], ["Prayagraj", "Allahabad"], ["Shimla", "Simla"], ["Kozhikode", "Calicut"],
    ["Visakhapatnam", "Vizag", "Vishakhapatnam"], ["Panaji", "Panjim"], ["Belagavi", "Belgaum"],
    ["Hubballi", "Hubli"], ["Kalaburagi", "Gulbarga"], ["Thoothukudi", "Tuticorin"],
    ["Tiruchirappalli", "Trichy", "Tiruchi"], ["Thanjavur", "Tanjore"], ["Kanniyakumari", "Kanyakumari"],
    ["Coonoor", "Kunnur"], ["Kodaikanal", "Kodai"], ["Madurai", "Madura"], ["Odisha", "Orissa"],
    ["Gangtok"], ["Leh", "Leh Ladakh"], ["New Delhi", "Delhi"], ["Puri", "Jagannath Puri"],
]
_ALIAS_INDEX = {}
for _group in ALIAS_GROUPS:
    for _n in _group:
        _ALIAS_INDEX[re.sub(r"[^a-z]", "", _n.lower())] = _group

# Languages people speak and local papers write in, local first (used for news queries and the knowledge base).
STATE_LANGUAGES = {
    "tamil nadu": ["ta", "en"], "karnataka": ["kn", "en"], "kerala": ["ml", "en"], "andhra pradesh": ["te", "en"],
    "telangana": ["te", "en", "ur"], "maharashtra": ["mr", "en", "hi"], "goa": ["en", "kok", "mr"],
    "gujarat": ["gu", "en", "hi"], "rajasthan": ["hi", "en"], "delhi": ["hi", "en"], "uttar pradesh": ["hi", "en"],
    "west bengal": ["bn", "en"], "odisha": ["or", "en"], "punjab": ["pa", "en", "hi"],
    "himachal pradesh": ["hi", "en"], "uttarakhand": ["hi", "en"], "jammu and kashmir": ["ur", "hi", "en"],
    "ladakh": ["hi", "en"], "sikkim": ["ne", "en"], "assam": ["as", "en"], "puducherry": ["ta", "en", "fr"],
    "madhya pradesh": ["hi", "en"], "bihar": ["hi", "en"], "jharkhand": ["hi", "en"], "chhattisgarh": ["hi", "en"],
    "haryana": ["hi", "en"], "meghalaya": ["en"], "nagaland": ["en"], "mizoram": ["en"], "manipur": ["en"],
    "tripura": ["bn", "en"], "arunachal pradesh": ["en", "hi"], "andaman and nicobar islands": ["hi", "en"],
}

# Pilot cities chosen by the owner (Ooty and Coonoor in the Nilgiris, Bengaluru), with known-good anchors.
PILOTS = [
    {"name": "Ooty", "state": "Tamil Nadu", "lat": 11.4102, "lng": 76.6950, "wikivoyage": "Ooty",
     "languages": ["ta", "en", "ml", "kn"],
     "local_names": {"ta": ["ஊட்டி", "உதகமண்டலம்", "உதகை"], "kn": ["ಊಟಿ"], "ml": ["ഊട്ടി"]}},
    {"name": "Coonoor", "state": "Tamil Nadu", "lat": 11.3530, "lng": 76.7959, "wikivoyage": "Coonoor",
     "languages": ["ta", "en", "ml"], "local_names": {"ta": ["குன்னூர்"], "ml": ["കൂനൂർ"]}},
    {"name": "Bengaluru", "state": "Karnataka", "lat": 12.9716, "lng": 77.5946, "wikivoyage": "Bangalore",
     "languages": ["kn", "en", "ta", "te", "hi"],
     "local_names": {"kn": ["ಬೆಂಗಳೂರು"], "ta": ["பெங்களூரு", "பெங்களூர்"], "hi": ["बेंगलुरु", "बेंगलूरु"]}},
]

ATTACH_KM = 25.0
OUTING_KM = 20.0            # so far out a sight still belongs to the town they stay in or come to


def norm(name: str) -> str:
    s = unicodedata.normalize("NFKD", name or "").encode("ascii", "ignore").decode().lower()
    return re.sub(r"[^a-z]", "", s)


def aliases_for(*names: Optional[str]) -> list[str]:
    out: list[str] = []
    for n in names:
        if not n:
            continue
        for a in _ALIAS_INDEX.get(norm(n), [n]):
            if a not in out:
                out.append(a)
    return out


def canonical_name(name: str) -> str:
    group = _ALIAS_INDEX.get(norm(name))
    return group[0] if group else name.strip()


def languages_for(state: Optional[str]) -> list[str]:
    return list(STATE_LANGUAGES.get((state or "").strip().lower(), ["en", "hi"]))


def km(lat1: float, lng1: float, lat2: float, lng2: float) -> float:
    p = math.pi / 180
    a = (math.sin((lat2 - lat1) * p / 2) ** 2
         + math.cos(lat1 * p) * math.cos(lat2 * p) * math.sin((lng2 - lng1) * p / 2) ** 2)
    return 12742 * math.asin(math.sqrt(a))


def _box_around(lat: float, lng: float, radius_km: float) -> list[float]:
    dlat = radius_km / 111.0
    dlng = radius_km / (111.0 * max(0.2, math.cos(math.radians(lat))))
    return [lat - dlat, lng - dlng, lat + dlat, lng + dlng]


async def resolve_point(lat: float, lng: float, name_hint: Optional[str] = None,
                        city_hint: Optional[str] = None) -> Optional[dict]:
    """The city or town containing a point: {key, name, state, country, lat, lng, bbox, ids, kind}.

    name_hint is the destination's own name (a hotel, a peak): used only to label a destination area.
    city_hint is a city name the user typed: kept as an alias when it is a known spelling of the same town.
    """
    def _aliases(town: str) -> list[str]:
        out = aliases_for(town)
        if city_hint and norm(city_hint) in {norm(a) for a in out}:
            return out
        if city_hint and norm(city_hint) == norm(town):
            out.append(city_hint)
        return out

    g = await google.reverse_locality(lat, lng)
    if g and g.get("country") in (None, "IN") and g.get("name"):
        is_town = "locality" in g["types"] or "postal_town" in g["types"]
        far = g.get("lat") is not None and km(lat, lng, g["lat"], g["lng"]) > ATTACH_KM
        if is_town and not far:
            town = g["locality"] or g["name"]
            return {"key": f"gplace:{g['place_id']}", "name": canonical_name(town),
                    "state": g.get("state"), "country": "IN", "lat": g["lat"], "lng": g["lng"],
                    "bbox": g.get("bbox"), "google_place_id": g["place_id"], "kind": "city",
                    "aliases": _aliases(town)}
    # OpenStreetMap: the town at zoom 12, else the taluk (named after its headquarters town) at zoom 10.
    o = await osm.reverse(lat, lng, zoom=12) or {}
    town_name = o.get("city")
    state = o.get("state")
    if not town_name:
        o10 = await osm.reverse(lat, lng, zoom=10) or {}
        town_name, state = o10.get("city") or o10.get("district"), state or o10.get("state")
    if town_name:
        hits = await osm.search(f"{town_name}, {state or ''}", limit=5)
        towns = [h for h in hits if h.get("type") in ("city", "town", "village", "suburb", "administrative")
                 and h.get("lat") and km(lat, lng, h["lat"], h["lng"]) <= ATTACH_KM]
        towns.sort(key=lambda h: (h.get("type") not in ("city", "town"), km(lat, lng, h["lat"], h["lng"])))
        if towns:
            t = towns[0]
            radius = 15 if t.get("type") == "city" else 7
            return {"key": f"osm:{t['osm_id']}", "name": canonical_name(town_name), "state": state,
                    "country": t.get("country") or "IN", "lat": t["lat"], "lng": t["lng"],
                    "bbox": t["bbox"] if t.get("type") != "town" else _box_around(t["lat"], t["lng"], radius),
                    "osm_id": t["osm_id"], "kind": "city", "aliases": _aliases(town_name)}
    # Nothing town-like within reach: a destination area around the place itself (a fort, a falls, a trek).
    label = canonical_name(name_hint or (g or {}).get("name") or o.get("name") or "Destination")
    state = (g or {}).get("state") or state
    return {"key": f"area:{round(lat, 2)}:{round(lng, 2)}", "name": label, "state": state, "country": "IN",
            "lat": lat, "lng": lng, "bbox": _box_around(lat, lng, 8), "kind": "destination_area",
            "aliases": aliases_for(label)}


async def _existing(s: AsyncSession, r: dict) -> Optional[City]:
    """Same city under another key: an alias or name match in the same state within ATTACH_KM."""
    row = (await s.execute(select(City).where(City.key == r["key"]))).scalar_one_or_none()
    if row and norm(row.name) == norm(r["name"]):
        return row
    names = {norm(n) for n in [r["name"], *r.get("aliases", [])] if n}
    near = (await s.execute(select(City).where(
        func.abs(City.lat - r["lat"]) < 0.35, func.abs(City.lng - r["lng"]) < 0.35))).scalars().all()
    for c in near:
        cnames = {norm(n) for n in [c.name, *(c.aliases or [])]}
        if names & cnames and km(c.lat, c.lng, r["lat"], r["lng"]) <= ATTACH_KM:
            return c
    if r.get("kind") == "destination_area":
        for c in near:
            if c.kind != "destination_area" and km(c.lat, c.lng, r["lat"], r["lng"]) <= ATTACH_KM:
                return c
    return row


async def upsert(s: AsyncSession, r: dict, trip_start: Optional[date] = None, pilot: bool = False) -> City:
    city = await _existing(s, r)
    now = datetime.now(timezone.utc)
    if city is None:
        stmt = insert(City).values(
            key=r["key"], name=r["name"], state=r.get("state"), country=r.get("country") or "IN",
            aliases=r.get("aliases") or [r["name"]], kind=r.get("kind") or "city", lat=r["lat"], lng=r["lng"],
            bbox=r.get("bbox"), languages=r.get("languages") or languages_for(r.get("state")),
            google_place_id=r.get("google_place_id"), osm_id=r.get("osm_id"), pilot=pilot,
            next_trip_start=trip_start, meta={}, last_seen=None if pilot else now,
        ).on_conflict_do_nothing(index_elements=["key"]).returning(City.id)
        new_id = (await s.execute(stmt)).scalar_one_or_none()
        await s.commit()
        city = (await s.execute(select(City).where(City.key == r["key"]))).scalar_one()
        if new_id:
            logger.info("City registry: new city %s (%s)", city.name, city.key)
        return city
    if r.get("known_as") and norm(city.name) != norm(r["name"]) and not table.named(city.name):
        city.name = r["name"]                      # kept as the village until now: its guide is about the town
        await note(s, city, gone=("kb_skeleton_at",))
    merged = list(dict.fromkeys([*(city.aliases or []), *(r.get("aliases") or []), r["name"]]))
    city.aliases = merged
    if not pilot:                                  # the list of first towns is no traveller
        city.last_seen = now
    city.pilot = city.pilot or pilot
    city.google_place_id = city.google_place_id or r.get("google_place_id")
    city.osm_id = city.osm_id or r.get("osm_id")
    if trip_start and trip_start >= date.today() and (city.next_trip_start is None
                                                       or city.next_trip_start < date.today()
                                                       or trip_start < city.next_trip_start):
        city.next_trip_start = trip_start
    await s.commit()
    return city


def parse_day(raw) -> Optional[date]:
    if not raw:
        return None
    try:
        if isinstance(raw, (int, float)):
            return datetime.fromtimestamp(raw / 1000 if raw > 1e11 else raw, tz=timezone.utc).date()
        return datetime.fromisoformat(str(raw).replace("Z", "+00:00")[:25]).date()
    except (ValueError, OSError):
        return None


def _towns_of(stops: list[tuple[float, float, dict]]) -> list[Optional[table.Town]]:
    """The town each stop of a trip belongs to. For a waterfall the map names the village beside it; the traveller goes there from the town
    they sleep in or come to."""
    base = [t for lat, lng, d in stops if d.get("kind") != "visit" and (t := table.at(lat, lng))]
    out = []
    for lat, lng, d in stops:
        own = table.at(lat, lng)
        if d.get("kind") == "visit" and own not in base and not (own and table.well_known(own)):
            near = min(((km(lat, lng, t.lat, t.lng), t) for t in base), default=None)
            own = near[1] if near and near[0] <= OUTING_KM else own
        out.append(own or table.at(lat, lng, 2.0))
    return out


async def town_for(lat: float, lng: float, town: Optional[table.Town], name: Optional[str] = None, said: Optional[str] = None) -> Optional[dict]:
    """[resolve_point] of the [town] this point belongs to, under the name travellers know: the map calls the middle of some a village."""
    if town is None:
        return await resolve_point(lat, lng, name, said)
    r = await resolve_point(town.lat, town.lng, town.name, town.name)
    if r and norm(town.name) not in {norm(a) for a in [r["name"], *r["aliases"]]} and not table.named(r["name"]):
        r = {**r, "known_as": True, "name": canonical_name(town.name), "aliases": list(dict.fromkeys([*aliases_for(town.name), *r["aliases"], r["name"]]))}
    return r


async def register_destinations(destinations: Iterable[dict]) -> list[int]:
    """Called after a trip changes: each destination's city is in the registry. Returns city ids."""
    ids: list[int] = []
    stops = [(float(lat), float(lng), d) for d in destinations if (lat := d.get("latitude", d.get("lat"))) is not None
             and (lng := d.get("longitude", d.get("lng"))) is not None]
    async with db.session() as s:
        for (lat, lng, d), town in zip(stops, _towns_of(stops)):
            try:
                r = await town_for(lat, lng, town, d.get("name"), d.get("city"))
                if r:
                    city = await upsert(s, r, parse_day(d.get("date_range_start")))
                    ids.append(city.id)
            except Exception as exc:  # noqa: BLE001 - never fails the trip write
                await s.rollback()
                logger.warning("City registry: %s not registered: %s", d.get("name"), exc)
    return ids


_pending: set[asyncio.Task] = set()


def register_in_background(destinations: list[dict]) -> None:
    """Fire-and-forget from a request handler (the response does not wait for geocoding). Stops that are over wake no town."""
    destinations = ahead(destinations, date.today())
    if not destinations:
        return
    try:
        task = asyncio.get_running_loop().create_task(register_destinations([dict(d) for d in destinations]))
    except RuntimeError:
        return
    _pending.add(task)
    task.add_done_callback(_pending.discard)


async def note(s: AsyncSession, city: City, gone: Iterable[str] = (), **values) -> None:
    """Keeps [values] in the town's state, and takes the keys in [gone] out of it, in the database as it stands now. Several
    jobs work on one town at the same time (its guide, its news, the developer), each with its own copy of it: a whole copy
    written back would undo what the others noted. Commit soon after, the others wait until then."""
    meta = City.meta
    if gone := list(gone):
        meta = meta.op("-", return_type=JSONB)(literal(gone, ARRAY(Text)))
    meta = meta.op("||", return_type=JSONB)(literal(values, JSONB))
    now = (await s.execute(update(City).where(City.id == city.id).values(meta=meta).returning(City.meta).execution_options(
        synchronize_session=False))).scalar_one()
    set_committed_value(city, "meta", now)


async def enrich(city_id: int) -> None:
    """Boundary polygon (OSM), Wikipedia/Wikidata ids and the Wikivoyage page title, once per city."""
    async with db.session() as s:
        city = await s.get(City, city_id)
        if not city:
            return
        meta, new = city.meta or {}, {}
        if city.boundary is None and city.kind != "destination_area":
            hits = []
            for n in [city.name, *(a for a in (city.aliases or []) if a != city.name)][:4]:
                hits = [h for h in await osm.search(f"{n}, {city.state or ''}, India", polygon=True, limit=4)
                        if (h.get("geojson") or {}).get("type") in ("Polygon", "MultiPolygon")]
                if hits:
                    break
            for h in hits:
                gj = h.get("geojson") or {}
                if gj.get("type") in ("Polygon", "MultiPolygon") and h.get("lat") and \
                        km(city.lat, city.lng, h["lat"], h["lng"]) < ATTACH_KM:
                    import json
                    await s.execute(text("UPDATE cities SET boundary = ST_SetSRID(ST_GeomFromGeoJSON(:g), 4326), "
                                         "bbox = :b, osm_id = COALESCE(osm_id, :o) WHERE id = :id"),
                                    {"g": json.dumps(gj), "b": h.get("bbox") or city.bbox, "o": h.get("osm_id"),
                                     "id": city.id})
                    break   # (the boundary's own Wikidata id may be the taluk's, so it is not used)
        if not city.wikivoyage_title:
            for title in [city.name, *(city.aliases or [])]:
                page = await wiki.extract(title, "wikivoyage", chars=300)
                if page and page.get("text") and "may refer to" not in page["text"][:200]:
                    city.wikivoyage_title = page["title"]
                    break
        if not city.wikidata_qid:
            page = await wiki.extract(f"{city.name}", "wikipedia", chars=300)
            if page and page.get("wikidata"):
                city.wikidata_qid = page["wikidata"]
                new["wikipedia_title"] = page["title"]
        if city.wikidata_qid and not meta.get("local_names"):
            new["local_names"] = await _wikidata_local_names(city.wikidata_qid, city.languages or [])
        await note(s, city, **new, enriched_at=datetime.now(timezone.utc).isoformat())
        await s.commit()


async def _wikidata_local_names(qid: str, languages: list[str]) -> dict:
    """The city's name in local scripts (news in Tamil or Kannada uses these, not "Ooty")."""
    from .common.http import client
    langs = [l for l in languages if l != "en"] + ["hi"]
    try:
        resp = await client().get("https://www.wikidata.org/w/api.php", timeout=15, params={
            "action": "wbgetentities", "ids": qid, "props": "labels|aliases", "languages": "|".join(langs),
            "format": "json"})
        ent = (resp.json().get("entities") or {}).get(qid) or {}
    except Exception as exc:  # noqa: BLE001
        logger.info("wikidata %s failed: %s", qid, exc)
        return {}
    out = {}
    for lang in langs:
        names = [((ent.get("labels") or {}).get(lang) or {}).get("value")]
        names += [a.get("value") for a in (ent.get("aliases") or {}).get(lang, [])]
        names = [n for n in dict.fromkeys(names) if n]
        if names:
            out[lang] = names[:3]
    return out


async def seed_pilots() -> list[int]:
    """The first towns with their languages and names, once. They get no work of their own: like every town they wait until
    somebody travels there."""
    ids = []
    async with db.session() as s:
        there = {norm(n) for n in (await s.execute(select(City.name).where(City.pilot.is_(True)))).scalars()}
        for p in PILOTS:
            if norm(p["name"]) in there:
                continue
            r = await resolve_point(p["lat"], p["lng"], p["name"], p["name"]) or {}
            r.update({"name": p["name"], "state": p["state"], "languages": p["languages"],
                      "aliases": aliases_for(p["name"], r.get("name"))})
            r.setdefault("key", f"name:{norm(p['name'])}|{norm(p['state'])}|in")
            r.setdefault("lat", p["lat"])
            r.setdefault("lng", p["lng"])
            r["kind"] = "city"
            city = await upsert(s, r, pilot=True)
            city.languages = p["languages"]
            await note(s, city, local_names={**p.get("local_names", {}), **((city.meta or {}).get("local_names") or {})})
            if not city.wikivoyage_title:
                city.wikivoyage_title = p["wikivoyage"]
            await s.commit()
            ids.append(city.id)
    for cid in ids:
        try:
            await enrich(cid)
        except Exception as exc:  # noqa: BLE001
            logger.warning("City registry: enrich %s failed: %s", cid, exc)
    return ids


def ahead(destinations: list[dict], today: date) -> list[dict]:
    """The stops of an itinerary that are not over. One without dates belongs to its trip: it is over when all the others are."""
    last = [parse_day(d.get("date_range_end")) or parse_day(d.get("date_range_start")) for d in destinations]
    over = any(last) and all(x < today for x in last if x)
    return [d for d, x in zip(destinations, last) if (x >= today if x else not over)]


async def recount_trips() -> dict:
    """Nightly: decrypt every itinerary once, count trips per city (current and upcoming), store only counts."""
    from sqlalchemy import select as sselect

    from ..async_db import AsyncSessionLocal
    from ..db import Tourist
    from ..routers.itinerary import get_and_decrypt_profile

    counts: dict[int, int] = {}
    next_start: dict[int, date] = {}
    read = unread = 0
    today = date.today()
    async with AsyncSessionLocal() as mysql:
        tourists = (await mysql.execute(sselect(Tourist))).scalars().all()
    for t in tourists:
        try:
            profile, _, _ = await get_and_decrypt_profile(t)
        except Exception:  # noqa: BLE001
            unread += 1
            continue
        read += 1
        dests = ((profile or {}).get("itinerary") or {}).get("destinations") or []
        live = ahead(dests, today)
        seen: set[int] = set()
        for cid in await register_destinations(live):
            if cid in seen:
                continue
            seen.add(cid)
            counts[cid] = counts.get(cid, 0) + 1
        for d in live:
            day = parse_day(d.get("date_range_start"))
            if day and day >= today:
                for cid in seen:
                    if cid not in next_start or day < next_start[cid]:
                        next_start[cid] = day
    if unread > read:                              # the profiles could not be reached: no town goes on hold for that
        logger.warning("City registry: %d of %d itineraries not readable; the counts stay as they are", unread, unread + read)
        return {"unread": unread, "read": read}
    async with db.session() as s:
        await s.execute(text("UPDATE cities SET trip_count = 0"))
        for cid, n in counts.items():
            await s.execute(text("UPDATE cities SET trip_count = :n, next_trip_start = :d WHERE id = :id"),
                            {"n": n, "d": next_start.get(cid), "id": cid})
        await s.commit()
    return {"cities_with_trips": len(counts), "trips": sum(counts.values())}


HERE_HOURS = 36             # a phone that was in a town (or a trip that named it) this recently: somebody needs it now


def in_use(c: City, now: Optional[datetime] = None) -> bool:
    """On somebody's itinerary and not over yet, or a traveller is there. Every other town is on hold: what is known of it
    stays, but nothing is fetched, written or refreshed for it until somebody adds it or arrives."""
    now = now or datetime.now(timezone.utc)
    return (c.trip_count or 0) > 0 or (c.last_seen is not None and now - c.last_seen < timedelta(hours=HERE_HOURS))


def using():
    """The same as [in_use], as a condition for a query."""
    return (City.trip_count > 0) | (City.last_seen > datetime.now(timezone.utc) - timedelta(hours=HERE_HOURS))


async def active_cities(s: AsyncSession, limit: int = 100) -> list[City]:
    """The towns in use ([in_use]): trips starting within 3 days first, then by travellers, then by staleness."""
    soon = case((City.next_trip_start <= func.current_date() + 3, 1), else_=0)
    rows = await s.execute(
        select(City).where(using())
        .order_by(soon.desc(), City.trip_count.desc(),
                  City.signals_refreshed_at.asc().nullsfirst())
        .limit(limit))
    return list(rows.scalars().all())
