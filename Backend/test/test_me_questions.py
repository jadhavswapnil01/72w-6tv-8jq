"""When Saarthi asks something, and what an answer does (server/intel/me/questions.py).

    docker exec -w /app dtid_backend python -m pytest test/test_me_questions.py -q
"""
from datetime import datetime, timedelta

from server.intel.me import questions as q
from server.intel.me.state import Ask, Moving, Position, State, Where
from server.intel.trips.plan import Plan

DAY = datetime(2026, 11, 20)
PLAN = Plan(items=[{"id": "t", "kind": "travel", "mode": "train", "number": "16102", "status": "waitlist", "start": "2026-11-18T21:00",
                    "from": {"name": "Pune Junction"}, "to": {"name": "Coimbatore"}},
                   {"id": "l", "kind": "visit", "place": {"name": "Ooty Lake", "city": "Ooty"}, "start": "2026-11-20"},
                   {"id": "g", "kind": "visit", "place": {"name": "Botanical garden", "city": "Ooty"}, "start": "2026-11-21"}])


def st(hh, mm=0, *asks, phase="town", **kw):
    return State(at=DAY.replace(hour=hh, minute=mm), phase=phase, sure=0.8, town=Where(name="Ooty", sure=0.9), ask=[Ask(kind=k, item=i) for k, i in asks],
                 position=Position(lat=11.41, lng=76.70, acc=30, at=DAY.replace(hour=hh, minute=mm), sure=0.9), **kw)


def row(kind, hh, mm=0, *, item="", state="asked", day=DAY, pushed=True, answer=None, times=1):
    return q.Asked(kind=kind, item=item, day=day.date(), state=state, at=day.replace(hour=hh, minute=mm), pushed=pushed, answer=answer, times=times)


def pick(s, *rows):
    c = q.choose(s, PLAN, list(rows))
    return c and (c.kind, c.item)


def test_where_they_sleep_is_asked_at_one_and_once_more_at_six():
    s = st(13, 10, ("stay", None))
    assert pick(s) == ("stay", None) and pick(st(13, 10)) is None
    assert pick(st(14, 0, ("stay", None)), row("stay", 13, 10)) == ("stay", None)                       # still open: the same one stands
    assert pick(st(17, 0, ("stay", None)), row("stay", 13, 10)) is None                                 # passed over
    assert pick(st(18, 5, ("stay", None)), row("stay", 13, 10)) == ("stay", None)
    assert pick(st(17, 0, ("stay", None)), row("stay", 13, 10, state="answered", answer="undecided")) is None
    assert pick(st(18, 5, ("stay", None)), row("stay", 13, 10, state="answered", answer="undecided")) == ("stay", None)
    assert pick(st(20, 30, ("stay", None)), row("stay", 18, 5, state="answered", answer="undecided", times=2)) != ("stay", None)
    for said in ("friends", "travelling"):
        assert pick(st(21, 40, ("sleeps_here", None)), row("stay", 13, 10, state="answered", answer=said)) is None
    assert pick(st(21, 40, ("sleeps_here", None)), row("stay", 18, 5, state="answered", answer="undecided", times=2)) == ("sleeps_here", None)
    assert pick(st(22, 10, ("sleeps_here", None)), row("sleeps_here", 21, 40, state="answered", answer="out")) is None
    assert pick(st(23, 5, ("sleeps_here", None)), row("sleeps_here", 21, 40, state="answered", answer="out")) == ("sleeps_here", None)


def test_ignored_twice_rests_for_the_trip():
    before = [row("went", 15, item=i, day=DAY - timedelta(days=d)) for i, d in (("a", 1), ("b", 2))]
    s = st(17, 0, ("went", "l"))
    assert pick(s, before[0]) == ("went", "l")
    assert pick(s, *before) is None
    old = [row("went", 15, item=i, day=DAY - timedelta(days=30 + d)) for i, d in (("a", 1), ("b", 2))]
    assert pick(s, *old) == ("went", "l")                                                                # on another trip


def test_the_evening_before_a_time_is_asked():
    assert pick(st(19)) == ("time", "g") and pick(st(16)) is None and pick(st(21, 30)) is None
    assert pick(st(19), row("time", 18, 30, item="g", state="answered", answer="any")) is None
    assert pick(st(19, 0, ("went", "l"))) == ("went", "l")                                               # one at a time


def test_it_interrupts_only_when_it_is_worth_it():
    ask = lambda s, *rows: q.may_interrupt(s, q.choose(s, PLAN, list(rows)), list(rows))  # noqa: E731
    assert ask(st(13, 10, ("stay", None)))
    assert not ask(st(6, 30, ("arrived", "t"))) and not ask(st(22, 40, ("arrived", "t")))                # quiet hours
    assert not ask(st(13, 10, ("stay", None), moving=Moving(by="road", kmh=40)))                         # they may be driving
    assert ask(st(13, 10, ("stay", None), moving=Moving(by="walk", kmh=4)))
    assert not ask(st(14, 0, ("stay", None)), row("stay", 13, 10))                                       # asked already: it stands on Home
    assert not ask(st(13, 40, ("arrived", "t")), row("stay", 13, 10, state="answered"))                  # just asked something else
    four = [row("went", 8 + 2 * k, item=str(k), state="answered") for k in range(4)]
    assert not ask(st(18, 30, ("stay", None)), *four) and ask(st(18, 30, ("stay", None)), *four[:3])
    late = st(22, 15, ("sleeps_here", None))
    assert ask(late) and not ask(late, row("arrived", 22, 1, item="t", state="answered"))
    assert ask(st(16, 0, ("went", "l"))) and not ask(st(16, 0, ("went", "l")), row("arrived", 14, 30, item="t", state="answered"))   # small things wait


def test_what_is_asked_fits_a_notification():
    for kind, item in (("stay", None), ("sleeps_here", None), ("ticket", "t"), ("arrived", "t"), ("aboard", "t"), ("went", "l"), ("over", None), ("time", "g")):
        s = st(21, 40, (kind, item)) if kind != "time" else st(19)
        got = q.words(q.choose(s, PLAN, []), s, PLAN)
        assert got.kind == kind and 2 <= len(got.answers) <= 4 and len(got.text) <= 60 and all(len(a.label) <= 24 for a in got.answers), got
    assert q.choose(st(17, 0, ("went", "gone")), PLAN, []) is None                                       # no longer on the plan


def test_an_answer_changes_the_plan_and_back():
    s = st(21, 40, ("sleeps_here", None))
    c = q.change("sleeps_here", None, "yes", s)
    new = c.do(PLAN.model_copy(deep=True))
    stay = next(i for i in new.items if i.kind == "stay")
    assert (stay.start, stay.end, stay.place.lat, stay.place.city) == ("2026-11-20", "2026-11-21", 11.41, "Ooty") and "Ooty" in c.text
    assert not [i for i in q.undo(c.back)(new).items if i.kind == "stay"]
    c = q.change("ticket", "t", "confirmed", s)
    new = c.do(PLAN.model_copy(deep=True))
    assert new.items[0].status == "confirmed" and q.undo(c.back)(new).items[0].status == "waitlist"
    c = q.change("time", "g", "14:00", s)
    new = c.do(PLAN.model_copy(deep=True))
    assert new.items[2].start == "2026-11-21T14:00" and q.undo(c.back)(new).items[2].start == "2026-11-21"
    assert q.change("time", "g", "any", s) is None and q.change("ticket", "t", "waiting", s) is None and q.change("ticket", "x", "rac", s).do(new) is None


def test_a_waitlisted_ticket_is_asked_about_once_its_chart_is_made():
    plan = Plan(items=[{"id": "t", "kind": "travel", "mode": "train", "number": "16102", "status": "waitlist", "start": "2026-11-20T19:15",
                        "from": {"name": "Pune Junction"}, "to": {"name": "Coimbatore"}}])       # leaves 19:15: chart by 09:15
    assert q.choose(st(9, 20), plan, []) is None and q.choose(st(19, 15), plan, []) is None
    c = q.choose(st(9, 26, ("stay", None), phase="before"), plan, [])
    assert (c.kind, c.item) == ("ticket", "t") and q.may_interrupt(st(9, 26), c, [])
    asked = q.words(c, st(9, 26), plan)
    assert asked.line == "The chart is made" and [(a.word, a.open) for a in asked.answers][:2] == [("check", "rail"), ("confirmed", None)]
    assert q.choose(st(9, 40), plan, [row("ticket", 9, 26, item="t", state="answered", answer="waiting")]) is None
    plan.items[0].status = "confirmed"
    assert q.choose(st(9, 26), plan, []) is None
