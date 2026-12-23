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
from typing import Optional
from urllib.parse import quote

from sqlalchemy import select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from .. import db
from ..cities import enrich, km, norm
from ..common import cache
from ..common.http import client
from ..geo import google, osm
from ..models import City, KbSource, Place
from ..web import wiki
from . import wikitext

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


async def osm_places(city: City) -> list[dict]:
    box = work_box(city.lat, city.lng, city.bbox)
    out: list[dict] = []
    for filters, kind in ((SIGHT_FILTERS, "sight"), (SERVICE_FILTERS, "service")):
        q = "[out:json][timeout:60];(" + "".join(f"{f}{box};" for f in filters) + ");out center tags;"
        found = await osm.overpass_or_none(q, ttl=7 * 86400)
        if found is None:
            raise SourceDown("the map service did not answer")
        for el in found:
            tags = el.get("tags") or {}
            lat = el.get("lat") or (el.get("center") or {}).get("lat")
            lng = el.get("lon") or (el.get("center") or {}).get("lon")
            if lat is None:
                continue
            name = tags.get("name:en") or tags.get("name") or ""
            cat = category_of(tags)
            if kind == "sight" and not name:
                continue
            if kind == "service" and not name:
                name = {"atm": "ATM", "toilets": "Public toilet", "pharmacy": "Pharmacy", "fuel": "Fuel station",
                        "police": "Police", "hospital": "Hospital", "clinic": "Clinic"}.get(cat, cat.title())
            alt = [v for k, v in tags.items() if k in ("name", "alt_name", "old_name", "name:ta", "name:kn",
                                                         "name:hi", "name:ml", "official_name") and v != name]
            out.append({
                "name": name[:255], "aliases": alt[:6], "category": cat, "lat": float(lat), "lng": float(lng),
                "osm_id": f"{el['type'][0].upper()}{el['id']}", "wikidata": tags.get("wikidata"),
                "wikipedia": tags.get("wikipedia"), "service": kind == "service",
                "details": {k: tags[k] for k in ("opening_hours", "fee", "charge", "wheelchair", "phone",
                                                  "website", "ele", "emergency", "operator", "denomination",
                                                  "religion") if tags.get(k)},
                "score": _score_tags(tags),
            })
    return out


_GENERIC = {"the", "and", "near", "government", "govt", "sri", "shri", "new", "old", "of"}


def _tokens(name: str, drop: set[str]) -> set[str]:
    out = set()
    for w in re.findall(r"[a-z]{3,}", (name or "").lower()):
        w = w[:-1] if w.endswith("s") and len(w) > 4 else w
        if w not in _GENERIC and w not in drop:
            out.add(w)
    return out


def dedupe(places: list[dict]) -> list[dict]:
    """OSM often maps one lake or park twice (a node and an area): same name within 1.5 km is one place."""
    keep: list[dict] = []
    for p in sorted(places, key=lambda p: -(len(p["details"]) + p["score"] * 10)):
        twin = next((k for k in keep if k["service"] == p["service"] and norm(k["name"]) == norm(p["name"])
                     and km(k["lat"], k["lng"], p["lat"], p["lng"]) < 1.5), None)
        if twin is None or p["service"]:
            keep.append(p)
        else:
            twin["aliases"] = list(dict.fromkeys(twin["aliases"] + p["aliases"]))[:8]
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
        toks = _tokens(p["name"], city_words)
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


def _similar_name(a: str, b: str, city_words: set[str] = frozenset()) -> bool:
    """Same place under two spellings ("Ooty Botanical Gardens" and "Government Botanical Garden")."""
    na, nb = norm(a), norm(b)
    if not na or not nb:
        return False
    if na == nb or ((na in nb or nb in na) and min(len(na), len(nb)) >= 8):
        return True
    ta, tb = _tokens(a, set(city_words)), _tokens(b, set(city_words))
    return bool(ta and tb) and len(ta & tb) / len(ta | tb) >= 0.6


WV_CATEGORY = {"see": "sight", "do": "activity", "buy": "shopping", "eat": "food", "drink": "nightlife",
               "sleep": "accommodation", "go": "transport", "station": "transport", "listing": "sight"}


def merge_wikivoyage(places: list[dict], listings: list[dict], city: City) -> list[dict]:
    """Attaches each listing to the OSM place it describes, or adds it as a new place."""
    city_words = {w.lower() for w in [city.name, *(city.aliases or [])] for w in re.findall(r"[A-Za-z]{3,}", w)}
    for li in listings:
        if li["type"] in ("sleep",):
            continue                       # hotels change too fast to be guide facts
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
                close = km(p["lat"], p["lng"], li["lat"], li["long"]) < 0.6
            if close and _similar_name(p["name"], li["name"], city_words):
                match = p
                break
        wv = {k: li[k] for k in ("directions", "hours", "price", "content", "address", "phone", "url", "lastedit")
              if li.get(k)}
        if match:
            match["details"] = {**match["details"], "wikivoyage": wv}
            match["score"] += 0.2
            if li.get("alt") and li["alt"] not in match["aliases"]:
                match["aliases"].append(li["alt"])
        else:
            places.append({
                "name": li["name"][:255], "aliases": [li["alt"]] if li.get("alt") else [],
                "category": WV_CATEGORY.get(li["type"], "sight"), "lat": li.get("lat"), "lng": li.get("long"),
                "osm_id": None, "wikidata": li.get("wikidata"), "wikipedia": li.get("wikipedia"),
                "service": False, "details": {"wikivoyage": wv},
                "score": 0.35 if li["type"] in ("see", "do") else 0.2,
            })
    return places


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


async def enwiki_titles(qids: list[str]) -> dict[str, str]:
    """English Wikipedia titles for Wikidata ids (50 per request)."""
    out: dict[str, str] = {}
    for i in range(0, len(qids), 50):
        batch = qids[i:i + 50]

        async def fetch(batch=batch):
            try:
                resp = await client().get("https://www.wikidata.org/w/api.php", timeout=20, params={
                    "action": "wbgetentities", "ids": "|".join(batch), "props": "sitelinks",
                    "sitefilter": "enwiki", "format": "json"})
                if resp.status_code == 200:
                    return {q: ((e.get("sitelinks") or {}).get("enwiki") or {}).get("title")
                            for q, e in (resp.json().get("entities") or {}).items()}
            except Exception:  # noqa: BLE001
                pass
            return None

        got = await cache.cached(cache.key("wd-enwiki", batch), 30 * 86400, fetch, keep=lambda v: v is not None)
        out.update({q: t for q, t in (got or {}).items() if t})
    return out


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
    """Creates or refreshes the city's places and text sources. Idempotent."""
    async with db.session() as s:
        city = await s.get(City, city_id)
        if city is None:
            return {"error": "no such city"}
        nameless = not city.wikivoyage_title
    if nameless:                      # a new town: without the name of its page the best source would be missed for a month
        await enrich(city_id)
    async with db.session() as s:
        city = await s.get(City, city_id)
        places = await osm_places(city)
        wv_text = await wiki.page_wikitext(city.wikivoyage_title) if city.wikivoyage_title else None
        listings = list(wikitext.listings(wv_text)) if wv_text else []
        places = dedupe(places)
        places = merge_wikivoyage(places, listings, city)
        city_words = {w.lower() for n in [city.name, *(city.aliases or [])] for w in re.findall(r"[A-Za-z]{3,}", n)}
        wp_title = None
        if city.wikidata_qid:
            wp_title = (await enwiki_titles([city.wikidata_qid])).get(city.wikidata_qid)
        wp = await wiki.extract(wp_title or city.name, "wikipedia", intro_only=False, chars=20000)
        texts = [wikitext.clean(wv_text or "")] + ([wp["text"]] if wp else [])
        mention_counts(places, texts, city_words)

        # Popularity: Wikipedia views for places with an article (top 80 by tag score first). Stations and
        # bus stands have articles too but are not sights: they count for little.
        sights = sorted([p for p in places if not p["service"]], key=lambda p: -p["score"])
        missing = [p["wikidata"] for p in sights if p.get("wikidata") and not p.get("wikipedia")][:150]
        titles = await enwiki_titles(missing) if missing else {}
        for p in sights:
            if not p.get("wikipedia") and titles.get(p.get("wikidata")):
                p["wikipedia"] = titles[p["wikidata"]]
        with_wiki = [p for p in sights if p.get("wikipedia")][:80]
        views = await asyncio.gather(*(pageviews(p["wikipedia"].split(":", 1)[-1]) for p in with_wiki))
        for p, v in zip(with_wiki, views):
            p["details"]["wikipedia_views"] = v
            p["details"]["wikipedia"] = p["wikipedia"]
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

        existing = {(p.osm_id or f"name:{norm(p.name)}"): p for p in
                    (await s.execute(select(Place).where(Place.city_id == city.id))).scalars().all()}
        created = updated = 0
        for p in places:
            key = p.get("osm_id") or f"name:{norm(p['name'])}"
            src = [osm_src] if p.get("osm_id") else []
            if "wikivoyage" in p["details"] and wv_src:
                src.append(wv_src)
            row = existing.get(key)
            geom = f"SRID=4326;POINT({p['lng']} {p['lat']})" if p.get("lat") is not None else None
            fields = dict(name=p["name"], aliases=p["aliases"], category=p["category"], lat=p.get("lat"),
                          lng=p.get("lng"), osm_id=p.get("osm_id"), wikidata_qid=p.get("wikidata"),
                          popularity=round(min(1.0, p["score"]), 3), source_ids=sorted(set(src)))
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
        if city.kb_status == "none":
            city.kb_status = "skeleton"
        city.meta = {**(city.meta or {}), "kb_skeleton_at": datetime.now(timezone.utc).isoformat()}
        await s.commit()
    out = {"city": city.name, "places": len(places), "sights": len(sights), "listings": len(listings),
           "created": created, "updated": updated}
    logger.info("kb skeleton %s", out)
    return out
