"""What is near: Google and our own map become one list from the exact position, sorted by the real walk."""
import asyncio

import pytest

from server.intel import near
from server.intel.common import cache
from server.intel.geo import google
from server.intel.near import Near

LAT, LNG = 24.576412, 73.683519


def shop(gid, name, dlat, **hours):
    return {"id": gid, "displayName": {"text": name}, "location": {"latitude": LAT + dlat, "longitude": LNG},
            "types": ["pharmacy"], "businessStatus": hours.pop("status", "OPERATIONAL"), **hours}


class Google:
    """Answers like the two Google addresses and keeps what was asked."""

    def __init__(self, places, walk=1.0, status=200):
        self.places, self.walk, self.status, self.asked = places, walk, status, []

    async def post(self, url, json, headers, timeout):  # noqa: A002
        self.asked.append((url, json, headers["X-Goog-FieldMask"]))
        body = {"places": self.places}
        if "computeRouteMatrix" in url:
            body = [{"destinationIndex": i, "condition": "ROUTE_EXISTS", "duration": "60s",
                     "distanceMeters": int(abs(d["waypoint"]["location"]["latLng"]["latitude"] - LAT) * 111_195 * self.walk)}
                    for i, d in enumerate(json["destinations"])]

        class R:
            status_code, text = self.status, ""
            json = staticmethod(lambda: body)
        return R()


@pytest.fixture
def ask(monkeypatch):
    def go(places, own=(), used=(), status=200, what="medical shop near me"):
        g = Google(places, status=status)

        async def counter(k, ttl, by=1):
            return 10**6 if any(f":{u}:" in k for u in used) else 1

        async def ours(*_):
            return list(own)
        monkeypatch.setattr(google, "client", lambda: g)
        monkeypatch.setattr(google, "server_key", lambda: "k")
        monkeypatch.setattr(cache, "incr_window", counter)
        monkeypatch.setattr(near, "_own", ours)
        return asyncio.run(near.find(None, LAT, LNG, what)), g
    return go


def test_the_nearest_open_shop_comes_first_from_the_exact_position(ask):
    got, g = ask([shop("c", "Far Chemist", 0.004, currentOpeningHours={"openNow": True}),
                  shop("a", "Closed Medicals", 0.0005, currentOpeningHours={"openNow": False, "nextOpenTime": "2026-12-24T03:30:00Z"}),
                  shop("x", "Gone Medicals", 0.0001, status="CLOSED_PERMANENTLY"),
                  shop("b", "Shree Medical Hall", 0.0016, nationalPhoneNumber="0294 555 0101",
                       currentOpeningHours={"openNow": True, "nextCloseTime": "2026-12-23T17:00:00Z"})],
                 own=[Near("Shree Medicals", LAT + 0.0017, LNG, 189, place_id=7, source="own"),
                      Near("Lake Chemist", LAT + 0.006, LNG, 667, place_id=9, source="own")])
    assert [p.name for p in got.places] == ["Shree Medical Hall", "Far Chemist", "Lake Chemist", "Closed Medicals"]
    first = got.places[0]
    assert (first.place_id, first.closes, first.distance_m, first.walk_min) == (7, "2026-12-23T22:30", 177, 1)
    circle = g.asked[0][1]["locationRestriction"]["circle"]["center"]
    assert circle == {"latitude": LAT, "longitude": LNG} and g.asked[0][1]["rankPreference"] == "DISTANCE"


def test_when_the_day_has_no_more_searches_with_hours_the_plain_search_is_asked(ask):
    got, g = ask([shop("b", "Shree Medical Hall", 0.0016)], used=["near_full"])
    assert got.places and got.google and "rating" not in g.asked[0][2] and "currentOpeningHours" not in g.asked[0][2]


def test_without_google_our_own_places_are_given_and_marked(ask):
    got, _ = ask([], own=[Near("Lake Chemist", LAT + 0.006, LNG, 667, place_id=9, source="own")], status=403)
    assert [p.name for p in got.places] == ["Lake Chemist"] and not got.google and got.places[0].walk_min == 12


def test_good_ones_are_sorted_by_the_real_way_and_an_unknown_way_is_no_shorter(ask, monkeypatch):
    """Seen on a phone: 2.3 km stood over 670 m, for the list was made from straight lines and never looked at again."""
    async def walks(start, ends):
        return [(2600, 1900), None]                       # the first one lies behind the railway
    monkeypatch.setattr(google, "walks", walks)
    near_by = [{**shop(n, n, d), "types": ["restaurant"], "rating": r, "userRatingCount": 900} for n, d, r in
               [("Behind the Tracks", 0.004, 4.4), ("Corner Thali", 0.0072, 4.3)]]
    got, _ = ask(near_by, what="restaurant")
    assert [(p.name, p.distance_m) for p in got.places] == [("Corner Thali", 1040), ("Behind the Tracks", 2600)]
    assert got.places[0].walk_min == 14, "1.04 km on foot, streets counted in"


def test_words_say_the_kind_or_are_searched_as_they_are():
    for words, kind in {"medical shop near me": "pharmacy", "nearest medicals": "pharmacy", "pure veg restaurant": "veg", "EV charging": "ev",
                        "railway station": "station", "bus stand": "bus", "medical clinic": "clinic", "clean washroom": "toilets"}.items():
        assert near.kind_of(words) == (kind, "")
    assert near.kind_of("masala dosa") == (None, "masala dosa") and near.kind_of("non veg food") == ("food", "non veg food")


def test_distances_read_like_a_person_says_them():
    assert [near.distance_text(*x) for x in [(184, 3), (999, 14), (1420, 18), (13250, None)]] == \
        ["180 m, 3 min walk", "1 km, 14 min walk", "1.4 km, 18 min walk", "13 km"]


def test_who_needs_a_hospital_is_not_sent_to_a_scan_centre_a_chemist_or_a_vet():
    from server.intel.kb import medical
    for name in ("Aarthi Scans & Labs", "Metropolis Path Lab", "Milan Medical", "Red Cross Blood Bank", "Veterinary Hospital"):
        assert medical.kind(name) is None, name
    for name in ("Government Headquarters Hospital", "KMC Hospital and Scan Centre", "Dantewada District Hospital", "Ruby Hall Clinic"):
        assert medical.kind(name) == "hospital", name
    for name in ("Dr Agarwal's Eye Hospital", "Clove Dental"):
        assert medical.kind(name) == "clinic", name
