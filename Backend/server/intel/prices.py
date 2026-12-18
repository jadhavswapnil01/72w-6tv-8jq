"""Is this price fair? For a photo of a menu, a price board, a ticket counter or a shop rate list.

The chat model reads the photo and passes the items and prices; this module gives each item the usual range in
that city for that kind of place (a small model's estimate, cached a month per city, venue and item), a verdict,
and the rules that protect a buyer in India. For entry tickets the place card's official rate is the reference.

Rules used in tips (official):
- Packaged goods in shops cannot be sold above the printed MRP (Legal Metrology (Packaged Commodities) Rules, 2011).
- A service charge on a restaurant bill is voluntary and cannot be added by default (CCPA guidelines, 4 July 2022).
- Restaurant food carries 5 percent GST; a bill may not add GST on top of a price that already includes it.
"""
from __future__ import annotations

import re
from typing import Optional

from pydantic import BaseModel, Field

from .llm import LLMError
from .llm.run import run_json

KINDS = ("menu", "tickets", "shop", "rates")
VERDICT = {"fair": "fair", "a_bit_high": "a bit high", "too_high": "high", "low": "lower than usual"}


class Norm(BaseModel):
    name: str
    low: float = Field(ge=0)
    high: float = Field(ge=0)
    unit: str = ""
    confidence: float = Field(0.6, ge=0, le=1)


class Norms(BaseModel):
    items: list[Norm] = Field(default_factory=list)
    venue: str = ""            # what kind of place this looks like ("roadside stall", "restaurant at a viewpoint")


SYSTEM = ("You know what things cost in Indian cities in 2026. For each item give the usual price range a local "
          "would pay at that kind of place in that city: low is a fair everyday price, high is the most a fair seller "
          "asks there (tourist spots and hill towns cost more; say so in the range, do not refuse). Prices in rupees "
          "for the unit on the list (plate, cup, bottle, kg, person, hour). confidence below 0.5 when the item or "
          "portion is unclear. Return JSON only.")


def _key(name: str) -> str:
    return re.sub(r"[^a-z0-9 ]", "", (name or "").lower()).strip()[:60]


async def norms(city: str, state: Optional[str], kind: str, venue: Optional[str], names: list[str]) -> Norms:
    names = sorted({_key(n) for n in names if _key(n)})[:14]
    prompt = (f"City: {city or 'India'}{', ' + state if state else ''}\nKind of list: {kind}\n"
              f"Place: {venue or 'not said'}\nItems: " + "; ".join(names))
    try:
        res = await run_json("price_norms", prompt, Norms, system=SYSTEM, priority="interactive", deadline_s=25)
        return res.data
    except LLMError:
        return Norms()


def verdict(price: float, low: float, high: float) -> str:
    if price <= high * 1.1:
        return "low" if low and price < low * 0.6 else "fair"
    return "a_bit_high" if price <= high * 1.4 else "too_high"


def judge(items: list[dict], n: Norms) -> list[dict]:
    """items: [{name, price}] as read from the photo. Each comes back with its range and verdict when known."""
    by = {_key(x.name): x for x in n.items}
    out = []
    for it in items[:14]:
        name, price = str(it.get("name") or "").strip()[:60], it.get("price")
        try:
            price = float(price)
        except (TypeError, ValueError):
            continue
        if not name or price <= 0:
            continue
        ref = by.get(_key(name))
        if ref is None:   # the model may have tidied the name: match on the first shared word
            words = set(_key(name).split())
            ref = next((x for k, x in by.items() if words & set(k.split())), None)
        row: dict = {"name": name, "price": round(price)}
        if ref and ref.high > 0 and ref.confidence >= 0.4:
            row.update(low=round(ref.low), high=round(ref.high), verdict=verdict(price, ref.low, ref.high))
            if ref.unit:
                row["unit"] = ref.unit[:16]
        out.append(row)
    return out


def summary(rows: list[dict]) -> dict:
    judged = [r for r in rows if r.get("verdict")]
    high = [r for r in judged if r["verdict"] in ("a_bit_high", "too_high")]
    worst = max(high, key=lambda r: r["price"] / max(r["high"], 1), default=None)
    over = round(sum(r["price"] - r["high"] for r in high))
    overall = ("too_high" if any(r["verdict"] == "too_high" for r in high) and len(high) * 3 >= len(judged)
               else "a_bit_high" if high else "fair" if judged else None)
    return {"overall": overall, "high": len(high), "judged": len(judged), "over": over or None,
            "worst": worst["name"] if worst else None}


def tips(kind: str, rows: list[dict], s: dict) -> list[dict]:
    out: list[dict] = []
    names = " ".join(r["name"].lower() for r in rows)
    if kind == "shop" or re.search(r"\b(water|bottle|cola|pepsi|coke|sprite|juice|chips|biscuit|soda)\b", names):
        out.append({"icon": "sell", "text": "Packaged items: never more than the printed MRP in a shop"})
    if kind == "menu":
        out.append({"icon": "receipt_long", "text": "Service charge is optional: ask to remove it"})
    if s.get("overall") in ("a_bit_high", "too_high"):
        out.append({"icon": "handshake", "text": "Ask the price before ordering, or try a place a street away"})
    if kind == "tickets":
        out.append({"icon": "confirmation_number", "text": "Buy at the official counter or site, never from touts"})
    return out[:3]
