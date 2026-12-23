"""What a report is worth on the map: a crime that happened once and is over is information, never an area to avoid."""
from datetime import datetime, timedelta, timezone

import pytest

from server.intel.models import Event
from server.intel.signals import worth, zones
from server.intel.signals.taxonomy import CATEGORIES

NOW = datetime(2026, 12, 23, 14, 0, tzinfo=timezone.utc)


def _event(category: str, hours_ago: float, summary: str, severity: float = 0.7, **more) -> Event:
    start = NOW - timedelta(hours=hours_ago)
    return Event(category=category, summary=summary, severity=severity, confidence=0.8, tourist_relevance=0.6,
                 time_start=start, time_end=start + timedelta(hours=2), half_life_h=CATEGORIES[category].half_life_h,
                 recurrence=more.pop("recurrence", {}), sources=[], status="confirmed", **more)


@pytest.mark.parametrize("ev, others, by_authority, outcome", [
    (_event("violent_crime", 48, "A man was stabbed near the bus stand"), 0, False, "past"),
    (_event("violent_crime", 2, "A man was stabbed near the bus stand"), 0, False, "zone"),
    (_event("street_crime", 1, "A visitor's phone was snatched at the market"), 0, False, "past"),
    (_event("street_crime", 24 * 9, "A visitor's phone was snatched at the market"), 0, False, "nothing"),
    (_event("street_crime", 48, "A phone was snatched at the market"), 2, False, "zone"),
    (_event("street_crime", 48, "Police warn of a spate of chain snatchings on the lake road"), 0, False, "zone"),
    (_event("violent_crime", 48, "Two groups clashed"), 0, True, "zone"),
    (_event("road_hazard", 30, "Two hurt as a bus and a truck collide on the highway"), 0, False, "nothing"),
    (_event("road_hazard", 30, "Potholes cause frequent accidents on the ring road"), 0, False, "zone"),
    (_event("flood", 30, "Water stands on the underpass"), 0, False, "zone"),
])
def test_only_what_goes_on_or_comes_back_is_a_zone(ev, others, by_authority, outcome):
    assert worth.judge(ev, NOW, by_authority, others).outcome == outcome


def test_right_after_violence_the_zone_ends_by_itself():
    ev = _event("violent_crime", 2, "A man was stabbed near the bus stand")
    stop = worth.judge(ev, NOW).until
    steps, _, until = zones.schedule(ev, CATEGORIES["violent_crime"], NOW, False, may_be_danger=False, stop=stop)
    assert until == stop == ev.time_start + worth.FRESH
    ahead = [x for x in steps if datetime.fromisoformat(x["to"]) > NOW]
    assert ahead and all(x["level"] != "danger" for x in ahead)
    assert datetime.fromisoformat(ahead[-1]["to"]) <= stop + zones.STEP
