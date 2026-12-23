"""What stands under and in an answer: only cards that belong, no number nobody gave, the plan as it is at this moment.

    docker exec -w /app dtid_backend python -m pytest test/test_chat_answer.py -q
"""
from datetime import datetime

import pytest

from server.intel.chat import cards, claims, prompt
from server.intel.chat.route import Look
from server.intel.trips import plan as plan_mod
from server.intel.trips.plan import Item, Plan, Spot


def card(name, kind="place_card", **kw):
    return {"type": kind, "id": f"{kind}:{name}", "name": name, "lat": 24.5, "lng": 73.6, **kw}


IDEA = Look(intent="idea", query="sunset")


def types(picked):
    return [c["type"] for c in picked]


def test_a_place_card_only_for_the_place_the_answer_names():
    both = [card("City Palace"), card("Badi Lake")]
    text = "Go up to **Badi Lake** for the sunset, 20 minutes by auto."
    assert [c["name"] for c in cards.pick(both, IDEA, text)] == ["Badi Lake"]
    assert cards.pick(both, IDEA, "Have tea on the roof of the palace hotel.") == []
    assert cards.pick(both, Look(intent="chat", talk=True), "Badi Lake waits for you!") == []


def test_a_card_is_not_repeated_unless_asked_about_again():
    c = [card("Badi Lake")]
    text = "Badi Lake is open all day."
    assert cards.pick(c, IDEA, text, shown=["place_card:Badi Lake"]) == []
    assert cards.pick(c, IDEA, text, message="when does Badi Lake open?", shown=["place_card:Badi Lake"]) == c


def test_several_places_become_one_list_and_never_more_than_three_cards():
    text = "Badi Lake, Jagdish Temple or Bagore ki Haveli. It may rain; the area is safe."
    many = [card("Badi Lake"), card("Jagdish Temple"), card("Bagore ki Haveli"), card("w", "weather_strip"), card("d", "day_timeline"),
            card("r", "route_compare"), card("f", "fare_check"), card("undo", "did"), card("s", "source_list")]
    picked = cards.pick(many, IDEA, text, at=(24.5, 73.6))
    assert types(picked)[0] == "did" and types(picked)[-1] == "source_list" and len(picked) == 4
    some = cards.pick(many[:3], IDEA, text, at=(24.5, 73.6))
    assert types(some) == ["place_list"] and [i["name"] for i in some[0]["items"]] == ["Badi Lake", "Jagdish Temple", "Bagore ki Haveli"]


def test_of_two_searches_the_list_the_answer_speaks_of_is_shown_with_its_place_on_top():
    """Seen on a phone: the text recommended one place, the card below it another from a second search."""
    near = Look(intent="near", needs=["near"])
    lists = [{"type": "place_list", "id": i, "title": i, "items": [{"name": n} for n in names]} for i, names in
             {"a": ["Green Leaf", "Lotus Corner", "Moti Dining Hall"], "b": ["Kesar Veg", "Surya Pure Veg"]}.items()]
    picked = cards.pick(lists, near, "**Lotus Corner** is 300 m away. For a full meal, Moti Dining Hall is 600 m away.")
    assert [c["id"] for c in picked] == ["a"]
    assert [i["name"] for i in picked[0]["items"]] == ["Lotus Corner", "Green Leaf", "Moti Dining Hall"]
    assert picked[0]["closest"] is False and lists[0]["items"][0]["name"] == "Green Leaf", "the first is not the nearest any more"
    assert [c["id"] for c in cards.pick(lists, near, "यहाँ पास में खाना मिल जाएगा।")] == ["b"], "not to be told: the last search"


@pytest.mark.parametrize("text,known,made_up", [
    ("It leaves from platform 4.", "Marudhar Express, 22:45", ["platform 4"]),
    ("It leaves from platform 4.", '{"platform": 4}', []),
    ("You are in coach B2, seat 34.", "coach and seat B2, 34 (lower)", []),
    ("Call 0294 555 0199 or 139, in danger 112.", "phone 0294 555 0101", ["0294 555 0199"]),
    ("Leave on 2027-02-11 at 22:45, open 10:00-18:00, Rs 1,200, train 14899.", "", []),
])
def test_numbers_nobody_gave_are_found(text, known, made_up):
    assert claims.invented(text, known) == made_up


PLAN = Plan(items=[
    Item(id="i1", kind="travel", mode="train", origin=Spot(name="Kota Junction"), to=Spot(name="Udaipur City"), number="12901",
         start="2027-02-11T14:10", end="2027-02-11T21:35", seat="B2, 34"),
    Item(id="i2", kind="stay", place=Spot(name="Lakeside Guest House", city="Udaipur"), start="2027-02-11T21:50", end="2027-02-13T10:00"),
    Item(id="i3", kind="visit", place=Spot(name="City Palace", city="Udaipur"), start="2027-02-12T10:00"),
    Item(id="i4", kind="travel", mode="train", origin=Spot(name="Udaipur City"), to=Spot(name="Jaipur Junction"),
         start="2027-02-13T15:00", status="waitlist")])


def test_the_plan_is_told_as_it_is_now():
    on_the_train = "\n".join(prompt.plan_lines(PLAN, plan_mod.moment(PLAN, datetime(2027, 2, 11, 18))))
    assert "On now: train 12901 from Kota Junction to Udaipur City, left 14:10, arrives 21:35 (in 3 h 35 min), coach and seat B2, 34." in on_the_train
    assert "Tomorrow, Friday: 10:00: City Palace, Udaipur." in on_the_train
    in_town = plan_mod.moment(PLAN, datetime(2027, 2, 12, 12, 30))
    assert not in_town.on and in_town.stay.id == "i2" and plan_mod.town_at(PLAN, in_town) == "Udaipur"
    assert "waiting list, not confirmed" in "\n".join(prompt.plan_lines(PLAN, in_town))
    after = plan_mod.moment(PLAN, datetime(2027, 2, 15, 9))
    assert after.over and "ended on 13 February" in prompt.plan_lines(PLAN, after)[0]
    assert "starts in 3 days" in prompt.plan_lines(PLAN, plan_mod.moment(PLAN, datetime(2027, 2, 8, 9)))[0]
