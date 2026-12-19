"""The way along the roads between the places of a trip, for the map to draw and for travel times."""
from __future__ import annotations

import asyncio
from typing import Literal, Optional

from pydantic import BaseModel, Field

from ..cities import km


class RoadLeg(BaseModel):
    a: tuple[float, float]                      # lat, lng
    b: tuple[float, float]
    mode: Optional[Literal["DRIVE", "WALK"]] = None


class RoadsIn(BaseModel):
    legs: list[RoadLeg] = Field(max_length=30)


async def legs(items: list[RoadLeg]) -> list[dict]:
    """For each leg the line to draw (lat, lng points), the distance and the time, by the mode asked or the one that
    fits (walking when close, driving otherwise). A leg too far to drive (flights across the country) comes back
    without a line, so the phone draws it as a straight arc."""
    from ..geo import google
    gate = asyncio.Semaphore(6)

    async def one(i: int, leg: RoadLeg) -> dict:
        crow = km(leg.a[0], leg.a[1], leg.b[0], leg.b[1])
        mode = leg.mode or ("WALK" if crow <= 1.2 else "DRIVE")
        if crow < 0.03 or crow > 900:
            return {"i": i, "mode": mode, "crow_km": round(crow, 2)}
        async with gate:
            found = await google.routes(leg.a, leg.b, mode, alternatives=False)
        if not found:
            return {"i": i, "mode": mode, "crow_km": round(crow, 2)}
        r = found[0]
        line = r["line"]
        step = max(1, len(line) // 300)
        pts = line[::step] + ([line[-1]] if (len(line) - 1) % step else [])
        return {"i": i, "mode": mode, "line": [[round(x, 5), round(y, 5)] for x, y in pts],
                "metres": int(r["metres"]), "seconds": int(r["seconds"]), "crow_km": round(crow, 2)}

    return list(await asyncio.gather(*(one(i, leg) for i, leg in enumerate(items))))
