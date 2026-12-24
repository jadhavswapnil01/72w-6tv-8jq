"""What was said before is not lost: "ok" to an offer carries it out, "the second one" is the place on the card, what an edit took away is
gone, and what they told about themselves is added to, not written over (chat/thread.py, chat/memory.py)."""
import asyncio
from datetime import datetime
from types import SimpleNamespace

import pytest

from server.intel.chat import agent, memory, prompt, route, thread, tools, whereabouts
from server.intel.chat.route import Form, Look
from server.intel.llm import LLMError
from server.intel.llm.run import LLMResult

# The talk of 24 December 2026 on a phone: both times "Ok" was taken for small talk, and nothing was looked up.
DINNER = "Alright, let's figure out dinner next since those spots are closed."
TALK = [("user", "What do you think where am i now"), ("assistant", "You are in Pune, close to your hotel near the center."),
        ("user", "Ok"), ("assistant", DINNER)]


@pytest.mark.parametrize("answer,offer", [
    (DINNER, DINNER), ("You are in Pune, close to your hotel near the center.", ""),
    ("The fort closes at 5. Shall I find a place for dinner near you?", "Shall I find a place for dinner near you?"),
    ("Swami Veg is 900 m away.\n\nWhich one sounds good for tonight?", "Which one sounds good for tonight?"),
    ("Have a good rest, and let me know if you want to lock in a spot for tomorrow.", "Have a good rest, and let me know if you want to lock in a spot for tomorrow."),
    ("Done, I'll remind you at 17:00.", ""), ("I can't see your position.", ""), ("किला बंद है। क्या मैं खाना ढूंढूं?", "क्या मैं खाना ढूंढूं?"),
    ("Fort band hai. Kya main dinner dhoond doon?", "Kya main dinner dhoond doon?"), ("You can walk there; it is rated 4.1.", "")])
def test_what_an_answer_offers(answer, offer):
    assert thread.offered(answer) == offer


@pytest.mark.parametrize("message,kind", [
    ("Ok", "yes"), ("ok do it", "yes"), ("Yes please!", "yes"), ("haan ji", "yes"), ("ठीक है", "yes"), ("theek hai karo", "yes"), ("sure, go ahead", "yes"),
    ("சரி", "yes"), ("👍", "yes"), ("no thanks", "no"), ("not now", "no"), ("nahi", "no"), ("thanks", None), ("ok thanks", None),
    ("ok but only veg", None), ("hello", None), ("no problem", None), ("Which one?", None)])
def test_yes_and_no_to_an_offer(message, kind):
    got = thread.reply(message, TALK)
    assert (got.kind if got else None) == kind and (got is None or got.offer == DINNER)


def test_an_answer_to_a_question_is_neither_and_a_nod_to_nothing_is_a_nod():
    asked = [("user", "plan my day"), ("assistant", "Do you eat meat?")]
    assert thread.reply("no", asked).kind == "answer" and thread.reply("yes", asked).kind == "answer"
    assert thread.reply("ok thanks", [("user", "hi"), ("assistant", "Shall I find dinner?")]).kind == "yes"
    assert thread.reply("Ok", TALK[:2]) is None and thread.reply("Ok", []) is None


def _fakes(monkeypatch, rows=(), look=None):
    """agent.respond without a database and models; returns what the models were told."""
    told = SimpleNamespace(looks=[], thinks=[])

    async def nothing(*_, **__):
        return []

    async def no_plan(*_):
        return None

    async def run_json(task, text, out, **kw):
        told.looks.append(text)
        if look is None:
            raise LLMError("busy")
        return LLMResult(data=Form(**look), text="", model="m")

    async def think(ctx, contents, system, seen, message, **kw):
        told.thinks.append(SimpleNamespace(ctx=ctx, contents=contents, system=system, look=seen, message=message))
        yield {"answer": {"text": "Swami Veg is 900 m away.", "raw": "", "model": "m", "next": [], "shown": "", "put_right": 0}}

    async def kept_rows(*_):
        return list(rows)

    async def no_text(*_, **__):
        return ""
    for of, name, fake in [(agent, "_rows", kept_rows), (agent, "_earlier", no_text), (agent, "_save", nothing), (agent, "_gist", no_text),
                           (agent.memory, "items", nothing), (tools, "my_plan", no_plan), (route, "danger", nothing), (route, "run_json", run_json),
                           (route, "models_for", nothing), (agent, "think", think), (agent, "_kept_look", nothing)]:
        monkeypatch.setattr(of, name, fake)
    monkeypatch.setattr(route.reader, "ready", lambda: False)
    monkeypatch.setattr(route.heads, "read", nothing)
    return told


def _ask(message, talk, **kw):
    c = tools.Ctx(s=None, user_id="u", lat=18.5, lng=73.8, pos_age_s=20, accuracy_m=10)

    async def run():
        return [e async for e in agent.respond(None, "u", message=message, conversation_id="c1", ctx=c,
                                               client_history=[{"role": w, "content": t} for w, t in talk], **kw)]
    return asyncio.run(run())


def test_ok_to_dinner_finds_dinner(monkeypatch):
    told = _fakes(monkeypatch, look=dict(intent="near", depth="normal", needs=["near"], kind="dinner", means="Find a place for dinner near me now"))
    _ask("Ok", TALK)
    [t] = told.thinks
    assert DINNER in told.looks[0] and not t.look.talk and t.message == "Find a place for dinner near me now"
    assert agent.lookups(t.ctx, t.look, t.message) == [("nearby", {"kind": "dinner"})]
    last = " ".join(p["text"] for p in t.contents[-1]["parts"])
    assert last.startswith("Ok") and DINNER in last and "yes to what you offered" in last


def test_ok_to_nothing_stays_a_nod_and_no_is_accepted(monkeypatch):
    told = _fakes(monkeypatch)
    _ask("Ok", TALK[:2])
    _ask("no thanks", TALK)
    nod, no = told.thinks
    assert nod.look.talk and no.look.talk and told.looks == []
    assert [len(t.contents[-1]["parts"]) for t in (nod, no)] == [1, 2] and "no to" in no.contents[-1]["parts"][1]["text"]


def test_yes_to_a_question_about_danger_is_an_emergency(monkeypatch):
    told = _fakes(monkeypatch)
    _ask("yes", [("user", "a man was behind me"), ("assistant", "Is he still following you?")])
    assert told.thinks[0].look.emergency


def test_when_no_model_reads_the_yes_the_answer_still_knows_the_offer(monkeypatch):
    told = _fakes(monkeypatch)
    _ask("Ok", TALK)
    [t] = told.thinks
    assert not t.look.talk and not t.look.known and DINNER in t.contents[-1]["parts"][1]["text"]


def row(i, role, text, *blocks):
    return SimpleNamespace(id=i, role=role, text=text, blocks=list(blocks))


def test_the_phone_says_what_belongs_to_the_talk_and_the_server_has_all_of_it():
    long = "The fort is open. " * 60
    rows = [row(1, "user", "Ok"), row(2, "assistant", "First."), row(3, "user", "Ok"), row(4, "assistant", long), row(5, "user", "Edited away?"),
            row(6, "assistant", "Gone."), row(7, "event", "moved the fort")]
    phone = [("user", "Ok"), ("assistant", long[:700] + "…"), ("user", "asked without internet"), ("assistant", "from the phone")]
    turns, mine = thread.together(rows, [{"role": r, "content": t} for r, t in phone])
    assert [t["content"] for t in turns] == ["Ok", "First.", "Ok", long, "asked without internet", "from the phone"]
    assert [r.id for r in mine] == [1, 2, 3, 4]
    turns, mine = thread.together(rows, [])
    assert [t["role"] for t in turns] == ["user", "assistant"] * 3 + ["event"] and len(mine) == 7
    # Words the phone tells differently must not cost the cards.
    assert len(thread.together(rows, [{"role": "user", "content": "something else"}])[1]) == 7


VEG = {"type": "place_list", "id": "l1", "title": "Vegetarian food", "items": [
    {"name": "Swami Veg", "lat": 18.52, "lng": 73.85, "distance_m": 900, "gid": "g1", "closes": "2026-12-24T23:30", "phone": "020 5550 101"},
    {"name": "Idly House", "lat": 18.51, "lng": 73.84, "distance_m": 1800, "gid": "g2", "closes": "2026-12-24T18:00"}]}


def test_the_places_on_the_card_are_known_by_number_and_name():
    ctx = tools.Ctx(s=None, user_id="u", now=datetime(2026, 12, 24, 18, 36, tzinfo=agent.IST), shown=[VEG])
    line = thread.on_screen(ctx.shown, ctx.now)
    assert "1. Swami Veg, 900 m, open until 23:30, phone 020 5550 101" in line and "2. Idly House, 1.8 km" in line and "18:00" not in line
    assert tools._shown_point(ctx, "Swami Veg") == (18.52, 73.85, "Swami Veg") and tools._shown_point(ctx, "Another Veg Place") is None
    spot = tools._trip_spot("idly house", "Pune", ctx)
    assert (spot.name, spot.lat, spot.gplace) == ("Idly House", 18.51, "g2")
    assert "1. Swami Veg" in prompt.facts(ctx, Look(intent="way")) and "Swami" not in prompt.facts(ctx, Look(intent="chat", talk=True))


def test_nothing_falls_between_the_summary_and_the_messages():
    rows = [row(i, "user" if i % 2 else "assistant", str(i)) for i in range(1, 25)]
    assert [r.id for r in agent._window(rows, 0)][0] == 5, "never more than fits, as long as there is no summary"
    assert [r.id for r in agent._window(rows, 11)][0] == 12, "all that the summary does not hold"
    assert [r.id for r in agent._window(rows, 22)][0] == 15, "always the last ten"


@pytest.mark.parametrize("name,args,how", [("nearby", {"kind": "dinner"}, "exact"), ("nearby", {"kind": "dinner", "around": "Hawa Mahal"}, None),
                                           ("safe_route", {"to": "the fort"}, "rough"), ("safe_route", {"to": "x", "origin": "y"}, None), ("weather", {}, None)])
def test_a_tool_the_model_chose_waits_for_the_position_too(name, args, how):
    """Seen on a phone: dinner "near you" was measured from where they had been 24 minutes before."""
    ctx = tools.Ctx(s=None, user_id="u", can_locate=True, lat=18.5, lng=73.8, accuracy_m=20, pos_age_s=4000 if name == "safe_route" else 1440)
    assert whereabouts.missing_for(ctx, name, args) == how
    ctx.can_locate = False
    assert whereabouts.missing_for(ctx, name, args) is None


def test_what_they_told_is_added_to():
    assert memory.joined("vegetarian", "no onion or garlic") == "vegetarian; no onion or garlic"
    assert memory.joined("vegetarian", "Vegetarian") == "vegetarian" and memory.joined("likes forts", "forts") == "likes forts"
    assert memory.joined("forts", "forts and old temples") == "forts and old temples"
    assert len(memory.joined("a" * 200, "b" * 200)) <= memory.MAX_CHARS and memory.joined("a" * 200, "b" * 200).startswith("b")


@pytest.mark.parametrize("message,tells", [
    ("I don't eat meat", True), ("we are travelling with my mother, she can't climb stairs", True), ("mujhe teekha pasand nahi", True), ("मुझे भीड़ पसंद नहीं", True),
    ("where can I eat", False), ("Ok", False), ("I want to go to the fort", False), ("what is Hampi", False)])
def test_only_what_they_say_about_themselves_is_looked_at(message, tells):
    assert memory.tells(message) == tells


def test_a_model_may_only_keep_their_own_words(monkeypatch):
    saved = []

    async def run_json(task, text, out, **kw):
        return LLMResult(data=out(told=[dict(key="diet", value="vegetarian", words="I don't eat meat"),
                                        dict(key="budget", value="low", words="something cheap"),
                                        dict(key="health_note", value="weak knees", words="I don't eat meat")]), text="", model="m")

    async def put(s, user, key, value, source="chat", instead=True):
        saved.append((key, value, instead))

    async def no(*_):
        return False
    monkeypatch.setattr(memory, "run_json", run_json)
    monkeypatch.setattr(memory, "put", put)
    monkeypatch.setattr(memory, "_paused", no)

    class Session:
        async def __aenter__(self):
            return self

        async def __aexit__(self, *_):
            return False
    monkeypatch.setattr(memory.intel_db, "session", Session)
    asyncio.run(memory.learn("u", "I don't eat meat, and where is the fort?", []))
    assert saved == [("diet", "vegetarian", False)]
