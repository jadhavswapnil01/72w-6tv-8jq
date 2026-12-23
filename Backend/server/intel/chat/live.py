"""Live conditions for the chat: weather now and for the next hours (Google Weather API) and air quality (Google
Air Quality API, the Indian CPCB index when available). Both use the server key and are cached briefly."""
from __future__ import annotations

import logging
from typing import Optional

from ..common import cache
from ..common.http import client
from ..geo import google

logger = logging.getLogger(__name__)
WEATHER = "https://weather.googleapis.com/v1"
AIR = "https://airquality.googleapis.com/v1/currentConditions:lookup"

# Condition types to Material icon names (the app draws icons, never emojis).
ICONS = [
    ("THUNDER", "thunderstorm"), ("SNOW", "ac_unit"), ("HAIL", "ac_unit"), ("RAIN", "rainy"),
    ("SHOWER", "rainy"), ("DRIZZLE", "rainy"), ("FOG", "foggy"), ("HAZE", "foggy"), ("WIND", "air"),
    ("PARTLY", "partly_cloudy_day"), ("CLOUD", "cloud"), ("CLEAR", "clear_day"), ("SUNNY", "clear_day"),
]


def icon_of(kind: Optional[str], day: bool = True) -> str:
    k = (kind or "").upper()
    for word, icon in ICONS:
        if word in k:
            if icon == "clear_day" and not day:
                return "clear_night"
            return icon
    return "cloud"


def _deg(x: Optional[dict]) -> Optional[float]:
    return round(float(x["degrees"]), 1) if x and x.get("degrees") is not None else None


def _km(x: Optional[dict]) -> Optional[float]:
    """Visibility in km (the API answers in km for metric places, miles otherwise)."""
    if not x or x.get("distance") is None:
        return None
    d = float(x["distance"])
    return round(d * 1.609, 1) if str(x.get("unit", "")).upper().startswith("MILE") else round(d, 1)


async def _get(url: str, params: dict) -> Optional[dict]:
    try:
        r = await client().get(url, params=params, timeout=12)
        return r.json() if r.status_code == 200 else None
    except Exception as exc:  # noqa: BLE001
        logger.info("weather: %s", exc)
        return None


async def weather(lat: float, lng: float, hours: int = 12) -> Optional[dict]:
    key = google.server_key()
    if not key:
        return None

    async def fetch():
        loc = {"key": key, "location.latitude": f"{lat:.3f}", "location.longitude": f"{lng:.3f}"}
        now = await _get(f"{WEATHER}/currentConditions:lookup", loc)
        fc = await _get(f"{WEATHER}/forecast/hours:lookup", {**loc, "hours": hours, "pageSize": hours})
        if not now:
            return None
        cond = now.get("weatherCondition") or {}
        out = {
            "now": {"temp_c": _deg(now.get("temperature")), "feels_c": _deg(now.get("feelsLikeTemperature")),
                    "text": (cond.get("description") or {}).get("text"),
                    "icon": icon_of(cond.get("type"), now.get("isDaytime", True)),
                    "humidity": now.get("relativeHumidity"), "uv": now.get("uvIndex"),
                    "rain_pct": ((now.get("precipitation") or {}).get("probability") or {}).get("percent"),
                    "wind_kmh": ((now.get("wind") or {}).get("speed") or {}).get("value"),
                    "thunder_pct": now.get("thunderstormProbability"), "vis_km": _km(now.get("visibility")),
                    "kind": cond.get("type"), "day": now.get("isDaytime", True)},
            "hours": [],
        }
        for h in (fc or {}).get("forecastHours") or []:
            c = h.get("weatherCondition") or {}
            out["hours"].append({
                "hour": (h.get("displayDateTime") or {}).get("hours"), "temp_c": _deg(h.get("temperature")),
                "at": (h.get("interval") or {}).get("startTime"), "feels_c": _deg(h.get("feelsLikeTemperature")),
                "icon": icon_of(c.get("type"), h.get("isDaytime", True)),
                "text": (c.get("description") or {}).get("text"), "kind": c.get("type"),
                "rain_pct": ((h.get("precipitation") or {}).get("probability") or {}).get("percent"),
                "thunder_pct": h.get("thunderstormProbability"), "vis_km": _km(h.get("visibility")),
            })
        return out

    return await cache.cached(cache.key("chatwx2", round(lat, 2), round(lng, 2), hours), 20 * 60, fetch,
                              keep=lambda v: v is not None)


async def days(lat: float, lng: float) -> dict[str, dict]:
    """The next ten days there, by date ("2026-12-25"): how warm, how likely rain is by day, an icon. Empty when nobody answers."""
    key = google.server_key()
    if not key:
        return {}

    async def fetch():
        got = await _get(f"{WEATHER}/forecast/days:lookup", {"key": key, "location.latitude": f"{lat:.2f}", "location.longitude": f"{lng:.2f}",
                                                              "days": 10, "pageSize": 10})
        out = {}
        for d in (got or {}).get("forecastDays") or []:
            on, light = d.get("displayDate") or {}, d.get("daytimeForecast") or {}
            c = light.get("weatherCondition") or {}
            if on.get("year"):
                out[f"{on['year']}-{on['month']:02d}-{on['day']:02d}"] = {
                    "min_c": _deg(d.get("minTemperature")), "max_c": _deg(d.get("maxTemperature")), "icon": icon_of(c.get("type")),
                    "text": (c.get("description") or {}).get("text"),
                    "rain_pct": ((light.get("precipitation") or {}).get("probability") or {}).get("percent")}
        return out

    return await cache.cached(cache.key("chatwxdays", round(lat, 1), round(lng, 1)), 3 * 3600, fetch, keep=bool) or {}


async def air(lat: float, lng: float) -> Optional[dict]:
    key = google.server_key()
    if not key:
        return None

    async def fetch():
        try:
            r = await client().post(AIR, params={"key": key}, timeout=12, json={
                "location": {"latitude": round(lat, 3), "longitude": round(lng, 3)},
                "extraComputations": ["LOCAL_AQI", "HEALTH_RECOMMENDATIONS", "POLLUTANT_CONCENTRATION"],
                "languageCode": "en"})
            if r.status_code != 200:
                return None
            data = r.json()
        except Exception as exc:  # noqa: BLE001
            logger.info("air quality: %s", exc)
            return None
        idx = data.get("indexes") or []
        best = next((i for i in idx if str(i.get("code", "")).startswith("ind")), None) or (idx[0] if idx else None)
        if not best:
            return None
        recs = data.get("healthRecommendations") or {}
        # Concentrations: PM in micrograms per cubic metre, gases in parts per billion.
        pollutants = {p["code"]: (p.get("concentration") or {}).get("value")
                      for p in data.get("pollutants") or [] if p.get("code")}
        return {"aqi": best.get("aqi"), "index": best.get("displayName"), "code": best.get("code"),
                "category": best.get("category"), "dominant": best.get("dominantPollutant"),
                "pollutants": {k: v for k, v in pollutants.items() if v is not None},
                "advice": recs.get("generalPopulation"), "sensitive_advice": recs.get("lungDiseasePopulation"),
                "heart_advice": recs.get("heartDiseasePopulation")}

    return await cache.cached(cache.key("aqi2", round(lat, 2), round(lng, 2)), 30 * 60, fetch,
                              keep=lambda v: v is not None)
