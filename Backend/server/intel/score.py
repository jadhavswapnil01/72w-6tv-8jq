"""Safety score v2: the zones at a point with their level hour by hour, the weather now and for the next hours, and a
six-hour outlook ("drops to 58 after 9 pm: Avoid zone").

The health part (air, altitude, the person's profile) stays in utils/safety_calculator.py; this module adds what is
about the place and the time. Lines are short and plain so the app can sort them into tiles: zone lines name a
zone, weather lines start with what it is ("Feels like", "Thunderstorm", "Heavy rain", "Fog"), and the outlook line
starts with "Drops to".
"""
from __future__ import annotations

import logging
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from . import db
from .signals.taxonomy import CATEGORIES
from .signals.zones import IST, RANK, TOLD, level_now, zones_at

logger = logging.getLogger(__name__)

NEAR_M = 400                      # zones this close count, less the further they are
HOURS = 6
LEVEL_SEVERITY = {"caution": 0.3, "avoid": 0.6, "danger": 0.85}
LEVEL_WORD = {"caution": "Caution", "avoid": "Avoid", "danger": "Danger"}


def combine(health: int, severity: float, weather_points: float = 0.0) -> int:
    """100 - 40% of the health deficit - 60% of the zone severity, less what the weather takes."""
    sev = severity * 100 if severity <= 1 else severity
    return int(max(0, min(100, round(100 - 0.4 * (100 - health) - 0.6 * sev - weather_points))))


def band(score: int) -> int:
    return 4 if score >= 95 else 3 if score >= 85 else 2 if score >= 70 else 1 if score >= 50 else 0


def clock(t: datetime) -> str:
    h = t.astimezone(IST).hour
    return f"{h % 12 or 12} {'am' if h < 12 else 'pm'}"


def _short(text: Optional[str], n: int = 42) -> str:
    t = re.sub(r"\s+", " ", text or "").strip()
    return t if len(t) <= n else t[: n - 1].rstrip() + "…"


def _first_sentence(text: Optional[str], n: int = 110) -> Optional[str]:
    if not text:
        return None
    s = re.split(r"(?<=[.!?])\s", text.strip(), maxsplit=1)[0]
    return _short(s, n)


# ---------------------------------------------------------------- zones

class Near:
    """A zone close to the point: what it is, how far, and its level at any moment."""

    def __init__(self, z, dist: float):
        self.z, self.dist = z, dist
        self.inside = dist <= 0.5
        cat = CATEGORIES.get(z.category)
        self.label = cat.label if cat else (z.category or "Reported")
        self.icon = cat.icon if cat else "warning"

    def level(self, at: datetime) -> Optional[str]:
        return level_now(self.z, at)

    def severity(self, at: datetime) -> float:
        lvl = self.level(at)
        base = LEVEL_SEVERITY.get(lvl or "", 0.0)
        if self.z.kind == "checking":
            base *= 0.6                  # not confirmed yet
        if not self.inside:
            base *= 0.5 * max(0.0, 1 - self.dist / NEAR_M)
        return base

    def title(self) -> str:
        return _short(self.z.title or self.label)

    def line(self, at: datetime) -> Optional[str]:
        lvl = self.level(at)
        if not lvl:
            return None
        word = LEVEL_WORD[lvl]
        if self.z.kind == "town":
            return f"In the whole town: {self.title()}"
        if self.inside:
            return f"Inside a {word} zone: {self.title()}"
        return f"{word} zone {max(10, round(self.dist / 10) * 10)} m away: {self.title()}"

    def json(self, at: datetime) -> dict:
        return {"id": self.z.id, "title": self.title(), "category": self.label, "icon": self.icon,
                "level": self.level(at), "distance_m": round(self.dist), "inside": self.inside,
                "advice": _first_sentence(self.z.advice)}


async def nearby(lat: float, lng: float, now: datetime) -> list[Near]:
    if not db.FEATURES.get("postgis"):
        return []
    try:
        async with db.session() as s:
            found = await zones_at(s, lat, lng, now, NEAR_M)
        return [Near(z, d) for z, _lvl, d in found if z.kind not in TOLD]
    except Exception:  # noqa: BLE001 - the score must not fail because the zone store is down
        logger.exception("score: zones lookup failed")
        return []


def worst(near: list[Near], at: datetime) -> tuple[float, Optional[Near]]:
    best, which = 0.0, None
    for n in near:
        s = n.severity(at)
        if s > best:
            best, which = s, n
    return best, which


# ---------------------------------------------------------------- weather

def weather_effect(h: Optional[dict]) -> tuple[float, Optional[str], Optional[str]]:
    """(points off the score, a line, one word) for one hour of weather; the worst thing only, never a sum."""
    if not h:
        return 0.0, None, None
    feels = h.get("feels_c") if h.get("feels_c") is not None else h.get("temp_c")
    thunder = h.get("thunder_pct") or 0
    rain = h.get("rain_pct") or 0
    kind = str(h.get("kind") or "").upper()
    vis = h.get("vis_km")
    options: list[tuple[float, str, str]] = []
    if thunder >= 50 or ("THUNDER" in kind and rain >= 40):
        options.append((6, f"Thunderstorm likely ({max(thunder, rain)}%): stay indoors, away from trees", "storm"))
    if feels is not None and feels >= 41:
        options.append((8, f"Feels like {feels:.0f}°C: dangerous heat, rest in shade", "heat"))
    elif feels is not None and feels >= 36:
        options.append((4, f"Feels like {feels:.0f}°C: very hot, carry water", "heat"))
    elif feels is not None and feels <= 5:
        options.append((4, f"Feels like {feels:.0f}°C: very cold, wear layers", "cold"))
    if rain >= 70 and ("HEAVY" in kind or "RAIN" in kind or "SHOWER" in kind):
        options.append((3, f"Heavy rain likely ({rain}%): roads may flood", "rain"))
    if vis is not None and vis < 1:
        options.append((3, f"Fog: visibility about {max(50, round(vis * 1000, -1)):.0f} m", "fog"))
    if not options:
        return 0.0, None, None
    return max(options, key=lambda o: o[0])


def _hour_at(hours: list[dict], t: datetime, i: int) -> Optional[dict]:
    for h in hours:
        try:
            if h.get("at") and datetime.fromisoformat(str(h["at"]).replace("Z", "+00:00")) == t:
                return h
        except ValueError:
            continue
    return hours[i] if 0 <= i < len(hours) else None


# ---------------------------------------------------------------- the score

async def assess(lat: float, lng: float, health: int, weather: dict, legacy_severity: float = 0.0,
                 now: Optional[datetime] = None) -> dict:
    """Everything the place and the time add to a health score: zones, weather, the score, the next six hours."""
    now = now or datetime.now(timezone.utc)
    near = await nearby(lat, lng, now)
    sev_now, worst_now = worst(near, now)
    severity = max(sev_now, legacy_severity)
    wx_now = {"feels_c": weather.get("feels_c"), "temp_c": round(weather["temperature"] - 273.15, 1)
              if weather.get("temperature") else None, "thunder_pct": weather.get("thunder_pct"),
              "rain_pct": weather.get("rain_pct"), "kind": weather.get("kind"),
              "vis_km": (weather.get("visibility") or 10000) / 1000 if weather.get("source") else None}
    wx_points, wx_line, _ = weather_effect(wx_now)
    score = combine(health, severity, wx_points)

    # Next hours: zone levels follow their schedules; legacy circles and health stay as they are now.
    start = now.replace(minute=0, second=0, microsecond=0)
    hours = weather.get("hours") or []
    outlook, drop = [], None
    for i in range(1, HOURS + 1):
        t = start + timedelta(hours=i)
        sev_t, zone_t = worst(near, t)
        pts, _line, word = weather_effect(_hour_at(hours, t, i))
        s = combine(health, max(sev_t, legacy_severity), pts)
        entry = {"at": t.isoformat(), "label": clock(t), "score": s}
        if zone_t and RANK.get(zone_t.level(t), 0) and sev_t >= legacy_severity:
            entry["zone"] = {"level": zone_t.level(t), "title": zone_t.title()}
        if word:
            entry["weather"] = word
        outlook.append(entry)
        if drop is None and (score - s >= 10 or (score >= 50 > s)):
            if entry.get("zone") and sev_t > sev_now:
                why = f"{LEVEL_WORD[entry['zone']['level']]} zone ({_short(zone_t.z.title or zone_t.label, 26)})"
            elif word:
                why = {"storm": "thunderstorm likely", "heat": "heat", "cold": "cold", "rain": "heavy rain",
                       "fog": "fog"}[word]
            else:
                why = None
            drop = {"at": t.isoformat(), "label": clock(t), "score": s, "why": why}

    zone_lines = [ln for n in sorted(near, key=lambda n: -n.severity(now)) if (ln := n.line(now))][:3]
    advice = []
    if worst_now and worst_now.z.advice:
        advice.append(_first_sentence(worst_now.z.advice))
    if drop and drop["why"] and "zone" in drop["why"]:
        advice.append(f"Plan to leave this area before {drop['label']}")
    later = None
    if drop:
        later = f"Drops to {drop['score']} after {drop['label']}" + (f": {drop['why']}" if drop["why"] else "")
    return {
        "score": score, "severity": severity, "zone_severity": sev_now,
        "zone_lines": zone_lines, "zones": [n.json(now) for n in near if n.level(now)][:5],
        "watch_later": [n.json(start + timedelta(hours=HOURS)) for n in near
                        if not n.level(now) and any(n.level(start + timedelta(hours=k)) for k in range(1, HOURS + 1))][:3],
        "weather_points": wx_points, "weather_lines": [wx_line] if wx_line else [],
        "outlook": outlook, "drop": drop, "later": later, "advice": [a for a in advice if a],
    }
