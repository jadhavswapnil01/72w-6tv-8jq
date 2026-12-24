"""A statement about the town belongs to the town, not to a lake that carries its name (design section 14)."""
from datetime import date, datetime, timedelta, timezone
from types import SimpleNamespace as N

import pytest
from sqlalchemy import delete, select

from server.intel import db
from server.intel.cities import active_cities, ahead, in_use, upsert, using
from server.intel.kb.build import RULES, guide_row, stages_due
from server.intel.kb.facts import PlaceIndex
from server.intel.models import City

OOTY = N(name="Ooty", aliases=["Udhagamandalam", "Ootacamund"], state="Tamil Nadu")
PLACES = [N(id=i, name=n, aliases=a, popularity=p) for i, (n, a, p) in enumerate([
    ("Ooty Lake", [], .9), ("Government Botanical Garden, Ooty", ["Botanical Gardens"], .8), ("Udhagamandalam railway station", [], .4),
    ("St. Stephen's Church", [], .5), ("Doddabetta Peak", ["Doddabetta"], .7), ("Ooty Boat House", [], .6)])]
INDEX = PlaceIndex(PLACES, OOTY)


@pytest.mark.parametrize("said,town,place", [
    ("Ooty", True, None), ("Udhagamandalam", True, None), ("Ooty, Tamil Nadu", True, None), ("Ooty town", True, None),
    ("Ooty Lake", False, "Ooty Lake"), ("Botanical Garden", False, "Government Botanical Garden, Ooty"),
    ("St Stephen's Church, Ooty", False, "St. Stephen's Church"), ("Doddabetta", False, "Doddabetta Peak"),
    ("Coimbatore Airport", False, None), ("Boat House", False, "Ooty Boat House")])
def test_the_town_is_not_the_lake(said, town, place):
    assert INDEX.is_town(said) == town
    found = None if town else INDEX.find(said)
    assert (found.name if found else None) == place


def test_facts_hung_on_the_wrong_place_are_found_and_the_others_stay():
    lake, peak = PLACES[0], PLACES[4]
    assert INDEX.misplaced(N(text="Ooty can be reached by the Nilgiri Mountain Railway from Mettupalayam."), lake)
    assert not INDEX.misplaced(N(text="Ooty Lake was dug in 1824."), lake)
    assert not INDEX.misplaced(N(text="Entry is 50 rupees for adults."), lake)               # names nothing: it stays
    assert not INDEX.misplaced(N(text="Doddabetta is 10 km from Ooty."), peak)


@pytest.mark.parametrize("version,sections,places,status", [
    (0, 0, 0, "writing"), (3, 0, 0, "writing"), (3, 0, 4, "part"), (4, 5, 20, "part"), (9, 8, 60, "ready")])
def test_an_empty_guide_is_not_offered(version, sections, places, status):
    town = N(id=5, name="Pune", state="Maharashtra", lat=18.5, lng=73.8, kb_version=version, meta={"kb_pack_bytes": 9000},
             kb_refreshed_at=None)
    row = guide_row(town, sections, places)
    assert (row["status"], row["of"], row["sections"]) == (status, 12, sections)


def test_only_towns_somebody_travels_to_get_work():
    now = datetime(2026, 12, 23, 12, tzinfo=timezone.utc)
    town = lambda trips=0, hours=None, **k: N(trip_count=trips, last_seen=hours and now - timedelta(hours=hours), **k)
    assert in_use(town(trips=2), now) and in_use(town(hours=5), now)          # on an itinerary; a traveller is there
    assert not in_use(town(hours=70), now)                                    # they left, or took it off their trip
    assert not in_use(town(pilot=True, next_trip_start=date(2026, 11, 2)), now)


@pytest.mark.asyncio
async def test_the_database_finds_the_same_towns_in_use():
    now = datetime.now(timezone.utc)
    mark = f"test:use-{now.timestamp():.0f}"
    towns = {"on a trip": (2, None), "somebody is there": (0, now - timedelta(hours=5)), "they left": (0, now - timedelta(hours=70)),
             "never": (0, None)}
    async with db.session() as s:
        try:
            for i, (name, (trips, seen)) in enumerate(towns.items()):      # entered like the first towns: nobody was there yet
                town = await upsert(s, {"key": f"{mark}:{i}", "name": name, "lat": 11.4, "lng": 76.9}, now.date() - timedelta(days=30), pilot=True)
                assert not in_use(town, now)
                town.trip_count, town.last_seen = trips, seen or town.last_seen
            await s.commit()
            mine = (await s.execute(select(City).where(City.key.startswith(mark)))).scalars().all()
            found = (await s.execute(select(City.name).where(City.key.startswith(mark), using()))).scalars().all()
            assert sorted(found) == sorted(c.name for c in mine if in_use(c, now)) == ["on a trip", "somebody is there"]
            assert {c.name for c in await active_cities(s, 5000) if c.key.startswith(mark)} == set(found)
        finally:
            await s.execute(delete(City).where(City.key.startswith(mark)))
            await s.commit()


def test_a_stop_that_is_over_wakes_no_town():
    today = date(2026, 12, 23)
    stop = lambda name, start=None, end=None: {"name": name, "date_range_start": start, "date_range_end": end}
    names = lambda *stops: [d["name"] for d in ahead(list(stops), today)]
    assert names(stop("Mysuru", "2026-12-18", "2026-12-20"), stop("Ooty", "2026-12-21", "2026-12-23"),
                 stop("Kochi", "2026-12-24", "2026-12-27")) == ["Ooty", "Kochi"]
    assert names(stop("Goa", "2026-10-01", "2026-10-04"), stop("Hampi")) == []      # the whole trip is over
    assert names(stop("Goa", "2026-12-30"), stop("Hampi")) == ["Goa", "Hampi"]
    assert names(stop("Hampi")) == ["Hampi"]                                        # planned, no dates yet


def test_towns_read_by_the_old_rules_are_read_again_once():
    from datetime import datetime, timezone
    now = datetime.now(timezone.utc).isoformat()
    meta = {"kb_skeleton_at": now, "kb_text_facts_at": now, "kb_discover_at": now, "kb_essentials": {}}
    meta["kb_pictures_at"] = now
    old, new = N(meta=meta, kb_status="ready"), N(meta=meta | {"kb_rules": RULES}, kb_status="ready")
    assert "skeleton" in stages_due(old) and "text" in stages_due(old)
    assert stages_due(new) == []
    assert stages_due(N(meta=new.meta | {"kb_unwritten": 2}, kb_status="ready")) == ["guide"]      # no model had time for them
