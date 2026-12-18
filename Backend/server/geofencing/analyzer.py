# server/geofencing/analyzer.py
"""
Severity (0 safe to 1 critical) and radius (metres) for an incident text.

A rule table gives the first estimate at once and without a network; the LLM router (cheap model, a
week's cache for the same text) refines it with the Indian context. This replaced the two DistilBERT
regressors, which needed about 530 MB of memory for an estimate the rules and the router make better.
"""
from __future__ import annotations

import logging
import re
from typing import Tuple

from pydantic import BaseModel, Field

logger = logging.getLogger(__name__)

# (pattern, severity, radius): the first match wins, so the gravest come first.
_RULES: list[tuple[re.Pattern[str], float, int]] = [
    (re.compile(p, re.I), s, r)
    for p, s, r in [
        (r"\b(terror|blast|bomb|explosion|shoot(ing|out)|gunfire|riot|stampede)\b", 0.92, 1000),
        (r"\b(murder|killed|dead|death|casualt|collapse[ds]?|building fell)\b", 0.85, 300),
        (r"\b(fire|blaze|gas leak)\b", 0.82, 400),
        (r"\b(flood|flash flood|landslide|cyclone|earthquake|cloudburst)\b", 0.85, 2000),
        (r"\b(curfew|section 144|prohibitory order|bandh|shutdown)\b", 0.7, 3000),
        (r"\b(rape|kidnap|abduct|acid attack|molest|harass)", 0.75, 400),
        (r"\b(robbery|robbed|assault|stabb|attack(ed)?|mugg|chain snatch|snatch)", 0.65, 300),
        (r"\b(accident|crash|collision|overturn)", 0.6, 300),
        (r"\b(protest|agitation|dharna|clash|strike|rally)\b", 0.5, 800),
        (r"\b(heavy rain|red alert|orange alert|storm|thunderstorm|wild elephant|leopard|tiger|bison|gaur)\b",
         0.5, 1500),
        (r"\b(theft|stolen|pickpocket|scam|fraud|cheat|tout|overcharg)", 0.4, 200),
        (r"\b(festival|procession|visarjan|yatra|jatra|parade|fair|mela)\b", 0.25, 700),
        (r"\b(traffic|jam|road block|diversion|congestion|waterlog)", 0.35, 500),
        (r"\b(rain|fog|mist|drizzle)\b", 0.3, 1000),
        (r"\b(pothole|argument|quarrel|nuisance|stray dog)", 0.25, 100),
    ]
]
_DEFAULT = (0.4, 300)

_PROMPT = """You rate incidents for a travel-safety app in India.

Incident: "{text}"
Category: {category}
City: {city}
First estimate: severity {score:.2f} (0 safe, 1 critical), radius {radius} m.

Correct the estimate with the Indian context:
- Festivals and processions: severity low (0.2-0.3), radius large (500 m or more) for the crowds and traffic.
- Terror, blasts, collapses, murders, fires, accidents with casualties: severity above 0.8.
- Rain 0.3, heavy rain 0.5, floods and landslides 0.8-0.9.
- Potholes, minor theft, arguments: radius 50-150 m.
- Traffic jams and blocked roads: severity 0.3-0.4, radius 300-800 m.
- Robbery and assault: severity 0.6-0.7, radius 200-400 m.
- Old news, opinion or no real incident: severity 0.1, radius 100.

Return JSON: {{"severity": number, "radius_m": integer, "reason": "one short line a traveller understands"}}"""


class _Rated(BaseModel):
    severity: float = Field(ge=0.0, le=1.0)
    radius_m: int = Field(ge=50, le=10000)
    reason: str = ""


def estimate(text: str) -> Tuple[float, int]:
    """The rule table's estimate: no network, no model."""
    for pattern, score, radius in _RULES:
        if pattern.search(text or ""):
            return score, radius
    return _DEFAULT


class GeofenceAnalyzer:
    """Rates an incident: rules at once, the LLM router to refine."""

    async def analyze(self, text: str, category: str, city: str) -> Tuple[float, int, str]:
        score, radius = estimate(text)
        try:
            from server.intel.llm.run import run_json

            res = await run_json(
                "incident_score",
                _PROMPT.format(text=(text or "")[:1500], category=category or "report", city=city or "unknown",
                               score=score, radius=radius),
                _Rated,
                deadline_s=20,
            )
            r: _Rated = res.data
            return r.severity, r.radius_m, (r.reason.strip() or "Rated from the report")[:300]
        except Exception as e:  # no key, quota used, timeout: the rules stand
            logger.warning("incident rating fell back to rules: %s", e)
            return score, radius, "Estimated from the kind of incident"


# Global instance
geofence_analyzer = GeofenceAnalyzer()
