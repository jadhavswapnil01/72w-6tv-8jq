"""A day worked out by code (server/intel/plans/day.py), and which day somebody means (when.py). The places are invented."""
import random
from dataclasses import replace
from datetime import date, datetime

import pytest

from server.intel.plans import day as day_mod
from server.intel.plans.day import Stop, best, in_order, ride

NINE, SIX = 9 * 60, 18 * 60
HOTEL = (18.520, 73.850)
WHOLE = ((8 * 60, 19 * 60),)


def at(key, north=0.0, east=0.0, **more):
    """A place that many kilometres from the hotel."""
    more = {"open": WHOLE, "stay": 60, "value": 0.6, **more}
    return Stop(key=key, name=key, lat=HOTEL[0] + north / 111, lng=HOTEL[1] + east / 105, **more)


def names(day):
    return [v.stop.key for v in day.visits]


def visit(day, key):
    return next(v for v in day.visits if v.stop.key == key)


def holds(day, start, end, here=HOTEL):
    """Every rule a day must keep: open doors, time for every way, nothing twice, nothing outside the day."""
    t, pos, seen = start, here, set()
    for v in day.visits:
        assert v.stop.key not in seen
        seen.add(v.stop.key)
        way = ride(pos, (v.stop.lat, v.stop.lng)).minutes if v.stop.lat is not None and pos else 0
        assert v.start >= t + way, f"{v.stop.key} at {v.start} cannot be reached: free at {t}, {way} min away"
        assert v.end <= end and v.end > v.start
        if v.stop.open is not None and v.stop.at is None:
            assert any(a <= v.start and v.end <= b for a, b in v.stop.open), f"{v.stop.key} is closed then"
        if v.stop.lat is not None:
            pos = (v.stop.lat, v.stop.lng)
        t = v.end


def test_a_day_keeps_to_open_doors_ways_and_lunch():
    places = [at("fort", 0.5, open=((9 * 60, 17 * 60 + 30),), value=1.0, stay=90), at("caves", 1.2, 0.4, open=(), value=0.9),
              at("temple", -0.6, 1.0, open=((330, 750), (960, 1260)), stay=40), at("museum", 1.0, -1.5, open=((600, 1020),), stay=90),
              at("garden", -2.5, 0.5, value=0.5), at("palace", 3.0, 4.0, value=0.8, stay=75)]
    d = best(places, NINE, SIX, here=HOTEL)
    holds(d, NINE, SIX)
    assert "caves" not in names(d) and ("caves", "closed") in [(s.key, why) for s, why in d.left]
    assert {"fort", "museum", "palace"} <= set(names(d))
    assert 12 * 60 <= visit(d, "lunch").start <= 14 * 60 + 30


def test_an_evening_has_dinner_and_a_short_morning_has_no_meal():
    places = [at("market", 1, value=0.7, open=((600, 1320),)), at("ghat", 2, value=0.7, open=((300, 1380),))]
    assert "dinner" in names(best(places, 17 * 60, 22 * 60, here=HOTEL))
    assert not {"lunch", "dinner"} & set(names(best(places, 9 * 60, 11 * 60 + 30, here=HOTEL)))


def test_the_train_is_caught():
    train = at("train", 0, 3, at=17 * 60 + 15, stay=25, open=None)
    places = [at(f"p{i}", i * 0.8, -i * 0.5, value=0.9) for i in range(1, 7)]
    d = best([*places, train], NINE, 17 * 60 + 40, here=HOTEL)
    holds(d, NINE, 17 * 60 + 40)
    assert names(d)[-1] == "train" and visit(d, "train").start == 17 * 60 + 15 and len(d.visits) >= 5


def test_a_hole_in_the_morning_is_a_longer_sleep():
    temple = Stop("t", "Temple", 18.52, 73.85, stay=75, open=((360, 750),))
    fort = Stop("f", "Fort", 18.525, 73.85, stay=150, open=((780, 1050),))
    day = best([temple, fort], 570, 1230, most=3, lie_in=90)
    assert day.visits[0].start >= 600 and day.visits[0].end <= 750 and all(v.wait <= 30 for v in day.visits[:3])
    assert best([temple, fort], 570, 1230, most=3, lie_in=0).visits[0].start == 570


def test_a_viewpoint_is_seen_at_sunset_and_a_garden_not_in_the_midday_heat():
    hill = at("hill", 2, value=0.7, stay=45, suits=((17 * 60, 18 * 60 + 15, 0.5),))
    garden = at("garden", 1, value=0.6, suits=((12 * 60, 16 * 60, -0.4),))
    d = best([hill, garden, at("museum", 1.5, 0.5), at("palace", 0.5, 0.5)], NINE, SIX + 30, here=HOTEL)
    assert visit(d, "hill").start >= 16 * 60 + 45
    assert not 12 * 60 <= visit(d, "garden").start < 15 * 60 + 30


def test_what_they_named_is_in_the_day_or_the_reason_is_given():
    far = at("far fort", 24, 10, value=0.3, stay=120, must=True)
    late = at("night show", 1, must=True, open=((20 * 60, 22 * 60),))
    others = [at(f"p{i}", i * 0.3, value=1.0) for i in range(1, 9)]
    d = best([*others, far, late], NINE, SIX, here=HOTEL)
    holds(d, NINE, SIX)
    assert "far fort" in names(d)
    assert [(s.key, why) for s, why in d.left if s.must] == [("night show", "hours")]


def test_a_day_is_not_five_temples():
    temples = [at(f"temple{i}", i * 0.3, value=0.8, stay=45, kind="religious") for i in range(6)]
    d = best([*temples, at("museum", 1, 1, value=0.6, kind="museum"), at("park", 1, -1, value=0.55, kind="park")], NINE, SIX,
             here=HOTEL)
    assert {"museum", "park"} <= set(names(d))


def test_no_more_stops_than_the_pace_allows():
    places = [at(f"p{i}", i * 0.3, stay=30) for i in range(12)]
    count = lambda **pace: sum(k.startswith("p") for k in names(best(places, NINE, SIX, here=HOTEL, **pace)))  # noqa: E731
    assert count(most=3, spare=0) == 3 and count(most=3) == 4                      # one more where the day has a hole
    long = [at(f"p{i}", i * 0.3, stay=150) for i in range(6)]
    assert sum(k.startswith("p") for k in names(best(long, NINE, SIX, here=HOTEL, most=3))) == 3


def test_the_day_found_is_as_good_as_the_best_of_all_days():
    rng = random.Random(7)
    lost = []
    for _ in range(40):
        places = [at(f"p{i}", rng.uniform(-6, 6), rng.uniform(-6, 6), value=rng.uniform(0.3, 1.1), stay=rng.choice((30, 45, 60, 90, 120)),
                     kind=rng.choice(("museum", "religious", "park")),
                     open=rng.choice((WHOLE, ((600, 1020),), ((330, 750), (960, 1260)), ((540, 780),))),
                     suits=rng.choice(((), ((1020, 1095, 0.4),)))) for i in range(6)]
        found, every = best(places, NINE, SIX, here=HOTEL), best(places, NINE, SIX, here=HOTEL, wide=0)
        holds(found, NINE, SIX)
        lost.append(1 - found.score / every.score)
    assert max(lost) < 0.04 and sum(lost) / len(lost) < 0.005, sorted(lost)[-6:]


def test_a_place_they_named_does_not_spoil_the_rest_of_the_day():
    rnd, lost = random.Random(11), []
    for _ in range(25):
        places = [at(f"s{i}", rnd.uniform(-4, 4), rnd.uniform(-4, 4), value=rnd.uniform(0.3, 1.2), stay=rnd.choice((45, 60, 90)),
                     open=(((o := rnd.choice((6, 9, 10))) * 60, (o + rnd.choice((6, 8, 11))) * 60),)) for i in range(7)]
        places[0] = replace(places[0], must=True)
        found, every = best(places, NINE, SIX, here=HOTEL, most=3), best(places, NINE, SIX, here=HOTEL, most=3, wide=0)
        assert "s0" in names(found) or "s0" not in names(every)
        lost.append(every.score - found.score)
    assert max(lost) < 0.05 and sum(lost) / len(lost) < 0.01, sorted(lost)[-6:]


def test_the_hours_before_a_booking_are_filled_as_well_as_they_can_be():
    rnd, lost = random.Random(3), []
    for _ in range(25):
        places = [at(f"s{i}", rnd.uniform(-4, 4), rnd.uniform(-4, 4), value=rnd.uniform(0.3, 1.2), stay=rnd.choice((45, 60, 90)),
                     open=(((o := rnd.choice((6, 9, 10))) * 60, (o + rnd.choice((6, 8, 11))) * 60),)) for i in range(7)]
        booked = at("ride", rnd.uniform(-3, 3), stay=60, at=rnd.choice((14, 15, 17)) * 60, must=True, value=1.0)
        found, every = (best([*places, booked], NINE, SIX, here=HOTEL, most=4, **more) for more in ({}, {"wide": 0}))
        lost.append(every.score - found.score)
    assert max(lost) < 0.05 and sum(lost) / len(lost) < 0.01, sorted(lost)[-6:]


def test_their_own_order_is_kept_and_what_does_not_fit_is_said():
    a, b = at("a", 1), at("b", 2, open=((11 * 60, 17 * 60),))
    shut, late = at("c", 1, open=()), at("d", 3, open=((8 * 60, 13 * 60),), stay=90)
    d = in_order([a, b, shut, late], NINE, SIX, here=HOTEL)
    assert names(d) == ["a", "b", "c", "d"]
    assert visit(d, "b").start == 11 * 60 and visit(d, "b").wait > 0
    assert [v.trouble for v in d.visits] == [None, None, "closed", "hours"]


def test_free_time_becomes_a_longer_stay_unless_they_chose_how_long():
    fort, ride_ = at("fort", 1, stay=90), at("ride", 2, stay=60, at=12 * 60)
    for work in (best, in_order):
        longer, chosen = work([fort, ride_], NINE, SIX, here=HOTEL), work([replace(fort, firm=True), ride_], NINE, SIX, here=HOTEL)
        assert visit(longer, "fort").end - visit(longer, "fort").start > 90 and visit(longer, "ride").start == 12 * 60
        assert visit(chosen, "fort").end - visit(chosen, "fort").start == 90
        assert visit(longer, "ride").wait < visit(chosen, "ride").wait


def test_road_times_that_are_known_are_used():
    a, b = at("a", 1), at("b", 2)
    slow = {((a.lat, a.lng), (b.lat, b.lng)): day_mod.Way(55, 9.0, "drive")}
    d = in_order([a, b], NINE, SIX, here=HOTEL, way=lambda x, y: slow.get((x, y)) or ride(x, y))
    assert visit(d, "b").start >= visit(d, "a").end + 55 and visit(d, "b").way.km == 9.0


# ------------------------------------------------------------------------------------------------- which day they mean

WED_3AM, WED_10AM, WED_6PM = (datetime(2026, 12, 23, h, 10) for h in (3, 10, 18))
D = {n: date(2026, 12, n) for n in range(20, 32)}


@pytest.mark.parametrize("said, now, days, hours", [
    ("Plan tomorrow for me", WED_10AM, [24], None),
    ("plan my day", WED_10AM, [23], None),
    ("plan my day", WED_6PM, [24], None),                              # nobody plans a day that is over
    ("What should we do this evening?", WED_10AM, [23], (17 * 60, 22 * 60)),
    ("plan tonight", WED_6PM, [23], (18 * 60, 22 * 60 + 30)),
    ("plan friday", WED_10AM, [25], None),
    ("shaniwar ko plan banao", WED_10AM, [26], None),
    ("ravivarcha plan banva", WED_10AM, [27], None),
    ("a day with Shaniwar Wada and Raviwar Peth", WED_10AM, [23], None),            # places, not days
    ("शनिवार वाडा आणि पर्वती बघायची आहे", WED_10AM, [23], None),
    ("a plan for next wednesday", WED_10AM, [30], None),
    ("plan the weekend in Pune", WED_10AM, [26, 27], None),
    ("make a plan for 26 december", WED_10AM, [26], None),
    ("Dec 28 plan please", WED_10AM, [28], None),
    ("the day after tomorrow, half a day", WED_10AM, [25], (9 * 60, 13 * 60 + 30)),
    ("tomorrow afternoon", WED_10AM, [24], (12 * 60 + 30, 18 * 60)),
    ("tomorrow from 10 am to 4 pm", WED_10AM, [24], (600, 960)),
    ("tomorrow after 2 pm", WED_10AM, [24], (840, None)),
    ("tomorrow till 5 pm", WED_10AM, [24], (None, 1020)),
    ("I have 4 hours today", WED_10AM, [23], (610, 850)),
    ("plan 3 days in Hampi", WED_10AM, [24, 25, 26], None),
    ("kal ka plan bana do", WED_10AM, [24], None),
    ("parso ka plan", WED_10AM, [25], None),
    ("aaj shaam kya kare", WED_10AM, [23], (17 * 60, 22 * 60)),
    ("कल का प्लान बनाओ", WED_10AM, [24], None),
    ("उद्या काय करू", WED_10AM, [24], None),
    ("நாளை திட்டம்", WED_10AM, [24], None),
    ("plan 27-28 december", WED_10AM, [27, 28], None),
    ("plan christmas day", WED_10AM, [25], None),
    ("see the fort tomorrow between 10 and 4", WED_10AM, [24], (600, 960)),
    ("friday, starting at noon", WED_10AM, [25], (720, None)),
    ("plan my evening today, my train is at 9 pm", WED_10AM, [23], (1020, 1200)),
    ("tomorrow, back by 7 in the evening", WED_10AM, [24], (None, 1140)),
    ("plan tomorrow", WED_3AM, [24], None),
    ("plan today", WED_3AM, [23], None),
])
def test_which_day_they_mean(said, now, days, hours):
    from server.intel.plans.when import when_of
    w = when_of(said, now)
    assert [d.day for d in w.days] == days
    assert (w.start, w.end) == (hours or (None, None))


def test_a_day_that_was_not_named_is_known_as_a_guess():
    from server.intel.plans.when import when_of
    assert not when_of("make it slower", WED_10AM).said and when_of("plan friday", WED_10AM).said


def test_how_full_the_day_may_be():
    from server.intel.plans.when import pace_of
    assert [pace_of(x) for x in ("a relaxed day", "make it slower", "as much as possible", "plan a full day", "plan my day")] == [
        "easy", "easy", "full", None, None]


@pytest.mark.parametrize("said, rest", [
    ("Plan tomorrow for me", ""),
    ("Plan a day of temples and street food for tomorrow", "temples street food"),
    ("kal ka plan bana do", ""),
    ("Plan the rest of today", ""), ("Plan a day of rest", "rest"),
    ("please make a relaxed plan for friday with old forts", "old forts"),
    ("may I get a plan from 27 december", ""),
    ("kal kahan ghumne jaye", ""),
    ("நாளை மறுநாள்", ""),
])
def test_what_is_left_of_the_message_are_their_wishes(said, rest):
    from server.intel.plans.when import wishes
    assert wishes(said) == rest


# ------------------------------------------------------------------------------------------------- a day that runs late

def rest_of_day():
    """Four stops from noon on, as they were planned; the gate of the fort closes at five."""
    return [at("market", 0.6, value=0.5, stay=60), at("fort", 1.0, open=((540, 1020),), value=1.0, stay=90),
            at("garden", -1.0, 0.5, value=0.7, stay=60), at("shop", -1.2, 0.8, value=0.3, stay=45)]


def test_a_small_delay_only_moves_the_times():
    d = day_mod.fitted(rest_of_day(), 12 * 60 + 40, SIX + 60, here=HOTEL)
    assert names(d) == ["market", "fort", "garden", "shop"] and not d.left and not any(v.trouble for v in d.visits)
    holds(d, 12 * 60 + 40, SIX + 60)


def test_ninety_minutes_late_leaves_out_what_is_worth_least_and_says_so():
    d = day_mod.fitted(rest_of_day(), 14 * 60 + 20, SIX + 45, here=HOTEL)
    holds(d, 14 * 60 + 20, SIX + 45)
    assert {"fort", "garden", "market"} == set(names(d)) and [(s.key, why) for s, why in d.left] == [("shop", "time")]


def test_another_order_comes_before_leaving_something_out():
    d = day_mod.fitted(rest_of_day()[:3], 14 * 60 + 45, 20 * 60, here=HOTEL)
    holds(d, 14 * 60 + 45, 20 * 60)
    assert not d.left and names(d).index("fort") < names(d).index("market")


def test_what_is_booked_stays_also_when_they_are_late_for_it():
    train = at("train", 0, 6, at=17 * 60 + 30, stay=25, open=None)
    d = day_mod.fitted([*rest_of_day(), train], 15 * 60, 17 * 60 + 55, here=HOTEL)
    assert names(d)[-1] == "train" and visit(d, "train").start == 17 * 60 + 30 and "fort" in names(d) and visit(d, "train").trouble is None
    late = day_mod.fitted([at("shop", 1, value=0.3), train], 17 * 60 + 40, 17 * 60 + 55, here=HOTEL)
    assert names(late) == ["train"] and visit(late, "train").trouble == "late" and [s.key for s, _ in late.left] == ["shop"]


def test_a_day_that_runs_late_keeps_its_rules():
    rnd = random.Random(7)
    for _ in range(300):
        stops = [at(f"p{i}", rnd.uniform(-4, 4), rnd.uniform(-4, 4), stay=rnd.choice((30, 45, 60, 90)), value=rnd.uniform(0.2, 1),
                    open=rnd.choice((None, WHOLE, ((600, 1020),), ((540, 750), (960, 1200))))) for i in range(rnd.randint(1, 7))]
        start = rnd.randrange(10 * 60, 18 * 60, 5)
        d = day_mod.fitted(stops, start, 20 * 60, here=HOTEL)
        holds(d, start, 20 * 60)
        assert {*names(d)} | {s.key for s, _ in d.left} == {s.key for s in stops} and not any(v.trouble for v in d.visits)
