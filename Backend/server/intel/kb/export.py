"""Publishing a city's knowledge base to phones.

1. The v2 pack (storage/kb_packs): sections, place cards with coordinates, offline safety services (hospitals,
   police, pharmacies, ATMs, toilets), cited facts and attributions, versioned so a phone downloads it only when
   it changed (GET /v2/cities/{id}/kb/pack?have=<version>).
2. The guide JSON that current app versions already download (/knowledge-base/get-kb-json/{city}): one top-level
   key per guide section and a list of place cards, merged into any hand-written guide already there (its keys
   are kept) and registered with a new version so phones pick it up at their next guide sync.
"""
from __future__ import annotations

import asyncio
import gzip
import hashlib
import json
import logging
import os
import re
import time
from datetime import datetime, timezone
from typing import Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km, note
from ..models import City, Fact, GuideSection, KbSource, Place
from . import essentials, pictures, serves, walks
from .guide import SERVICE

logger = logging.getLogger(__name__)
PACK_DIR = os.getenv("KB_PACK_DIR", "storage/kb_packs")
LEGACY_DIR = "storage/knowledge_bases"
SERVICE_KINDS = ("hospital", "clinic", "police", "pharmacy", "atm", "toilets", "fuel", "information", "transport")
ATTRIBUTION = {
    "osm": "Map data from OpenStreetMap contributors (ODbL)",
    "wikivoyage": "Facts and first words from Wikivoyage (CC BY-SA 4.0)",
    "wikipedia": "Facts and first words from Wikipedia (CC BY-SA 4.0)",
    "youtube": "Tips from public YouTube videos, linked at the moment they appear",
    "youtube_comment": "Updates from viewers' comments on those videos",
}
PICTURES = "Pictures from Wikimedia Commons, made smaller, each with who took it and its licence"


def seconds(at) -> Optional[int]:
    """The moment in a video as a number: "3:42" is 222 (older facts keep it as text)."""
    if at is None or isinstance(at, (int, float)):
        return None if at is None else int(at)
    parts = [int(x) for x in re.findall(r"\d+", str(at))][:3]
    out = 0
    for p in parts:
        out = out * 60 + p
    return out if parts else None


def cites(citations: Optional[list], limit: int = 3) -> list[dict]:
    """The sources behind a fact as the app reads them."""
    return [{"url": c.get("url"), "at": seconds(c.get("at")), "label": c.get("label"), "kind": c.get("kind")}
            for c in (citations or [])][:limit]


def _iso(d: Optional[datetime]) -> Optional[str]:
    return d.isoformat() if d else None


def place_entry(p: Place, tour: bool = True) -> dict:
    """A sight as a phone reads it. With its guided [tour], so that works offline (museum basements rarely have signal)."""
    d = p.details or {}
    return {"id": p.id, "name": p.name, "aliases": p.aliases, "category": p.category, "lat": p.lat, "lng": p.lng, "popularity": p.popularity,
            "summary": p.summary, "card": d.get("card"), "google_place_id": p.google_place_id, "osm_id": p.osm_id,
            "for": list(serves.of(p)), "hours_osm": d.get("opening_hours"), "picture": pictures.shown(p), "official": d.get("official"), "box": d.get("box"),
            # Whose words the summary is, as long as nothing was written from facts.
            "from": {k: v for k, v in d["first"].items() if k != "text"} if d.get("first") and not d.get("card") else None,
            "tour": {k: v for k, v in d["tour"].items() if k not in ("fact_ids", "model")} if tour and d.get("tour") else None}


_AMOUNT = r"(\d[\d,]*(?:\.\d+)?)"
_RUPEES = re.compile(rf"(?:\bINR\s*{_AMOUNT})|(?:(?<![\w₹.,]){_AMOUNT}((?:\s*[-–]\s*|\s+(?:to|and|or)\s+){_AMOUNT})?\s*INR\b)")


def rupees(data):
    """The same with "₹16,000 to 17,500" for "16000 to 17500 INR", in every text of it: sources and models write the bank's word."""
    if isinstance(data, str):
        return _RUPEES.sub(lambda m: f"₹{m[1]}" if m[1] else f"₹{m[2]}{m[3] or ''}", data) if "INR" in data else data
    if isinstance(data, dict):
        return {k: rupees(v) for k, v in data.items()}
    return [rupees(v) for v in data] if isinstance(data, list) else data


async def pack_data(s: AsyncSession, city: City) -> dict:
    places = list((await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active")))
                  .scalars().all())
    facts = list((await s.execute(select(Fact).where(Fact.city_id == city.id, Fact.status.in_(
        ["active", "conflicting"])).order_by(Fact.id))).scalars().all())
    sections = list((await s.execute(select(GuideSection).where(GuideSection.city_id == city.id)
                                     .order_by(GuideSection.order))).scalars().all())
    sources = list((await s.execute(select(KbSource).where(KbSource.city_id == city.id))).scalars().all())
    sights = [p for p in places if p.category not in SERVICE_KINDS]
    services = [p for p in places if p.category in SERVICE_KINDS]
    first_from = (city.meta or {}).get("kb_first_from") or {}
    return rupees({
        "format": 1,
        "city": {"id": city.id, "name": city.name, "state": city.state, "lat": city.lat, "lng": city.lng,
                 "bbox": city.bbox, "aliases": city.aliases, "languages": city.languages, "official": (city.meta or {}).get("kb_official")},
        "arrival": (city.meta or {}).get("kb_arrival"),
        "essentials": essentials.assemble(city, (city.meta or {}).get("kb_essentials")),
        "sections": [{"slug": g.slug, "title": g.title, "icon": g.icon, "points": g.points or [], "body": g.body,
                      "fact_ids": g.fact_ids, "version": g.version, "from": None if g.fact_ids else first_from.get(g.slug)} for g in sections],
        "places": [place_entry(p) for p in sorted(sights, key=lambda p: -p.popularity)],
        "walks": walks.find(sights),
        "services": [{"id": p.id, "name": p.name, "category": p.category, "lat": p.lat, "lng": p.lng,
                      "phone": (p.details or {}).get("phone"), "hours": (p.details or {}).get("opening_hours"),
                      "emergency": (p.details or {}).get("emergency"),
                      **({k: (p.details or {}).get(k) for k in ("checked", "urgent")} if p.category == "hospital" else {})}
                     for p in services if p.lat is not None],
        "facts": [{"id": f.id, "place_id": f.place_id, "topic": f.topic, "key": f.key, "text": f.text,
                   "value": f.value, "seen": _iso(f.observed_at), "confidence": f.confidence,
                   "sources": f.n_sources, "status": f.status,
                   "cite": cites(f.citations)}
                  for f in facts],
        "sources": [{"id": x.id, "kind": x.kind, "title": x.title, "url": x.url, "licence": x.licence,
                     "author": x.author} for x in sources],
        "attribution": sorted({ATTRIBUTION[x.kind] for x in sources if x.kind in ATTRIBUTION} | (
            {PICTURES} if any(pictures.shown(p) for p in sights) else set())),
    })


def _hash(data: dict) -> str:
    return hashlib.sha256(json.dumps(data, sort_keys=True, ensure_ascii=False, default=str).encode()).hexdigest()


def pack_path(city_id: int, version: int) -> str:
    return os.path.join(PACK_DIR, f"city-{city_id}-v{version}.json.gz")


def written(city: City) -> int:
    """The number of the guide there is; the one of a hidden guide is kept apart, and everybody else sees none."""
    return int((city.meta or {}).get("kb_hidden") or city.kb_version or 0)


async def publish(s: AsyncSession, city: City) -> dict:
    """Writes a new pack version (and the legacy guide) when the content changed."""
    data = await pack_data(s, city)
    digest = _hash(data)
    meta, now = city.meta or {}, written(city)
    if meta.get("kb_hash") == digest and os.path.exists(pack_path(city.id, now)):
        return {"changed": False, "version": now}
    version = max(now, int(meta.get("kb_last") or 0)) + 1
    data["version"] = version
    data["generated_at"] = datetime.now(timezone.utc).isoformat()
    os.makedirs(PACK_DIR, exist_ok=True)
    raw = json.dumps(data, ensure_ascii=False, separators=(",", ":"), default=str).encode()
    path = pack_path(city.id, version)
    with open(path + ".tmp", "wb") as fh:
        fh.write(gzip.compress(raw, 6))
    os.replace(path + ".tmp", path)
    old = pack_path(city.id, version - 2)
    if os.path.exists(old):
        os.remove(old)
    hidden = "kb_hidden" in meta                 # work goes on, but nobody is offered it (kb/backstage.py)
    if not hidden:
        city.kb_version = version
    city.kb_refreshed_at = datetime.now(timezone.utc)
    await note(s, city, kb_hash=digest, kb_pack_bytes=os.path.getsize(path), kb_raw_bytes=len(raw), **({"kb_hidden": version} if hidden else {}))
    if not hidden:
        await _by_name(s, city, data)
    await s.commit()
    return {"changed": True, "version": version, "bytes": os.path.getsize(path)}


async def _by_name(s: AsyncSession, city: City, data: dict) -> None:
    """The same guide in its older form, for phones that download guides by the name in /knowledge-base/list."""
    try:
        made = await asyncio.to_thread(write_legacy, city.name, list(city.aliases or []), legacy_guide(city, data))
        await note(s, city, kb_legacy={"name": made["name"], "version": made["version"]})
    except Exception as exc:  # noqa: BLE001 - the v2 pack is still published
        logger.warning("legacy guide for %s not written: %s", city.name, exc)


async def offer(s: AsyncSession, city: City, on: bool) -> None:
    """Whether the guide in its older form is there to be downloaded by name."""
    if on:
        await _by_name(s, city, {**await pack_data(s, city), "version": written(city), "generated_at": datetime.now(timezone.utc).isoformat()})
        await s.commit()
        return
    try:
        await asyncio.to_thread(withdraw_legacy, city.name, list(city.aliases or []))
    except Exception as exc:  # noqa: BLE001
        logger.warning("legacy guide for %s not withdrawn: %s", city.name, exc)


# ------------------------------------------------------------------------------------- legacy guide JSON

def legacy_guide(city: City, data: dict) -> dict:
    out: dict = {}
    for sec in data["sections"]:
        if sec["body"].strip():
            out[sec["title"]] = sec["body"]
    cards = []
    for p in data["places"][:60]:
        c = p.get("card") or {}
        if not (c or p.get("summary")):
            continue
        entry = {"Name": p["name"], "Category": p["category"], "About": c.get("summary") or p.get("summary")}
        for k, label in (("tickets", "Tickets"), ("hours", "Timings"), ("time_needed", "Time needed"),
                         ("best_time", "Best time"), ("how_to_reach", "How to reach")):
            if c.get(k):
                entry[label] = c[k]
        for k, label in (("highlights", "Highlights"), ("tips", "Tips"), ("warnings", "Warnings")):
            if c.get(k):
                # The app joins list items with commas, so no full stops inside them.
                entry[label] = [str(x).strip().rstrip(".") for x in c[k] if str(x).strip()]
        cards.append(entry)
    if cards:
        out["Places to visit"] = cards
    near = sorted([x for x in data["services"] if x["category"] in ("hospital", "police")],
                  key=lambda x: km(city.lat, city.lng, x["lat"], x["lng"]))[:25]
    if near:
        out["Hospitals and police stations"] = [
            {"Name": x["name"], "Type": "Hospital" if x["category"] == "hospital" else "Police station",
             "Phone": x.get("phone"), "Distance from centre": f"{km(city.lat, city.lng, x['lat'], x['lng']):.1f} km"}
            for x in near]
    out["metadata"] = {"city": city.name, "generated_by": "saarthi_kb", "kb_version": data["version"],
                       "generated_keys": [k for k in out if k != "metadata"],
                       "attribution": data["attribution"], "updated_at": data["generated_at"]}
    return out


def _norm_legacy(name: str) -> str:
    """Same rule as routers/knowledge_base.normalize_city_name."""
    return re.sub(r"[^a-z0-9_]", "", (name or "").strip().lower().replace(" ", "_"))


def withdraw_legacy(name: str, aliases: list[str]) -> None:
    """The guide file stays, but nobody is offered it any more; the next one that is written is offered again."""
    from server.db import CityKnowledgeBase, SessionLocal
    with SessionLocal() as db:
        for row in db.query(CityKnowledgeBase).filter(CityKnowledgeBase.city_name_normalized.in_([_norm_legacy(n) for n in [name, *aliases] if n])):
            row.is_active = False
        db.commit()


def write_legacy(name: str, aliases: list[str], generated: dict) -> dict:
    """Merges the generated guide into the city's guide file and bumps its version (MySQL row + file)."""
    from server.db import CityKnowledgeBase, SessionLocal
    names = [_norm_legacy(n) for n in [name, *aliases] if n]
    with SessionLocal() as db:
        row = (db.query(CityKnowledgeBase).filter(CityKnowledgeBase.city_name_normalized.in_(names))
               .order_by(CityKnowledgeBase.is_active.desc()).first())
        norm_name = row.city_name_normalized if row else names[0]
        path = row.file_path if row else os.path.join(LEGACY_DIR, f"{norm_name}_kb.json")
        current: dict = {}
        if os.path.exists(path):
            try:
                with open(path, encoding="utf-8") as fh:
                    current = json.load(fh) or {}
            except (OSError, ValueError):
                current = {}
        old_generated = set(((current.get("metadata") or {}).get("generated_keys")) or [])
        merged = {k: v for k, v in current.items() if k not in old_generated and k != "metadata"}
        merged.update({k: v for k, v in generated.items() if k != "metadata"})
        merged["metadata"] = {**(current.get("metadata") or {}), **generated["metadata"]}
        os.makedirs(os.path.dirname(path) or ".", exist_ok=True)
        body = json.dumps(merged, ensure_ascii=False, indent=1)
        with open(path + ".tmp", "w", encoding="utf-8") as fh:
            fh.write(body)
        os.replace(path + ".tmp", path)
        now_ms = int(time.time() * 1000)
        meta = {"file_hash": hashlib.sha256(body.encode()).hexdigest(), "entries_count": len(merged) - 1,
                "generated_by": "saarthi_kb",
                # Other names of the city, so a phone that calls it "Bangalore" finds "Bengaluru".
                "aliases": sorted({n for n in [name, *aliases] if n})}
        if row is None:
            row = CityKnowledgeBase(city_name=name, city_name_normalized=norm_name, file_path=path,
                                    file_size_bytes=len(body.encode()), version=1,
                                    description=f"{name} travel guide (Saarthi knowledge base)",
                                    metadata_json=meta, created_at=now_ms, updated_at=now_ms,
                                    created_by="saarthi_kb", is_active=True)
            db.add(row)
        else:
            row.file_size_bytes = len(body.encode())
            row.version = (row.version or 1) + 1
            row.metadata_json = {**(row.metadata_json or {}), **meta}
            row.updated_at = now_ms
            row.is_active = True
        db.commit()
        return {"name": row.city_name, "file": path, "version": row.version}
