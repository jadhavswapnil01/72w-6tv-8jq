"""Walks through a town (design section 14, level 3): three to eight sights close to each other, in the order that makes the
shortest way. Found in what the guide knows, without a model or the internet, and shipped in it, so that a walk tells its
stories by itself where there is no signal. The words of a stop are those of its place in the same guide.
"""
from __future__ import annotations

from itertools import combinations
from typing import Optional

from ..cities import km
from ..models import Place

KINDS = {"museum", "heritage", "religious", "sight", "viewpoint", "nature", "park", "zoo", "monument", "garden", "market"}
LEAST, MOST = 3, 8
LEG_M = 900            # to the next stop, as the crow flies
WHOLE_M = 3500
SAME_SPOT_M = 30       # two sights here would both begin to talk at once
AROUND = 1.3           # streets are longer than the crow's way
WORDS = 45             # less than this about a sight is no story


def _told(p: Place) -> int:
    """How much there is to tell about a sight, 0 for too little."""
    d = p.details or {}
    n = len((d.get("card") or {}).get("summary") or p.summary or "")
    stops = (d.get("tour") or {}).get("stops") or []
    return n + sum(len(x.get("story") or "") for x in stops) if n >= WORDS else 0


def _worth(p: Place) -> float:
    d = p.details or {}
    return float(p.popularity or 0) + (0.3 if d.get("tour") else 0.1 if d.get("card") else 0)


def shortest(points: list[tuple[float, float]]) -> tuple[list[int], float]:
    """The order of [points] that makes the shortest way from one end to the other, and its metres. Exact; at most 8 or so."""
    n = len(points)
    if n < 2:
        return list(range(n)), 0.0
    d = [[km(*a, *b) * 1000 for b in points] for a in points]
    best = {(1 << i, i): (0.0, -1) for i in range(n)}
    for size in range(2, n + 1):
        for some in combinations(range(n), size):
            mask = sum(1 << i for i in some)
            for j in some:
                rest = mask ^ (1 << j)
                best[mask, j] = min((best[rest, k][0] + d[k][j], k) for k in some if k != j)
    mask = (1 << n) - 1
    metres, last = min((best[mask, j][0], j) for j in range(n))
    order = []
    while last >= 0:
        order.append(last)
        mask, last = mask ^ (1 << last), best[mask, last][1]
    return order, metres


def _from(seed: Place, others: list[Place]) -> Optional[list[Place]]:
    """The walk around [seed]: what is worth most for the way it costs joins first."""
    walk = [seed]
    while len(walk) < MOST:
        near = []
        for p in others:
            gaps = [km(p.lat, p.lng, w.lat, w.lng) * 1000 for w in walk]
            if p not in walk and SAME_SPOT_M < min(gaps) <= LEG_M:
                near.append((_worth(p) - min(gaps) / LEG_M * 0.5, -p.id, p))
        for _, _, p in sorted(near, key=lambda x: x[:2], reverse=True):
            order, metres = shortest([(w.lat, w.lng) for w in [*walk, p]])
            if metres <= WHOLE_M:
                walk.append(p)
                break
        else:
            break
    if len(walk) < LEAST:
        return None
    order, _ = shortest([(w.lat, w.lng) for w in walk])
    return [walk[i] for i in order]


def find(places: list[Place], most: int = 3) -> list[dict]:
    """The walks of a town, the best first; no sight is in two of them."""
    free = sorted((p for p in places if p.category in KINDS and p.lat is not None and _told(p)), key=lambda p: (-_worth(p), p.id))
    out: list[dict] = []
    for seed in list(free):
        if len(out) >= most:
            break
        if seed not in free or not (walk := _from(seed, free)):
            continue
        free = [p for p in free if p not in walk]
        legs = [km(a.lat, a.lng, b.lat, b.lng) * 1000 * AROUND for a, b in zip(walk, walk[1:])]
        out.append({"id": seed.id, "title": f"Around {seed.name}", "places": [p.id for p in walk], "metres": round(sum(legs) / 50) * 50})
    return out
