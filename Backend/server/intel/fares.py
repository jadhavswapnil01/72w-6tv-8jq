"""Fair price check for a ride: the official meter fare for the distance, what is fair around it and a verdict
on a quoted price. Autos follow the state's notified meter fares; taxis and bike taxis follow the notified or
typical per-km rates, marked as estimates where no fare is notified.

Sources (keep the dates current when a state revises its fares):
- Bengaluru autos: Rs 36 for the first 2 km, Rs 18 a km after, 1.5x from 10 pm to 5 am (from 1 Aug 2025).
- Tamil Nadu autos: Rs 50 for the first 1.8 km, Rs 25 a km after; ghat roads Rs 60 and Rs 30 a km;
  1.5x from 10 pm to 5 am (notified Oct 2026).
- Karnataka city taxis: Rs 100 for the first 4 km, Rs 24 a km after (uniform fare, cars under Rs 10 lakh).
"""
from __future__ import annotations

import math
from dataclasses import dataclass
from datetime import datetime
from typing import Optional

# Hill towns where the ghat-road auto fare applies and roads wind (a straight line understates the ride).
HILL_TOWNS = {"ooty", "udhagamandalam", "coonoor", "kotagiri", "kodaikanal", "yercaud", "valparai", "gudalur"}
MODES = ["auto", "taxi", "bike_taxi"]


@dataclass(frozen=True)
class Tariff:
    base: float          # rupees for the first `base_km`
    base_km: float
    per_km: float
    night: float = 1.5   # multiplier from 10 pm to 5 am
    notified: bool = True
    source: str = ""


AUTO = {
    "bengaluru": Tariff(36, 2.0, 18, 1.5, True, "Bengaluru meter fare, Aug 2025"),
    "tamil_nadu": Tariff(50, 1.8, 25, 1.5, True, "Tamil Nadu meter fare, Oct 2026"),
    "tamil_nadu_ghat": Tariff(60, 1.8, 30, 1.5, True, "Tamil Nadu ghat-road fare, Oct 2026"),
    "india": Tariff(40, 1.8, 20, 1.5, False, "Typical Indian auto fare"),
}
TAXI = {
    "karnataka": Tariff(100, 4.0, 24, 1.1, True, "Karnataka uniform taxi fare"),
    "tamil_nadu_ghat": Tariff(300, 5.0, 32, 1.1, False, "Typical hill taxi rate"),
    "india": Tariff(150, 4.0, 22, 1.1, False, "Typical city taxi rate"),
}
BIKE = Tariff(30, 2.0, 12, 1.0, False, "Typical bike taxi app fare")


def region(city: Optional[str], state: Optional[str]) -> tuple[str, bool]:
    """(state key, hill town) for picking a tariff."""
    c = (city or "").strip().lower()
    s = (state or "").strip().lower()
    hill = c in HILL_TOWNS
    if "karnataka" in s or c in ("bengaluru", "bangalore", "mysuru", "mysore"):
        return "karnataka", hill
    if "tamil" in s or hill:
        return "tamil_nadu", hill
    return "india", hill


def tariff(mode: str, city: Optional[str], state: Optional[str]) -> Tariff:
    st, hill = region(city, state)
    if mode == "bike_taxi":
        return BIKE
    if mode == "taxi":
        if st == "karnataka":
            return TAXI["karnataka"]
        return TAXI["tamil_nadu_ghat"] if hill else TAXI["india"]
    if st == "karnataka" and (city or "").lower() in ("bengaluru", "bangalore"):
        return AUTO["bengaluru"]
    if st == "tamil_nadu":
        return AUTO["tamil_nadu_ghat"] if hill else AUTO["tamil_nadu"]
    return AUTO["india"]


def is_night(at: datetime) -> bool:
    return at.hour >= 22 or at.hour < 5


def meter(t: Tariff, km: float, at: datetime) -> float:
    fare = t.base + max(0.0, km - t.base_km) * t.per_km
    return fare * (t.night if is_night(at) else 1.0)


def straight_km(a: tuple[float, float], b: tuple[float, float]) -> float:
    lat1, lng1, lat2, lng2 = map(math.radians, (a[0], a[1], b[0], b[1]))
    h = math.sin((lat2 - lat1) / 2) ** 2 + math.cos(lat1) * math.cos(lat2) * math.sin((lng2 - lng1) / 2) ** 2
    return 6371 * 2 * math.asin(math.sqrt(h))


def _round5(v: float) -> int:
    return int(5 * round(v / 5))


def check(mode: str, km: float, at: datetime, city: Optional[str], state: Optional[str],
          quoted: Optional[float] = None) -> dict:
    """The fair range and, with a quote, the verdict: fair, a_bit_high, too_high or low."""
    t = tariff(mode, city, state)
    m = meter(t, km, at)
    # Most autos and taxis here do not run the meter; a little over it is the going rate.
    low, high = _round5(m), _round5(m * (1.2 if t.notified else 1.3) + 10)
    out = {"mode": mode, "km": round(km, 1), "meter": _round5(m), "low": low, "high": high,
           "night": is_night(at) and t.night > 1, "basis": t.source, "notified": t.notified}
    if quoted:
        q = float(quoted)
        out["quoted"] = int(q)
        out["verdict"] = ("low" if q < low * 0.8 else "fair" if q <= high
                          else "a_bit_high" if q <= high * 1.4 else "too_high")
        out["over"] = max(0, int(q - high))
    return out
