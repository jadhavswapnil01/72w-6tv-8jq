"""Trips shared within a group: who may see and copy them, and a trip kept in sync.

    docker exec -w /app dtid_backend python -m pytest test/test_group_trips.py -q
"""
import binascii
import json
import os
import uuid

import httpx
import pytest

from helpers import bearer, make_tourists, purge_tourists
from server.async_db import AsyncSessionLocal, mysql_async_engine
from server.crypto_utils import encrypt_json, generate_key, wrap_dek
from server.db import Tourist

BASE = os.getenv("TEST_BASE_URL", "http://localhost:8000")


def _stop(name: str, lat: float, lon: float) -> dict:
    return {"id": f"dest_{uuid.uuid4().hex[:8]}", "name": name, "latitude": lat, "longitude": lon,
            "date_range_start": "2027-01-10", "date_range_end": "2027-01-11", "city": "Jaipur"}


async def _people(trips: list[list[dict]]) -> list[str]:
    """Tourists with real encrypted profiles, each with the given trip."""
    ids = await make_tourists(len(trips))
    master = binascii.unhexlify(os.environ["MASTER_KEY"])
    async with AsyncSessionLocal() as db:
        for i, (tid, trip) in enumerate(zip(ids, trips)):
            dek = generate_key()
            row = await db.get(Tourist, tid)
            row.encrypted_profile = json.dumps(encrypt_json({"name": f"Person {i}", "itinerary": {"destinations": trip}}, dek))
            row.profile_dek_wrapped = json.dumps(wrap_dek(dek, master))
        await db.commit()
    await mysql_async_engine.dispose()
    return ids


@pytest.mark.asyncio
async def test_groupmates_copy_and_follow_trips_and_others_cannot():
    a_trip = [_stop("Amber Fort", 26.9855, 75.8513), _stop("Hawa Mahal", 26.9239, 75.8267)]
    a, b, c = await _people([a_trip, [_stop("Jal Mahal", 26.9535, 75.8462)], []])
    try:
        async with httpx.AsyncClient(base_url=BASE, timeout=30) as http:
            created = await http.post("/groups", json={"name": f"trip-test-{uuid.uuid4().hex[:6]}"}, headers=bearer(a))
            assert created.status_code == 201, created.text
            gid = created.json()["group_id"]
            token = (await http.post(f"/groups/{gid}/invites", headers=bearer(a))).json()["invite_token"]
            assert (await http.post("/groups/invites/accept", json={"invite_token": token}, headers=bearer(b))).status_code == 200

            # Someone outside the group sees nothing and copies nothing.
            assert (await http.get(f"/itinerary/group/{gid}", headers=bearer(c))).status_code == 403
            outsider = await http.post("/itinerary/copy", json={"group_id": gid, "from_tourist_id": a}, headers=bearer(c))
            assert outsider.status_code == 403

            seen = (await http.get(f"/itinerary/group/{gid}", headers=bearer(b))).json()
            by = {t["tourist_id"]: t for t in seen["trips"]}
            assert [s["name"] for s in by[a]["stops"]] == ["Amber Fort", "Hawa Mahal"]
            assert by[b]["is_me"] and seen["following"] is None
            assert "safety_score" not in by[a]["stops"][0]

            added = await http.post("/itinerary/copy", json={"group_id": gid, "from_tourist_id": a, "mode": "add"}, headers=bearer(b))
            assert added.status_code == 200, added.text
            assert added.json()["added"] == 2
            assert [d["name"] for d in added.json()["destinations"]] == ["Jal Mahal", "Amber Fort", "Hawa Mahal"]
            again = await http.post("/itinerary/copy", json={"group_id": gid, "from_tourist_id": a, "mode": "add"}, headers=bearer(b))
            assert again.json()["added"] == 0, "the same places are not added twice"

            synced = await http.post(
                "/itinerary/copy", json={"group_id": gid, "from_tourist_id": a, "keep_in_sync": True}, headers=bearer(b))
            assert [d["name"] for d in synced.json()["destinations"]] == ["Amber Fort", "Hawa Mahal"]
            assert synced.json()["following"]["tourist_id"] == a

            # A changes their trip: B's follows the next time it is read.
            changed = await http.put("/itinerary/bulk-update", json={"destinations": a_trip + [_stop("City Palace", 26.9258, 75.8237)]},
                                     headers=bearer(a))
            assert changed.status_code == 200, changed.text
            seen = (await http.get(f"/itinerary/group/{gid}", headers=bearer(b))).json()
            mine = next(t for t in seen["trips"] if t["is_me"])
            assert [s["name"] for s in mine["stops"]] == ["Amber Fort", "Hawa Mahal", "City Palace"]
            assert seen["following"]["tourist_id"] == a

            assert (await http.delete("/itinerary/follow", headers=bearer(b))).status_code == 200
            assert (await http.get(f"/itinerary/group/{gid}", headers=bearer(b))).json()["following"] is None
    finally:
        await purge_tourists([a, b, c])
