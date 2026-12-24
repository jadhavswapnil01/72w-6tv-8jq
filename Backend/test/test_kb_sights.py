"""What counts as a sight of a town: not every address of a travel guide, no place twice, and nobody's fame for a statue of them."""
from types import SimpleNamespace as N

import pytest
from sqlalchemy import delete, select

from server.intel.geo.names import same_sight, spelt_alike
from server.intel.kb import wikitext
from server.intel.kb.skeleton import adopt, dedupe, gone, merge_wikivoyage, own_articles

PUNE = N(name="Pune", aliases=["Poona"])
PAGE = """'''Pune''' is a city.
==Get around==
===By taxi===
* {{listing | name=Ali Cool Cab | phone=+91 20 1234 | lat=18.52 | long=73.85 }}
==See==
===Forts===
* {{see | name=Shaniwar Wada | lat=18.5195 | long=73.8553 | hours=08:00-18:30 }}
* {{listing | name=Vishrambaug Wada | lat=18.5133 | long=73.8526 }}
==Do==
* {{do | name=Parvati Hill climb | lat=18.4967 | long=73.8472 }}
==Buy==
* {{listing | name=Tulshibaug | lat=18.5140 | long=73.8550 }}
==Sleep==
* {{see | name=Hotel Gautam | lat=18.52 | long=73.86 }}
==Cope==
* {{listing | name=Honorary consulate | lat=18.53 | long=73.87 }}
==Nearby==
* {{listing | type=around | name=Sinhagad | lat=18.3663 | long=73.7559 }}
"""


def place(name, category="sight", lat=18.52, lng=73.85, osm_id=None, **k):
    return {"name": name, "aliases": [], "category": category, "lat": lat, "lng": lng, "osm_id": osm_id, "wikidata": None,
            "wikipedia": None, "service": False, "details": {}, "score": 0.1, **k}


def test_an_address_of_the_travel_guide_is_no_sight():
    found = {p["name"]: p["category"] for p in merge_wikivoyage([], list(wikitext.listings(PAGE)), PUNE)}
    assert found == {"Shaniwar Wada": "sight", "Vishrambaug Wada": "sight", "Parvati Hill climb": "activity",
                     "Tulshibaug": "shopping", "Sinhagad": "sight"}


@pytest.mark.parametrize("a,b,same", [
    ("Dashashwamedh Ghat", "Dasaswamedh Ghat", True), ("Mahanavmi Dibba", "Mahanavami Dibba", True), ("Asi Ghat", "Assi Ghat", True),
    ("Shri Omkareshwar Temple", "Omkareshvar temple", True), ("Rana Ghat", "Raja Ghat", False), ("Tulsi Ghat", "Tulsi Manas Ghat", False),
    ("Dashashwamedh Ghat", "Dashashwamedh Market", False), ("Temple", "Temples", False), ("City Palace", "City Palace", True)])
def test_two_spellings_are_one_name(a, b, same):
    assert spelt_alike(a, b) == spelt_alike(b, a) == same


def test_one_sight_spelt_in_two_ways_stands_once():
    first = place("Dashashwamedh Ghat", lat=25.3070, lng=83.0104, osm_id="W1", score=0.4)
    again = place("Dasaswamedh Ghat", lat=25.3079, lng=83.0110, wikidata="Q42")
    other_side = place("Dasaswamedh Ghat", lat=25.3290, lng=83.0400, osm_id="N7")          # 4 km on: another one
    kept = dedupe([first, again, other_side])
    assert [(p["name"], p["osm_id"]) for p in kept] == [("Dashashwamedh Ghat", "W1"), ("Dasaswamedh Ghat", "N7")]
    assert "Dasaswamedh Ghat" in kept[0]["aliases"] and kept[0]["wikidata"] == "Q42"


@pytest.mark.parametrize("ours,theirs,km,same", [
    ("City Palace", "City Palace, Udaipur", 0.2, True), ("Shaniwarwada", "Shaniwar Wada", 0.1, True), ("Vithala Temple", "Vijaya Vithala temple", 0.2, True),
    ("Pushkarini - Queen's Bath", "Queen's Bath", 0.1, True), ("Kamalgad Fort", "Kamalgad", 0.1, True), ("Jagdish Mandir", "Jagdish Temple", 0.1, True),
    ("Sundarnarayan Temple", "Sundar Narayan Temple, Nashik", 0.1, True), ("Himachal Pradesh State Museum", "Himachal Pradesh state museum", 0.3, True),
    ("Fateh Sagar", "Fateh Sagar Lake", 0.8, True), ("Mahabaleshwar Bus Station", "Mahabaleshwar", 0.1, False), ("Fort Kochi Jail", "Fort Kochi", 0.1, False),
    ("SajjanGarh Biological Park", "Sajjangarh", 0.7, False), ("Kadavumbhagam Ernakulam Synagogue", "Ernakulam", 0.2, False), ("Fort Kochi Beach", "Fort Kochi", 0.3, False),
    ("Kerala Museum", "Kerala", 0.1, False), ("Hanuman Temple", "Hanuman Ghat", 0.1, False), ("Tulsi Ghat", "Tulsi Manas Temple", 0.3, False),
    ("Temple", "Temple", 0.1, False), ("City Palace", "City Palace, Udaipur", 3.0, False), ("Rana Ghat", "Rana Mahal Ghat", 0.9, False),
    ("CUSAT Reservoir", "CUSAT", 0.2, False), ("Palluruthy veli ground", "Palluruthy", 0.1, False)])
def test_whether_an_article_is_about_this_sight(ours, theirs, km, same):
    assert same_sight(ours, theirs, km, {"udaipur", "nashik", "mahabaleshwar", "kochi", "shimla", "pune"}) == same


def test_a_sight_without_a_link_finds_its_article_and_one_seen_twice_is_one():
    palace = place("City Palace", "museum", 24.5764, 73.6835, osm_id="W1", score=0.2)
    town_temple = place("Vithala Temple", "sight", 15.3423, 76.4752, score=0.55)
    same_temple = place("Vijaya Vitthala Temple", "religious", 15.3425, 76.4757, osm_id="W2", wikidata="Q9", score=0.4)
    cab = place("Mehta Autos", osm_id="N3")
    things = {"Q7": {"names": ["City Palace, Udaipur"], "lat": 24.5760, "lng": 73.6834, "file": "Palace.jpg", "links": 14},
              "Q8": {"names": ["Udaipur"], "lat": 24.5764, "lng": 73.6835, "file": "Town.jpg", "links": 80},
              "Q9": {"names": ["Vijaya Vithala temple"], "lat": 15.3424, "lng": 76.4754, "file": "Vithala.jpg", "links": 9}}
    kept = adopt([palace, town_temple, same_temple, cab], things, {"udaipur", "hampi"})
    assert [(p["name"], p["wikidata"]) for p in kept] == [("Vithala Temple", "Q9"), ("City Palace", "Q7"), ("Mehta Autos", None)]
    assert kept[0]["osm_id"] == "W2" and kept[0]["category"] == "religious" and "Vijaya Vitthala Temple" in kept[0]["aliases"]


def test_a_statue_does_not_get_the_fame_of_the_person():
    statue = place("Rani Laxmibai", "heritage", wikidata="Q1", wikipedia="en:Rani of Jhansi", score=0.35)
    fort = place("Shaniwar Wada", "heritage", 18.5195, 73.8553, wikidata="Q2", wikipedia="mr:शनिवार वाडा", score=0.35)
    hill = place("Western Ghats viewpoint", "viewpoint", wikidata="Q3", wikipedia="en:Western Ghats", score=0.35)
    unknown = place("Parvati Hill", wikidata="Q4", wikipedia="en:Parvati Hill", score=0.35)
    own_articles([statue, fort, hill, unknown], {
        "Q1": {"title": "Rani of Jhansi", "lat": None, "lng": None, "file": "Rani.jpg"},
        "Q2": {"title": "Shaniwar Wada", "lat": 18.5196, "lng": 73.8554, "file": "Wada.jpg"},
        "Q3": {"title": "Western Ghats", "lat": 10.16, "lng": 77.06, "file": "Ghats.jpg"}})
    assert (statue["wikidata"], statue["wikipedia"], round(statue["score"], 2)) == (None, None, 0.1)
    assert (hill["wikidata"], hill["wikipedia"], round(hill["score"], 2)) == (None, None, 0.1)
    assert (fort["wikidata"], fort["wikipedia"], fort["score"]) == ("Q2", "en:Shaniwar Wada", 0.35)      # read in English
    assert (unknown["wikidata"], unknown["wikipedia"], unknown["score"]) == ("Q4", "en:Parvati Hill", 0.35)   # no answer about it


def test_what_no_source_names_any_more_goes_and_the_rest_stays():
    row = lambda i, **k: N(id=i, osm_id=k.pop("osm_id", None), status=k.pop("status", "active"), name=k.pop("name"), details=k)
    rows = [row(1, name="Ali Cool Cab", wikivoyage={"phone": "1"}), row(2, name="Shaniwar Wada", wikivoyage={}),
            row(3, name="A park of the map", osm_id="W9"), row(4, name="Old name", wikivoyage={}, status="gone"),
            row(5, name="Of nobody we know")]
    now = {"name:shaniwarwada", "W9"}
    assert [r.id for r in gone(rows, now, wikivoyage=True)] == [1]
    assert gone(rows, now, wikivoyage=False) == []                                  # its page could not be read: nothing is known


def test_names_in_another_script_are_not_all_the_same():
    kept = dedupe([place("गणपती मंदिर", osm_id="N1"), place("राम मंदिर", osm_id="N2"), place("राम मंदिर", osm_id="W3")])
    assert sorted(p["name"] for p in kept) == ["गणपती मंदिर", "राम मंदिर"]


def test_a_map_that_answers_only_in_part_takes_nothing_away():
    rows = [N(id=i, osm_id=f"N{i}", status="active", name=f"P{i}", details={}) for i in range(10)]
    assert [r.id for r in gone(rows, {f"N{i}" for i in range(8)}, wikivoyage=False)] == [8, 9]
    assert gone(rows, {"N1", "N2"}, wikivoyage=False) == []


@pytest.mark.asyncio
async def test_a_town_read_again_loses_what_never_was_a_sight(monkeypatch):
    from server.intel import db
    from server.intel.cities import upsert
    from server.intel.kb import skeleton
    from server.intel.models import City, Fact, Place

    async def nothing(*_, **__):
        return None

    async def none_known(*_, **__):
        return {}

    async def no_order(*_, **__):
        return []

    on_the_map, page = [], []

    async def osm(_):
        return [dict(p, details=dict(p["details"]), aliases=list(p["aliases"])) for p in on_the_map]

    async def text(_):
        return page[-1]

    for name, fake in (("osm_places", osm), ("prominence", no_order), ("place_id", nothing)):
        monkeypatch.setattr(skeleton, name, fake)
    around = [None]

    async def things(*_):
        return around[-1]

    for name, fake in (("page_wikitext", text), ("extract", nothing), ("entities", none_known), ("around", things)):
        monkeypatch.setattr(skeleton.wiki, name, fake)
    wada = place("Shaniwar Wada", "heritage", 18.5195, 73.8553, osm_id="W1")
    ghat = place("Dasaswamedh Ghat", "sight", 18.5300, 73.8600, osm_id="N2")
    park = place("Closed park", "park", 18.5400, 73.8700, osm_id="N3")
    more = [place(f"Hill {n}", "viewpoint", 18.6, 73.9 + i / 10, osm_id=f"N{10 + i}") for i, n in enumerate(("Alpha", "Bravo", "Delta", "Lima"))]
    async with db.session() as s:
        try:
            town = await upsert(s, {"key": "test:sights", "name": "Pune", "lat": 18.52, "lng": 73.85}, None)
            town.wikivoyage_title = "Pune"
            await s.commit()
            tid = town.id
            # As it was read before: every listing was a sight.
            s.add_all([Place(city_id=tid, name="Ali Cool Cab", category="sight", lat=18.52, lng=73.85, details={"wikivoyage": {}}, status="active"),
                       Place(city_id=tid, name="Vishrambaug Wada", category="sight", lat=18.5133, lng=73.8526, details={"wikivoyage": {}}, status="gone")])
            await s.commit()
            on_the_map[:] = [wada, ghat, park, *more]
            page.append("")                                                    # its page could not be read this time
            around.append({"Q5": {"names": ["Shaniwarwada"], "lat": 18.5196, "lng": 73.8554, "file": "Wada.jpg", "links": 9}})
            assert (await skeleton.build(tid))["gone"] == 0
            rows = {p.name: p for p in (await s.execute(select(Place).where(Place.city_id == tid))).scalars()}
            s.add_all([Fact(city_id=tid, place_id=rows[n].id, topic="tips", key="tips.x", text=f"About {n}", status="active")
                       for n in ("Ali Cool Cab", "Dasaswamedh Ghat", "Closed park", "Shaniwar Wada")])
            await s.commit()

            on_the_map[:] = [wada, ghat, place("Dashashwamedh Ghat", "sight", 18.5304, 73.8604, osm_id="W9", score=0.6), *more]
            page.append(PAGE)
            around.append(None)                                                # Wikidata did not answer this time
            assert (await skeleton.build(tid))["gone"] == 3
            s.expire_all()
            rows = {p.name: p for p in (await s.execute(select(Place).where(Place.city_id == tid))).scalars()}
            there = {n for n, p in rows.items() if p.status == "active" and not n.startswith("Hill")}
            assert rows["Shaniwar Wada"].wikidata_qid == "Q5"
            assert there == {"Shaniwar Wada", "Dashashwamedh Ghat", "Vishrambaug Wada", "Parvati Hill climb", "Tulshibaug", "Sinhagad"}
            facts = {f.text: f for f in (await s.execute(select(Fact).where(Fact.city_id == tid))).scalars()}
            assert facts["About Dasaswamedh Ghat"].place_id == rows["Dashashwamedh Ghat"].id
            assert {t: f.status for t, f in facts.items()} == {
                "About Ali Cool Cab": "outdated", "About Closed park": "outdated", "About Dasaswamedh Ghat": "active", "About Shaniwar Wada": "active"}
        finally:
            await s.rollback()
            await s.execute(delete(City).where(City.key == "test:sights"))
            await s.commit()
