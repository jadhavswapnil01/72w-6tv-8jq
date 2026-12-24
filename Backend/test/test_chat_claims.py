"""An answer may only say what was really done (design section 8, step 4)."""
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace

import pytest

from server.intel.chat import agent, claims, tools

IST = timezone(timedelta(hours=5, minutes=30))


def test_promise_without_action_is_found():
    assert claims.unsupported("Done. I'll remind you when you reach the station.", set()) == {"place_reminder"}
    assert claims.unsupported("Your reminder is set for 6 pm.", set()) == {"reminder"}
    assert claims.unsupported("Theek hai, station pahunchne par yaad dila dunga.", set()) == {"place_reminder"}


def test_offer_is_not_a_claim():
    assert claims.unsupported("Would you like me to remind you at the station?", set()) == set()
    assert claims.unsupported("I can remind you when you get there. Tap the button to set it.", set()) == set()
    assert claims.unsupported("I can't book tickets, but here is how to do it.", set()) == set()


def test_done_is_fine():
    assert claims.unsupported("I've set a reminder for the station.", {"place_reminder"}) == set()


def test_only_the_amount_in_brackets_goes_when_the_rest_stands():
    text = "**13:00** Lunch at a French café (₹400).\n**15:00** The museum (₹10, closed on Mondays). Go early."
    assert claims.without(text, ["₹400"]) == text.replace(" (₹400)", "")
    assert claims.without("Go by bus. It costs 40 rupees.", ["40 rupees"]) == "Go by bus."


@pytest.mark.parametrize("text,found", [
    ("**Natraj Dining Hall** is **300 m** away. Another choice is **Ambrai**, further and more formal.", ["Ambrai"]),
    ("**Natraj** is **Open Now**, a **5 min walk**. **Tip**: go before 3. **Vegetarian Thali** for lunch.", []),
    ("**Cafe Natraj** or **Ambrai Restaurant**", ["Ambrai Restaurant"]), ("**नटराज डाइनिंग हॉल** पास में है", [])])
def test_a_place_nobody_named_is_found(text, found):
    assert claims.strangers(text, '{"places": [{"name": "Natraj Dining Hall", "note": "vegetarian"}]} a restaurant near me') == found


def test_the_times_of_a_plan_are_the_planners():
    """The planner said 16:00; the answer put a boat ride at 15:30 before it."""
    plan = ["10:30-13:00 City Palace", "13:15-14:15 Lunch", "16:00-18:00 Sajjangarh (30 min drive before)"]
    text = ("**10:30** City Palace.\n**13:15** Lunch at 13:30 if you are late.\n**15:30** Boat ride. From Rameshwar Ghat.\n"
            "- **16:00** Sajjangarh.\n**19:40** Your train.")
    assert claims.off_plan(text, plan, "train at 19:40") == ["15:30"]
    assert claims.off_plan(text, [], "") == [], "without a planner the times are proposals"
    assert "Rameshwar" not in (kept := claims.without_steps(text, ["15:30"])) and kept.count("\n") == 3


def test_never_claims_a_booking():
    assert "booked" in claims.unsupported("I have booked the cab for you.", set())


def test_a_family_that_was_not_told_is_found():
    assert claims.unsupported("I've shared your live location with your family.", set()) == {"share_location"}
    assert claims.unsupported("Stay calm, help is on the way.", set()) == {"call"}


@pytest.mark.parametrize("fact", [
    "Your hotel is booked from 12 to 14 December.",            # read from the plan, not something Saarthi did
    "You added Ooty Lake to your trip on Monday.",
    "The Nilgiri train was booked for 23 December.",
    "I've put together a plan for your day.",
    "Say this at the desk: \"I have booked a room for two.\"",
    "I'd call the hotel before 9 pm to confirm.",
])
def test_facts_are_left_alone(fact):
    assert claims.unsupported(fact, set()) == set()


def test_an_unkept_promise_becomes_an_offer():
    text = "Done. I'll remind you when you reach the station. The train leaves at 18:05."
    assert claims.settle(text, set(), {"place_reminder"}) == "Tap the button below to set the reminder. The train leaves at 18:05."
    out = claims.settle("I have booked the cab for you.\n- It costs about 300 rupees.", set(), set())
    assert "booked the cab" not in out and out.endswith("\n- It costs about 300 rupees.")
    assert claims.settle(text, {"place_reminder"}, set()) == text


def test_asking_for_a_reminder_is_understood():
    assert claims.wants("Remind me to buy tea when I reach Coonoor") == {"place_reminder"}
    assert claims.wants("remind me at 6 pm to leave") == {"reminder"}
    assert claims.wants("स्टेशन पहुंचने पर याद दिलाना") == {"place_reminder"}
    assert claims.wants("Where can I buy tea in Coonoor?") == set()


def test_the_time_of_a_reminder():
    now = datetime(2026, 12, 22, 19, 0, tzinfo=IST)
    at = lambda **p: tools._when(now, **p)  # noqa: E731
    assert at(minutes=20) == now + timedelta(minutes=20)
    assert at(time="6:30 am") == datetime(2026, 12, 23, 6, 30, tzinfo=IST)      # passed today: the next one
    assert at(time="21:15") == datetime(2026, 12, 22, 21, 15, tzinfo=IST)
    assert at(date="2026-12-24") == datetime(2026, 12, 24, 9, 0, tzinfo=IST)
    assert at(date="2026-12-20", time="10:00") is None and at(time="soon") is None and at() is None


@pytest.mark.asyncio
async def test_a_reminder_asked_for_is_done_at_once(monkeypatch):
    async def point(ctx, place, city):
        return 11.3530, 76.7959, "Coonoor", True
    monkeypatch.setattr(tools, "_named_point", point)
    ctx = tools.Ctx(s=None, user_id="u", can_do={"place_reminder", "reminder"}, wants={"place_reminder"})
    res = await tools.t_app_action(ctx, "place_reminder", "Buy tea", place="Coonoor", note="Buy tea")
    assert res.get("done") and not ctx.actions and ctx.did == {"place_reminder"}
    b = ctx.blocks[0]
    assert (b["type"], b["kind"], b["note"], b["place"], b["reach"]) == \
        ("did", "place_reminder", "Buy tea", "Coonoor", "city")
    # Saarthi's own idea, or an app that cannot do it: a button, as before.
    for c in (tools.Ctx(s=None, user_id="u", can_do={"place_reminder"}), tools.Ctx(s=None, user_id="u", wants={"place_reminder"})):
        res = await tools.t_app_action(c, "place_reminder", "Buy tea", place="Coonoor", note="Buy tea")
        assert res.get("button_shown") and len(c.actions) == 1 and not c.blocks and c.offered == {"place_reminder"}


@pytest.mark.asyncio
async def test_a_promise_without_a_tool_call_is_kept(monkeypatch):
    """The real case: "Sure, I'll remind you when you reach the station" and nothing on the Reminders page."""
    asked = []

    async def generate(task, contents, **kw):
        asked.append(kw["tool_config"]["functionCallingConfig"])
        return SimpleNamespace(data=[{"name": "app_action", "args": {
            "kind": "place_reminder", "label": "Show the ticket", "place": "the station", "note": "Show the ticket"}}])

    async def point(ctx, place, city):
        return 11.0, 76.9, "Coimbatore Junction", False
    monkeypatch.setattr(agent, "generate", generate)
    monkeypatch.setattr(tools, "_named_point", point)
    said = "Sure. I'll remind you to show the ticket when you reach the station."
    ctx = tools.Ctx(s=None, user_id="u", can_do={"place_reminder"}, wants={"place_reminder"})
    assert await agent._keep_word(ctx, said, [], "", [], 60) == said
    assert ctx.blocks[0]["place"] == "Coimbatore Junction"
    assert asked == [{"mode": "ANY", "allowedFunctionNames": ["app_action"]}]
    # An app that cannot set it by itself gets the button, and words that match it.
    old = tools.Ctx(s=None, user_id="u", wants={"place_reminder"})
    assert await agent._keep_word(old, said, [], "", [], 60) == "Sure. Tap the button below to set the reminder."
    assert [a["kind"] for a in old.actions] == ["place_reminder"]


@pytest.mark.parametrize("text", [
    "Got it. I'll remember that you are vegetarian.", "I've noted that you don't like crowds.", "I will keep that in mind for later.",
    "Theek hai, main yaad rakhunga ki aap veg hain.", "Note kar liya, aapko bheed pasand nahi.", "मैं याद रखूँगा कि आप शाकाहारी हैं।",
    "मी हे लक्षात ठेवेन."])
def test_remembering_is_a_promise_too(text):
    """"I'll remember that" and nothing in what Saarthi remembers: the next plan had a steak house in it."""
    assert claims.unsupported(text, set()) == {"remembered"}
    assert claims.unsupported(text, {"remembered"}) == set()


@pytest.mark.parametrize("text", [
    "Remember to carry water.", "I remember you like slow mornings, so we begin at ten.", "Keep in mind that the fort closes at 5 pm.",
    "Yaad rakhiye, fort Monday ko band hai.", "Your note is saved in the trip.", "Say it and I'll keep it in mind."])
def test_advice_to_remember_is_not_one(text):
    assert "remembered" not in claims.unsupported(text, set())


@pytest.mark.asyncio
async def test_what_it_says_it_remembers_is_saved(monkeypatch):
    kept = []

    async def generate(task, contents, **kw):
        assert kw["tool_config"]["functionCallingConfig"]["allowedFunctionNames"] == ["remember"]
        return SimpleNamespace(data=[{"name": "remember", "args": {"key": "diet", "value": "vegetarian"}}])

    async def put(s, user_id, key, value, source="chat", instead=True):
        kept.append((key, value))
        return {"key": key} if user_id != "full" else None
    monkeypatch.setattr(agent, "generate", generate)
    monkeypatch.setattr(tools.memory, "put", put)
    said = "I'll remember that you are vegetarian. Natraj is close by."
    assert await agent._keep_word(tools.Ctx(s=None, user_id="u"), said, [], "", [], 60) == said
    assert kept == [("diet", "vegetarian")]
    assert await agent._keep_word(tools.Ctx(s=None, user_id="full"), said, [], "", [], 60) == \
        "That counts for this chat. Natraj is close by."


def test_the_place_found_is_the_place_named():
    same = tools._same_place
    assert same("Coimbatore railway station", "Coimbatore Junction railway station", "Coimbatore")
    assert not same("Coimbatore railway station", "Ooty railway station", "Ooty", "Udhagamandalam")
    assert not same("the station", "Ooty railway station", "Ooty")
    assert same("Sim's Park", "Sims Park", "Coonoor") and not same("Rose Garden", "Tea Garden", "Ooty")
    assert same("hawamehal", "Hawa Mahal", "Jaipur") and same("MG Road", "Mahatma Gandhi Road, Bengaluru", "Bengaluru")
    assert same("CST", "Chhatrapati Shivaji Maharaj Terminus", "Mumbai") and same("Kormangala", "Koramangala, Bengaluru", "Bengaluru")
    assert not same("Miyapur", "Madhapur", "Hyderabad") and not same("Sai Temple", "Shri Adinath Temple", "Jaipur")


@pytest.mark.asyncio
async def test_my_hotel_and_the_station_come_from_the_plan(monkeypatch):
    from server.intel.trips.plan import Item, Plan, Spot
    from server.routers import trip_v2
    spot = lambda n, lat: Spot(name=n, lat=lat, lng=76.0)  # noqa: E731
    plan = Plan(items=[
        Item(kind="stay", place=spot("Old Lodge", 9), start="2026-12-18", end="2026-12-20"),
        Item(kind="travel", mode="train", origin=spot("Mettupalayam", 11.3), to=spot("Coonoor", 11.35),
             start="2026-12-22T07:10", end="2026-12-22T10:30"),
        Item(kind="stay", place=spot("Hill View Inn", 11.4), start="2026-12-22", end="2026-12-24")])

    async def load_for(uid):
        return plan
    monkeypatch.setattr(trip_v2, "load_for", load_for)

    async def name(place, hour):
        ctx = tools.Ctx(s=None, user_id="u", now=datetime(2026, 12, 22, hour, 0, tzinfo=IST))
        found = await tools._plan_point(ctx, place)
        return found and found[2]
    assert await name("my hotel", 8) == "Hill View Inn"
    assert await name("the station", 6) == "Mettupalayam"          # not left yet: where the train starts
    assert await name("the station", 9) == "Coonoor"               # on the train: where they get off
    assert await name("the airport", 9) is None and await name("Rose Garden", 9) is None
