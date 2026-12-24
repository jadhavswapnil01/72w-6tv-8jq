"""What a report is worth: an area to mind, something that is over, something good to know anywhere, or nothing."""
import json
from datetime import datetime, timedelta, timezone
from pathlib import Path

import pytest

from server.intel import alerts
from server.intel.llm.run import wire_schema
from server.intel.models import Event, Signal, Zone
from server.intel.signals import events, extract, reading, whom, worth, zones
from server.intel.signals.taxonomy import CATEGORIES

NOW = datetime(2026, 12, 23, 14, 0, tzinfo=timezone.utc)
STORIES = [x for x in json.loads((Path(__file__).parent / "worth_stories.json").read_text(encoding="utf-8")) if not x.get("unseen")]


def _event(category: str, hours_ago: float, summary: str, severity: float = 0.7, **more) -> Event:
    start = NOW - timedelta(hours=hours_ago)
    return Event(category=category, summary=summary, title=summary, severity=severity, confidence=0.8, tourist_relevance=0.6,
                 time_start=start, time_end=start + timedelta(hours=2), half_life_h=CATEGORIES[category].half_life_h,
                 recurrence=more.pop("recurrence", {}), sources=more.pop("sources", []), evidence=[], status="confirmed", **more)


@pytest.mark.parametrize("story", STORIES, ids=lambda x: x["id"])
def test_only_what_goes_on_or_comes_back_at_a_place_is_a_zone(story):
    ev = _event(story["category"], story["ago"], story["told"])
    assert worth.judge(ev, NOW, others=story.get("others", 0)).outcome in story["right"]


def test_an_authority_has_the_last_word():
    assert worth.judge(_event("violent_crime", 48, "Two groups clashed"), NOW, by_authority=True).outcome == "zone"


def test_right_after_violence_the_zone_ends_by_itself():
    ev = _event("violent_crime", 2, "A man was stabbed near the bus stand")
    stop = worth.judge(ev, NOW).until
    steps, _, until = zones.schedule(ev, CATEGORIES["violent_crime"], NOW, False, may_be_danger=False, stop=stop)
    assert until == stop == ev.time_start + worth.FRESH
    ahead = [x for x in steps if datetime.fromisoformat(x["to"]) > NOW]
    assert ahead and all(x["level"] != "danger" for x in ahead)
    assert datetime.fromisoformat(ahead[-1]["to"]) <= stop + zones.STEP


def test_touts_at_a_station_ask_for_care_and_not_for_a_detour():
    ev = _event("scam", 48, "Fake taxi touts overcharge passengers outside the railway station", severity=0.9)
    value = worth.judge(ev, NOW)
    steps, _, _ = zones.schedule(ev, CATEGORIES["scam"], NOW, value.mild, stop=value.until)
    assert {x["level"] for x in steps} == {"caution"}


def test_what_a_model_read_replaces_the_word_lists():
    ev = _event("road_hazard", 30, "Vehicles slow down at the old bridge")
    assert worth.judge(ev, NOW).outcome == "zone"
    ev.evidence = [reading.entry(ev, worth.Reading(state="talk", where="spot", visitor=False, do="nothing"), "a-model", NOW)]
    assert worth.judge(ev, NOW).outcome == "nothing"
    assert not reading.is_new(ev)
    ev.sources = [{"title": "Old bridge closed after cracks were found", "url": "https://paper.example/2"}]
    assert reading.is_new(ev)                                    # the story went on: read it again


def test_a_model_cannot_talk_away_fresh_violence_or_make_one_theft_a_pattern():
    fresh, theft = _event("violent_crime", 1, "A man was stabbed near the bus stand"), _event("street_crime", 20, "A phone was snatched")
    fresh.evidence = [reading.entry(fresh, worth.Reading(state="once", where="spot", visitor=True, do="know"), "a-model", NOW)]
    theft.evidence = [reading.entry(theft, worth.Reading(state="again", where="spot", visitor=True, do="avoid"), "a-model", NOW)]
    assert worth.judge(fresh, NOW).outcome == "zone"
    assert worth.judge(theft, NOW).outcome == "past"


@pytest.mark.parametrize("told, outcome", [
    ("Third chain snatching in a week on the lake promenade, morning walkers afraid", "zone"),
    ("Tourist loses bag to bikers, the fourth such robbery this month near the night market", "zone"),
    ("Five phone thefts within two days around the ghats", "zone"),
    ("Third accused in the bazaar theft named", "past"),
    ("Thieves enter a shop from the third floor, two days after it opened", "past"),
])
def test_a_series_is_told_by_counting_too(told, outcome):
    ev = _event("street_crime", 20, told)
    ev.evidence = [reading.entry(ev, worth.Reading(state="again", where="spot", visitor=True, do="careful"), "a-model", NOW)]
    assert worth.judge(ev, NOW).outcome == outcome


def test_a_closed_story_that_is_told_on_is_judged_again():
    def told_on(quiet_days: float, ends_in: float) -> str:
        ev = _event("traffic", 90, "The market road is closed for a new drain")
        ev.status, ev.last_signal_at, ev.n_signals = "over", NOW - timedelta(days=quiet_days), 1
        sig = Signal(category="traffic", summary="The market road stays closed", time_start=NOW - timedelta(hours=5), severity=0.5, confidence=0.6,
                     time_end=NOW + timedelta(hours=ends_in), tourist_relevance=0.5)
        events.join(ev, sig, None, {"r": 0.6, "s": 0.6, "url": "https://paper.test/a", "outlet": "Paper"}, NOW)
        return ev.status
    assert told_on(quiet_days=0.2, ends_in=40) == "checking"      # it goes on after all
    assert told_on(quiet_days=3, ends_in=-2) == "checking"        # nobody had spoken of it for days
    assert told_on(quiet_days=0.2, ends_in=-2) == "over"          # a late report of what we know to be over


def test_one_odd_answer_does_not_spoil_the_other_nine():
    whole = {"id": 1, "what": "a crash, over", "state": "over", "reach": "this_place", "visitor": True, "advice": "good_to_know", "who": ["drivers"]}
    said = reading.Answers.model_validate({"stories": [
        whole, {**whole, "id": 2, "state": "maybe"}, {**whole, "id": 3, "what": "x" * 400, "who": ["night", "alone", "women", "foreigners", "drivers", "walkers", "children"]},
        "nonsense", {"id": 4}]})
    assert [x.id for x in said.stories] == [1, 3]
    first, third = (x.reading() for x in said.stories)
    assert (first.state, first.where, first.visitor, first.do, first.who, first.why) == ("once", "spot", True, "know", ["drivers"], "a crash, over")
    assert len(third.who) == 6 and len(third.why) == 160


def test_what_a_model_leaves_out_is_no_answer():
    """A story that came back with nothing but its number once counted as "goes on, stay away"."""
    with pytest.raises(ValueError):
        reading.Answers.model_validate({"stories": [{"id": 1}, {"id": 2, "state": "going_on"}]})      # the next model is asked
    wire = wire_schema(reading.Answers)["properties"]["stories"]["items"]
    assert set(wire["required"]) == set(reading.Said.model_fields) and list(wire["properties"])[:2] == ["id", "what"]


def test_news_the_model_gave_no_whole_answer_to_is_not_unimportant():
    """It once counted as "concerns nobody", and was never asked about again."""
    flood = {"category": "flood", "summary": "Water on the station road", "severity": 0.6}
    got = extract.ExtractionBatch.model_validate({"items": [
        {"id": 1}, {"id": 2, "relevant": False, "events": []}, {"id": 3, "events": [flood, {"category": "flood"}]}, "nonsense",
        {"id": 4, "relevant": True, "events": [{**flood, "severity": "high"}]}]})
    assert [(x.id, x.relevant, len(x.events)) for x in got.items] == [(2, False, 0), (3, True, 1)]
    with pytest.raises(ValueError):
        extract.ExtractionBatch.model_validate({"items": [{"id": 1}, {"id": 2}]})                  # the next model is asked
    item = wire_schema(extract.ExtractionBatch)["properties"]["items"]["items"]
    event = item["properties"]["events"]["items"]
    assert set(item["required"]) == {"id", "relevant", "events"}
    assert {"severity", "tourist_relevance", "still_relevant", "confidence", "location", "time"} <= set(event["required"])


def test_every_example_the_model_is_shown_is_a_whole_answer_and_in_no_test():
    shown = reading.EXAMPLES
    stories = json.loads((Path(__file__).parent / "worth_stories.json").read_text(encoding="utf-8"))
    assert len(reading.Answers.model_validate({"stories": [{"id": i, **a} for i, (_, a) in enumerate(shown)]}).stories) == len(shown)
    assert not {s for s, _ in shown} & {r["told"] for r in stories}


@pytest.mark.parametrize("category, told, hours, outcome", [
    ("fire_collapse", "People moved out after gas leaks from a cold store", 2, "zone"),
    ("fire_collapse", "People moved out after gas leaks from a cold store", 9, "past"),
    ("fire_collapse", "Fire in a godown put out within the hour", 2, "past"),
    ("flood", "Family in a car carried off by a swollen stream at the causeway", 30, "past"),
    ("flood", "The water has receded and the underpass is open again", 3, "nothing")])
def test_over_said_a_model_of_something_that_may_still_be_there(category, told, hours, outcome):
    r = worth.Reading(state="once", where="spot", visitor=True, do="know")
    assert worth.decide(_event(category, hours, told), r, NOW).outcome == outcome


def test_a_search_service_is_no_newspaper_and_a_video_is_little_proof():
    page = "https://www.paper.example/city/story-1"
    assert events.outlet_key("tavily", page) == events.outlet_key(None, page) == "paperexample"
    assert events.paper_name("tavily", page) == "paper.example"
    video = "https://www.youtube.com/watch?v=abc"
    assert events.reliability("web", None, video) < 0.4
    sources = [{"outlet": "The Hindu", "url": "https://thehindu.com/a", "title": "Rider falls into the river", "r": 0.8, "s": 0.7, "kind": "news"},
               {"outlet": "tavily", "url": video, "title": "Rider falls: watch the video", "r": 0.5, "s": 0.9, "kind": "web"}]
    assert events.combine(sources) < 0.75                       # one paper and a clip: still being checked
    assert zones._papers(_event("nature", 5, "A rider fell into the river", sources=sources)) == ["The Hindu"]


def _zone(i: int, kind: str, title: str, days: float = 1, **more) -> Zone:
    return Zone(id=i, kind=kind, level="caution", category="scam", title=title, summary="It was in the news.", advice="Hang up.", center_lat=11.4,
                center_lng=76.9, radius_m=400, score=0.2, reasons=["Happened once, on Tue 22 Dec"], valid_from=NOW - timedelta(days=days), **more)


def test_notes_are_told_on_request_the_newest_few_and_each_once():
    found = [(_zone(1, "note", "Scams: digital arrest", 5), None, 10.0), (_zone(2, "past", "Accident: Lake Road"), None, 20.0),
             (_zone(3, "note", "Scams: digital arrest", 1), None, 30.0), (_zone(4, "explicit", "Flooding: Underpass"), "caution", 40.0),
             (_zone(5, "town", "Bus strike"), "caution", 0.0), *[(_zone(10 + n, "note", f"Note {n}", 2 + n), None, 5.0) for n in range(4)]]
    old = zones.as_circles(found, set(), NOW)
    assert [x["title"] for x in old] == ["Flooding: Underpass"]                      # an app that knows neither kind
    assert [x["category"] for x in zones.as_circles(found, {"past"}, NOW)] == ["past", "scam"]
    new = zones.as_circles(found, {"past", "note"}, NOW)
    notes = [x for x in new if x["category"] == "note"]
    assert len(notes) == zones.NOTES and notes[0]["id"] == zones.LEGACY_ID_OFFSET + 3
    assert notes[0]["description"] == "It was in the news. Hang up."
    assert next(x for x in new if x["category"] == "past")["description"].startswith("Happened once, on Tue 22 Dec. It was in the news.")


def test_robberies_count_together_and_only_what_a_visitor_can_meet():
    mugged = _event("violent_crime", 30, "Two men robbed a walker at knifepoint at the market")
    snatched = _event("street_crime", 50, "A gold chain was pulled from a pilgrim at the market")
    stolen = _event("street_crime", 20, "A purse was stolen at the market")
    stabbed, home = _event("violent_crime", 10, "A man was stabbed at the market"), _event("street_crime", 5, "Burglars broke into a flat")
    near = lambda ev, *others: (lambda p: (p.others, p.newest))(worth.alike_near(ev, list(others), NOW))  # noqa: E731
    assert near(mugged, snatched, stolen, stabbed, home) == (2, False)      # the theft is newer and carries the area
    assert near(stolen, snatched, mugged, stabbed, home) == (2, True)
    assert near(stabbed, snatched, mugged, stolen, home) == (0, True)


def test_what_is_over_still_teaches_when_the_place_stays_as_it_is():
    dam, theft = _event("nature", 26, "Student drowns while swimming at the dam"), _event("street_crime", 26, "A phone was snatched")
    crash = _event("road_hazard", 8, "Two hurt as a bus and a truck collide")
    weir = _event("road_hazard", 14, "A motorcyclist fell into the river after trying to cross a narrow weir")
    line = "Never cross a weir by vehicle."
    assert zones._advice_for(dam, CATEGORIES["nature"], "past", None) == CATEGORIES["nature"].advice
    assert zones._advice_for(weir, CATEGORIES["road_hazard"], "past", line) == line
    assert zones._advice_for(weir, CATEGORIES["road_hazard"], "past", None) == zones.PAST_ADVICE      # nothing about bends and rain here
    for ev in (theft, crash):
        assert zones._advice_for(ev, CATEGORIES[ev.category], "past", line) == zones.PAST_ADVICE
    told = zones.as_circles([(_zone(1, "past", "Accident: River"), None, 5.0)], {"past"}, NOW)[0]["description"]
    assert told == "Happened once, on Tue 22 Dec. It was in the news. Hang up."


def test_a_scam_by_phone_is_told_under_its_own_name():
    ev = _event("scam", 20, "A man lost Rs 9 lakh in a digital arrest scam", subtype="digital arrest", place_text="Testpur East")
    assert zones._title(ev, CATEGORIES["scam"], "note") == "Scams: digital arrest"
    assert zones._title(ev, CATEGORIES["scam"], "explicit") == "Scams: Testpur East"
    assert "1930" in zones._advice_for(ev, CATEGORIES["scam"], "note", None)


def test_a_night_only_risk_is_quiet_at_noon_and_told_to_everybody_after_dark():
    noon = datetime(2026, 12, 23, 6, 30, tzinfo=timezone.utc)
    ev = _event("harassment", 40, "Men follow women from the bus stand to the lane every night")
    ev.evidence = [reading.entry(ev, worth.Reading(state="again", do="careful", who=["women", "night"]), "a-model", noon)]
    dark = whom.only_after_dark(["women", "night"], ev.category)
    steps, _, until = zones.schedule(ev, CATEGORIES[ev.category], noon, False, may_be_danger=False, dark=dark)
    z = Zone(id=1, kind="explicit", level="avoid", schedule=steps, valid_until=until, center_lat=18.5, center_lng=73.8, radius_m=150, confidence=0.8)
    told = lambda at: alerts.score(z, {"lat": 18.5, "lng": 73.8, "pos_at": at.isoformat()}, at)  # noqa: E731
    assert told(noon) is None
    after_dark = told(noon + timedelta(hours=9))["relevance"]
    # Whoever it does not concern still finds it in the app; it only does not ring.
    assert after_dark * whom.factor(["women", "night"], {"women": False}) >= alerts.INBOX_AT
    assert whom.factor(["women", "night"], {}) == whom.factor(["two-wheelers"], {"women": False}) == 1.0
