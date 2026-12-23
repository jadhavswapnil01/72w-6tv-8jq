"""Which town's guide is worked on next (design section 14): no town may hold up the others."""
from datetime import datetime, timedelta, timezone

from server.intel.kb.build import CityNeed, rank
from server.intel.kb.export import seconds

NOW = datetime(2026, 12, 23, 12, 0, tzinfo=timezone.utc)
ago = lambda **k: NOW - timedelta(**k)  # noqa: E731


def test_a_town_without_places_is_set_aside_for_a_week():
    empty = CityNeed(4, people_soon=3, places=0, tries_without_gain=2, last_step_at=ago(hours=8))
    town = CityNeed(1, people_soon=1, places=40, sections=1)
    assert [c.id for c in rank([empty, town], NOW)] == [1]
    later = CityNeed(4, people_soon=3, places=0, tries_without_gain=2, last_step_at=ago(days=8))
    assert [c.id for c in rank([later, town], NOW)] == [4, 1]


def test_travellers_soon_first_but_never_more_than_three_steps_in_a_row():
    soon = CityNeed(7, people_soon=2, places=60, sections=1, last_step_at=ago(minutes=20))
    other = CityNeed(8, people_soon=0, places=60)
    assert [c.id for c in rank([other, soon], NOW)] == [7, 8]
    again = CityNeed(7, people_soon=2, places=60, sections=1, last_step_at=ago(minutes=20), in_row=3)
    assert [c.id for c in rank([other, again], NOW)] == [8, 7]
    assert [c.id for c in rank([again], NOW)] == [7]                      # alone, it goes on


def test_a_step_that_brought_nothing_waits_longer_each_time():
    def waits(tries, **since):
        return not rank([CityNeed(1, people_soon=3, places=30, tries_without_gain=tries, last_step_at=ago(**since))], NOW)
    assert waits(1, minutes=30) and not waits(1, hours=2)
    assert waits(2, hours=5) and not waits(2, hours=7)
    assert waits(6, days=2) and not waits(6, days=4)


def test_a_guide_that_is_missing_comes_before_one_that_is_only_old():
    ready = CityNeed(1, people_soon=3, places=90, sections=9)
    none = CityNeed(2, people_soon=0, places=20)
    assert [c.id for c in rank([ready, none], NOW)] == [2, 1]


def test_the_moment_in_a_video_is_seconds():
    assert seconds("3:42") == 222 and seconds("1:02:03") == 3723
    assert seconds(222) == 222 and seconds(None) is None and seconds("in the end") is None
