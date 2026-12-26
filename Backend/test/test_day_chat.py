"""A plan asked for in the chat (server/intel/chat/day_plan.py): what starts one before any model writes, what changes the plan on
their screen, and what the model hears of it. No database, no model."""
from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace as Row

import pytest

from server.intel.chat import cards, day_plan, prompt, route, tools
from server.intel.trips.plan import Item, Plan, Spot

IST = timezone(timedelta(hours=5, minutes=30))
THEN = datetime(2026, 12, 24, 10, 0)                 # the day before the plan on the card: never the real date
CARD = {"type": "day_timeline", "id": "day_timeline:1", "title": "Day in Pune", "city": "Pune", "city_id": 7, "date": "2026-12-25",
        "asked": {"pace": "normal", "wishes": "history"},
        "stops": [{"key": "p1", "place_id": 1, "name": "Old Fort", "start": "09:00", "end": "10:30"},
                  {"key": "lunch", "kind": "break", "name": "Lunch", "start": "12:30", "end": "13:15"},
                  {"key": "p3", "place_id": 3, "name": "City Museum", "start": "13:30", "end": "15:00"}]}
PICTURE = {"url": "/v2/guide/pictures/0123456789abcdef.webp", "small": "/v2/guide/pictures/0123456789abcdef-s.webp", "by": "Asha K",
           "licence": "CC BY-SA 4.0", "link": "https://commons.wikimedia.org/wiki/File:Lake.jpg", "ratio": 1.5}


def ctx(last=None, plan=None, heard=()):
    return tools.Ctx(s=None, user_id="u", now=datetime(2026, 12, 24, 10, 0, tzinfo=IST), last_day=last, plan=plan, heard=list(heard),
                     city=Row(id=7, name="Pune", aliases=["Poona"], lat=18.52, lng=73.85, state=None, kb_version=1))


def look(intent="plan", town=""):
    return route.Look(intent=intent, depth="plan", town=town, query="")


@pytest.mark.parametrize("message", [
    "Plan tomorrow for me", "Plan a day in Pune", "Two days here, we like slow mornings", "What can we do in 4 hours before my train at 9 pm?",
    "I want to see the fort on saturday, from 11 to 6", "kal ka plan banao", "उद्याचा प्लॅन बनव", "Plan my weekend with temples and street food", "Plan my evening with dinner somewhere nice"])
def test_a_plan_for_a_day_is_worked_out_before_anything_is_written(message):
    assert day_plan.asked(ctx(), look(), message) is not None


@pytest.mark.parametrize("message", [
    "Plan a road trip from Pune to Goa", "Plan a weekend getaway near Pune", "My train to Varanasi tonight got cancelled. I must be there by tomorrow noon.",
    "Plan a romantic dinner tonight", "Plan a week in Rajasthan", "How do I plan a budget?", "Add Hill Point at 5 pm today",
    "What is my plan for tomorrow?", "Is my plan for tomorrow too full?"])
def test_what_is_no_day_in_a_town_is_left_to_the_model(message):
    assert day_plan.asked(ctx(), look(), message) is None


def test_the_town_they_name_goes_along():
    assert day_plan.asked(ctx(), look(town="Jaipur"), "Plan a day in Jaipur")["city"] == "Jaipur"
    assert day_plan.asked(ctx(), look("near"), "Where is the nearest ATM?") is None


@pytest.mark.parametrize("message, by_code", [
    ("Make it slower", True), ("Add a place for sunset", True), ("Without the museum please", True), ("Start at 11", True),
    ("Show me different places", True), ("Do it on Sunday instead", True), ("No, on Sunday", True), ("What about Sunday?", True), ("Sunday as well", True),
    ("Do it on Sunday", True), ("sunday bhi", True), ("Not tomorrow, on Sunday", True), ("The same on Sunday", True),
    ("Leave the rest for tomorrow", True), ("Skip dinner", True), ("No lunch please", True), ("Swap the fort and the museum", True), ("Move lunch to 2 pm", True),
    ("Put the museum before lunch", True), ("Do the fort last", True), ("Start with the museum", True), ("Bring back the fort", True),
    ("Make it cheaper", False), ("Swap those two", False)])
def test_a_change_to_the_plan_on_their_screen(message, by_code):
    c = ctx({**CARD, "asked": {"seen": ["Sinhagad Fort"]}} if "back" in message else CARD)
    assert day_plan.is_change(message, "", CARD) and (day_plan.asked(c, look("chat"), message) is not None) is by_code
    assert day_plan.asked(ctx(), look("chat"), message) is None                   # nothing on the screen to change


def test_another_town_or_a_new_plan_is_no_change():
    assert not day_plan.is_change("Plan a day in Jaipur", "Jaipur", CARD)
    assert not day_plan.is_change("Plan tomorrow for me", "", CARD)
    assert not day_plan.is_change("How late is the museum open, and is there a cafe where we can sit down for an hour or so?", "", CARD)
    assert not any(day_plan.is_change(m, "", CARD) for m in ("Is it open on Sunday?", "How is the weather on Sunday?", "My flight is on Sunday", "Which day is better?",
                                                                 "Not today", "Tomorrow is Christmas", "What is on Sunday?", "Dinner on Sunday"))
    assert not day_plan.is_change("On Sunday", "", {**CARD, "newest": False})          # it answers something said since


def test_what_a_change_means():
    asked = day_plan.reading("Make it slower and skip the museum", CARD, THEN)
    assert asked.pace == "easy" and asked.without == ["museum"] and asked.days == (date(2026, 12, 25),)
    assert asked.before == {"p1", "p3"} and "history" in asked.wishes
    other = day_plan.reading("Show me different places", CARD, THEN)
    assert other.without == ["Old Fort", "City Museum"] and not other.before
    more = day_plan.reading("Add a place for sunset", CARD, THEN)
    assert more.more == 1 and "sunset" in more.wishes and more.before == {"p1", "p3"}
    assert day_plan.reading("Plan another day", CARD, THEN).days == (date(2026, 12, 26),)
    assert day_plan.reading("Plan another day", CARD, THEN).seen == ["Old Fort", "City Museum"]


@pytest.mark.parametrize("message, order", [
    ("Swap the fort and the museum", ["p3", "lunch", "p1"]), ("Put the museum before lunch", ["p1", "p3", "lunch"]), ("Do the fort last", ["lunch", "p3", "p1"]),
    ("Can we see the fort after lunch?", ["lunch", "p1", "p3"]), ("Start with the museum", ["p3", "p1", "lunch"]), ("Museum first please", ["p3", "p1", "lunch"]),
    ("Start at 11", None), ("Do the palace last", None)])
def test_the_same_places_in_another_order(message, order):
    r = day_plan.reading(message, CARD, THEN)
    assert r.orders == ([order] if order else None) and (r.wishes == "history" or not order)


def test_dinner_stays_at_the_end_and_places_change_days():
    dinner, hill = {"key": "dinner", "kind": "break", "name": "Dinner", "start": "19:00", "end": "20:00"}, {"key": "p9", "name": "Hill Point", "start": "17:00", "end": "18:00"}
    first, second = {"date": "2026-12-25", "stops": [*CARD["stops"], dinner]}, {"date": "2026-12-26", "stops": [hill, dinner]}
    two = {**CARD, **first, "days": [first, second]}
    assert day_plan.reading("Do the fort last", {**CARD, **first}).orders == [["lunch", "p3", "p1", "dinner"]]
    assert day_plan.reading("Swap the fort and hill point", two).orders == [["p9", "lunch", "p3", "dinner"], ["p1", "dinner"]]


def test_two_of_a_kind_are_told_apart_by_the_day_or_left_to_the_model():
    temples = [{"key": f"p{i}", "name": f"{n} Temple", "start": "16:00", "end": "17:00"} for i, n in ((5, "Ganesh"), (9, "Shiva"))]
    days = [{"date": "2026-12-25", "stops": [*CARD["stops"], temples[0]]}, {"date": "2026-12-26", "stops": [temples[1]]}]
    assert day_plan.reading("Swap the fort and the temple", {**CARD, **days[0], "days": days}).orders == [["p5", "lunch", "p3", "p1"], ["p9"]]
    both = {**CARD, "stops": [*CARD["stops"], *temples]}
    unclear = day_plan.reading("Swap the fort and the temple", both)
    assert unclear.orders is None and unclear.without == [] and day_plan.asked(ctx(both), look(), "Swap the fort and the temple") is None


def test_a_change_to_one_day_shows_nothing_of_the_others():
    days = [{"date": "2026-12-25", "stops": CARD["stops"]}, {"date": "2026-12-26", "stops": [{"key": "p9", "name": "Hill Point", "start": "17:00", "end": "18:00"}]}]
    r = day_plan.reading("Make saturday slower", {**CARD, **days[0], "days": days}, datetime(2026, 12, 24, 10, 0))
    assert r.days == (date(2026, 12, 26),) and r.before == {"p9"} and r.elsewhere == ["Old Fort", "City Museum"] and r.no == []


def test_a_new_time_for_one_of_them():
    assert day_plan.reading("Move lunch to 2 pm", CARD, THEN).at == {"lunch": 14 * 60} and day_plan.reading("Move lunch to 2 pm", CARD, THEN).wishes == "history"
    assert day_plan.reading("Visit the museum at 11", CARD, THEN).at == {"p3": 11 * 60}


@pytest.mark.parametrize("message, stays", [
    ("More time at the fort", {"p1": 135}), ("2 hours at the museum please", {"p3": 120}), ("Stay at the fort for 3 hours", {"p1": 180}),
    ("Only half an hour for lunch", {"lunch": 30}), ("Less time in the museum", {"p3": 60}), ("An hour and a half at the museum", {"p3": 90}),
    ("Make the museum shorter", {"p3": 60}), ("Spend 45 minutes in the museum", {"p3": 45}),
    ("Another hour at the museum", {"p3": 150}), ("30 more minutes at the fort", {"p1": 120}), ("Tell me the opening hours in the museum", {}),
    ("Is 2 hours at the museum enough?", {}), ("More time at the palace", {}), ("We have 5 hours in Pune", {})])
def test_how_long_they_want_to_be_somewhere(message, stays):
    r = day_plan.reading(message, CARD, THEN)
    assert r.stays == stays and (r.start, r.end) == (None, None) if stays else r.stays == {}
    assert (day_plan.asked(ctx(CARD), look("chat"), message) is not None) is bool(stays)


def test_a_length_they_chose_stays_when_the_plan_changes():
    chosen = {**CARD, "stops": [{**CARD["stops"][0], "stay": 150}, *CARD["stops"][1:]]}
    assert day_plan.reading("Make it slower", chosen).stays == {"p1": 150}
    assert day_plan.reading("Less time at the fort", {**chosen, "stops": [{**chosen["stops"][0], "end": "11:30"}, *CARD["stops"][1:]]}).stays == {"p1": 90}
    assert day_plan.clean(chosen)["stops"][0]["stay"] == 150


def test_a_change_in_the_middle_of_the_day_leaves_alone_what_has_begun():
    day = {**CARD, "from": {"lat": 18.5, "lng": 73.8}}
    noon = datetime(2026, 12, 25, 12, 40)

    def begun(message, now=noon):
        return day_plan.under_way(day, day_plan.reading(message, day, now), now)
    assert [s["name"] for s in begun("Skip the museum")["stops"]] == ["Old Fort", "Lunch"] and begun("Skip the museum")["from"]
    assert begun("Skip the museum", noon.replace(day=24)) is None and begun("Do it tomorrow instead") is None
    for said, end in (("90 minutes for lunch please", "14:00"), ("Another half an hour here", "13:45"), ("Let us stay here longer", "13:45"), ("10 minutes here", "12:45")):
        now_at = begun(said)["stops"][-1]                                                                  # they are there: it only ends at another time
        assert (now_at["name"], now_at["start"], now_at["end"]) == ("Lunch", "12:30", end), said
        assert day_plan.is_change(said, "", day, noon)
    assert begun("More time at the fort")["stops"][0]["end"] == "10:30"
    assert day_plan.too_late(begun("Skip the fort"), ["fort"]) == ["Old Fort"] and not day_plan.too_late(begun("Skip the museum"), ["museum"])


def test_one_place_for_another():
    other = day_plan.reading("Swap the fort for the Rail Museum", CARD, THEN)
    assert other.orders is None and other.without == ["Old Fort"] and "Rail Museum" in other.rest and other.wishes == "history"


def test_a_place_that_was_left_out_comes_back():
    r = day_plan.reading("Bring back the temple", {**CARD, "asked": {"without": ["museum"], "seen": ["Ganesh Temple", "Rose Garden"]}})
    assert r.seen == ["Rose Garden"] and "Ganesh Temple" in r.rest and r.no == ["museum"] and r.more == 1


def test_one_day_of_several_is_made_anew_and_the_others_stay():
    a, b = ({"date": f"2026-12-{d}", "stops": [{"key": f"p{d}", "name": f"Place {d}", "start": "09:00", "end": "10:00"}], "tips": [{"icon": "info", "text": "x"}]} for d in (25, 26))
    last = {**CARD, **a, "title": "2 days in Pune", "days": [a, b]}
    new = {"date": "2026-12-26", "title": "Day in Pune", "city": "Pune", "stops": [{"key": "p1", "name": "Old Fort", "start": "10:00", "end": "11:00"}], "notes": []}
    whole = day_plan.into(last, new)
    assert whole["title"] == "2 days in Pune" and [d["stops"][0]["name"] for d in whole["days"]] == ["Place 25", "Old Fort"] and whole["stops"] == a["stops"]
    assert day_plan.into(last, {**new, "date": "2026-12-28"})["title"] == "Day in Pune" and day_plan.into(CARD, new) is new


def test_places_of_plans_they_did_not_take_come_back_only_when_nothing_else_is_left():
    other = {**CARD, "asked": {"without": ["museum"], "seen": ["Rose Garden"]}}
    slower = day_plan.reading("Make it slower", other)
    assert slower.no == slower.without == ["museum"] and slower.seen == ["Rose Garden"]
    new = day_plan.reading("Show me different places", other)
    assert new.no == ["museum"] and new.without == ["museum", "Old Fort", "City Museum"] and new.seen == ["Rose Garden"]


def test_what_they_did_not_want_stays_out_until_they_want_it_back():
    slower = {**CARD, "asked": {"pace": "easy", "without": ["museum"]}}
    assert day_plan.reading("Add a place for sunset", slower).without == ["museum"]
    assert day_plan.reading("Put the museum back", slower).without == []


def test_who_needs_a_gentle_day():
    assert day_plan.needs_of({}, ["Kal ka plan banao, mummy ke saath, unke ghutne me dard hai"])["gentle"]
    assert day_plan.needs_of({"travelling_with": "my grandmother"}) == {"likes": "", "diet": "", "gentle": True, "pace": "easy"}
    assert day_plan.needs_of({"diet": "Jain", "pace": "packed days"}, ["Plan tomorrow"]) == {"likes": "", "diet": "Jain", "gentle": False, "pace": "full"}


def test_only_an_answer_that_hands_a_plan_over_is_short():
    new = ctx(CARD)
    new.draws_plan = True
    assert day_plan.is_drawn(new, look(), "Plan tomorrow for me") and day_plan.is_drawn(new, look("chat"), "Swap the fort and the museum")
    assert not day_plan.is_drawn(new, look(), "My train to Varanasi tonight got cancelled. I must be there by tomorrow noon.")
    assert not day_plan.is_drawn(ctx(CARD), look(), "Plan tomorrow for me")                    # an older app: the text is the plan


def test_a_changed_card_comes_back_without_anything_a_plan_does_not_have():
    sent = {**CARD, "junk": "x", "stops": CARD["stops"][:1] + [{"name": "no time"}, {"name": "A" * 400, "start": "19:00", "end": "20:00", "html": "<b>"}]}
    sent |= {"tips": [{"icon": "schedule", "text": "Closed on Mondays", "x": 1}, "y"], "more": [{"key": "p5", "name": "Lake", "lat": 18.5, "lng": 73.8, "picture": PICTURE}], "replaces": ["a", 5]}
    sent["stops"][2] |= {"picture": {**PICTURE, "small": "https://elsewhere.example/x.webp"}}
    kept = day_plan.clean(sent)
    assert kept["more"][0]["picture"] == PICTURE and "picture" not in kept["stops"][1]                    # only pictures we gave out
    assert kept["tips"] == [{"icon": "schedule", "text": "Closed on Mondays"}] and kept["more"][0]["key"] == "p5" and kept["replaces"] == ["a"]
    assert [len(s["name"]) for s in kept["stops"]] == [8, 160] and "junk" not in kept and "html" not in kept["stops"][1]
    assert kept["asked"] == {"pace": "normal", "wishes": "history"} and kept["city_id"] == 7
    stored = day_plan.with_card([{"type": "map_preview", "id": "m"}, CARD], CARD["id"], kept)
    assert stored[0]["id"] == "m" and stored[1]["id"] == CARD["id"] and len(stored[1]["stops"]) == 2
    assert day_plan.with_card([CARD], "another", kept) is None and day_plan.clean({**CARD, "type": "ask"}) is None and day_plan.clean("x") is None


def test_places_they_have_seen_or_do_not_want():
    without = lambda m: day_plan.without(m)[0]  # noqa: E731
    assert without("Plan tomorrow without Old Fort and with lots of food") == ["Old Fort"]
    assert without("We have already seen the City Museum, plan Saturday") == ["City Museum"]
    assert without("Plan tomorrow for me") == []
    assert without("No dinner please") == ["dinner"] and without("We already had lunch") == ["lunch"] and without("No idea, plan something") == []


def test_the_plan_on_their_screen_is_told_to_the_model():
    said = day_plan.on_screen(CARD, None)
    assert "Friday 25 December" in said and "09:00 Old Fort" in said and "not in their trip" in said
    kept = Plan(items=[Item(id="day_2026-12-25_p1", kind="visit", place=Spot(name="Old Fort"), start="2026-12-25T09:00")])
    assert "in their trip now" in day_plan.on_screen(CARD, kept)


def test_a_plan_goes_into_the_trip_in_place_of_what_it_replaces():
    def visit(id_, name, start):
        return Item(id=id_, kind="visit", place=Spot(name=name), start=start)
    trip = [visit("a", "Boat ride", "2026-12-25T10:00"), visit("day_2026-12-25_p8", "Tulsi Market", "2026-12-25T17:00"), visit("b", "Old friend", "2026-12-25T18:00"),
            visit("day_2026-12-26_p8", "Tulsi Market", "2026-12-26T17:00")]
    new = day_plan.into_trip(trip, {**CARD, "instead": [{"item_id": "a", "name": "Boat ride"}]}, datetime(2026, 12, 24, 10, 0))
    assert [i.id for i in new] == ["b", "day_2026-12-26_p8", "day_2026-12-25_p1", "day_2026-12-25_p3"]
    assert new[-1].start == "2026-12-25T13:30" and new[-1].source == "saarthi"
    # what has begun of the earlier plan stays; a plan that moved takes its old day out
    early = [visit("day_2026-12-25_p7", "Lake Garden", "2026-12-25T08:00"), visit("day_2026-12-25_p8", "Tulsi Market", "2026-12-25T17:00")]
    assert [i.id for i in day_plan.into_trip(early, CARD, datetime(2026, 12, 25, 10, 0))][:2] == ["day_2026-12-25_p7", "day_2026-12-25_p1"]
    gone = {**CARD, "replaces": ["day_2026-12-26_p8"]}
    assert "day_2026-12-26_p8" not in [i.id for i in day_plan.into_trip(trip, gone, datetime(2026, 12, 24, 10, 0))]
    assert "day_2026-12-26_p8" in [i.id for i in day_plan.into_trip(trip, gone, datetime(2026, 12, 26, 17, 30))]         # they went there after all


def test_a_plan_that_moves_to_another_day():
    moved = day_plan.reading("Do it on Sunday instead", CARD, datetime(2026, 12, 24, 10, 0))
    assert moved.moved and moved.days == (date(2026, 12, 27),) and moved.before >= {"p1", "p3"}
    for said in ("No, on Sunday", "Not tomorrow, on Sunday", "Sunday instead of tomorrow", "Push it to Sunday", "Sunday is better", "The same on Sunday"):
        r = day_plan.reading(said, CARD, datetime(2026, 12, 24, 10, 0))
        assert r.moved and r.days == (date(2026, 12, 27),) and r.wishes == "history" and not r.no
    assert not any(day_plan.reading(m, CARD, datetime(2026, 12, 24, 10, 0)).moved for m in ("Plan another day", "Make it slower", "Start at 11"))
    for said in ("Sunday as well", "What about Sunday?"):                           # one more day, with other places in it
        more = day_plan.reading(said, CARD, datetime(2026, 12, 24, 10, 0))
        assert not more.moved and more.days == (date(2026, 12, 27),) and more.seen == ["Old Fort", "City Museum"] and not more.before
    two = {**CARD, "days": [CARD, {**CARD, "date": "2026-12-26"}]}                  # both days of it move along
    assert day_plan.reading("Start on Monday instead", two, datetime(2026, 12, 24, 10, 0)).days == (date(2026, 12, 28), date(2026, 12, 29))
    noon = datetime(2026, 12, 25, 12, 40)                                           # only what is left of it moves
    rest = day_plan.reading("Do it tomorrow instead", CARD, noon)
    assert "Old Fort" in rest.elsewhere and "p1" not in rest.before


def test_the_old_day_leaves_the_trip_with_a_plan_that_moves():
    def way(said, last=CARD, now=datetime(2026, 12, 24, 10, 0)):
        return day_plan.makes_way(last, day_plan.reading(said, last, now), now)
    assert way("Do it on Sunday instead") == ["day_2026-12-25_p1", "day_2026-12-25_p3"] and not way("Make it slower") and not way("Sunday as well")
    assert way("Do it tomorrow instead", now=datetime(2026, 12, 25, 12, 40)) == ["day_2026-12-25_p3"]
    sunday = {**CARD, "date": "2026-12-27", "replaces": ["day_2026-12-25_p1"]}      # moved already, and changed once more
    assert way("Make it slower", sunday) == ["day_2026-12-25_p1"] and not way("Plan another day", sunday)
    assert way("No, on Monday", sunday) == ["day_2026-12-25_p1", "day_2026-12-27_p1", "day_2026-12-27_p3"]


def test_a_new_plan_for_another_day_brings_other_places():
    card, town = {**CARD, "asked": {"seen": ["Rose Garden"]}}, Row(name="Pune", aliases=["Poona"])
    assert day_plan.of_other_days(card, town, [date(2026, 12, 26)]) == ["Old Fort", "City Museum", "Rose Garden"]
    assert not day_plan.of_other_days(card, town, [date(2026, 12, 25)]) and not day_plan.of_other_days(card, Row(name="Jaipur", aliases=[]), [date(2026, 12, 26)])


def test_the_newest_plan_of_the_chat_with_what_they_changed():
    rows = [Row(role="assistant", blocks=[{**CARD, "id": "a"}]), Row(role="user", blocks=None), Row(role="assistant", blocks=[{**CARD, "id": "b"}]),
            Row(role="event", blocks=[{"id": "b"}])]
    assert day_plan.last_card(rows)["newest"] and not day_plan.last_card([*rows, Row(role="assistant", blocks=None)])["newest"]
    assert day_plan.last_card(rows)["id"] == "b" and day_plan.last_card(rows[:1])["id"] == "a" and day_plan.last_card([]) is None


def test_only_the_plan_stands_under_an_answer_that_has_one():
    day = {"type": "day_timeline", "id": "d", "stops": CARD["stops"]}
    fort = {"type": "place_card", "id": "p", "name": "Old Fort"}
    pile = {"type": "place_list", "id": "l", "title": "Places", "items": [{"name": "Old Fort"}, {"name": "Old Fort"}]}
    text = "**Old Fort** in the morning, then the City Museum, and rain in the evening."
    assert [c["id"] for c in cards.pick([fort, pile, day, {"type": "weather_strip", "id": "w"}], look(), text)] == ["d"]
    two = [{"type": "place_card", "id": f"p{i}", "place_id": i, "name": "Old Fort", "lat": 18.5, "lng": 73.8} for i in (1, 2)]
    third = {"type": "place_card", "id": "p3", "place_id": 3, "name": "City Museum", "lat": 18.5, "lng": 73.9}
    rows = cards.pick([*two, third], look("idea"), text)
    assert [i["name"] for i in rows[0]["items"]] == ["Old Fort", "City Museum"]


def test_an_app_that_draws_the_plan_gets_a_few_sentences_and_others_the_whole_plan():
    new, old = (prompt.system(look(), "facts", "en", plan_card=x) for x in (True, False))
    assert "one line per step" in old and "Two or three sentences" in new and "one line per step in order" not in new
    assert "complete as text" in old and "complete as text" not in new and "{" not in new + old
