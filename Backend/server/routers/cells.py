# server/routers/cells.py
import asyncio
import hashlib
import logging
import math
import statistics
import time
import uuid
from typing import List

from pathlib import Path

import os

from fastapi import APIRouter, Depends, HTTPException, Query
from fastapi.responses import FileResponse
from pydantic import BaseModel, Field
from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..async_db import get_async_db
from ..cells import country
from ..cells.packs import build_pack, key64, tile_bounds
from ..db import CellContribution, CellTower, Locality, Tourist
from .auth import get_current_user

logger = logging.getLogger(__name__)
router = APIRouter(prefix="/cells", tags=["Cell Directory"])


class LookupIn(BaseModel):
    cells: List[str] = Field(..., max_length=50)


class FixIn(BaseModel):
    lat: float = Field(..., ge=-90, le=90)
    lon: float = Field(..., ge=-180, le=180)
    accuracy_m: float = Field(..., gt=0, le=100)
    cells: List[str] = Field(..., min_length=1, max_length=4)
    at_ms: int


class ContributeIn(BaseModel):
    fixes: List[FixIn] = Field(..., max_length=100)


def _dist_m(lat1: float, lon1: float, lat2: float, lon2: float) -> float:
    r = 6371008.8
    p1, p2 = math.radians(lat1), math.radians(lat2)
    a = math.sin((p2 - p1) / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(math.radians(lon2 - lon1) / 2) ** 2
    return 2 * r * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def _aggregate_cell(points: list[tuple[float, float, int]]) -> dict | None:
    if len({c for _, _, c in points}) < 3:
        return None
    lat = statistics.median(p[0] for p in points)
    lon = statistics.median(p[1] for p in points)
    keep = [p for p in points if _dist_m(lat, lon, p[0], p[1]) <= 1000]
    if len({c for _, _, c in keep}) < 3:
        return None
    spread = statistics.median(_dist_m(lat, lon, p[0], p[1]) for p in keep)
    return {"lat": lat, "lon": lon, "accuracy_m": max(500.0, 2 * spread), "samples": len(keep)}


@router.post("/lookup")
async def cells_lookup(
    body: LookupIn,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    if not body.cells:
        return {"cells": []}
    rows = (
        await db.execute(select(CellTower).where(CellTower.key.in_(body.cells)))
    ).scalars().all()
    found = {c["key"]: c for c in await asyncio.to_thread(country.find, body.cells)}
    for r in rows:
        if r.key not in found or _well_measured(r):
            found[r.key] = {"key": r.key, "lat": r.lat, "lon": r.lon, "accuracy_m": r.accuracy_m, "samples": r.samples}
    return {"cells": list(found.values())}


def _well_measured(tower: CellTower) -> bool:
    """Travellers placed it themselves, often enough to know it better than the country's files."""
    return tower.source == "crowd" and tower.samples >= 5


@router.post("/contribute", status_code=204)
async def cells_contribute(
    body: ContributeIn,
    current_user: Tourist = Depends(get_current_user),
    db: AsyncSession = Depends(get_async_db),
):
    if not body.fixes:
        return
    cohort = int(hashlib.sha256(f"{current_user.id}:cell-cohort-salt".encode()).hexdigest(), 16) % 256
    touched_keys: set[str] = set()
    for f in body.fixes:
        for k in f.cells:
            touched_keys.add(k)
            db.add(
                CellContribution(
                    cell_key=k,
                    lat=f.lat,
                    lon=f.lon,
                    accuracy_m=f.accuracy_m,
                    cohort=cohort,
                    at_ms=f.at_ms,
                )
            )
    await db.flush()

    now_ms = int(time.time() * 1000)
    for key in touched_keys:
        pts = (
            await db.execute(
                select(CellContribution.lat, CellContribution.lon, CellContribution.cohort)
                .where(CellContribution.cell_key == key)
                .limit(200)
            )
        ).all()
        agg = _aggregate_cell([(p[0], p[1], p[2]) for p in pts])
        if agg is None:
            continue
        existing = await db.get(CellTower, key)
        if existing is None:
            db.add(
                CellTower(
                    key=key,
                    lat=agg["lat"],
                    lon=agg["lon"],
                    accuracy_m=agg["accuracy_m"],
                    samples=agg["samples"],
                    source="crowd",
                    updated_at=now_ms,
                )
            )
        elif existing.source == "crowd":
            existing.lat = agg["lat"]
            existing.lon = agg["lon"]
            existing.accuracy_m = agg["accuracy_m"]
            existing.samples = agg["samples"]
            existing.updated_at = now_ms

    await db.commit()


# --- offline packs (spec §5.4) -------------------------------------------------------------------------------

PACK_DIR = Path(__file__).resolve().parent.parent.parent / "data" / "packs"
PACK_MAX_AGE_S = 30 * 86400
_TILE_CHARS = set("0123456789bcdefghjkmnpqrstuvwxyz")


def _check_tile(tile: str) -> str:
    if len(tile) != 4 or not set(tile) <= _TILE_CHARS:
        raise HTTPException(status_code=400, detail="tile must be 4 geohash characters")
    return tile


def _tac_centroids(cells: list[dict]) -> list[dict]:
    """One entry per tracking area in the tile: where its towers are on average, as wide as they spread."""
    groups: dict[str, list[dict]] = {}
    for c in cells:
        parts = c["key"].split(":")
        if len(parts) == 5 and parts[0] in ("lte", "nr"):
            groups.setdefault("tac:" + ":".join(parts[:4]), []).append(c)
    out = []
    for key, rows in groups.items():
        lat = sum(r["lat"] for r in rows) / len(rows)
        lon = sum(r["lon"] for r in rows) / len(rows)
        spread = max(_dist_m(lat, lon, r["lat"], r["lon"]) for r in rows)
        out.append({"key": key, "lat": lat, "lon": lon, "accuracy_m": max(2000.0, spread)})
    return out


async def _pack_file(tile: str, db: AsyncSession) -> Path:
    PACK_DIR.mkdir(parents=True, exist_ok=True)
    path = PACK_DIR / f"{tile}.bin"
    if path.exists() and (made := path.stat().st_mtime) > time.time() - PACK_MAX_AGE_S and made > country.since():
        return path
    lat_lo, lat_hi, lon_lo, lon_hi = tile_bounds(tile)
    towers = (
        await db.execute(
            select(CellTower).where(CellTower.lat >= lat_lo, CellTower.lat < lat_hi, CellTower.lon >= lon_lo, CellTower.lon < lon_hi)
        )
    ).scalars().all()
    places = (
        await db.execute(
            select(Locality).where(Locality.lat >= lat_lo, Locality.lat < lat_hi, Locality.lon >= lon_lo, Locality.lon < lon_hi)
        )
    ).scalars().all()
    localities = [
        {"name": p.name, "district": p.admin2 or p.admin1 or "", "lat": p.lat, "lon": p.lon, "population": p.population}
        for p in places
    ]

    def write() -> None:
        known, areas = country.within(tile)
        cells = {c["key64"]: c for c in known}
        own = [{"key": t.key, "key64": key64(t.key), "lat": t.lat, "lon": t.lon, "accuracy_m": t.accuracy_m}
               for t in towers if _well_measured(t) or key64(t.key) not in cells]
        cells.update((c["key64"], c) for c in own)
        middles = {c["key64"]: c for c in areas}
        for c in _tac_centroids(own):
            middles.setdefault(key64(c["key"]), c)
        version = int(time.time() // 86400)  # a new day, a new version: phones re-fetch at most daily
        tmp = path.with_suffix(f".{uuid.uuid4().hex[:8]}.part")
        tmp.write_bytes(build_pack(tile, list(cells.values()), localities, list(middles.values()), version=version))
        tmp.replace(path)

    await asyncio.to_thread(write)           # thousands of towers: everybody else would wait
    return path


@router.get("/packs")
async def cell_packs(
    tiles: str,
    db: AsyncSession = Depends(get_async_db),
    current_user: Tourist = Depends(get_current_user),
):
    wanted = [_check_tile(t) for t in tiles.split(",") if t][:12]
    out = []
    for tile in wanted:
        path = await _pack_file(tile, db)
        out.append({"tile": tile, "version": int(path.stat().st_mtime // 86400), "bytes": path.stat().st_size,
                    "url": f"/cells/packs/{tile}.bin"})
    return {"packs": out}


@router.get("/packs/{tile}.bin")
async def cell_pack(
    tile: str,
    db: AsyncSession = Depends(get_async_db),
    current_user: Tourist = Depends(get_current_user),
):
    path = await _pack_file(_check_tile(tile), db)
    return FileResponse(path, media_type="application/octet-stream", filename=f"{tile}.bin")


# --- route anchoring on trip legs (spec §5.9) ----------------------------------------------------------------


def _encode_polyline(points: list[tuple[float, float]]) -> str:
    """Google's encoded polyline format (1e5 precision)."""
    out, prev_lat, prev_lon = [], 0, 0
    for lat, lon in points:
        ilat, ilon = int(round(lat * 1e5)), int(round(lon * 1e5))
        for delta in (ilat - prev_lat, ilon - prev_lon):
            v = ~(delta << 1) if delta < 0 else (delta << 1)
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        prev_lat, prev_lon = ilat, ilon
    return "".join(out)


def _great_circle(a: tuple[float, float], b: tuple[float, float], steps: int = 24) -> list[tuple[float, float]]:
    """A straight line on the globe from a to b, `steps` segments."""
    la1, lo1, la2, lo2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    d = 2 * math.asin(math.sqrt(math.sin((la2 - la1) / 2) ** 2 + math.cos(la1) * math.cos(la2) * math.sin((lo2 - lo1) / 2) ** 2))
    if d == 0:
        return [a, b]
    pts = []
    for i in range(steps + 1):
        f = i / steps
        A, B = math.sin((1 - f) * d) / math.sin(d), math.sin(f * d) / math.sin(d)
        x = A * math.cos(la1) * math.cos(lo1) + B * math.cos(la2) * math.cos(lo2)
        y = A * math.cos(la1) * math.sin(lo1) + B * math.cos(la2) * math.sin(lo2)
        z = A * math.sin(la1) + B * math.sin(la2)
        pts.append((math.degrees(math.atan2(z, math.sqrt(x * x + y * y))), math.degrees(math.atan2(y, x))))
    return pts


def _parse_pair(text: str) -> tuple[float, float]:
    try:
        lat, lon = (float(x) for x in text.split(","))
    except ValueError:
        raise HTTPException(status_code=400, detail="expected lat,lon")
    if not (-90 <= lat <= 90 and -180 <= lon <= 180):
        raise HTTPException(status_code=400, detail="lat,lon out of range")
    return lat, lon


@router.get("/route")
async def cell_route(
    # `from` is a Python keyword
    origin: str = Query(..., alias="from"),
    to: str = Query(...),
    current_user: Tourist = Depends(get_current_user),
):
    """The line a trip leg follows, as an encoded polyline: Google Directions (transit, then driving) when the
    server has a Maps key and billing, else a straight line between the two places."""
    a, b = _parse_pair(origin), _parse_pair(to)
    key = os.getenv("GOOGLE_MAPS_API_KEY")
    if key:
        import httpx

        for mode in ("transit", "driving"):
            try:
                async with httpx.AsyncClient(timeout=8) as client:
                    r = await client.get(
                        "https://maps.googleapis.com/maps/api/directions/json",
                        params={"origin": f"{a[0]},{a[1]}", "destination": f"{b[0]},{b[1]}", "mode": mode, "key": key},
                    )
                routes = r.json().get("routes") or []
                if routes and routes[0].get("overview_polyline", {}).get("points"):
                    return {"source": f"directions-{mode}", "polyline": routes[0]["overview_polyline"]["points"]}
            except Exception as e:  # billing off, quota, network: fall through to the straight line
                logger.warning(f"directions {mode} failed: {e}")
    return {"source": "great-circle", "polyline": _encode_polyline(_great_circle(a, b))}
