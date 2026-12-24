"""The way along the roads between the places of a trip, for the map to draw and for travel times."""
from __future__ import annotations

import asyncio
from typing import Literal, Optional

from pydantic import BaseModel, Field

from ..cities import km


class RoadLeg(BaseModel):
    a: tuple[float, float]                      # lat, lng
    b: tuple[float, float]
    mode: Optional[Literal["DRIVE", "WALK", "RAIL", "METRO"]] = None
    leaves: Optional[str] = Field(None, max_length=32)      # when a train does, as on the ticket


class RoadsIn(BaseModel):
    legs: list[RoadLeg] = Field(max_length=30)


MOST_POINTS = 600


def thin(line: list[tuple[float, float]], most: int = MOST_POINTS) -> list[list[float]]:
    """The same way with fewer points: straight parts lose theirs, bends keep them."""
    from shapely.geometry import LineString

    from ..geo.shapes import simplify_m
    by = 4.0
    pts = [(lng, lat) for lat, lng in line]
    while len(line) > 2:
        pts = list(simplify_m(LineString([(lng, lat) for lat, lng in line]), by).coords)
        if len(pts) <= most:
            break
        by *= 1.7
    return [[round(lat, 5), round(lng, 5)] for lng, lat in pts]


async def legs(items: list[RoadLeg]) -> list[dict]:
    """For each leg the line to draw (lat, lng points), the distance and the time, by the mode asked or the one that
    fits (walking when close, driving otherwise), trains along their railway. A leg too far to drive, or one nothing is
    known of, comes back without a line, so the phone draws a curve."""
    from ..geo import google
    gate = asyncio.Semaphore(6)

    async def one(i: int, leg: RoadLeg) -> dict:
        crow = km(leg.a[0], leg.a[1], leg.b[0], leg.b[1])
        mode = leg.mode or ("WALK" if crow <= 1.2 else "DRIVE")
        rail = mode in ("RAIL", "METRO")
        if crow < 0.03 or crow > (3500 if rail else 900):
            return {"i": i, "mode": mode, "crow_km": round(crow, 2)}
        if rail:
            async with gate:
                on = await google.rail_line(leg.a, leg.b, leg.leaves, metro=mode == "METRO")
            return {"i": i, "mode": mode, "crow_km": round(crow, 2)} | ({"line": thin(on["line"]), "metres": int(on["metres"]) or None} if on else {})
        async with gate:
            found = await google.routes(leg.a, leg.b, mode, alternatives=False)
        if not found:
            return {"i": i, "mode": mode, "crow_km": round(crow, 2)}
        r = found[0]
        return {"i": i, "mode": mode, "line": thin(r["line"]),
                "metres": int(r["metres"]), "seconds": int(r["seconds"]), "crow_km": round(crow, 2)}

    return list(await asyncio.gather(*(one(i, leg) for i, leg in enumerate(items))))
