"""Which hospitals of a guide are hospitals (design section 14): somebody hurt at night must not be sent to a scan centre.

The map calls many things a hospital or a clinic. The name says what it really is (`kind`): laboratories, scan centres, blood
banks and vets are none, eye, dental and ayurveda houses are clinics. Then Google is asked whether it knows a hospital of that
name on that spot (`check`). Only its place ids are asked for and kept, never its names, hours or positions.
"""
from __future__ import annotations

import logging
import math
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import select
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import km
from ..common import cache
from ..common.http import client
from ..geo import google
from ..models import City, Place

logger = logging.getLogger(__name__)
CHECK_DAYS = 60
MOST = 25                     # hospitals of a town that are looked up, the nearest to its middle first
_BEASTS = re.compile(r"\b(?:veterinary|vet|animals?|pets?|pashu|cattle|dogs?|cows?|gau ?shala)\b", re.I)
_TESTS = re.compile(r"\b(?:scans?|ct|mri|x-? ?rays?|imaging|radiology|sonography|ultrasound|diagnost\w*|path(?:o|ology)?|laborator(?:y|ies)|labs?|"
                    r"blood (?:banks?|cent(?:re|er)s?)|medical stores?|medicals?$|medicals? (?:and|&) general|pharmacy|chemists?|opticals?|opticians?)\b", re.I)
_ONE_THING = re.compile(r"\b(?:dental|dentists?|dent|dant(?:alaya)?|orthodont\w*|eyes?|neth?ra(?:lay\w*)?|drishti|ophthal\w*|skin|hair|cosmetic|laser|slimming|"
                        r"ayur\w*|homo?eo\w*|homoe?opath\w*|unani|siddha|naturopath\w*|nature cure|physio\w*|acupuncture|ivf|fertility|"
                        r"de-? ?addiction|rehab\w*|psychiatr\w*|mental|piles|hearing|speech)\b", re.I)
_HOUSE = re.compile(r"\b(?:hospitals?|nursing home|medical college|aspatal|rugnalaya|chikitsalaya|infirmary|trauma)\b", re.I)
_OTHER_CARE = {"laboratory", "blood_bank", "blood_donation", "sample_collection", "optometrist", "pharmacy", "veterinary"}
_ONE_CARE = {"dentist", "physiotherapist", "alternative", "psychotherapist", "audiologist", "podiatrist"}
_ONE_SPECIALITY = re.compile(r"^(?:ophthalmology|dent\w+|orthodontics|ayurveda|homeopathy|dermatology|physiotherapy|fertility|psychiatry|optometry)$", re.I)


def kind(name: str, tags: Optional[dict] = None, said: str = "hospital") -> Optional[str]:
    """What it is for a traveller: "hospital", "clinic", or None for neither. [said]: what the map takes it for."""
    t, n = tags or {}, name or ""
    care = str(t.get("healthcare") or "")
    if _BEASTS.search(n) or care in _OTHER_CARE:
        return None
    house = _HOUSE.search(n)
    if _TESTS.search(n) and not house:
        return "clinic" if re.search(r"\bclinics?\b", n, re.I) else None
    if re.search(r"\bblood (?:bank|cent)", n, re.I):
        return None                                        # the blood bank of a hospital has a door of its own
    speciality = [x.strip() for x in re.split(r"[;,]", str(t.get("healthcare:speciality") or "")) if x.strip()]
    if _ONE_THING.search(n) or care in _ONE_CARE or (speciality and all(_ONE_SPECIALITY.match(x) for x in speciality)):
        return "clinic"
    return said if said in ("hospital", "clinic") else "clinic"


async def _ids(words: str, box: tuple[float, float, float, float], most: int) -> Optional[list[str]]:
    """Google's ids of the hospitals in [box] (south, west, north, east) these words find; None without an answer."""
    s, w, n, e = box
    try:
        resp = await client().post("https://places.googleapis.com/v1/places:searchText", timeout=15, json={
            "textQuery": words, "pageSize": most, "includedType": "hospital", "strictTypeFiltering": True,
            "locationRestriction": {"rectangle": {"low": {"latitude": s, "longitude": w}, "high": {"latitude": n, "longitude": e}}}},
            headers={"X-Goog-Api-Key": google.server_key(), "X-Goog-FieldMask": "places.id"})
        if resp.status_code == 200:
            return [p["id"] for p in resp.json().get("places") or [] if p.get("id")]
        logger.info("hospital check -> %s", resp.status_code)
    except Exception as exc:  # noqa: BLE001
        logger.info("hospital check failed: %s", type(exc).__name__)
    return None


async def check(s: AsyncSession, city: City) -> dict:
    """The hospitals nearest to the middle of the town, each looked up once in two months. `checked`: Google knows a hospital of
    this name here. `urgent`: it is among those it names for emergencies."""
    if not google.server_key():
        return {"skipped": "no key"}
    rows = [p for p in (await s.execute(select(Place).where(Place.city_id == city.id, Place.status == "active", Place.category == "hospital",
                                                            Place.lat.isnot(None)))).scalars() if p.name.strip().lower() != "hospital"]
    rows = sorted(rows, key=lambda p: km(city.lat, city.lng, p.lat, p.lng))[:MOST]
    old = (datetime.now(timezone.utc) - timedelta(days=CHECK_DAYS)).isoformat()
    rows = [p for p in rows if ((p.details or {}).get("checked_at") or "") < old]
    if not rows:
        return {"kept": True}
    box = tuple(city.bbox) if city.bbox else (city.lat - 0.15, city.lng - 0.15, city.lat + 0.15, city.lng + 0.15)

    async def urgent():
        return await _ids(f"24 hour emergency hospital casualty in {city.name}", box, 20)
    known = set(await cache.cached(cache.key("gurgent", city.id), 14 * 86400, urgent, keep=lambda v: bool(v)) or [])
    stats = {"hospitals": len(rows), "checked": 0, "unknown": 0}
    for p in rows:
        up = 0.0036                                        # 400 metres around where the map has it
        side = up / max(0.2, math.cos(math.radians(p.lat)))
        found = await _ids(p.name, (p.lat - up, p.lng - side, p.lat + up, p.lng + side), 1)
        if found is None:
            break                                          # no answer now: the rest at the next look
        p.google_place_id = found[0] if found else p.google_place_id
        p.details = {**(p.details or {}), "checked": bool(found), "urgent": bool(found) and found[0] in known,
                     "checked_at": datetime.now(timezone.utc).isoformat()}
        stats["checked" if found else "unknown"] += 1
    await s.commit()
    return stats
