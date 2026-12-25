"""Day-one guide for a city in minutes, from open data (plan section 12.2 step 1).

- OpenStreetMap: every named attraction, viewpoint, museum, park, peak, waterfall, lake, heritage site and
  well-known temple or church, plus the services a traveller needs offline (hospitals, police, pharmacies, ATMs,
  stations, toilets, tourist information).
- Wikivoyage: its listings (see, do, eat, buy, drink) with directions, hours and prices, merged onto the OSM
  places, and its sections kept as text sources for fact extraction.
- Wikipedia: page views as a popularity signal; intro text for the best-known places.
- Google Places: only place ids (allowed to store), from the ids-only search, for the top places.
"""
from __future__ import annotations

import asyncio
import logging
import math
import re
from datetime import datetime, timedelta, timezone
from typing import Iterable, Optional
from urllib.parse import quote

from sqlalchemy import select, update
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..cities import enrich, km, note
from ..common import cache
from ..common.http import client
from ..geo import google, osm
from ..geo.names import kind_of, namesakes, plain, same_sight, similar, spelt_alike, telling
from ..models import City, Fact, KbSource, Place
from ..web import wiki
from . import medical, wikitext

logger = logging.getLogger(__name__)

SIGHT_FILTERS = [
    'nwr["tourism"~"^(attraction|viewpoint|museum|zoo|theme_park|gallery|aquarium|picnic_site)$"]["name"]',
    'nwr["historic"~"^(monument|memorial|castle|fort|ruins|archaeological_site|palace|heritage|building|church|'
    'temple|tomb|manor)$"]["name"]',
    'nwr["leisure"~"^(park|garden|nature_reserve)$"]["name"]',
    'nwr["natural"~"^(peak|waterfall|cave_entrance|beach|cliff)$"]["name"]',
    'nwr["natural"="water"]["water"~"^(lake|reservoir)$"]["name"]',
    'nwr["waterway"="waterfall"]["name"]',
    'nwr["amenity"="place_of_worship"]["name"]["wikidata"]',
    'nwr["amenity"="place_of_worship"]["name"]["tourism"]',
    'nwr["amenity"="marketplace"]["name"]',
    'nwr["railway"="station"]["name"]',
    'nwr["amenity"="bus_station"]["name"]',
]
SERVICE_FILTERS = [
    'nwr["amenity"~"^(hospital|clinic|police|pharmacy|atm|toilets|fuel)$"]',
    'nwr["tourism"="information"]["information"~"^(office|visitor_centre)$"]',
    'nwr["healthcare"="hospital"]',
]
SERVICES = {"hospital", "clinic", "police", "pharmacy", "atm", "toilets", "fuel", "information"}


def category_of(tags: dict) -> str:
    t = tags
    if t.get("amenity") in SERVICES:
        return t["amenity"]
    if t.get("healthcare") == "hospital":
        return "hospital"
    if t.get("tourism") == "information":
        return "information"
    if t.get("railway") == "station" or t.get("amenity") == "bus_station":
        return "transport"
    if t.get("amenity") == "marketplace":
        return "market"
    if t.get("amenity") == "place_of_worship" or t.get("historic") in ("church", "temple"):
        return "religious"
    if t.get("tourism") == "viewpoint" or t.get("natural") in ("peak", "cliff"):
        return "viewpoint"
    if t.get("tourism") in ("museum", "gallery", "aquarium"):
        return "museum"
    if t.get("tourism") == "zoo":
        return "zoo"
    if t.get("leisure") in ("park", "garden"):
        return "park"
    if t.get("leisure") == "nature_reserve" or t.get("natural") or t.get("waterway"):
        return "nature"
    if t.get("historic"):
        return "heritage"
    if t.get("tourism") == "theme_park":
        return "activity"
    return "sight"


def _score_tags(tags: dict) -> float:
    s = 0.0
    if tags.get("wikidata"):
        s += 0.15
    if tags.get("wikipedia"):
        s += 0.1
    if tags.get("tourism") == "attraction":
        s += 0.1
    if tags.get("heritage") or tags.get("historic"):
        s += 0.05
    return s


class SourceDown(Exception):
    """The map service did not answer: nothing is known about the town, which is not the same as nothing there."""


def work_box(lat: float, lng: float, bbox: Optional[list[float]]) -> str:
    """The town's box for the map service, at least 9 km across: sights lie around a small town, not in it."""
    s, w, n, e = bbox or [lat - 0.12, lng - 0.12, lat + 0.12, lng + 0.12]
    s, n = min(s, lat - 0.04), max(n, lat + 0.04)
    w, e = min(w, lng - 0.04), max(e, lng + 0.04)
    return f"({s},{w},{n},{e})"


async def known_places(lat: float, lng: float, bbox: Optional[list[float]] = None) -> Optional[int]:
    """How many places the map knows in and around a town; None when the map service did not answer."""
    box = work_box(lat, lng, bbox)
    q = "[out:json][timeout:25];(" + "".join(f"{f}{box};" for f in SIGHT_FILTERS + SERVICE_FILTERS) + ");out count;"
    found = await osm.overpass_or_none(q, ttl=30 * 86400)
    return None if found is None else sum(int((x.get("tags") or {}).get("total") or 0) for x in found)


def where(el: dict) -> tuple[Optional[float], Optional[float], Optional[list[float]]]:
    """The middle of something on the map, and its box (south, west, north, east) when it is more than a point."""
    if el.get("lat") is not None:
        return el["lat"], el["lon"], None
    b = el.get("bounds")
    if not b:
        return None, None, None
    box = [round(float(b[k]), 5) for k in ("minlat", "minlon", "maxlat", "maxlon")]
    large = max(box[2] - box[0], box[3] - box[1]) > 0.0004                    # some 40 m
    return (b["minlat"] + b["maxlat"]) / 2, (b["minlon"] + b["maxlon"]) / 2, box if large else None


async def osm_places(city: City) -> list[dict]:
    box = work_box(city.lat, city.lng, city.bbox)
    out: list[dict] = []
    for filters, kind in ((SIGHT_FILTERS, "sight"), (SERVICE_FILTERS, "service")):
        q = "[out:json][timeout:60];(" + "".join(f"{f}{box};" for f in filters) + ");out bb tags;"
        found = await osm.overpass_or_none(q, ttl=7 * 86400)
        if found is None:
            raise SourceDown("the map service did not answer")
        for el in found:
            tags = el.get("tags") or {}
            lat, lng, size = where(el)
            if lat is None:
                continue
            name = tags.get("name:en") or tags.get("name") or ""
            cat = category_of(tags)
            if kind == "sight" and not re.search(r"[^\W\d_]", name):
                continue                       # no name, or only the number of a cave
            if cat in ("hospital", "clinic"):
                cat = medical.kind(name, tags, cat)
                if cat is None:
                    continue                   # a scan centre, a blood bank, a vet
            if kind == "service" and not name:
                name = {"atm": "ATM", "toilets": "Public toilet", "pharmacy": "Pharmacy", "fuel": "Fuel station",
                        "police": "Police", "hospital": "Hospital", "clinic": "Clinic"}.get(cat, cat.title())
            alt = [v for k, v in tags.items() if k in ("name", "alt_name", "old_name", "name:ta", "name:kn",
                                                         "name:hi", "name:ml", "official_name") and v != name]
            out.append({
                "name": name[:255], "aliases": alt[:6], "category": cat, "lat": float(lat), "lng": float(lng),
                "osm_id": f"{el['type'][0].upper()}{el['id']}", "wikidata": tags.get("wikidata"),
                "wikipedia": tags.get("wikipedia"), "service": kind == "service",
                "details": {**({"box": size} if size else {}), **{k: tags[k] for k in ("opening_hours", "fee", "charge", "wheelchair", "phone",
                                                  "website", "ele", "emergency", "operator", "denomination",
                                                  "religion", "wikimedia_commons") if tags.get(k)}},
                "score": _score_tags(tags),
            })
    return out


def dedupe(places: list[dict], towns: Iterable[str] = ()) -> list[dict]:
    """OSM often maps one lake or park twice (a node and an area): the same name within 1.5 km is one place, and so is one that
    only is written differently within 400 m. [towns]: the names of the town, so that "Mysore Palace" and "Mysuru Palace" are one."""
    keep: list[dict] = []
    town = re.compile("|".join(rf"\b{re.escape(t)}\b" for t in sorted(towns, key=len, reverse=True) if len(t) > 3) or r"(?!)", re.I)

    def one_town(a: str, b: str) -> bool:
        x, y = town.sub("townof", a), town.sub("townof", b)
        return "townof" in x and "townof" in y and plain(x) == plain(y)
    for p in sorted(places, key=lambda p: -(len(p["details"]) + p["score"] * 10)):
        twin = None if p["service"] else next(
            (k for k in keep if not k["service"] and (d := km(k["lat"], k["lng"], p["lat"], p["lng"])) < 1.5
             and (plain(k["name"]) == plain(p["name"]) or (d < 0.4 and (spelt_alike(k["name"], p["name"]) or one_town(k["name"], p["name"]))))), None)
        if twin is None:
            keep.append(p)
        else:
            twin.setdefault("twins", []).append(p["osm_id"])
            if p["details"].get("box"):
                twin["details"].setdefault("box", p["details"]["box"])          # the pin of a lake, and the lake
            also = [p["name"]] if p["name"].lower() != twin["name"].lower() else []
            twin["aliases"] = list(dict.fromkeys(twin["aliases"] + also + p["aliases"]))[:8]
            twin["wikidata"] = twin.get("wikidata") or p.get("wikidata")
            twin["wikipedia"] = twin.get("wikipedia") or p.get("wikipedia")
    return keep


def mention_counts(places: list[dict], texts: list[str], city_words: set[str]) -> None:
    """How often each sight is named in the city's encyclopedia and travel-guide text."""
    blob = " ".join(texts).lower()
    if not blob:
        return
    for p in places:
        if p["service"]:
            continue
        toks = telling(p["name"], city_words)
        if not toks:
            continue
        phrase = " ".join(re.findall(r"[a-z]{3,}", p["name"].lower()))
        n = blob.count(phrase) if len(phrase) > 5 else 0
        if not n and len(toks) >= 2:
            n = len(re.findall(r"\b" + r"\W+(?:\w+\W+)?".join(map(re.escape, sorted(toks, key=len)[-2:])), blob))
        p["details"]["mentions"] = n
        p["score"] += min(0.3, 0.1 * n)


async def prominence(city: City, n_pages: int = 3) -> list[str]:
    """Place ids Google ranks first for "tourist attractions in <city>" (ids-only search; order used, not stored)."""
    key = google.server_key()
    if not key:
        return []
    s_, w, n, e = city.bbox or [city.lat - 0.15, city.lng - 0.15, city.lat + 0.15, city.lng + 0.15]

    async def fetch():
        ids, token = [], None
        for _ in range(n_pages):
            body = {"textQuery": f"tourist attractions in {city.name}", "pageSize": 20,
                    "locationRestriction": {"rectangle": {"low": {"latitude": s_, "longitude": w},
                                                          "high": {"latitude": n, "longitude": e}}}}
            if token:
                body["pageToken"] = token
            try:
                resp = await client().post("https://places.googleapis.com/v1/places:searchText", json=body,
                                           timeout=15, headers={"X-Goog-Api-Key": key,
                                                                "X-Goog-FieldMask": "places.id,nextPageToken"})
                if resp.status_code != 200:
                    break
                data = resp.json()
            except Exception:  # noqa: BLE001
                break
            ids += [p["id"] for p in data.get("places") or [] if p.get("id")]
            token = data.get("nextPageToken")
            if not token:
                break
            await asyncio.sleep(1.5)
        return ids or None

    return await cache.cached(cache.key("gprom", city.id), 14 * 86400, fetch, keep=lambda v: bool(v)) or []


WV_CATEGORY = {"see": "sight", "do": "activity", "buy": "shopping", "eat": "food", "drink": "nightlife",
               "sleep": "accommodation", "go": "transport", "station": "transport", "listing": "sight"}
# Chapters whose plain listings are addresses (car hire, consulates, hospitals), and no sights.
ADDRESSES = ("get in", "get around", "understand", "orientation", "learn", "work", "sleep", "connect", "stay safe", "stay healthy",
             "cope", "talk", "respect")


def merge_wikivoyage(places: list[dict], listings: list[dict], city: City) -> list[dict]:
    """Attaches each listing to the OSM place it describes, or adds it as a new place."""
    city_words = {w.lower() for w in [city.name, *(city.aliases or [])] for w in re.findall(r"[A-Za-z]{3,}", w)}
    for li in listings:
        kind, chapter = li["type"], li.get("chapter") or ""
        if kind == "sleep" or chapter == "sleep" or (kind == "listing" and chapter in ADDRESSES):
            continue                       # hotels change too fast to be guide facts
        if kind == "listing" and chapter in WV_CATEGORY:
            kind = chapter
        match = None
        for p in places:
            if p["service"]:
                continue
            if li.get("wikidata") and p.get("wikidata") == li["wikidata"]:
                match = p
                break
            if None in (p.get("lat"), p.get("lng"), li.get("lat"), li.get("long")):
                close = True               # no coordinates on one side: the name alone must match
            else:
                close = km(p["lat"], p["lng"], li["lat"], li["long"]) < (1.5 if plain(p["name"]) == plain(li["name"]) else 0.6)
            if close and not namesakes(p["name"], li["name"]) and (similar(p["name"], li["name"], city_words) or spelt_alike(p["name"], li["name"])):
                match = p
                break
        wv = {k: li[k] for k in ("directions", "hours", "price", "content", "address", "phone", "url", "lastedit", "image")
              if li.get(k)}
        if match:
            match["details"] = {**match["details"], "wikivoyage": wv}
            match["score"] += 0.2
            if li.get("alt") and li["alt"] not in match["aliases"]:
                match["aliases"].append(li["alt"])
        else:
            places.append({
                "name": li["name"][:255], "aliases": [li["alt"]] if li.get("alt") else [],
                "category": WV_CATEGORY.get(kind, "sight"), "lat": li.get("lat"), "lng": li.get("long"),
                "osm_id": None, "wikidata": li.get("wikidata"), "wikipedia": li.get("wikipedia"),
                "service": False, "details": {"wikivoyage": wv},
                "score": 0.35 if kind in ("see", "do") else 0.2,
            })
    return places


def adopt(places: list[dict], things: dict[str, dict], town_words: set[str]) -> list[dict]:
    """A sight the map has no link for gets the number of what Wikidata knows there under its name (City Palace, Udaipur), and with
    it its article, its fame and its picture. Two entries with one number on one spot are one sight."""
    near: dict[tuple[int, int], list[str]] = {}
    for q, t in things.items():
        near.setdefault((round(t["lat"] * 50), round(t["lng"] * 50)), []).append(q)
    for p in places:
        if p["service"] or p.get("wikidata") or p.get("lat") is None or p["category"] in ("food", "accommodation", "nightlife", "transport"):
            continue
        y, x = round(p["lat"] * 50), round(p["lng"] * 50)
        fits = []
        for q in (q for i in (-1, 0, 1) for j in (-1, 0, 1) for q in near.get((y + i, x + j), ())):
            t = things[q]
            d = km(p["lat"], p["lng"], t["lat"], t["lng"])
            if any(same_sight(mine, name, d, town_words) for mine in [p["name"], *p["aliases"]] for name in t["names"]):
                fits.append((plain(p["name"]) not in {plain(n) for n in t["names"]}, d, q))
        if fits:
            p["wikidata"] = min(fits)[2]
            p["score"] += 0.15                         # as if the map had said so
    keep: list[dict] = []
    first: dict[str, dict] = {}
    for p in sorted(places, key=lambda p: -p["score"]):
        twin = first.get(p.get("wikidata") or "") if not p["service"] else None
        if twin is None or None in (p.get("lat"), twin.get("lat")) or km(p["lat"], p["lng"], twin["lat"], twin["lng"]) > 0.6:
            keep.append(p)
            if p.get("wikidata") and not p["service"]:
                first.setdefault(p["wikidata"], p)
            continue
        if p.get("osm_id") and not twin.get("osm_id"):          # the map's place under the name most people know
            twin.update({k: p[k] for k in ("osm_id", "category", "lat", "lng")})
        elif p.get("osm_id"):
            twin.setdefault("twins", []).append(p["osm_id"])
        twin.setdefault("twins", []).extend(p.get("twins") or [])
        twin["aliases"] = [a for a in dict.fromkeys([*twin["aliases"], p["name"], *p["aliases"]]) if a != twin["name"]][:8]
        twin["details"] = {**p["details"], **twin["details"]}
        twin["wikipedia"] = twin.get("wikipedia") or p.get("wikipedia")
    return keep


def own_articles(places: list[dict], known: dict[str, dict]) -> None:
    """A statue often carries the article of the person, a viewpoint the one of its mountains. Their fame is not the sight's, so
    only an article about something that is where the sight is counts. [known]: what Wikidata says of the numbers on the map."""
    for p in places:
        e = known.get(p.get("wikidata") or "")
        if e is None:
            continue
        reach = 40 if p["category"] == "nature" else 5                 # the middle of a long lake is far from its shore
        if e.get("lat") is None or (p.get("lat") is not None and km(p["lat"], p["lng"], e["lat"], e["lng"]) > reach):
            p["score"] -= 0.25 if p.get("wikipedia") else 0.15
            p["wikidata"] = p["wikipedia"] = None
            p["details"].update(wikipedia=None, wikipedia_views=None)
        elif e.get("title"):
            p["wikipedia"] = f"en:{e['title']}"


# What a sight's own name says it is, for the days the map does not answer.
_BY_NAME = {"temple": "religious", "church": "religious", "mosque": "religious", "dargah": "religious", "synagogue": "religious",
            "gurdwara": "religious", "ghat": "religious", "fort": "heritage", "palace": "heritage", "hill": "viewpoint", "cave": "nature",
            "fall": "nature", "lake": "nature", "beach": "nature", "park": "park", "museum": "museum", "market": "market"}


def by_name(things: dict[str, dict], places: list[dict]) -> list[dict]:
    """Sights Wikidata knows around a town of which the map says nothing today: only those whose name tells what they are."""
    have = {p.get("wikidata") for p in places}
    out = []
    for q, t in things.items():
        what = _BY_NAME.get(kind_of(t["names"][0]) or "")
        if what and q not in have:
            out.append({"name": t["names"][0][:255], "aliases": t["names"][1:6], "category": what, "lat": t["lat"], "lng": t["lng"],
                        "osm_id": None, "wikidata": q, "wikipedia": None, "service": False, "details": {"no_map": True},
                        "score": min(0.5, 0.15 + math.log1p(t.get("links") or 0) / 10)})
    return out


def gone(rows: list[Place], now: set[str], *, wikivoyage: bool) -> list[Place]:
    """Places of earlier rounds that no source names any more: closed, the twin of another, or never a sight. A map that suddenly
    knows far fewer places did not answer in full, and then they stay. [now]: the keys of this round."""
    here = [r for r in rows if r.status == "active"]
    mapped = [r for r in here if r.osm_id]
    lost = [r for r in mapped if r.osm_id not in now]
    if len(lost) > 0.4 * len(mapped):
        lost = []
    lost += [r for r in here if not r.osm_id and (r.details or {}).get("no_map") and f"name:{plain(r.name)}" not in now]
    if wikivoyage:
        lost += [r for r in here if not r.osm_id and "no_map" not in (r.details or {}) and "wikivoyage" in (r.details or {}) and f"name:{plain(r.name)}" not in now]
    return lost


async def pageviews(title: str) -> int:
    """Wikipedia page views in the last full year (popularity, free)."""
    end = datetime.now(timezone.utc).replace(day=1) - timedelta(days=1)
    start = (end - timedelta(days=365)).replace(day=1)
    url = ("https://wikimedia.org/api/rest_v1/metrics/pageviews/per-article/en.wikipedia/all-access/user/"
           f"{quote(title.replace(' ', '_'), safe='')}/monthly/{start:%Y%m}01/{end:%Y%m%d}")

    async def fetch():
        try:
            resp = await client().get(url, timeout=15)
            if resp.status_code == 200:
                return sum(int(i.get("views") or 0) for i in resp.json().get("items") or [])
            if resp.status_code == 404:
                return 0
        except Exception:  # noqa: BLE001
            pass
        return None

    return int(await cache.cached(cache.key("pv", title), 30 * 86400, fetch, keep=lambda v: v is not None) or 0)


async def place_id(name: str, city: City) -> Optional[str]:
    """Google place id from the ids-only Text Search (the free SKU), restricted to the city box."""
    key = google.server_key()
    if not key:
        return None
    s, w, n, e = city.bbox or [city.lat - 0.15, city.lng - 0.15, city.lat + 0.15, city.lng + 0.15]

    async def fetch():
        try:
            resp = await client().post("https://places.googleapis.com/v1/places:searchText", timeout=15, json={
                "textQuery": f"{name}, {city.name}", "pageSize": 1,
                "locationRestriction": {"rectangle": {"low": {"latitude": s, "longitude": w},
                                                      "high": {"latitude": n, "longitude": e}}}},
                headers={"X-Goog-Api-Key": key, "X-Goog-FieldMask": "places.id"})
            if resp.status_code == 200:
                return ((resp.json().get("places") or [{}])[0]).get("id") or ""
        except Exception:  # noqa: BLE001
            pass
        return None

    return await cache.cached(cache.key("gpid", city.id, name), 300 * 86400, fetch,
                              keep=lambda v: v is not None) or None


async def _source(s: AsyncSession, city_id: int, kind: str, ref: str, **kw) -> int:
    stmt = (insert(KbSource).values(city_id=city_id, kind=kind, ref=ref[:255], **kw)
            .on_conflict_do_update(constraint="uq_kb_source", set_={"fetched_at": datetime.now(timezone.utc),
                                                                     **{k: v for k, v in kw.items() if v}})
            .returning(KbSource.id))
    return int((await s.execute(stmt)).scalar_one())


async def build(city_id: int) -> dict:
    """Creates or refreshes the city's places and text sources. Idempotent. When the map does not answer, a town nobody knows a place
    of gets what the travel guide and Wikidata know; the map is asked again a few hours later. Any other town waits for the map."""
    async with db.session() as s:
        city = await s.get(City, city_id)
        if city is None:
            return {"error": "no such city"}
        nameless = not city.wikivoyage_title
    if nameless:                      # a new town: without the name of its page the best source would be missed for a month
        await enrich(city_id)
    async with db.session() as s:
        city = await s.get(City, city_id)
        mapped = True
        try:
            places = await osm_places(city)
        except SourceDown:
            if (await s.execute(select(Place.id).where(Place.city_id == city.id, Place.status == "active").limit(1))).first():
                raise
            places, mapped = [], False
        wv_text = await wiki.page_wikitext(city.wikivoyage_title) if city.wikivoyage_title else None
        listings = list(wikitext.listings(wv_text)) if wv_text else []
        places = dedupe(places, [city.name, *(city.aliases or [])])
        places = merge_wikivoyage(places, listings, city)
        city_words = {w.lower() for n in [city.name, *(city.aliases or [])] for w in re.findall(r"[A-Za-z]{3,}", n)}
        wp_title = None
        if city.wikidata_qid:
            wp_title = ((await wiki.entities([city.wikidata_qid])).get(city.wikidata_qid) or {}).get("title")
        wp = await wiki.extract(wp_title or city.name, "wikipedia", intro_only=False, chars=20000)
        texts = [wikitext.clean(wv_text or "")] + ([wp["text"]] if wp else [])
        mention_counts(places, texts, city_words)

        # Popularity: Wikipedia views for places with an article (top 80 by tag score first). Stations and
        # bus stands have articles too but are not sights: they count for little.
        rows = (await s.execute(select(Place).where(Place.city_id == city.id))).scalars().all()
        existing = {(p.osm_id or f"name:{plain(p.name)}"): p for p in rows}
        reach = km(city.lat, city.lng, *city.bbox[2:]) if city.bbox else 15
        things = await wiki.around(city.lat, city.lng, max(8.0, min(25.0, reach + 3)))
        if things is None:                     # no answer today: what was found before stays, and tomorrow it is asked again
            for p in places:
                before = existing.get(p.get("osm_id") or f"name:{plain(p['name'])}")
                p["wikidata"] = p.get("wikidata") or (before.wikidata_qid if before else None)
        places = adopt(places, things or {}, city_words)
        if not mapped:
            places += by_name(things or {}, places)
            if not places:
                raise SourceDown("neither the map nor Wikidata answered")
        sights = sorted([p for p in places if not p["service"]], key=lambda p: -p["score"])
        own_articles(sights, await wiki.entities([p["wikidata"] for p in sights if p.get("wikidata")][:200]))
        for p in sights:
            if wiki.english(p.get("wikipedia")):
                p["details"]["wikipedia"] = p["wikipedia"]
        with_wiki = [p for p in sights if wiki.english(p.get("wikipedia"))][:80]
        few = asyncio.Semaphore(4)

        async def read(p: dict) -> int:
            async with few:                                  # they ask not to be stormed, and refuse whoever does
                return await pageviews(wiki.english(p["wikipedia"]))
        views = await asyncio.gather(*(read(p) for p in with_wiki))
        for p, v in zip(with_wiki, views):
            p["details"]["wikipedia_views"] = v
            p["score"] += min(0.5, math.log1p(v) / math.log(2_000_000) * 0.5)
        for p in sights:
            if p["category"] in ("transport", "accommodation"):
                p["score"] *= 0.3
        sights.sort(key=lambda p: -p["score"])
        ranked = await prominence(city)
        for p in sights[:80]:
            p["google_place_id"] = await place_id(p["name"], city)
            if p["google_place_id"] and p["google_place_id"] in ranked:
                p["score"] += 0.45 * (1 - ranked.index(p["google_place_id"]) / max(60, len(ranked)))
        sights.sort(key=lambda p: -p["score"])

        osm_src = await _source(s, city.id, "osm", f"bbox:{city.bbox}", licence="ODbL",
                                title="OpenStreetMap contributors", url="https://www.openstreetmap.org/copyright",
                                quality=0.75)
        wv_src = None
        if wv_text:
            wv_src = await _source(s, city.id, "wikivoyage", city.wikivoyage_title, licence="CC BY-SA 4.0",
                                   url=wiki.PAGE_URL["wikivoyage"] + city.wikivoyage_title.replace(" ", "_"),
                                   title=f"Wikivoyage: {city.wikivoyage_title}", quality=0.7,
                                   meta={"sections": wikitext.sections(wv_text)})

        created = updated = 0
        now: dict[str, Place] = {}
        for p in places:
            key = p.get("osm_id") or f"name:{plain(p['name'])}"
            src = [osm_src] if p.get("osm_id") else []
            if "wikivoyage" in p["details"] and wv_src:
                src.append(wv_src)
            row = existing.get(key)
            geom = f"SRID=4326;POINT({p['lng']} {p['lat']})" if p.get("lat") is not None else None
            fields = dict(name=p["name"], aliases=p["aliases"], category=p["category"], lat=p.get("lat"),
                          lng=p.get("lng"), osm_id=p.get("osm_id"), wikidata_qid=p.get("wikidata"),
                          popularity=round(max(0.0, min(1.0, p["score"])), 3), source_ids=sorted(set(src)), status="active")
            if row is None:
                row = Place(city_id=city.id, geom=geom, details=p["details"], **fields)
                if p.get("google_place_id"):
                    row.google_place_id = p["google_place_id"]
                s.add(row)
                created += 1
            else:
                for k, v in fields.items():
                    setattr(row, k, v)
                row.geom = geom
                row.details = {**(row.details or {}), **p["details"]}
                if p.get("google_place_id"):
                    row.google_place_id = p["google_place_id"]
                updated += 1
            now[key] = row
            now.update({t: row for t in p.get("twins") or [] if t})
        await s.flush()
        keys = {p.get("osm_id") or f"name:{plain(p['name'])}" for p in places}
        dropped = gone(list(existing.values()), keys, wikivoyage=bool(listings))
        for r in dropped:
            r.status = "gone"
            heir = now.get(r.osm_id) if r.osm_id else None
            heir = heir or next((x for x in now.values() if plain(x.name) == plain(r.name) and None not in (x.lat, r.lat)
                                 and km(x.lat, x.lng, r.lat, r.lng) < 1.5), None)
            await s.execute(update(Fact).where(Fact.place_id == r.id, Fact.status != "outdated").values(
                {"place_id": heir.id} if heir else {"status": "outdated"}))
        if city.kb_status == "none":
            city.kb_status = "skeleton"
        await note(s, city, kb_skeleton_at=datetime.now(timezone.utc).isoformat(), kb_half=things is None or not mapped,
                   kb_no_map=not mapped)
        await s.commit()
    out = {"city": city.name, "places": len(places), "sights": len(sights), "listings": len(listings),
           "created": created, "updated": updated, "gone": len(dropped)}
    logger.info("kb skeleton %s", out)
    return out
