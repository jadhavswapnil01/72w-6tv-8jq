"""What a chat message says about the journey, and the state as the chat reads it (server/intel/me/talk.py, words.py)."""
import asyncio
from datetime import timedelta

import pytest
from test_me_state import CBE, GOA, OOTY, PUNE, at_, leg, off, plan, spot, state, t, way

from server.intel.me import talk, words
from server.intel.me.state import Word
from server.intel.trips.plan import moment

TRAIN = leg("t", ("Pune Junction", PUNE), ("Madgaon", GOA), "2026-12-24T10:00", "2026-12-24T22:00", number="11099")
LAKE = {"id": "l", "kind": "visit", "place": spot("Ooty Lake", OOTY, category="lake"), "start": "2026-12-24T10:00", "end": "2026-12-24T12:00"}
GARDEN = {"id": "g", "kind": "visit", "place": spot("Botanical Garden", off(OOTY, 2500), category="park"), "start": "2026-12-24T14:00"}


@pytest.mark.parametrize("text, what, by", [
    ("We reached!", "arrived", None),
    ("ok we have finally reached the hotel, now lunch", "arrived", None),
    ("Just landed. What now?", "arrived", None),
    ("hum pahunch gaye", "arrived", None),
    ("हम पहुँच गए", "arrived", None),
    ("आम्ही पोहोचलो", "arrived", None),
    ("We missed the train, what should we do?", None, None),            # one sentence with a question: the tap asks
    ("We missed our morning train. What should we do?", "missed", "train"),
    ("yaar train chhoot gayi", "missed", "train"),
    ("ट्रेन छूट गई", "missed", "train"),
    ("I'm on the bus now", "aboard", "bus"),
    ("we boarded the train", "aboard", "train"),
    ("Our trip is over, thank you", "over", None),
    ("when we reached there last year it was closed", None, None),
    ("Have we reached?", None, None),
    ("what if we missed the train", None, None),
    ("we haven't reached yet", None, None),
    ("hum abhi nahi pahunche", None, None),
    ("how do I get to the lake", None, None),
    ("The trip is not over", None, None),
    ("I missed the food of my home", None, None),
    ("we reached an agreement about dinner yesterday", None, None),
])
def test_only_plain_statements_about_now_count(text, what, by):
    assert talk.says(text)[:2] == (what, by)


def heard(text, st, p):
    return asyncio.run(talk.heard(text, st, p))


def test_what_they_say_finds_its_place_in_the_plan():
    p = plan(TRAIN)
    st = state(p, at_(PUNE, "24T09:00", "24T11:30"), "24T11:35")
    assert heard("We missed the train.", st, p) == {"what": "missed", "item": "t"}
    assert heard("We missed the flight.", st, p) is None                 # there is none
    early = state(p, at_(PUNE, "24T08:00", "24T09:00"), "24T09:00")
    assert heard("We reached", early, p) is None                         # that train has not left: they mean something else
    day = plan(LAKE, GARDEN)
    st = state(day, at_(off(OOTY, 900), "24T10:00", "24T10:10"), "24T10:12")
    assert heard("we reached Ooty lake", st, day)["item"] == "l"
    assert heard("we reached", st, day) is None
    assert heard("we reached", st, None) is None


def test_the_plan_does_not_put_them_on_a_train_they_missed():
    p = plan(TRAIN)
    now = t("24T12:00")
    m = moment(p, now)
    assert m.travelling
    st = state(p, at_(PUNE, "24T09:00", "24T11:55"), "24T12:00", [Word(t("24T11:50"), "missed", "t")])
    assert not words.fits(m, st).travelling
    assert "They are not on" in " ".join(words.lines(st, p))
    st = state(p, way(PUNE, GOA, "24T10:05", "24T21:50")[:40], "24T12:00")
    line = words.lines(st, p)[0]
    assert words.fits(m, st).travelling and "on the way to Madgaon" in line and "%" in line


def test_what_was_seen_already_is_not_still_to_come():
    p = plan(LAKE, GARDEN)
    fixes = at_(OOTY, "24T09:00", "24T10:40") + at_(off(OOTY, 2500), "24T11:00", "24T11:28")
    st = state(p, fixes, "24T11:30")
    m = words.fits(moment(p, t("24T11:30")), st)
    assert [it.id for it in m.on] == ["g"] and m.today == []             # at the garden before its time, the lake is behind them
    text = " ".join(words.lines(st, p))
    assert "at Botanical Garden since 11:00" in text and "been to Ooty Lake" in text


def test_only_a_plan_is_not_told_as_seen():
    p = plan(LAKE)
    st = state(p, [], "24T10:30")
    assert st.phase == "place" and words.where(st) is None
    assert words.fits(moment(p, t("24T10:30")), st).on
    assert timedelta(0) == t("24T10:30") - st.at and CBE
