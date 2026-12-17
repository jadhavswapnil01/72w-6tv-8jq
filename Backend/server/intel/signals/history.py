"""Risk history from GDELT on BigQuery (plan sections 6.2, 8.1 and 8.5).

Ten years of news events about India, placed on the localities the articles name, tell where certain things are
reported again and again: protests at the same ground, riots in the same quarter, assaults around the same market.
One BigQuery read covers every city Saarthi knows (the public table is scanned once, whatever the number of
cities) and comes back as small counts per locality, category and month. From them:

  * baselines: the yearly rate of each category per H3 cell (the "B" of the risk field, section 8.1);
  * month profiles per city and category, divided by how much the city is in the news that month, so a busy news
    month does not look dangerous (section 8.3);
  * diffuse zones: localities where a category is reported far more often than the city's news coverage of the
    place would predict. They are capped at "caution", never push an alert, say they come from past news, and are
    rebuilt (or retired) on every read (fairness, section 20).

Counts are days with reports, not articles: one incident told by forty outlets is one day. Events placed only on
the city itself (the city's centre point) carry no place, so they feed the month profiles only.

The server reads BigQuery as the VM's own service account (the cloud-platform scope and the role "BigQuery Job
User", owner step 17); no key file. A read happens at most once every MIN_GAP, a dry run checks its size first,
and BigQuery itself refuses to bill more than MAX_BYTES.
"""
from __future__ import annotations

import asyncio
import json
import logging
import math
import os
from collections import defaultdict
from datetime import datetime, timedelta, timezone
from typing import Optional

import h3
from geoalchemy2.shape import from_shape
from shapely import geometry as sg
from shapely.ops import unary_union
from sqlalchemy import delete, select
from sqlalchemy.dialects.postgresql import insert as pg_insert

from ..common import cache
from ..common.http import client
from ..geo import shapes
from ..models import Baseline, City, TimeProfile, Zone
from .taxonomy import CATEGORIES
from .zones import _fingerprint, next_seq

logger = logging.getLogger(__name__)

BQ = "https://bigquery.googleapis.com/bigquery/v2"
SCOPE = "https://www.googleapis.com/auth/bigquery"
TABLE = "gdelt-bq.gdeltv2.events"
SINCE_YEAR = 2016
MAX_BYTES = int(os.getenv("HISTORY_MAX_BYTES", str(200 * 10**9)))   # BigQuery refuses a bigger bill
MIN_GAP = timedelta(days=6)        # at most about five reads a month: well inside the free terabyte
REFRESH = timedelta(days=30)       # a city's history is read again after this
MAX_CITIES = 80
STATE_KEY = "intel:history:last"
LOCK_KEY = "intel:history:lock"

# CAMEO event codes (GDELT's event taxonomy) that matter to a traveller, by our category.
#   14x protest (145x riot), 18x assault (1821 sexual assault), 19x fight, 20x mass violence.
CATS = ("protest", "unrest", "violent_crime", "harassment")
TITLE = {
    "protest": "Protests often held",
    "unrest": "Unrest reported in past years",
    "violent_crime": "Violent incidents often reported",
    "harassment": "Harassment often reported",
}
SAY = {"protest": "protests", "unrest": "riots and unrest", "violent_crime": "violent incidents",
       "harassment": "harassment"}
MIN_DAYS = {"protest": 10, "unrest": 4, "violent_crime": 6, "harassment": 4}
MIN_RR = 1.8                      # reported at least this many times more than the city's coverage predicts
TOP_PER_CAT = 5
ZONE_RES = 9                      # H3 resolution of zone cells (about 0.1 km2 each)
BASE_RES = 8
VALID = timedelta(days=45)
MONTHS = ("Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec")


# ------------------------------------------------------------------------------------------------ BigQuery

def _token_and_project() -> tuple[str, str]:
    import google.auth
    from google.auth.transport.requests import Request

    creds, project = google.auth.default(scopes=[SCOPE])
    creds.refresh(Request())
    project = os.getenv("BQ_PROJECT") or os.getenv("GOOGLE_CLOUD_PROJECT") or project
    if not project:
        raise RuntimeError("no Google Cloud project for BigQuery")
    return creds.token, project


def _box(c: City) -> tuple[float, float, float, float]:
    """South, west, north, east: the city's box, or 12 km around its centre when it has none or a huge one."""
    b = c.bbox or []
    if len(b) == 4 and 0.01 < b[2] - b[0] < 0.6 and 0.01 < b[3] - b[1] < 0.6:
        return float(b[0]), float(b[1]), float(b[2]), float(b[3])
    d = 0.11
    return c.lat - d, c.lng - d, c.lat + d, c.lng + d


def sql(cities: list[City]) -> str:
    boxes = ",\n    ".join(
        f"STRUCT({int(c.id)} AS id, {s:.5f} AS s, {w:.5f} AS w, {n:.5f} AS n, {e:.5f} AS e)"
        for c in cities for (s, w, n, e) in [_box(c)])
    return f"""
WITH boxes AS (
  SELECT * FROM UNNEST([
    {boxes}
  ])
),
ev AS (
  SELECT SQLDATE AS day, EventCode AS code, EventRootCode AS root, ActionGeo_FeatureID AS fid,
         ActionGeo_FullName AS name, ActionGeo_Lat AS lat, ActionGeo_Long AS lng
  FROM `{TABLE}`
  WHERE ActionGeo_CountryCode = 'IN' AND ActionGeo_Type = 4 AND SQLDATE >= {SINCE_YEAR}0101
    AND ActionGeo_Lat IS NOT NULL AND ActionGeo_Long IS NOT NULL
)
SELECT b.id AS city_id, ev.fid AS fid, ANY_VALUE(ev.name) AS name,
       ROUND(AVG(ev.lat), 5) AS lat, ROUND(AVG(ev.lng), 5) AS lng,
       CASE
         WHEN ev.code = '1821' THEN 'harassment'
         WHEN STARTS_WITH(ev.code, '145') THEN 'unrest'
         WHEN ev.root = '14' THEN 'protest'
         WHEN ev.root IN ('18', '19', '20') THEN 'violent_crime'
         ELSE 'other'
       END AS cat,
       MOD(DIV(ev.day, 100), 100) AS month,
       COUNT(DISTINCT ev.day) AS days,
       COUNT(*) AS events
FROM ev JOIN boxes b ON ev.lat BETWEEN b.s AND b.n AND ev.lng BETWEEN b.w AND b.e
GROUP BY city_id, fid, cat, month
LIMIT 400000
"""


def _value(field: dict, v):
    if v is None:
        return None
    t = field.get("type")
    if t in ("INTEGER", "INT64"):
        return int(v)
    if t in ("FLOAT", "FLOAT64", "NUMERIC"):
        return float(v)
    return v


async def query(text: str, dry_run: bool = False) -> dict:
    """Runs a standard-SQL query; {"bytes": n} for a dry run, else {"bytes": n, "rows": [dict]}."""
    token, project = await asyncio.to_thread(_token_and_project)
    h = {"Authorization": f"Bearer {token}"}
    body = {"query": text, "useLegacySql": False, "timeoutMs": 90_000, "maxResults": 20_000,
            "maximumBytesBilled": str(MAX_BYTES), "dryRun": dry_run, "labels": {"app": "saarthi", "job": "history"}}
    r = await client().post(f"{BQ}/projects/{project}/queries", json=body, headers=h, timeout=120)
    if r.status_code >= 400:
        raise RuntimeError(f"BigQuery {r.status_code}: {r.text[:300]}")
    j = r.json()
    if dry_run:
        return {"bytes": int(j.get("totalBytesProcessed") or 0)}
    ref = j.get("jobReference") or {}
    job, loc = ref.get("jobId"), ref.get("location")
    waited = 0
    while not j.get("jobComplete"):
        if waited > 1500:
            raise RuntimeError("BigQuery job did not finish in 25 minutes")
        r = await client().get(f"{BQ}/projects/{project}/queries/{job}", headers=h, timeout=120,
                               params={"location": loc, "timeoutMs": 60_000, "maxResults": 20_000})
        if r.status_code >= 400:
            raise RuntimeError(f"BigQuery {r.status_code}: {r.text[:300]}")
        j = r.json()
        waited += 60
    fields = (j.get("schema") or {}).get("fields") or []
    rows: list[dict] = []

    def take(page: dict) -> None:
        for row in page.get("rows") or []:
            rows.append({f["name"]: _value(f, c.get("v")) for f, c in zip(fields, row.get("f") or [])})

    take(j)
    token_page = j.get("pageToken")
    while token_page:
        r = await client().get(f"{BQ}/projects/{project}/queries/{job}", headers=h, timeout=120,
                               params={"location": loc, "pageToken": token_page, "maxResults": 20_000})
        if r.status_code >= 400:
            raise RuntimeError(f"BigQuery {r.status_code}: {r.text[:300]}")
        page = r.json()
        take(page)
        token_page = page.get("pageToken")
    return {"bytes": int(j.get("totalBytesProcessed") or 0), "rows": rows}


# ------------------------------------------------------------------------------------------------ analysis

def _norm(s: str) -> str:
    return "".join(ch for ch in (s or "").lower() if ch.isalnum())


def place_name(full: Optional[str]) -> str:
    """"Shivaji Nagar, Karnataka, India" -> "Shivaji Nagar"."""
    return (full or "").split(",")[0].strip()


def _km(a_lat: float, a_lng: float, b_lat: float, b_lng: float) -> float:
    dy = (a_lat - b_lat) * 111.32
    dx = (a_lng - b_lng) * 111.32 * math.cos(math.radians((a_lat + b_lat) / 2))
    return math.hypot(dx, dy)


def _years(now: datetime) -> float:
    return max(1.0, now.year + (now.timetuple().tm_yday / 365.25) - SINCE_YEAR)


def _cells_polygon(cells: set[str]):
    polys = [sg.Polygon([(lng, lat) for lat, lng in h3.cell_to_boundary(c)]) for c in cells]
    return unary_union(polys).buffer(0)


def _hourly(cat: str) -> list[Optional[str]]:
    hours = CATEGORIES[cat].hours
    return ["caution" if w >= 0.999 else None for w in hours]


def _months_text(weights: list[float]) -> Optional[str]:
    top = sorted(range(12), key=lambda m: -weights[m])[:3]
    if weights[top[0]] < 1.3:
        return None
    top = sorted(m for m in top if weights[m] >= 1.15)
    names = [MONTHS[m] for m in top]
    return "More often in " + (names[0] if len(names) == 1 else ", ".join(names[:-1]) + " and " + names[-1])


def analyse(city_name: str, aliases: list[str], lat: float, lng: float, rows: list[dict],
            now: Optional[datetime] = None) -> dict:
    """Counts for one city -> {"features", "baselines", "profiles", "zones"} (pure: no database)."""
    now = now or datetime.now(timezone.utc)
    years = _years(now)
    feats: dict[str, dict] = {}
    for r in rows:
        if r.get("lat") is None or r.get("lng") is None:
            continue
        f = feats.setdefault(str(r.get("fid") or f"{r['lat']},{r['lng']}"), {
            "name": r.get("name") or "", "lat": float(r["lat"]), "lng": float(r["lng"]),
            "days": defaultdict(int), "month": defaultdict(lambda: [0] * 12), "cover": 0, "cover_m": [0] * 12})
        cat, m = r.get("cat") or "other", int(r.get("month") or 0)
        d = int(r.get("days") or 0)
        f["days"][cat] += d
        f["cover"] += d
        if 1 <= m <= 12:
            f["month"][cat][m - 1] += d
            f["cover_m"][m - 1] += d

    names = {_norm(n) for n in [city_name, *aliases] if n}
    # The city's own point: named after the city, or the best-covered feature at its centre.
    central = sorted((f for f in feats.values() if _km(f["lat"], f["lng"], lat, lng) < 1.5),
                     key=lambda f: -f["cover"])[:1]
    for key, f in feats.items():
        f["citywide"] = _norm(place_name(f["name"])) in names or any(f is c for c in central)
        f["key"] = key
    spatial = [f for f in feats.values() if not f["citywide"] and f["cover"] >= 3]

    # Month profiles over all of the city's news (citywide points included), per unit of coverage.
    profiles: dict[str, dict] = {}
    cover_m = [sum(f["cover_m"][m] for f in feats.values()) for m in range(12)]
    cover_all = sum(cover_m) or 1
    for cat in CATS:
        d_m = [sum(f["month"][cat][m] for f in feats.values()) for m in range(12)]
        n = sum(d_m)
        if n == 0:
            continue
        rate = n / cover_all
        raw = [(d_m[m] + 3) / (cover_m[m] * rate + 3) for m in range(12)]
        mean = sum(raw) / 12
        profiles[cat] = {"month": [round(max(0.5, min(2.0, x / mean)), 3) for x in raw], "n": n}

    # Baselines: yearly rate per H3 cell, each locality spread over its neighbours.
    base: dict[tuple[str, str], list[float]] = {}
    for f in spatial:
        centre = h3.latlng_to_cell(f["lat"], f["lng"], BASE_RES)
        for cat in CATS:
            d = f["days"].get(cat, 0)
            if d <= 0:
                continue
            for c in h3.grid_disk(centre, 1):
                w = 1.0 if c == centre else 0.35
                acc = base.setdefault((cat, c), [0.0, 0])
                acc[0] += d / years * w
                acc[1] += d if c == centre else 0
    baselines = [{"category": cat, "h3": c, "value": round(v, 4), "n_events": int(n)}
                 for (cat, c), (v, n) in base.items() if v >= 0.02]

    # Diffuse zones: localities reported far above what their news coverage predicts.
    zones: list[dict] = []
    cover_sp = sum(f["cover"] for f in spatial) or 1
    for cat in CATS:
        rate = sum(f["days"].get(cat, 0) for f in spatial) / cover_sp
        picks = []
        for f in spatial:
            d = f["days"].get(cat, 0)
            expected = rate * f["cover"]
            rr = (d + 2) / (expected + 2)
            if d >= MIN_DAYS[cat] and d / years >= 0.4 and rr >= MIN_RR:
                picks.append((d * rr, d, rr, f))
        picks.sort(key=lambda x: -x[0])
        picks = picks[:TOP_PER_CAT]
        if not picks:
            continue
        cells_of = {id(f): set(h3.grid_disk(h3.latlng_to_cell(f["lat"], f["lng"], ZONE_RES), 1))
                    for _, _, _, f in picks}
        merged = _cells_polygon(set().union(*cells_of.values()))
        parts = list(merged.geoms) if merged.geom_type == "MultiPolygon" else [merged]
        weights = (profiles.get(cat) or {}).get("month") or [1.0] * 12
        for part in parts:
            inside = [(d, rr, f) for _, d, rr, f in picks if part.buffer(1e-6).contains(sg.Point(f["lng"], f["lat"]))]
            if not inside:
                continue
            inside.sort(key=lambda x: -x[0])
            days = sum(d for d, _, _ in inside)
            places = [place_name(f["name"]) for _, _, f in inside if place_name(f["name"])]
            place = places[0] if places else city_name
            cells = sorted(set().union(*(cells_of[id(f)] for _, _, f in inside)))
            reasons = [f"In the news on {days} days since {SINCE_YEAR}",
                       f"About {max(1, round(days / years))} a year, {max(r for _, r, _ in inside):.1f} times the city's usual"]
            if mt := _months_text(weights):
                reasons.append(mt)
            reasons.append("From past news, not a live report")
            zones.append({
                "category": cat, "cells": cells, "geom": part,
                "title": f"{TITLE[cat]} around {place}"[:200],
                "summary": (f"Past news reports {SAY[cat]} around {', '.join(dict.fromkeys(places[:3])) or place} "
                            f"more often than elsewhere in {city_name}."),
                "reasons": reasons, "days": days,
                "confidence": round(min(0.6, 0.3 + 0.06 * math.log2(1 + days)), 3),
            })
    return {"features": len(feats), "spatial": len(spatial), "baselines": baselines, "profiles": profiles,
            "zones": zones}


# ------------------------------------------------------------------------------------------------ storing

async def _store_city(s, city: City, result: dict, now: datetime) -> dict:
    stats = {"baselines": 0, "profiles": 0, "created": 0, "updated": 0, "kept": 0, "retired": 0}
    await s.execute(delete(Baseline).where(Baseline.city_id == city.id, Baseline.category.in_(CATS)))
    for b in result["baselines"]:
        s.add(Baseline(city_id=city.id, **b))
    stats["baselines"] = len(result["baselines"])

    for cat, p in result["profiles"].items():
        hourly = CATEGORIES[cat].hours
        await s.execute(pg_insert(TimeProfile).values(
            city_id=city.id, category=cat, hour_of_week=[float(h) for _ in range(7) for h in hourly],
            month=p["month"], n=p["n"]).on_conflict_do_update(
            constraint="uq_time_profile", set_={"month": p["month"], "n": p["n"], "updated_at": now}))
        stats["profiles"] += 1

    existing = list((await s.execute(select(Zone).where(
        Zone.city_id == city.id, Zone.kind == "diffuse", Zone.deleted.is_(False)))).scalars().all())
    unused = {z.id: z for z in existing}
    for zd in result["zones"]:
        cat = CATEGORIES[zd["category"]]
        poly = shapes.simplify_m(zd["geom"], 8)
        clat, clng, radius = shapes.bounding_circle(poly)
        payload = {
            "kind": "diffuse", "level": "caution", "category": cat.key, "title": zd["title"],
            "summary": zd["summary"], "advice": cat.advice, "shape": "polygon",
            "center_lat": round(clat, 6), "center_lng": round(clng, 6), "radius_m": round(radius),
            "score": 0.2, "confidence": zd["confidence"], "schedule": [],
            "recurrence": {"tz": "Asia/Kolkata", "hourly": _hourly(cat.key), "decay_half_life_h": None,
                           "ends_at": None, "history": True},
            "reasons": zd["reasons"],
            "sources": [{"outlet": "GDELT Project", "url": "https://www.gdeltproject.org/",
                         "title": f"News events since {SINCE_YEAR}", "kind": "history"}],
        }
        fp = _fingerprint({**payload, "geom": poly.wkt[:20000]})
        cells = set(zd["cells"])
        match = next((z for z in unused.values()
                      if z.category == cat.key and z.h3_cells and len(cells & set(z.h3_cells)) * 2 >= len(cells)), None)
        if match is None:
            s.add(Zone(city_id=city.id, geom=from_shape(poly, srid=4326), seq=await next_seq(s), version=1,
                       h3_cells=sorted(cells), valid_from=now, valid_until=now + VALID, fingerprint=fp, **payload))
            stats["created"] += 1
            continue
        unused.pop(match.id)
        match.valid_until = now + VALID      # not part of what phones compare; no new seq for it alone
        if match.fingerprint == fp:
            stats["kept"] += 1
            continue
        for k, v in payload.items():
            setattr(match, k, v)
        match.geom = from_shape(poly, srid=4326)
        match.h3_cells = sorted(cells)
        match.fingerprint = fp
        match.version += 1
        match.seq = await next_seq(s)
        stats["updated"] += 1
    for z in unused.values():
        z.deleted, z.seq, z.version = True, await next_seq(s), z.version + 1
        stats["retired"] += 1
    city.meta = {**(city.meta or {}), "history": {"at": now.isoformat(), "features": result["features"],
                                                  "zones": len(result["zones"])}}
    return stats


async def _last() -> dict:
    try:
        return await cache.get_json(STATE_KEY) or {}
    except Exception:  # noqa: BLE001
        return {}


async def due_cities(s, now: datetime) -> list[City]:
    """Cities that matter (pilots, trip cities) whose history is missing or older than REFRESH."""
    rows = (await s.execute(select(City).where(City.country == "IN").order_by(
        City.pilot.desc(), City.trip_count.desc(), City.id))).scalars().all()
    out = []
    for c in rows:
        if not (c.pilot or c.trip_count > 0 or c.next_trip_start):
            continue
        at = ((c.meta or {}).get("history") or {}).get("at")
        if at is None or now - datetime.fromisoformat(at) > REFRESH:
            out.append(c)
    return out


async def refresh(force: bool = False) -> dict:
    """Reads the history of every city that needs it, in one BigQuery read. Safe to call often."""
    from ..db import session

    now = datetime.now(timezone.utc)
    last = await _last()
    gap = timedelta(days=1) if last.get("error") else MIN_GAP     # a failed read is tried again the next day
    if not force and last.get("at") and now - datetime.fromisoformat(last["at"]) < gap:
        return {"skipped": "read recently", "last": last}
    r = cache.redis()
    if not await r.set(LOCK_KEY, "1", nx=True, ex=3600):
        return {"skipped": "already running"}
    try:
        async with session() as s:
            due = await due_cities(s, now)
            if not due:
                return {"skipped": "nothing due"}
            # Every city that matters rides along: the scan costs the same for one city or eighty.
            everyone = due + [c for c in (await s.execute(select(City).where(
                City.country == "IN", City.pilot.is_(True)))).scalars().all() if c not in due]
            cities = everyone[:MAX_CITIES]
            text = sql(cities)
        size = (await query(text, dry_run=True))["bytes"]
        if size > MAX_BYTES:
            state = {"at": now.isoformat(), "error": f"read would scan {size / 1e9:.0f} GB, over the cap"}
            await cache.set_json(STATE_KEY, state, ttl=40 * 86400)
            logger.warning("history: %s", state["error"])
            return state
        res = await query(text)
        # A locality inside two overlapping city boxes belongs to the nearer city only.
        centre = {c.id: (c.lat, c.lng) for c in cities}
        owner: dict[str, int] = {}
        for row in res["rows"]:
            fid, cid = str(row.get("fid")), int(row["city_id"])
            if row.get("lat") is None or cid not in centre:
                continue
            had = owner.get(fid)
            if had is None or _km(row["lat"], row["lng"], *centre[cid]) < _km(row["lat"], row["lng"], *centre[had]):
                owner[fid] = cid
        by_city: dict[int, list[dict]] = defaultdict(list)
        for row in res["rows"]:
            if owner.get(str(row.get("fid"))) == int(row["city_id"]):
                by_city[int(row["city_id"])].append(row)
        out = {"at": now.isoformat(), "gb": round(res["bytes"] / 1e9, 1), "rows": len(res["rows"]), "cities": {}}
        async with session() as s:
            for c in cities:
                c = await s.get(City, c.id)
                if c is None:
                    continue
                result = analyse(c.name, list(c.aliases or []), c.lat, c.lng, by_city.get(c.id, []), now)
                out["cities"][c.name] = await _store_city(s, c, result, now)
            await s.commit()
        await cache.set_json(STATE_KEY, {k: v for k, v in out.items() if k != "cities"} |
                             {"n_cities": len(out["cities"])}, ttl=40 * 86400)
        logger.info("history: %s", json.dumps(out)[:2000])
        return out
    except Exception as exc:  # noqa: BLE001
        logger.warning("history: read failed: %s", exc)
        await cache.set_json(STATE_KEY, {"at": now.isoformat(), "error": str(exc)[:300]}, ttl=2 * 86400)
        return {"error": str(exc)[:300]}
    finally:
        await r.delete(LOCK_KEY)
