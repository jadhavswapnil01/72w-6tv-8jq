"""A day in a town as Saarthi proposes it (server/intel/plans/draft.py): what the guide, the weather, risk zones and their own trip
make of it. Everything here is invented; no database, no model."""
from datetime import date, datetime
from types import SimpleNamespace as Row

from server.intel.plans import draft
from server.intel.plans.draft import Ask, Town
from server.intel.plans.when import When
from server.intel.trips.plan import Item, Plan, Spot

FRI, SAT, MON = date(2026, 12, 25), date(2026, 12, 26), date(2026, 12, 28)
NOW = datetime(2026, 12, 24, 10, 0)
LAT, LNG = 18.52, 73.85


def place(i, name, category="sight", north=0.0, east=0.0, popularity=0.6, **details):
    return Row(id=i, name=name, aliases=[], category=category, lat=LAT + north / 111, lng=LNG + east / 105, popularity=popularity,
               rating=None, image_url=None, google_place_id=None, details=details, city_id=1)


def fact(key, text, value=None):
    return Row(key=key, topic=key.split(".")[0], text=text, value=value, confidence=0.8, status="active")


PLACES = [place(1, "Old Fort", "heritage", 0.5, popularity=0.95), place(2, "River Palace", "heritage", 3, 4, popularity=0.8),
          place(3, "City Museum", "museum", 1, -1, popularity=0.7), place(4, "Hill Point", "viewpoint", -3, 1, popularity=0.6),
          place(5, "Ganesh Temple", "religious", 0.2, 0.3, popularity=0.75), place(6, "Rose Garden", "park", -1, 1, popularity=0.5),
          place(7, "Lake Garden", "park", 2, -3, popularity=0.45), place(8, "Tulsi Market", "market", 0.3, -0.4, popularity=0.5),
          place(9, "Shiva Temple", "religious", 1.4, 0.8, popularity=0.4), place(10, "Rail Museum", "museum", 4, -2, popularity=0.35)]
FACTS = {1: [fact("hours.open", "Open from 9 am to 5:30 pm.", {"open": "09:00", "close": "17:30"}),
             fact("entry_fee.indian_adult", "Entry costs 25 rupees.", {"min": 25, "max": 25, "currency": "INR"}),
             fact("entry_fee.foreigner", "Foreigners pay 300 rupees.", {"min": 300, "currency": "INR"}),
             fact("duration.typical", "An hour and a half is enough.", 1.5)],
         3: [fact("hours.open", "Open from 10 am to 5 pm.", {"open": "10:00", "close": "17:00"}),
             fact("hours.closed_days", "Closed on Mondays.")]}


def town(places=PLACES, **more):
    return Town(city=Row(id=1, name="Pune", aliases=[], lat=LAT, lng=LNG, state="Maharashtra"), places=list(places),
                facts={**FACTS, **more.pop("facts", {})}, **more)


def made(day=FRI, town_=None, *, plan=None, now=NOW, here=None, start=None, end=None, **ask):
    days = day if isinstance(day, tuple) else (day,)
    return draft.work_out(town_ or town(), Ask(when=When(days, start, end, True), **ask), now=now, here=here, plan=plan)


def names(m):
    return [v.stop.name for v in m.plan.visits]


def at(m, name):
    v = next(v for v in m.plan.visits if v.stop.name == name)
    return v.start, v.end


def test_an_ordinary_day_shows_the_best_with_lunch_and_the_view_at_sunset():
    m = made()[0]
    assert "Old Fort" in names(m) and "Lunch" in names(m) and 6 <= len(m.plan.visits) <= 8
    assert at(m, "Old Fort")[1] - at(m, "Old Fort")[0] >= 90                       # as long as the guide says
    if "Hill Point" in names(m):
        assert at(m, "Hill Point")[0] >= 16 * 60 + 30


def test_the_morning_is_not_left_empty():
    for days in ((FRI,), (MON,), (FRI, SAT)):
        for m in made(days):
            assert m.plan.visits[0].start <= 10 * 60 + 30 and m.plan.visits[0].stop.kind != "meal"


def test_the_rainy_one_of_two_days_gets_the_places_under_a_roof():
    wx = {"2026-12-25": {"min_c": 12, "max_c": 27, "rain_pct": 0}, "2026-12-26": {"min_c": 14, "max_c": 22, "rain_pct": 80}}
    dry, wet = made((FRI, SAT), town(weather=wx))
    assert (dry.day, wet.day) == (FRI, SAT)
    assert "City Museum" in names(wet) and {"Hill Point", "Rose Garden"} <= set(names(dry))
    assert not {"Hill Point", "Rose Garden", "Lake Garden"} & set(names(wet))


def test_the_same_place_from_two_sources_is_one_stop():
    assert len(draft._once([place(21, "Ramshej Fort", "heritage", 1.0), place(22, "Ramshej", "viewpoint", 1.1), place(23, "Lingmala Falls", "sight", 4),
                            place(24, "Lingmala Waterfalls", "nature", 4.6), place(25, "राम मंदिर", "religious", 7), place(26, "गणपती मंदिर", "religious", 7.2)], {})) == 4
    twice = [*PLACES, place(11, "Old  fort", "sight", 1.2, popularity=0.9)]
    assert sum(n.lower().split() == ["old", "fort"] for n in names(made(town_=town(twice))[0])) == 1


def test_a_museum_that_is_closed_that_day_is_left_out_and_the_reason_told_when_they_named_it():
    assert "City Museum" in names(made(FRI)[0]) and "City Museum" not in names(made(MON)[0])
    m = made(MON, town(named={3}))[0]
    assert "City Museum" not in names(m) and any("City Museum" in n["text"] and "closed on Mondays" in n["text"] for n in m.notes)


def test_the_day_is_built_around_their_trip():
    station = Spot(name="Pune Junction", city="Pune", lat=LAT + 0.01, lng=LNG + 0.02)
    trip = Plan(items=[
        Item(id="h", kind="stay", place=Spot(name="Hotel Aurora", city="Pune", lat=LAT - 0.01, lng=LNG), start="2026-12-24", end="2026-12-25"),
        Item(id="v", kind="visit", place=Spot(name="River Palace", city="Pune", lat=PLACES[1].lat, lng=PLACES[1].lng, place_id=2),
             start="2026-12-25T11:00", end="2026-12-25T12:00"),
        Item(id="t", kind="travel", mode="train", number="12127", origin=station, to=Spot(name="Mumbai", lat=19.07, lng=72.87),
             start="2026-12-25T17:40", end="2026-12-25T21:00"),
        Item(id="w", kind="visit", place=Spot(name="Ganesh Temple", city="Pune", lat=PLACES[4].lat, lng=PLACES[4].lng, place_id=5),
             start="2026-12-27")])
    m = made(FRI, plan=trip)[0]
    assert at(m, "River Palace") == (11 * 60, 12 * 60)                             # as it stands in the trip
    assert names(m)[-1] == "Pune Junction" and at(m, "Pune Junction")[1] == 17 * 60 + 40 and at(m, "Pune Junction")[0] <= 17 * 60 + 15
    assert "Ganesh Temple" not in names(m)                                         # they see it on Sunday
    assert m.here == (LAT - 0.01, LNG)
    shown = draft.card(town(), [m])
    assert [s.get("fixed") for s in shown["stops"] if s["name"] in ("River Palace", "Pune Junction")] == [True, True]


def test_a_day_of_arrival_begins_after_the_arrival():
    trip = Plan(items=[Item(id="t", kind="travel", mode="flight", origin=Spot(name="Delhi", lat=28.6, lng=77.2), start="2026-12-25T08:00",
                            to=Spot(name="Pune Airport", city="Pune", lat=LAT + 0.05, lng=LNG + 0.06), end="2026-12-25T10:15")])
    m = made(FRI, plan=trip)[0]
    assert m.plan.visits[0].start >= 11 * 60


def test_an_earlier_plan_from_the_chat_makes_way():
    trip = Plan(items=[Item(id="day_2026-12-25_p5", kind="visit", place=Spot(name="Ganesh Temple", lat=PLACES[4].lat, lng=PLACES[4].lng,
                                                                             place_id=5), start="2026-12-25T09:00", source="saarthi")])
    m = made(FRI, plan=trip)[0]
    assert m.replaces == ["day_2026-12-25_p5"] and not any(v.stop.at for v in m.plan.visits)


def test_wishes_pace_and_what_they_do_not_want():
    temples = made(wishes="temples")[0]
    assert {"Ganesh Temple", "Shiva Temple"} <= set(names(temples))
    easy, full = made(pace="easy")[0], made(pace="full")[0]
    places_in = lambda m: [v for v in m.plan.visits if v.stop.kind != "meal"]  # noqa: E731
    assert len(places_in(easy)) == 3 < len(places_in(full))
    assert "Old Fort" not in names(made(without=["old fort"])[0])


def test_a_wet_day_is_spent_under_a_roof():
    wet = town(weather={FRI.isoformat(): {"rain_pct": 85, "max_c": 27, "min_c": 20, "icon": "rainy", "text": "Rain"}})
    m = made(town_=wet)[0]
    assert "City Museum" in names(m) and not {"Rose Garden", "Lake Garden", "Hill Point"} & set(names(m))
    assert any("rain" in n["text"].lower() for n in m.notes)


def test_what_the_phone_gets():
    seen = place(11, "Clock Tower", "heritage", 0.6, 0.2, popularity=0.05, picture={"id": "0123456789abcdef", "by": "Asha K", "licence": "CC0", "page": None, "ratio": 1.5})
    c = draft.card(town([*PLACES, seen]), made(town_=town([*PLACES, seen])))
    assert {x["name"]: x["picture"]["by"] for x in c["more"] if x.get("picture")} == {"Clock Tower": "Asha K"}
    fort = next(s for s in c["stops"] if s["name"] == "Old Fort")
    assert fort["place_id"] == 1 and fort["ticket"] == "₹25" and fort["closes"] == "17:30" and fort["key"] == "p1"
    assert fort["start"] < fort["end"] and len(fort["start"]) == 5
    lunch = next(s for s in c["stops"] if s["name"] == "Lunch")
    assert lunch["kind"] == "break" and "lat" not in lunch                        # as apps before 3.3.8 know it
    assert c["date"] == "2026-12-25" and c["totals"]["cost"] == 25 and c["totals"]["places"] == sum("place_id" in s for s in c["stops"])
    assert all(s.get("travel_min") is None or s["km"] > 0 for s in c["stops"])
    two = draft.card(town(), made((FRI, SAT)))
    assert [d["date"] for d in two["days"]] == ["2026-12-25", "2026-12-26"] and two["stops"] == two["days"][0]["stops"]


def test_somebody_with_bad_knees_does_not_climb():
    steps = {2: [fact("accessibility.steps", "Two hundred steep steps lead up to it.")]}
    everybody, gentle = made(town_=town(facts=steps))[0], made(town_=town(facts=steps, named=set()), gentle=True, pace="easy", wishes="palace")[0]
    assert "River Palace" not in names(gentle) and "Old Fort" in names(gentle) and len(names(everybody)) > len(names(gentle))


def test_when_it_pours_their_own_walk_outside_makes_way():
    trip = Plan(items=[Item(id="b", kind="visit", place=Spot(name="Beach walk", city="Pune", lat=LAT, lng=LNG), start="2026-12-24T15:00", end="2026-12-24T17:00"),
                       Item(id="s", kind="visit", place=Spot(name="Puppet show", city="Pune", lat=LAT, lng=LNG), start="2026-12-24T18:00", end="2026-12-24T19:30")])
    m = made(NOW.date(), plan=trip, now=NOW.replace(hour=14, minute=30), wet=True)[0]
    assert "Beach walk" not in names(m) and "Puppet show" in names(m) and m.instead == [{"item_id": "b", "name": "Beach walk"}]
    assert "Beach walk" in names(made(NOW.date(), plan=trip, now=NOW.replace(hour=14, minute=30))[0])


def test_a_time_they_gave_for_the_place_they_named():
    m = made(town_=town(named={4}), named_at=17 * 60)[0]
    assert at(m, "Hill Point")[0] == 17 * 60
    early = made(town_=town(named={3}), named_at=8 * 60)[0]
    assert at(early, "City Museum")[0] == 8 * 60 and any("City Museum" in n["text"] and "8 am" in n["text"] for n in early.notes)


def test_lunch_when_they_want_it():
    m = made(at={"lunch": 14 * 60 + 30})[0]
    assert at(m, "Lunch")[0] == 14 * 60 + 30 and names(m).count("Lunch") == 1


def test_their_own_order_keeps_its_places_and_says_what_is_wrong():
    keys = ["lunch", "p3", "p4", "p1"]
    c = draft.card(town(), made(MON, order=keys, only=set(keys)))
    assert [s["key"] for s in c["stops"]] == keys and c["stops"][0]["name"] == "Breakfast"
    assert c["stops"][1]["warn"] == "Closed that day" and "warn" not in c["stops"][3]


def test_the_card_tells_a_length_they_chose_from_one_that_only_fills_the_day():
    show = Plan(items=[Item(id="s", kind="visit", place=Spot(name="Puppet show", city="Pune", lat=LAT, lng=LNG), start="2026-12-25T14:15", end="2026-12-25T15:15")])
    keys = ["p3", "p1", "t:s"]
    fort, chosen = (next(s for s in draft.card(town(), made(plan=show, order=keys, only=set(keys), stays=stays))["stops"] if s["key"] == "p1")
                    for stays in ({}, {"p1": 45}))
    assert (fort["start"], fort["end"], fort["usual"]) == ("11:45", "14:00", 90) and "stay" not in fort
    assert (chosen["start"], chosen["end"], chosen["stay"]) == ("11:45", "12:30", 45) and "usual" not in chosen


def test_a_booking_reached_late_keeps_its_own_time_on_the_card():
    show = Plan(items=[Item(id="s", kind="visit", place=Spot(name="Puppet show", city="Pune", lat=LAT, lng=LNG), start="2026-12-25T13:00", end="2026-12-25T14:00")])
    keys = ["p3", "p1", "t:s"]
    late = draft.card(town(), made(plan=show, order=keys, only=set(keys)))["stops"][-1]
    assert late["start"] > "13:00" and late["at"] == "13:00" and late["warn"] == "You would arrive late"
    assert "at" not in draft.card(town(), made(plan=show, order=keys[1:], only=set(keys[1:])))["stops"][-1]


def test_the_model_hears_what_does_not_work():
    keys = ["p3", "p1"]
    m = made(order=keys, only=set(keys), start=16 * 60)
    assert any("Old Fort" in line and "closed at that time" in line for line in draft.told(town(), m)["plan"])


def test_only_known_hours_are_called_closed():
    keys = ["p1", "p2", "p4", "dinner"]                                                  # the hours of 2 and 4 are only assumed
    warn = {s["key"]: s.get("warn") for s in draft.card(town(), made(order=keys, only=set(keys), start=17 * 60))["stops"]}
    assert warn == {"p1": "Closed at that time", "p2": "May be closed by then", "p4": "Dark by then", "dinner": None}


def test_dinner_waits_for_the_evening_when_it_is_last():
    keys = ["p3", "lunch", "p1", "dinner"]
    c = draft.card(town(), made(order=keys, only=set(keys)))
    assert c["stops"][-1]["name"] == "Dinner" and c["stops"][-1]["start"] == "19:00"


def test_two_days_show_nothing_twice():
    a, b = made((FRI, SAT))
    seen = [n for n in names(a) + names(b) if n not in ("Lunch", "Dinner")]
    assert len(seen) == len(set(seen)) >= 7


def test_a_day_that_is_over_is_said_and_not_planned():
    m = made(NOW.date(), now=NOW.replace(hour=21, minute=30))[0]
    assert not m.plan.visits and any("over" in n["text"] for n in m.notes)


def test_today_begins_from_now_and_where_they_are():
    m = made(NOW.date(), now=NOW.replace(hour=13, minute=20), here=(LAT, LNG))[0]
    assert m.plan.visits[0].start >= 13 * 60 + 30 and m.here == (LAT, LNG)


THU, TWO = date(2026, 12, 24), datetime(2026, 12, 24, 14, 0)


def booked(key, name, start, end, i=4):
    return Item(id=key, kind="visit", place=Spot(name=name, city="Pune", lat=PLACES[i].lat, lng=PLACES[i].lng), start=f"2026-12-24T{start}", end=f"2026-12-24T{end}")


def test_what_is_over_today_does_not_pull_the_day_into_the_past():
    train = Item(id="t", kind="travel", mode="train", origin=Spot(name="Pune Junction", city="Pune", lat=LAT, lng=LNG), to=Spot(name="Mumbai", lat=19.07, lng=72.87),
                 start="2026-12-24T09:10", end="2026-12-24T12:30")
    m = made(THU, plan=Plan(items=[booked("b", "Bank", "10:00", "11:30"), train]), now=TWO)[0]
    assert m.plan.visits and m.plan.visits[0].start >= 14 * 60 + 15 and not {"Bank", "Pune Junction"} & set(names(m))


def test_the_day_goes_on_where_and_when_something_booked_ends():
    m = made(THU, plan=Plan(items=[booked("b", "Puppet show", "13:30", "15:00", i=9)]), now=TWO, here=(LAT, LNG))[0]
    assert m.here == (PLACES[9].lat, PLACES[9].lng) and m.plan.visits[0].start >= 15 * 60 and "Puppet show" not in names(m)


def test_what_is_going_on_now_stands_in_the_day():
    show = Plan(items=[booked("b", "Puppet show", "13:30", "15:00", i=9)])
    stops = draft.card(town(), made(THU, plan=show, now=TWO))["stops"]
    assert [stops[0][k] for k in ("name", "start", "end", "fixed", "item_id")] == ["Puppet show", "13:30", "15:00", True, "b"] and stops[1]["start"] >= "15:00"
    # their own list has it after the fort: they are late for it, and it stays where they have it
    late = made(THU, plan=show, now=TWO, start=14 * 60, on_time=True, here=(LAT, LNG), order=["p1", "t:b"], only={"p1", "t:b"})[0]
    assert names(late) == ["Old Fort", "Puppet show"] and late.plan.visits[1].trouble == "late"


def test_what_has_begun_of_an_earlier_plan_stays_in_the_trip():
    trip = Plan(items=[Item(id=f"day_2026-12-24_p{i}", kind="visit", place=Spot(name=PLACES[i - 1].name, city="Pune", lat=PLACES[i - 1].lat, lng=PLACES[i - 1].lng, place_id=i),
                            start=f"2026-12-24T{h}", source="saarthi") for i, h in ((5, "09:00"), (3, "16:00"))])
    m = made(THU, plan=trip, now=TWO)[0]
    assert m.replaces == ["day_2026-12-24_p3"] and "Ganesh Temple" not in names(m)


def test_when_everything_known_is_on_other_days_that_is_said():
    trip = Plan(items=[Item(id=f"day_2026-12-26_p{p.id}", kind="visit", place=Spot(name=p.name, city="Pune", lat=p.lat, lng=p.lng, place_id=p.id),
                            start="2026-12-26T10:00", source="saarthi") for p in PLACES])
    m = made(FRI, plan=trip)[0]
    assert not any(v.stop.kind != "meal" for v in m.plan.visits) and any("other days" in n["text"] for n in m.notes)


def test_what_has_begun_stays_and_only_the_rest_is_planned():
    rows = [{"key": "p6", "place_id": 6, "name": "Rose Garden", "start": "09:30", "end": "10:30", "lat": 18.51, "lng": 73.86},
            {"key": "lunch", "kind": "break", "name": "Lunch", "start": "12:30", "end": "13:15"}]
    begun = {"stops": rows, "from": {"lat": LAT, "lng": LNG}}
    m = made(THU, now=TWO, begun=begun)[0]
    shown = draft.card(town(), [m])
    assert shown["stops"][:2] == rows and shown["from"] == {"lat": LAT, "lng": LNG}
    rest = shown["stops"][2:]
    assert rest and not {"p6", "lunch"} & {s["key"] for s in rest} and rest[0]["start"] >= "14:15" and rest[0]["wait_min"] >= 25
    assert "Rose Garden" in draft.told(town(), [m])["plan"][0] and "over" in draft.told(town(), [m])["plan"][0]
    late = made(THU, now=datetime(2026, 12, 24, 20, 10), begun=begun, order=[], only=set())[0]                # nothing is left of it, and it is still their day
    assert [s["name"] for s in draft.card(town(), [late])["stops"]] == ["Rose Garden", "Lunch"]


def test_the_next_step_keeps_its_time_while_it_stays_the_next():
    ask = {"now": datetime(2026, 12, 24, 14, 3), "here": (LAT, LNG), "order": ["p1", "p3"], "only": {"p1", "p3"}}
    on_time, late, asked_now = (at(made(THU, start=start, on_time=on, **ask)[0], "Old Fort")[0] for start, on in ((835, True), (800, True), (835, False)))
    assert on_time == 14 * 60 + 5 and late == asked_now >= 14 * 60 + 25                     # who could have been there by now is not on the way


def test_the_best_order_brings_no_meal_back_that_they_took_out():
    assert names(made(only={"p1", "p3", "p5"})[0]).count("Lunch") == 0 == names(made(only={"p1", "p3", "p5"})[0]).count("Dinner")
    assert "Lunch" in names(made(only={"p1", "p3", "p5", "lunch"})[0])


def test_no_meal_is_planned_that_they_do_not_want():
    assert "Dinner" in names(made(end=21 * 60)[0]) and "Dinner" not in names(made(end=21 * 60, without=["dinner"])[0])
    assert not {"Lunch", "Dinner"} & set(names(made(end=21 * 60, without=["meals"])[0]))


def test_places_they_name_are_found_in_their_words():
    named = lambda said: draft.named_in(said, PLACES, "Pune")  # noqa: E731
    assert named("I want to see Old Fort and the river palace tomorrow") == {1, 2}
    assert named("ganesh mandir kal") == {5}
    assert named("plan a day of temples and museums") == set() and named("plan tomorrow in Pune for me") == set()


def test_a_day_that_runs_late_says_what_it_leaves_out_and_why():
    keys = ["p8", "p1", "p5", "p4", "p3"]
    c = draft.card(town(), made(THU, now=datetime(2026, 12, 24, 15, 20), here=(LAT, LNG), order=keys, only=set(keys), fit=True, own={"p5"}))
    left = {x["key"]: x["text"] for x in c["left"]}
    assert {s["key"] for s in c["stops"]} | {*left} == {*keys} and "p5" not in left and not any("warn" in s for s in c["stops"])
    assert left["p3"] in ("Closed by then", "No time left")
    fits = draft.card(town(), made(THU, now=datetime(2026, 12, 24, 9, 0), here=(LAT, LNG), order=keys[:3], only=set(keys[:3]), fit=True))
    assert [s["key"] for s in fits["stops"]] == keys[:3] and "left" not in fits


def test_a_later_day_of_their_own_may_say_where_it_begins():
    first = draft.card(town(), made(here=(LAT + 0.05, LNG), order=["p1"], only={"p1"}))
    assert first["stops"][0]["travel_min"] > 5 and first["from"]["lat"] == LAT + 0.05
