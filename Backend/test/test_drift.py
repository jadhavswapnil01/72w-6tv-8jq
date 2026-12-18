"""Plan drift rules (server/intel/drift.py): running late and a missed stop, and the edits they propose.

    docker exec -w /app dtid_backend python -m pytest test/test_drift.py -q
"""
from datetime import datetime

from server.intel import drift
from server.intel.trips.plan import Item, Plan, Spot

OOTY_LAKE = Spot(name="Ooty Lake", lat=11.4093, lng=76.6955, city="Ooty")
BOTANICAL = Spot(name="Botanical Garden", lat=11.4176, lng=76.7110, city="Ooty")
DODDABETTA = Spot(name="Doddabetta Peak", lat=11.4015, lng=76.7360, city="Ooty")
COONOOR = (11.3530, 76.7959)


def visit(i, spot, start, end=None, locked=False):
    return Item(id=i, kind="visit", place=spot, start=start, end=end, locked=locked)


def plan():
    return Plan(items=[
        visit("a", OOTY_LAKE, "2026-12-21T10:00", "2026-12-21T11:30"),
        visit("b", BOTANICAL, "2026-12-21T13:00", "2026-12-21T14:30"),
        visit("c", DODDABETTA, "2026-12-22T09:00", "2026-12-22T10:30"),
    ])


def test_far_away_just_before_a_stop_is_running_late():
    late = drift.running_late(plan(), COONOOR, datetime(2026, 12, 21, 9, 50))
    assert late is not None and late.item.id == "a"
    assert late.minutes % 15 == 0 and late.minutes >= 30
    assert [e["id"] for e in late.edits] == ["a", "b"]
    assert late.edits[0]["to"]["start"] > "2026-12-21T10:00"


def test_close_by_is_not_late():
    assert drift.running_late(plan(), (11.4100, 76.6950), datetime(2026, 12, 21, 9, 50)) is None


def test_booked_stop_is_never_moved():
    p = plan()
    p.items[0].locked = True
    assert drift.running_late(p, COONOOR, datetime(2026, 12, 21, 9, 50)) is None


def test_missed_stop_moves_to_tomorrow_in_the_same_area():
    ed = drift.missed(plan(), "b", datetime(2026, 12, 21, 15, 0))
    assert ed["to"]["start"] == "2026-12-22T13:00"


def test_retime_applies_reverts_and_refuses_a_changed_plan():
    p = plan()
    late = drift.running_late(p, COONOOR, datetime(2026, 12, 21, 9, 50))
    moved = drift.retime(p.model_copy(deep=True), late.edits)
    assert moved.items[0].start == late.edits[0]["to"]["start"]
    back = drift.retime(moved, late.edits, back=True)
    assert back.items[0].start == "2026-12-21T10:00"
    changed = plan()
    changed.items[0].start = "2026-12-21T10:15"
    assert drift.retime(changed, late.edits) is None
