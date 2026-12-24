"""Where signals come from. Each fetcher returns plain dicts ready for raw_items (see ingest.store_items).

City news: Google News RSS (English and the city's local language) and GDELT, headlines about incidents.
Official: NDMA SACHET CAP alerts (with polygons), Google Weather API public alerts, USGS earthquakes.
"""
from __future__ import annotations

import asyncio
import hashlib
import json
import logging
import re
import xml.etree.ElementTree as ET
from datetime import datetime, timezone
from typing import Optional

from shapely import geometry as sg

from ..common import cache
from ..common.http import client
from ..geo import google, shapes
from ..models import City
from ..web import archive, news

logger = logging.getLogger(__name__)

SACHET_FEED = "https://sachet.ndma.gov.in/cap_public_website/rss/rss_india.xml"
SACHET_CAP = "https://sachet.ndma.gov.in/cap_public_website/FetchXMLFile?identifier={id}"
SACHET_POLY = "https://sachet.ndma.gov.in/cap_public_website/FetchPolygonXMLFile?identifier={id}"
USGS_FEED = "https://earthquake.usgs.gov/earthquakes/feed/v1.0/summary/2.5_day.geojson"
WEATHER_ALERTS = "https://weather.googleapis.com/v1/publicAlerts:lookup"
INDIA_BOX = (6.0, 68.0, 37.5, 97.5)   # south, west, north, east
CAP = "{urn:oasis:names:tc:emergency:cap:1.2}"

INCIDENT_QUERY_EN = ("police OR accident OR protest OR traffic OR landslide OR rain OR flood OR fire OR theft OR "
                     "elephant OR leopard OR closed OR alert OR scam OR crowd")


def skey(*parts) -> str:
    return hashlib.sha1("|".join(str(p) for p in parts).encode()).hexdigest()[:40]


def _dt(raw: Optional[str]) -> Optional[datetime]:
    if not raw:
        return None
    try:
        d = datetime.fromisoformat(raw.replace("Z", "+00:00"))
        return d if d.tzinfo else d.replace(tzinfo=timezone.utc)
    except ValueError:
        return None


# --------------------------------------------------------------------------------------------- city news

def _names(city: City) -> list[str]:
    names = [city.name] + [a for a in (city.aliases or []) if a and a != city.name and len(a) > 3]
    return names[:2]


async def city_news(city: City, days: int = 2) -> list[dict]:
    """Incident headlines about a city from every free news source, as raw items (city_id set)."""
    names = _names(city)
    local = (city.meta or {}).get("local_names") or {}
    tasks = []
    q_names = " OR ".join(f'"{n}"' for n in names)
    tasks.append(news.google_news(f"({q_names}) ({INCIDENT_QUERY_EN})", "en", days, 40))
    for lang in (city.languages or [])[:2]:
        if lang == "en" or lang not in news.EDITIONS:
            continue
        local_names = local.get(lang) or []
        if isinstance(local_names, str):
            local_names = [local_names]
        if local_names:
            q = " OR ".join(f'"{n}"' for n in local_names[:3])
            tasks.append(news.google_news(q, lang, days, 40))
    async def world() -> list[dict]:
        if (kept := await archive.about(city.lat, city.lng, names, days)) is not None:
            return kept
        # The first look at a town goes further back than the files that are kept.
        q = " OR ".join(f'"{n}"' if " " in n else n for n in names)
        return await news.gdelt(f"({q})" if len(names) > 1 else q, timespan=f"{days}d", limit=75)

    tasks.append(world())
    out: list[dict] = []
    for res in await asyncio.gather(*tasks, return_exceptions=True):
        if not isinstance(res, list):
            continue
        for a in res:
            if not a.get("title"):
                continue
            out.append({
                "source": a["provider"], "source_key": skey(a["provider"], a["url"] or a["title"]),
                "url": a["url"], "title": a["title"], "text": a.get("snippet") or "", "lang": a.get("language"),
                "outlet": a.get("source"), "published_at": _dt(a.get("published_at")), "city_id": city.id,
                "meta": {},
            })
    return out


# ------------------------------------------------------------------------------------------------ SACHET

def _cap_polygons(xml_text: str) -> Optional[sg.base.BaseGeometry]:
    polys = []
    for m in re.finditer(r"<(?:\w+:)?polygon>([^<]+)</(?:\w+:)?polygon>", xml_text):
        pts = []
        for pair in m.group(1).split():
            try:
                lat, lng = (float(v) for v in pair.split(",")[:2])
                pts.append((lng, lat))
            except ValueError:
                continue
        if len(pts) >= 4:
            p = sg.Polygon(pts)
            polys.append(p if p.is_valid else p.buffer(0))
    if not polys:
        return None
    g = polys[0] if len(polys) == 1 else sg.MultiPolygon([p for p in polys if p.geom_type == "Polygon"])
    return shapes.simplify_m(g, 60) if not g.is_empty else None


async def _get(url: str, timeout: float = 20) -> Optional[str]:
    try:
        resp = await client().get(url, timeout=timeout)
        if resp.status_code == 200:
            return resp.text
        logger.info("GET %s -> %s", url[:80], resp.status_code)
    except Exception as exc:  # noqa: BLE001
        logger.info("GET %s failed: %s", url[:80], exc)
    return None


async def sachet(known: set[str]) -> list[dict]:
    """New CAP alerts from the all-India feed, each with its official polygon when one is published."""
    feed = await _get(SACHET_FEED)
    if not feed:
        return []
    ids = list(dict.fromkeys(re.findall(r"FetchXMLFile\?identifier=(\d+)", feed)))
    out = []
    for ident in ids[:120]:
        key = skey("sachet", ident)
        if key in known:
            continue
        cap = await _get(SACHET_CAP.format(id=ident))
        if not cap:
            continue
        try:
            root = ET.fromstring(cap)
        except ET.ParseError:
            continue
        info = root.find(f"{CAP}info")
        if info is None:
            continue
        txt = lambda el, tag: ((el.find(f"{CAP}{tag}").text or "").strip() if el.find(f"{CAP}{tag}") is not None else "")
        if txt(root, "status") not in ("Actual", "") or txt(root, "msgType") == "Cancel":
            continue
        area = info.find(f"{CAP}area")
        geom = None
        poly_url = None
        for p in info.findall(f"{CAP}parameter"):
            if "polygon" in txt(p, "valueName").lower():
                poly_url = txt(p, "value")
        if poly_url:
            poly_xml = await _get(poly_url)
            geom = _cap_polygons(poly_xml) if poly_xml else None
        if geom is None:
            geom = _cap_polygons(cap)
        out.append({
            "source": "sachet", "source_key": key, "url": SACHET_CAP.format(id=ident),
            "title": txt(info, "headline") or txt(info, "event"), "lang": (txt(info, "language") or "en")[:2],
            "text": " ".join(x for x in (txt(info, "description"), txt(info, "instruction")) if x),
            "outlet": txt(root, "sender") or "NDMA SACHET", "published_at": _dt(txt(root, "sent")),
            "geom": geom, "city_id": None,
            "meta": {"event": txt(info, "event"), "category": txt(info, "category"),
                     "severity": txt(info, "severity"), "certainty": txt(info, "certainty"),
                     "urgency": txt(info, "urgency"), "onset": txt(info, "onset") or txt(info, "effective"),
                     "expires": txt(info, "expires"),
                     "area": txt(area, "areaDesc") if area is not None else "", "official": True},
        })
    return out


# --------------------------------------------------------------------------------------------- weather API

async def weather_alerts(city: City) -> list[dict]:
    """Google Weather API public alerts at the city centre (India coverage varies; empty is normal)."""
    key = google.server_key()
    if not key:
        return []

    async def fetch():
        try:
            resp = await client().get(WEATHER_ALERTS, timeout=15, params={
                "key": key, "location.latitude": f"{city.lat:.4f}", "location.longitude": f"{city.lng:.4f}",
                "languageCode": "en"})
            return resp.json() if resp.status_code == 200 else {}
        except Exception as exc:  # noqa: BLE001
            logger.info("weather alerts failed: %s", exc)
            return {}

    data = await cache.cached(cache.key("walerts", city.id), 25 * 60, fetch, keep=lambda v: v is not None)
    out = []
    for a in (data or {}).get("weatherAlerts") or []:
        geom = None
        if a.get("polygon"):
            try:
                geom = shapes.simplify_m(shapes.from_geojson(a["polygon"]), 60)
            except Exception:  # noqa: BLE001
                geom = None
        out.append({
            "source": "weather_api", "source_key": skey("weather", a.get("alertId")),
            "url": ((a.get("dataSource") or {}).get("authorityUri")), "title": (a.get("alertTitle") or {}).get("text"),
            "text": " ".join([a.get("description") or ""] + list(a.get("instruction") or []))[:3000],
            "lang": "en", "outlet": (a.get("dataSource") or {}).get("name") or "Weather alert",
            "published_at": _dt(a.get("startTime")), "geom": geom, "city_id": city.id,
            "meta": {"event": a.get("eventType"), "severity": (a.get("severity") or "").title(),
                     "certainty": (a.get("certainty") or "").title(), "urgency": (a.get("urgency") or "").title(),
                     "onset": a.get("startTime"), "expires": a.get("expirationTime"), "area": a.get("areaName"),
                     "official": True},
        })
    return out


# --------------------------------------------------------------------------------------------------- USGS

async def usgs_quakes(known: set[str]) -> list[dict]:
    raw = await _get(USGS_FEED)
    if not raw:
        return []
    s, w, n, e = INDIA_BOX
    out = []
    for f in json.loads(raw).get("features") or []:
        lng, lat = (f.get("geometry") or {}).get("coordinates", [None, None])[:2]
        p = f.get("properties") or {}
        if lat is None or not (s <= lat <= n and w <= lng <= e) or (p.get("mag") or 0) < 3.5:
            continue
        key = skey("usgs", f.get("id"))
        if key in known:
            continue
        mag = float(p.get("mag") or 0)
        out.append({
            "source": "usgs", "source_key": key, "url": p.get("url"), "title": p.get("title"),
            "text": f"Magnitude {mag} earthquake, {p.get('place')}.", "lang": "en", "outlet": "USGS",
            "published_at": datetime.fromtimestamp((p.get("time") or 0) / 1000, tz=timezone.utc),
            "geom": shapes.circle(lat, lng, min(60_000, 4000 * 2 ** max(0, mag - 3.5))), "city_id": None,
            "meta": {"event": "Earthquake", "magnitude": mag, "official": True,
                     "severity": "Severe" if mag >= 6 else ("Moderate" if mag >= 5 else "Minor")},
        })
    return out
