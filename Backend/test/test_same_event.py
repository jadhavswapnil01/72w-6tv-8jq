"""News becomes a zone only when it is one thing at one place (design section 13)."""
from datetime import datetime, timedelta, timezone

import pytest
from geoalchemy2.shape import from_shape
from shapely import geometry as sg
from sqlalchemy import delete, select

from server.intel import db
from server.intel.models import City, Event, RawItem, Signal, Zone
from server.intel.signals import close_calls, events, zones
from server.intel.signals.same_event import JOIN_AT, Story, alike

NOW = datetime.now(timezone.utc).replace(microsecond=0)
MARKET, NEXT_STREET = sg.Point(76.95, 11.41), sg.Point(76.953, 11.411)


def story(text, category, hours=0, at=None, town="Testpur"):
    return Story((text, text), category, NOW + timedelta(hours=hours), NOW + timedelta(hours=hours + 2), at, "", town)


def same(a, b):
    return alike(a, b) >= JOIN_AT


def test_two_scams_in_one_town_with_different_victims_stay_two_events():
    trading = story("Man cheated of Rs 5 lakh in online trading scam", "scam", at=MARKET)
    assert not same(trading, story("Woman cheated of Rs 8 lakh in online trading scam", "scam", 20, MARKET))
    assert not same(trading, story("Retired teacher loses Rs 12 lakh in digital arrest scam in Testpur", "scam", 5, MARKET))
    assert same(story("Digital arrest scam: Elderly Testpur man loses Rs 1.37 crore", "scam"),
                story("78-year-old man cheated of Rs 1.4 crore in digital arrest fraud", "scam", 6))


def test_the_same_crash_in_two_papers_joins():
    crash = story("3 killed as car rams lorry near the clock tower", "road_hazard", at=MARKET)
    assert same(crash, story("Three dead in car-lorry collision at clock tower", "road_hazard", 9, NEXT_STREET))
    assert not same(crash, story("Two bikers hurt after skidding on oil", "road_hazard", 30, MARKET))
    # Nine days later the same words tell of another crash.
    assert not same(crash, story("Three dead in car-lorry collision at clock tower", "road_hazard", 24 * 9, MARKET))


def test_the_same_animal_nearby_is_one_risk_and_another_animal_is_not():
    leopard = story("Leopard spotted near the barracks", "wildlife", at=MARKET)
    assert same(leopard, story("Leopard seen again, residents keep children in", "wildlife", 150, NEXT_STREET))
    assert not same(leopard, story("Wild elephant spotted near the barracks", "wildlife", 5, MARKET))


def _signal(raw, city, text, category, hours, place, kind="point", confidence=0.6):
    return Signal(raw_item_id=raw.id, city_id=city.id, category=category, summary=text, severity=0.6, confidence=confidence,
                  place_text="Clock tower" if kind == "point" else city.name, place_kind=kind,
                  geom=from_shape(place, srid=4326), time_start=NOW - timedelta(hours=hours), extraction={},
                  time_end=NOW - timedelta(hours=hours - 2), tourist_relevance=0.8, created_at=NOW - timedelta(hours=hours))


@pytest.mark.asyncio
async def test_zones_from_news_are_one_event_at_one_place(monkeypatch):
    async with db.session() as s:
        city = City(key=f"test:same-{NOW.timestamp():.0f}", name="Testpur", lat=11.41, lng=76.95, meta={})
        s.add(city)
        await s.flush()
        try:
            async def tell(text, category, hours=3, place=MARKET, kind="point", outlet="The Hindu", confidence=0.6):
                raw = RawItem(source="news", source_key=f"test:{city.id}:{outlet}:{text}"[:64], url=f"https://x.test/{outlet}/{text}",
                              title=text, outlet=outlet, published_at=NOW - timedelta(hours=hours), city_id=city.id)
                s.add(raw)
                await s.flush()
                sig = _signal(raw, city, text, category, hours, place, kind, confidence)
                s.add(sig)
                await s.flush()
                ev = await events.attach(s, sig, place, {"source": "news", "outlet": outlet, "url": raw.url,
                                                         "published_at": raw.published_at.isoformat()}, text)
                await s.flush()
                return ev, sig

            phone, _ = await tell("Tourist's phone snatched near clock tower", "street_crime", 5)
            chain, chain_sig = await tell("Gold chain pulled from pilgrim at clock tower", "street_crime", 4, outlet="DT Next")
            again, _ = await tell("Phone of tourist snatched at clock tower", "street_crime", 3, outlet="dinamalar.com")
            assert chain.id != phone.id and again.id == phone.id

            # A story that names only the town: a scam makes no zone, a strike becomes a notice that is never drawn.
            town = sg.box(76.85, 11.31, 77.05, 11.51)
            scam, _ = await tell("Visitors cheated with fake tickets", "scam", place=town, kind="city")
            call, _ = await tell("Man loses Rs 9 lakh in a digital arrest scam after a video call", "scam", place=town, kind="city")
            strike, _ = await tell("Bus strike tomorrow in Testpur", "transport", place=town, kind="city", confidence=0.95)
            await tell("Testpur bus strike tomorrow, no buses", "transport", place=town, kind="city", outlet="DT Next", confidence=0.95)
            assert strike.n_sources == 2 and strike.status == "confirmed"
            await zones.build_for_events(s, [phone, chain, scam, call, strike], NOW)
            await s.flush()
            made = {z.event_id: z for z in (await s.execute(select(Zone).where(Zone.city_id == city.id))).scalars()}
            assert scam.id not in made
            assert made[strike.id].kind == "town"
            # A scam by phone has no place at all: it is told, and what was an area for it before is one no more.
            assert (made[call.id].kind, made[call.id].schedule, zones.level_now(made[call.id], NOW)) == ("note", [], None)
            assert "note" in zones.NOTICES

            # A theft that happened once is told, not drawn as an area. Every source is named, with its date.
            shown = zones.zone_json(made[phone.id], detail=True, at=NOW)
            assert (shown["kind"], shown["level_now"], shown["legacy_level"], shown["schedule"]) == ("past", None, "LOW", [])
            assert [(x["outlet"], bool(x["published_at"])) for x in shown["sources"]] == [("The Hindu", True), ("Dinamalar", True)]
            assert shown["reasons"][0].startswith("Happened once, on ")
            assert shown["reasons"][1] == "Reported by The Hindu and Dinamalar"

            # The third in one place is a pattern, and that is one area to mind: the newest of them carries it.
            bag, _ = await tell("Rucksack stolen from a cafe table beside the clock tower", "street_crime", 40, outlet="Mint")
            assert bag.id not in (phone.id, chain.id)
            await zones.build_for_events(s, [phone, chain, bag], NOW)
            await s.flush()
            made = {z.event_id: z for z in (await s.execute(select(Zone).where(Zone.city_id == city.id))).scalars()}
            assert [made[e.id].kind == "past" for e in (phone, chain, bag)] == [True, False, True]
            assert "3 thefts reported here in 2 days" in made[chain.id].reasons

            # An event that an older rule had put together is taken apart once.
            chain_sig.event_id, phone.n_signals = phone.id, 3
            await s.delete(made[chain.id])
            await s.flush()
            await s.delete(chain)
            await s.flush()
            assert await events.regroup(s, city, NOW) == 1
            assert await events.regroup(s, city, NOW) == 0
            left = {e.title: e.n_signals for e in (await s.execute(select(Event).where(
                Event.city_id == city.id, Event.category == "street_crime"))).scalars()}
            assert left == {"Tourist's phone snatched near clock tower": 2, "Gold chain pulled from pilgrim at clock tower": 1,
                            "Rucksack stolen from a cafe table beside the clock tower": 1}

            # The next chapter in other words: a model sees whose it is, and nothing of the second event is left.
            async def says(asked, town=""):
                return {0: (next(n for n, x in enumerate(asked[0][1], 1) if "phone" in x.texts[0]), "the same phone", "a-model")}
            monkeypatch.setattr(close_calls, "ask", says)
            found, found_sig = await tell("Handset recovered within a day, two youths held", "street_crime", 1, outlet="NDTV")
            gone = found.id
            assert gone != phone.id and await close_calls.settle(s, [found]) == 1
            assert (await s.execute(select(Event).where(Event.id == gone))).first() is None
            assert (found_sig.event_id, phone.n_sources, phone.evidence[-1]["kind"]) == (phone.id, 3, "same")
        finally:
            await s.rollback()
            await s.execute(delete(City).where(City.key.like("test:same-%")))
            await s.commit()
