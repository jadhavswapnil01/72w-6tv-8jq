"""What Saarthi makes of a day (server/intel/me): invented journeys that copy situations in which the app was wrong before."""
import math
import random
from datetime import datetime, timedelta

import pytest

from server.intel.me import naming
from server.intel.me.state import Seen, Town, Word, derive
from server.intel.me.timeline import Fix, Motion, Move, Stay, read
from server.intel.trips.plan import Plan

PUNE, GOA, CBE, OOTY = (18.5286, 73.8743), (15.2670, 73.9700), (10.9965, 76.9667), (11.4118, 76.6935)


def t(text: str) -> datetime:
    return datetime.fromisoformat(f"2026-12-{text}")


def off(p, east=0.0, north=0.0):
    return (p[0] + north / 111_320, p[1] + east / (111_320 * math.cos(math.radians(p[0]))))


def spot(name, p, **kw):
    return {"name": name, "lat": p[0], "lng": p[1], **kw}


def leg(id, a, b, start, end, mode="train", **kw):
    return {"id": id, "kind": "travel", "mode": mode, "from": spot(*a), "to": spot(*b), "start": start, "end": end, "locked": True, **kw}


def at_(p, start, end, every=10, acc=30):
    """The phone lies or strolls at [p]."""
    a, b = t(start), t(end)
    r = random.Random(start)
    return [Fix(a + timedelta(minutes=k), *off(p, r.uniform(-20, 20), r.uniform(-20, 20)), acc) for k in range(0, int((b - a).total_seconds() / 60) + 1, every)]


def way(a, b, start, end, every=3, acc=40):
    x, y = t(start), t(end)
    n = max(1, int((y - x).total_seconds() / 60 / every))
    return [Fix(x + (y - x) * k / n, a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n, acc) for k in range(n + 1)]


def plan(*items) -> Plan:
    return Plan(items=list(items))


def state(p, fixes, now, words=(), motions=(), **kw):
    return derive(p, Seen.of(list(fixes), list(motions), t(now)), list(words), **kw)


# ---- positions become stays and moves -------------------------------------------------------------------------------------

def test_a_quarter_of_an_hour_is_a_stay_and_a_jam_is_not():
    away = off(OOTY, 3000)
    ride = way(OOTY, away, "24T10:00", "24T10:12")
    parts = read(ride + at_(away, "24T10:15", "24T10:32", 5), [], t("24T10:33"))
    assert [type(p) for p in parts] == [Move, Stay] and parts[-1].open
    jam = [Motion(t("24T09:59"), "vehicle")]
    assert not any(isinstance(p, Stay) for p in read(ride + at_(away, "24T10:15", "24T10:32", 5), jam, t("24T10:33")))


def test_what_errs_or_comes_late_or_twice_changes_nothing():
    fixes = at_(OOTY, "24T09:00", "24T11:00")
    far = Fix(t("24T10:05"), *off(OOTY, 4000), 60)               # jumps far off, and is back with the next one
    rough = Fix(t("24T10:55"), *off(OOTY, 900, 700), 1500)       # by the cell towers
    once = read(fixes, [], t("24T11:00"))
    assert len(once) == 1 and once[0].minutes == 120
    again = read([rough, *reversed(fixes), far, *fixes], [], t("24T11:00"))
    assert [(p.start, p.end) for p in again] == [(p.start, p.end) for p in once]


def test_the_same_viewpoint_twice_gives_two_stays():
    down = off(OOTY, 2500)
    day = [*at_(OOTY, "24T06:00", "24T06:40"), *way(OOTY, down, "24T06:44", "24T07:00"), *at_(down, "24T07:05", "24T16:30"),
           *way(down, OOTY, "24T16:34", "24T16:50"), *at_(OOTY, "24T16:55", "24T18:10")]
    p = plan({"id": "v", "kind": "visit", "place": spot("Sunrise point", OOTY, category="viewpoint"), "start": "2026-12-24"})
    stays = [s for s in read(day, [], t("24T18:10")) if isinstance(s, Stay)]
    names = [naming.name(s, naming.of_plan(p)) for s in stays]
    assert [n.spot.item if n else None for n in names] == ["v", None, "v"]


def test_the_planned_garden_wins_over_the_shop_next_to_it():
    garden, shop, here = OOTY, off(OOTY, 100), off(OOTY, 60)
    p = plan({"id": "g", "kind": "visit", "place": spot("Botanical garden", garden, category="park"), "start": "2026-12-24T10:00"})
    s = read(at_(here, "24T10:05", "24T10:45"), [], t("24T10:45"))[0]
    known = [naming.Spot("Tea shop", *shop, category="food")]
    n = naming.name(s, [*naming.of_plan(p), *known])
    assert n.spot.item == "g" and n.sure > 0.8
    alone = naming.name(s, known)
    assert alone.sure < naming.SURE                              # one small shop near by does not make it that shop


# ---- journeys -------------------------------------------------------------------------------------------------------------

def test_a_waitlisted_ticket_is_not_a_journey_while_the_phone_is_still_in_town():
    p = plan(leg("goa", ("Pune Junction", PUNE), ("Madgaon", GOA), "2026-12-23T22:00", "2026-12-24T09:00", status="waitlist"),
             {"id": "f", "kind": "visit", "place": spot("Fort Aguada", (15.4920, 73.7737)), "start": "2026-12-24T16:00"})
    s = state(p, at_(off(PUNE, 2500), "23T20:00", "24T12:00", 15), "24T12:00", town=Town("Pune", *PUNE))
    assert s.phase in ("town", "place") and s.town.name == "Pune" and s.leg.state == "unclear"
    assert s.ask[0].kind == "ticket" and s.ask[0].item == "goa"
    s = state(p, [], "24T02:00")                                 # and with nothing seen at all it is not claimed either
    assert s.phase != "journey" and s.ask[0].kind == "ticket"


def test_a_train_at_two_in_the_night_is_what_comes_next_this_evening():
    p = plan(leg("ticket", ("Goa", GOA), ("Pune Junction", PUNE), "2026-12-23T10:00", "2026-12-23T20:00", mode="bus"),
             {"id": "someday", "kind": "visit", "place": spot("Garden", OOTY), "start": "2026-12-24", "end": "2026-12-27"},
             leg("night", ("Pune Junction", PUNE), ("Coimbatore", CBE), "2026-12-25T02:00", "2026-12-25T21:00"))
    s = state(p, at_(off(PUNE, 2500), "24T09:00", "24T19:50", 15), "24T19:50", town=Town("Pune", *PUNE))
    assert s.next.item == "night" and s.next.leave_by and not [a for a in s.ask if a.kind in ("stay", "sleeps_here")]


def test_a_phone_that_is_off_on_the_train():
    p = plan(leg("t", ("Pune Junction", PUNE), ("Madgaon", GOA), "2026-12-24T08:00", "2026-12-24T17:00"))
    seen = way(off(PUNE, 6000), PUNE, "24T07:00", "24T07:25") + at_(PUNE, "24T07:28", "24T07:50", 4)
    s = state(p, seen, "24T07:15")
    assert s.phase == "to_station" and s.next.item == "t"
    assert state(p, seen, "24T07:50").phase == "waiting"
    s = state(p, seen, "24T12:30")
    assert s.phase == "journey" and s.sure > 0.85 and s.leg.part == 0.5 and not s.ask
    s = state(p, seen, "24T17:30")
    assert s.phase == "journey" and s.sure < 0.75                # trains are late
    s = state(p, seen, "24T18:00")
    assert s.leg.state == "arrived" and s.leg.sure < 0.7 and s.ask[0].kind == "arrived"


def test_a_night_train_is_one_journey_across_midnight():
    p = plan(leg("n", ("Coimbatore Junction", CBE), ("Pune Junction", PUNE), "2026-12-24T23:50", "2026-12-25T18:00"))
    half = ((CBE[0] + PUNE[0]) / 2, (CBE[1] + PUNE[1]) / 2)
    ride = at_(CBE, "24T23:20", "24T23:48", 4) + way(CBE, half, "24T23:52", "25T09:00", 20, 400)
    s = state(p, ride, "25T09:05")
    assert s.phase == "journey" and s.sure > 0.9 and 0.4 < s.leg.part < 0.6
    s = state(p, ride + way(half, off(PUNE, 300), "25T09:20", "25T18:40", 20, 60), "25T18:45")
    assert s.phase == "arriving" and s.leg.state == "arrived"


def test_a_late_train_is_waited_for_and_a_missed_one_is_asked_about():
    p = plan(leg("t", ("Pune Junction", PUNE), ("Madgaon", GOA), "2026-12-24T08:00", "2026-12-24T17:00"))
    s = state(p, at_(PUNE, "24T07:30", "24T09:10", 8), "24T09:10")
    assert s.phase == "waiting"                                  # still on the platform an hour later: the train is late
    s = state(p, at_(off(PUNE, 2000), "24T07:00", "24T10:30", 10), "24T10:30")
    assert s.leg.state == "unclear" and s.phase != "journey" and s.ask[0].kind == "aboard"
    s = state(p, at_(off(PUNE, 2000), "24T07:00", "24T10:30", 10), "24T10:30", [Word(t("24T10:20"), "missed", "t")])
    assert s.leg is None or s.leg.state == "missed"
    assert not s.ask or s.ask[0].kind != "aboard"


def test_ways_nobody_planned():
    ride = at_(OOTY, "24T09:00", "24T10:00") + way(OOTY, CBE, "24T10:05", "24T12:00", 4)
    s = state(plan({"id": "v", "kind": "visit", "place": spot("Lake", off(OOTY, 900)), "start": "2026-12-24"}), ride, "24T11:30")
    assert s.phase == "journey" and s.leg is None and s.moving.by == "road" and s.moving.kmh > 25


# ---- days and nights ------------------------------------------------------------------------------------------------------

def day_in_ooty():
    hotel, garden, lake = off(OOTY, 1500), OOTY, off(OOTY, -1800)
    p = plan({"id": "h", "kind": "stay", "place": spot("Hill View", hotel), "start": "2026-12-23", "end": "2026-12-25", "locked": True},
             {"id": "g", "kind": "visit", "place": spot("Botanical garden", garden, category="park"), "start": "2026-12-24T10:00", "end": "2026-12-24T12:00"},
             {"id": "l", "kind": "visit", "place": spot("Lake", lake, category="lake"), "start": "2026-12-24T14:00", "end": "2026-12-24T16:00"},
             {"id": "m", "kind": "visit", "place": spot("Tea museum", off(OOTY, 0, 4000)), "start": "2026-12-25T10:00"})
    seen = (at_(hotel, "23T21:00", "24T09:40") + way(hotel, garden, "24T09:42", "24T09:55") + at_(garden, "24T09:58", "24T12:20")
            + way(garden, hotel, "24T12:24", "24T12:40") + at_(hotel, "24T12:42", "25T00:30"))
    return p, [f for f in seen]


def upto(fixes, now):
    return [f for f in fixes if f.at <= t(now)]


def test_a_day_with_what_was_done_and_what_was_missed():
    p, seen = day_in_ooty()
    s = state(p, upto(seen, "24T11:00"), "24T11:00", town=Town("Ooty", *OOTY))
    assert s.phase == "place" and s.place.item == "g" and s.today[0].state == "now" and s.next.item == "l"
    assert any("10" in w.text or "09:5" in w.text for w in s.because) and s.tonight.item == "h"
    s = state(p, upto(seen, "24T17:00"), "24T17:00")
    assert [(d.item, d.state) for d in s.today] == [("g", "done"), ("l", "missed")]
    assert s.today[0].start.hour == 9 and s.today[0].end.hour == 12
    s = state(p, upto(seen, "24T17:00"), "24T17:00", [Word(t("24T16:30"), "skipped", "l")])
    assert s.today[1].state == "skipped"


def test_half_past_midnight_is_still_tonight():
    p, seen = day_in_ooty()
    s = state(p, seen, "25T00:30")
    assert s.phase == "night" and s.place.item == "h" and s.tonight.item == "h"
    assert {d.item for d in s.today} == {"g", "l"} and s.next.item == "m"


def test_an_old_position_is_not_the_present():
    p, seen = day_in_ooty()
    early = upto(seen, "24T09:30")
    s = state(p, early, "24T12:30")                              # three hours later, nothing new: half as sure
    assert 0.4 < s.position.sure < 0.55
    lies = [Motion(t("24T05:00") + timedelta(minutes=30 * k), "still") for k in range(16)]
    s = state(p, early, "24T12:30", motions=lies)                # but it says that it lies still, last at half past twelve
    assert s.position.sure > 0.9 and s.place.item == "h"
    s = state(p, early, "24T12:30", motions=[*lies, Motion(t("24T11:10"), "walk"), Motion(t("24T11:20"), "still")])
    assert s.position.sure < 0.75                                # they walked since: who knows where to
    s = state(p, upto(seen, "24T09:50"), "24T11:00")             # last seen on the way: that says little after an hour
    assert s.position.sure < 0.1 and s.phase == "place" and s.sure <= 0.5 and s.because[0].by == "plan"


def test_the_trip_is_over_when_they_say_so_or_are_home():
    p = plan(leg("a", ("Pune Junction", PUNE), ("Madgaon", GOA), "2026-12-20T22:00", "2026-12-21T09:00"),
             leg("b", ("Madgaon", GOA), ("Pune Junction", PUNE), "2026-12-24T07:00", "2026-12-24T18:00"))
    home = off(PUNE, 5000, 2000)
    s = state(p, way(GOA, PUNE, "24T07:10", "24T18:05", 20, 80) + at_(home, "24T18:40", "24T20:00"), "24T20:00")
    assert s.phase == "over"
    done = plan({"id": "v", "kind": "visit", "place": spot("Beach", GOA), "start": "2026-12-24T09:00", "end": "2026-12-24T11:00"},
                leg("b", ("Madgaon", GOA), ("Pune Junction", PUNE), "2026-12-24T16:00", "2026-12-25T03:00"))
    said = [Word(t("24T12:00"), "over")]
    assert state(done, at_(off(GOA, 3000), "24T11:00", "24T12:10"), "24T12:10", said).phase == "over"
    s = state(done, at_(GOA, "24T15:00", "24T15:30", 5), "24T15:30", said)
    assert s.phase == "waiting" and s.leg.item == "b"            # "the trip is over, train at 4": the train still counts


def test_what_they_say_counts_until_they_are_elsewhere():
    p, seen = day_in_ooty()
    cafe = off(OOTY, 400, 300)
    said = [Word(t("24T12:50"), "here", None, "Cafe Coffee", *cafe)]
    assert state(p, upto(seen, "24T12:20"), "24T12:55", said).place.name == "Cafe Coffee"
    s = state(p, upto(seen, "24T13:30"), "24T13:30", said)       # the phone is at the hotel by now, 1.1 km off
    assert s.place.name == "Hill View"


@pytest.mark.parametrize("now,ask", [("24T11:00", None), ("24T13:10", "stay"), ("24T21:40", "sleeps_here")])
def test_where_they_sleep_is_asked_when_nobody_knows(now, ask):
    p = plan({"id": "v", "kind": "visit", "place": spot("Garden", OOTY), "start": "2026-12-24T09:00", "end": "2026-12-24T10:00"},
             {"id": "w", "kind": "visit", "place": spot("Lake", off(OOTY, 4000)), "start": "2026-12-25T09:00"})
    kinds = [a.kind for a in state(p, at_(off(OOTY, 2000), "24T08:00", now), now).ask]
    assert (ask in kinds) if ask else not {"stay", "sleeps_here"} & set(kinds)


def test_nothing_known_is_said_so():
    assert state(None, [], "24T10:00").phase == "none"
    s = state(plan({"id": "v", "kind": "visit", "place": spot("Garden", OOTY), "start": "2026-12-28T09:00"}), [], "24T10:00")
    assert s.phase == "before"
    p, _ = day_in_ooty()
    s = state(p, [], "24T18:00", plan_town="Ooty")
    assert s.phase == "town" and s.sure <= 0.5 and s.town.name == "Ooty" and len(str(s.wire())) < 3000
