"""The authority desk's rules (server/desk.py): what it does with an open SOS and an unclear event.

    docker exec -w /app dtid_backend python -m pytest test/test_desk.py -q
"""
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

from server import desk

MIN = 60_000
NOW = 1_800_000_000_000


def sos(age_min, relayed=False):
    extra = {"is_relayed_emergency": True} if relayed else {}
    return SimpleNamespace(created_at=NOW - int(age_min * MIN), extra_data=extra, location_lat=11.4, location_lon=76.7)


def still(points=0, moved=0, last_ago_min=None):
    return {"points": points, "moved_m": moved, "last_ms": None if last_ago_min is None else NOW - last_ago_min * MIN}


def test_first_minutes_wait_then_tell_them_to_call_112():
    assert desk.decide_sos(sos(1), {"score": 0.4}, still(), NOW)[0] == "wait"
    assert desk.decide_sos(sos(3), {"score": 0.4}, still(), NOW)[0] == "nudge"
    assert desk.decide_sos(sos(5), {"score": 0.4, "nudged": 1}, still(5, 0, 1), NOW)[0] == "wait"


def test_asks_if_safe_after_twenty_minutes():
    assert desk.decide_sos(sos(21), {"score": 0.4, "nudged": 1}, still(50, 20, 1), NOW)[0] == "ask"


def test_closes_only_when_clearly_fine():
    d = {"score": 0.4, "nudged": 1, "asked": 1}
    assert desk.decide_sos(sos(7 * 60), d, still(200, 2500, 5), NOW)[0] == "close"
    # moving but not far: still open
    assert desk.decide_sos(sos(7 * 60), d, still(200, 80, 5), NOW)[0] == "wait"
    # too early to close
    assert desk.decide_sos(sos(2 * 60), d, still(200, 2500, 5), NOW)[0] == "wait"


def test_phone_gone_quiet_goes_to_a_person():
    d = {"score": 0.4, "nudged": 1, "asked": 1}
    action, why = desk.decide_sos(sos(60), d, still(4, 0, 45), NOW)
    assert action == "needs" and "quiet" in why


def test_relayed_and_urgent_go_to_a_person_fast():
    assert desk.decide_sos(sos(3, relayed=True), {"score": 0.65}, still(), NOW)[0] == "wait"
    assert desk.decide_sos(sos(11, relayed=True), {"score": 0.65}, still(), NOW)[0] == "needs"
    assert desk.decide_sos(sos(6), {"score": 0.9, "signals": ["At night"]}, still(), NOW)[0] == "needs"


def test_a_handed_over_sos_is_left_alone():
    assert desk.decide_sos(sos(90), {"score": 0.4, "needs": {"why": "x"}}, still(), NOW)[0] == "wait"


def event(conf, sev, n=1, status="checking", ends_in_h=5):
    now = datetime.now(timezone.utc)
    return SimpleNamespace(confidence=conf, severity=sev, n_sources=n, status=status,
                           time_end=now + timedelta(hours=ends_in_h)), now


def test_events_settled_when_checks_run_out():
    ev, now = event(0.8, 0.6, n=4)
    assert desk.decide_event(ev, False, now)[0] == "confirm"
    ev, now = event(0.2, 0.9)
    assert desk.decide_event(ev, False, now)[0] == "refute"
    ev, now = event(0.5, 0.7)
    assert desk.decide_event(ev, False, now)[0] == "needs"
    ev, now = event(0.5, 0.3)
    assert desk.decide_event(ev, False, now)[0] == "wait"
    ev, now = event(0.5, 0.7)
    assert desk.decide_event(ev, True, now)[0] == "wait"
