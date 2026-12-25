"""The towns of a trip follow its journeys (server/intel/trips/towns.py): a guess of the registration must not beat a ticket."""
from datetime import date

from server.intel.trips import towns
from server.intel.trips.plan import Item, Plan, Spot, merge, tidy

AT = {"Homeville": (18.0, 73.0), "Alphapur": (14.0, 76.0), "Betanagar": (13.0, 75.0), "Gammagiri": (11.0, 77.0)}


def spot(name, city=None):
    lat, lng = AT[city or name]
    return Spot(name=name, city=city or name, lat=lat, lng=lng, category="town" if city is None else None)


def town(name, start, end):
    return Item(id=name, kind="visit", place=spot(name), start=start, end=end, source="signup")


def way(i, a, b, start, end=None):
    return Item(id=i, kind="travel", mode="train", origin=spot(f"{a} Station", a), to=spot(f"{b} Station", b), start=start, end=end)


GUESS = [town("Alphapur", "2027-03-01", "2027-03-03"), town("Betanagar", "2027-03-03", "2027-03-05"), town("Gammagiri", "2027-03-05", "2027-03-07")]


def days(items):
    plan = tidy(Plan(items=[i.model_copy(deep=True) for i in items]))
    towns.settle(None, plan)
    return {i.id: (i.start, i.end) for i in plan.items if i.town}, {str(d): t for d, t in towns.day_towns(plan.items, date(2027, 3, 1)).items()}


def test_a_town_begins_when_the_train_arrives():
    at, by_day = days([*GUESS, way("t1", "Homeville", "Alphapur", "2027-03-02T02:00", "2027-03-02T21:00")])
    assert at["Alphapur"][0] == "2027-03-02" and at["Betanagar"] == ("2027-03-03", "2027-03-05")
    assert "2027-03-01" not in by_day                                            # still at home


def test_there_and_back_leaves_the_days_between_to_their_towns():
    _, by_day = days([*GUESS, way("t1", "Homeville", "Alphapur", "2027-03-02T02:00", "2027-03-02T21:00"),
                      way("t2", "Alphapur", "Homeville", "2027-03-07T16:00", "2027-03-08T10:00")])
    assert by_day["2027-03-04"] == "Betanagar" and by_day["2027-03-06"] == "Gammagiri"


def test_an_earlier_trip_to_the_same_towns_leaves_this_one_alone():
    lake = Item(id="lake", kind="visit", place=Spot(name="Blue Lake", lat=13.01, lng=75.01))
    base = tidy(Plan(items=[*(i.model_copy(deep=True) for i in GUESS), lake, way("t1", "Homeville", "Alphapur", "2027-03-01T02:00", "2027-03-01T21:00"),
                            way("t2", "Gammagiri", "Homeville", "2027-03-07T16:00", "2027-03-08T10:00")]))
    told = [way("p1", "Homeville", "Alphapur", "2027-02-01T02:00", "2027-02-01T21:00"), way("p2", "Alphapur", "Betanagar", "2027-02-03T08:00", "2027-02-03T12:00"),
            Item(id="seen", kind="visit", place=lake.place.model_copy(), start="2027-02-04T10:00"), way("p3", "Betanagar", "Homeville", "2027-02-05T16:00", "2027-02-06T10:00")]
    new, changes = merge(base, told)
    assert towns.settle(base, new) == [] and all(c["op"] == "add" for c in changes)
    assert {i.id: i.start for i in new.items if i.town or i.id == "lake"} == {i.id: i.start for i in base.items if i.town or i.id == "lake"}
