"""The towns of a trip follow its journeys (server/intel/trips/towns.py): a guess of the registration must not beat a ticket."""
from datetime import date

from server.intel.trips import towns
from server.intel.trips.plan import Item, Plan, Spot, tidy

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
