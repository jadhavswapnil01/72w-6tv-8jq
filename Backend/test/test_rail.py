"""Charts, refunds, what a ticket's reply says, and what works when it does not confirm (server/intel/rail).

    docker exec -w /app dtid_backend python -m pytest test/test_rail.py -q
"""
from datetime import datetime, timedelta

import httpx
import pytest

from server.intel.rail import options, rules, status, ticket
from server.intel.rail.rules import Back, back, chart_times
from server.intel.trips.plan import Item, Plan

DEP = datetime(2026, 11, 20, 9, 15)


def test_when_the_chart_comes(monkeypatch):
    first = lambda h, m=0: chart_times(datetime(2026, 11, 20, h, m)).first  # noqa: E731
    assert first(9, 15) == datetime(2026, 11, 19, 20) and first(14, 0) == datetime(2026, 11, 19, 20) and first(5, 1) == datetime(2026, 11, 19, 20)
    assert first(16) == datetime(2026, 11, 20, 6) and first(14, 1) == datetime(2026, 11, 20, 4, 1)
    assert first(3, 30) == datetime(2026, 11, 19, 17, 30) and first(5, 0) == datetime(2026, 11, 19, 19)
    assert chart_times(DEP).final == DEP - timedelta(minutes=30)
    monkeypatch.setenv("RAIL_RULES", '{"evening_chart": "21:00", "first_h": 8, "unknown": 1}')
    assert first(9, 15) == datetime(2026, 11, 19, 21) and first(16) == datetime(2026, 11, 20, 8)
    monkeypatch.setenv("RAIL_RULES", "{broken")
    assert first(9, 15) == datetime(2026, 11, 19, 20)


def test_what_comes_back():
    before = lambda h: DEP - timedelta(hours=h)  # noqa: E731
    assert back("confirmed", "3A", DEP) == [Back(before(72), 100, 180), Back(before(24), 75), Back(before(8), 50)]
    assert back("waitlist", "SL", DEP) == back("rac", None, DEP) == [Back(before(0.5), 100, 60)]
    assert back("confirmed", None, DEP)[0].flat == 0                                    # class unknown: no amount is made up


def test_the_chat_reads_the_same_numbers(monkeypatch):
    assert "05:01 to 14:00 the first is made by 20:00" in rules.said() and "minus about 60 rupees" in rules.said()
    monkeypatch.setenv("RAIL_RULES", '{"evening_chart": "21:00"}')
    assert "made by 21:00" in rules.said()


@pytest.mark.parametrize("text, state, first, chart", [
    ("PNR:1234567890,TRN:16102,DOJ:20-11-26,SL,PUNE-CBE,DP:09:15,P1-CNF B2 34,P2-CNF B2 35 Chart Prepared", "confirmed", "B2 34", True),
    ("PNR 123-4567890 Passenger 1: Booking Status GNWL 23, Current Status WL 5. Passenger 2: GNWL 24 / WL 6. CHART NOT PREPARED", "waitlist", 5, False),
    ("P1 W/L 23,RAC 12 P2 W/L 24,RAC 13", "rac", 12, None),
    ("Passenger 1 WL/14/GN CNF S4 12\nPassenger 2 WL/15/GN WL/2\nCharting status: chart prepared", "partly", "S4 12", True),
    ("Your ticket is confirmed", "confirmed", None, None),
    ("Booking status: PQWL 40 Current status: Waiting 11", "waitlist", 11, None),
    ("P1 CAN/MOD", "cancelled", None, None)])
def test_a_reply_is_read(text, state, first, chart):
    got = status.read_reply(text)
    assert (got.state, got.passengers[0].berth or got.passengers[0].number, got.chart) == (state, first, chart), got


def test_other_words_are_no_reply():
    for text in ("", "see you at 5", "The chart is not prepared yet", "PNR 1234567890"):
        assert status.read_reply(text) is None, text
    assert status.pnr_in("My PNR is 123-4567890.") == "1234567890" and status.pnr_in("call 09876543210") is None


@pytest.mark.asyncio
async def test_railradar_is_asked_once_and_the_number_stays_out_of_the_log(monkeypatch, caplog):
    from server.intel.common import cache
    kept, counted = {}, {}

    async def get_json(k):
        return kept.get(k)

    async def set_json(k, v, ttl):
        kept[k] = v

    async def incr_window(k, ttl, by=1):
        counted[k] = counted.get(k, 0) + by
        return counted[k]
    for f in (get_json, set_json, incr_window):
        monkeypatch.setattr(cache, f.__name__, f)
    monkeypatch.setenv("RAILRADAR_KEY", "k")
    caplog.set_level("INFO")                                                            # as the server logs
    calls, answer = [], {"code": 200, "body": {"success": True, "data": {"charting": {"isPrepared": True}, "passengers": [
        {"bookingStatus": "WL/14/GN", "currentStatus": "CNF", "coach": "B2", "berthNumber": 34, "isConfirmed": True},
        {"bookingStatus": "WL/15/GN", "currentStatus": "WL/2", "isWaitlisted": True}]}}}

    def handler(q):
        calls.append(q)
        return httpx.Response(answer["code"], json=answer["body"])
    monkeypatch.setattr(status, "client", lambda: httpx.AsyncClient(transport=httpx.MockTransport(handler)))
    for _ in range(2):
        got = await status.ask("u", "1234567890")
        assert (got.state, got.seats(), got.chart) == ("partly", "B2 34, WL 2", True)
    assert len(calls) == 1 and calls[0].url.path == "/v1/pnr/1234567890" and calls[0].headers["authorization"] == "Bearer k"
    answer |= {"code": 429, "body": {"success": False, "error": {"code": "TOO_MANY_REQUESTS"}}}
    with pytest.raises(status.Busy):
        await status.ask("u", "1234567891")
    assert "123456789" not in caplog.text and kept and not [k for k in (*kept, *counted) if "123456789" in k]
    for _ in range(6):
        with pytest.raises(status.Busy):
            await status.ask("u", "1234567892")
    assert len(calls) == status.A_DAY_EACH


def leg(start="2026-11-20T19:15"):
    return Item(**{"id": "t", "kind": "travel", "mode": "train", "start": start, "status": "waitlist",
                   "from": {"name": "Pune Junction", "code": "PUNE"}, "to": {"name": "Hampi", "city": "Hosapete"}})


def test_only_what_still_works_is_offered():
    kinds = lambda h, m, far, **kw: [o.kind for o in options.works_now(leg(**kw), datetime(2026, 11, 20, h, m), far)]  # noqa: E731
    assert kinds(18, 0, 550) == ["bus", "train", "flight", "tatkal", "stay"]
    assert kinds(19, 5, 550) == ["bus", "flight", "tatkal", "stay"]                       # too late for this train's free seats
    assert "bus" not in kinds(23, 0, 550) and "cab" in kinds(9, 0, 200) and kinds(9, 0, 100)[0] == "cab" and "flight" not in kinds(9, 0, 200)
    assert "bus" not in kinds(18, 0, 900)
    by = {o.kind: o for o in options.works_now(leg(), datetime(2026, 11, 20, 18, 0), 550)}
    assert by["bus"].url == "https://www.redbus.in/bus-tickets/pune-to-hosapete" and by["bus"].title == "Bus tonight"
    assert "2026-11-21" in by["flight"].url and "tomorrow at 10:00 am" in by["tatkal"].line
    early = {o.kind: o for o in options.works_now(leg(), datetime(2026, 11, 20, 9, 30), 550)}
    assert early["tatkal"].line == "For tomorrow: AC opens at 10:00 am, sleeper at 11:00 am"
    assert all(len(o.title) <= 40 and len(o.line) <= 80 for o in by.values())
    assert rules.rules() == rules.Rules()


def test_a_ticket_on_the_plan():
    now = datetime(2026, 11, 20, 6, 0)
    plan = Plan(items=[leg().model_copy(update={"ref": "123-4567890", "seat": "3A WL 23"}), leg("2026-11-25").model_copy(update={"id": "day", "ref": "1234567899"}),
                       leg("2026-11-19T10:00").model_copy(update={"id": "gone"}), Item(id="map", kind="travel", mode="train", start="2026-11-21T10:00")])
    seen = ticket.on(plan, now)
    assert set(seen) == {"t", "day"} and seen["day"] == {"sms": "PNR 1234567899"}       # no ticket behind "map"; without a time no chart
    assert seen["t"] == {"sms": "PNR 1234567890", "chart": "2026-11-20T09:15", "final": "2026-11-20T18:45", "boarding": "2026-11-20T18:45",
                         "back": [{"until": "2026-11-20T18:45", "share": 100, "flat": 60}]}
    said = ticket.lines(plan, now)
    assert "chart by Friday 09:15" in said[0] and "give their ticket back themselves" in said[0] and "100 % of the fare is refunded less 60 rupees" in said[0] and said[1].startswith("If it does not confirm: ")
    assert ticket.find(plan, None, "PNR:1234567890 CNF").id == "t" and ticket.find(plan, None, "PNR 1111111111 CNF") is None
    assert ticket.find(plan, None, "P1 CNF B2 34") is None and ticket.find(Plan(items=plan.items[:1]), None, "P1 CNF B2 34").id == "t"


def test_what_a_check_puts_on_the_plan():
    def after(text):
        p = ticket.put("t", status.read_reply(text))(Plan(items=[leg().model_copy(update={"seat": "3A WL 23"})]))
        return p.items[0].status, p.items[0].seat
    assert after("P1 CNF B2 34 P2 CNF B2 35") == ("confirmed", "3A \u00b7 B2 34, B2 35")
    assert after("CNF") == ("confirmed", "3A") and after("P1 CNF B2 34 P2 WL 3") == ("waitlist", "3A \u00b7 B2 34, WL 3")
    assert after("WL 5") == ("waitlist", "3A \u00b7 WL 5") and after("CAN") == ("cancelled", "3A")
    assert ticket.put("gone", status.read_reply("CNF"))(Plan()) is None


@pytest.mark.asyncio
async def test_the_reply_of_139_changes_the_trip(monkeypatch):
    monkeypatch.setattr(ticket, "_ahead", lambda it, now: True)
    from fastapi import HTTPException

    from server.routers import trip_v2 as t
    plan = Plan(items=[leg().model_copy(update={"ref": "1234567890"})])

    async def load(user):
        return plan, {}, b"", b""

    async def change_for(uid, change):
        return change(plan)

    async def free(*a):
        return None
    monkeypatch.setattr(t, "load", load)
    monkeypatch.setattr(t, "change_for", change_for)
    monkeypatch.setattr(t, "_limit", free)
    monkeypatch.delenv("RAILRADAR_KEY", raising=False)
    user = type("U", (), {"id": "u"})()

    async def says(code, **body):
        with pytest.raises(HTTPException) as e:
            await t.rail_check(t.RailIn(**body), user)
        assert e.value.status_code == code, e.value.detail
    await says(409, item="t", text="PNR 1111111111 CNF")
    await says(422, item="t", text="hello")
    await says(503, item="t")
    await says(404, text="PNR 1111111111 CNF")
    got = await t.rail_check(t.RailIn(item="t", pnr="1234567899"), user)
    assert got["state"] is None and got["trip"]["rail"] == {"t": {**got["trip"]["rail"]["t"], "sms": "PNR 1234567899"}}
    await t.rail_check(t.RailIn(item="t", pnr="1234567890"), user)
    got = await t.rail_check(t.RailIn(text="PNR 1234567890 P1 CNF S4 12"), user)
    assert (got["item"], got["state"], got["seats"]) == ("t", "confirmed", "S4 12") and got["trip"]["plan"]["items"][0]["status"] == "confirmed"
