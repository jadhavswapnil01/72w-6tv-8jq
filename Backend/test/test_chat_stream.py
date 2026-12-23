"""An answer is shown while it is written, but nothing doubtful before it is checked (design 23.4)."""
import asyncio

import pytest

from server.intel.chat import agent, gate, prompt, tools
from server.intel.chat.route import Look
from server.intel.llm.run import LLMResult

ASKED = "where does my train leave"
FACTS = "Marudhar Express 14854, leaves Jaipur Junction at 17:15"


def _shown(text, fine=lambda s: True, size=5, restart_after=None):
    """What a gate lets through when [text] arrives in small pieces."""
    async def check(sentence):
        await asyncio.sleep(0)
        return fine(sentence)

    async def run():
        door = gate.Gate(check)

        async def write():
            for i in range(0, len(text), size):
                await asyncio.sleep(0)
                if restart_after is not None and i >= restart_after > i - size:
                    await asyncio.sleep(0.01)
                    door.restart()
                door.feed(text[i:i + size])
        writing = asyncio.create_task(write())
        return [s async for s in door.until(writing)], door.shown
    return asyncio.run(run())


def test_whole_sentences_as_they_come():
    text = "Take the metro. It costs Rs. 40 from St. Thomas Mount!\n\n1. Get off at Egmore.\n2. Walk five minutes"
    pieces, shown = _shown(text)
    assert pieces == ["Take the metro. ", "It costs Rs. 40 from St. Thomas Mount!\n\n", "1. Get off at Egmore.\n"]
    assert gate.rest(text, shown) == "2. Walk five minutes"
    assert _shown("किला खुला है। टिकट ५० रुपये का है। आइए")[0] == ["किला खुला है। ", "टिकट ५० रुपये का है। "]


def test_nothing_after_a_doubt_and_no_proposals():
    text = "It is near. Platform 4 it is. Have fun. Bye now "
    assert _shown(text, fine=lambda s: "4" not in s)[0] == ["It is near. "]
    assert _shown("Go early.\nNEXT: How far is it? | Any food? | Is it open?\n")[0] == ["Go early.\n"]


def test_another_model_starts_over():
    assert _shown("Half of a sent|Go by bus. It is cheap. Really", restart_after=15, size=15)[0] == ["Go by bus. ", "It is cheap. "]
    pieces, shown = _shown("Go by bus. It is |Take a cab. It is quick. Really", restart_after=18, size=9)
    assert pieces == ["Go by bus. "] and gate.rest("Take a cab. It is quick.", shown) is None


def _think(monkeypatch, *answers, live=True, look=None):
    """The events of one answer; [answers]: what the model writes at each call, a str or an LLMResult with calls."""
    left = list(answers)

    async def model(task, contents, on_text=None, on_restart=None, **kw):
        said = left.pop(0)
        res = said if isinstance(said, LLMResult) else LLMResult(data=None, text=said.strip(), model="m", raw={})
        for i in range(0, len(res.text), 7):
            await asyncio.sleep(0)
            if on_text:
                on_text(res.text[i:i + 7])
        return res

    async def call(ctx, name, args):
        return {"platform": 4}
    monkeypatch.setattr(agent, "generate", model)
    monkeypatch.setattr(tools, "call", call)

    async def run():
        ctx = tools.Ctx(s=None, user_id="u")
        return [e async for e in agent.think(ctx, [{"role": "user", "parts": [{"text": ASKED}]}], "be kind",
                                             look or Look(intent="trip", depth="short"), ASKED, facts=FACTS, live=live)]
    events = asyncio.run(run())
    assert not left
    return events[:-1], events[-1]["answer"]


def test_a_number_nobody_gave_is_not_shown_before_it_is_checked(monkeypatch):
    events, answer = _think(monkeypatch, "Your train leaves at 5:15 pm. It goes from platform 4. Safe travels!",
                            "Your train leaves at 5:15 pm. The board at the station shows the platform. Safe travels!")
    assert events == [{"delta": "Your train leaves at 5:15 pm. "}]
    assert "platform 4" not in answer["text"]
    assert gate.rest(answer["text"], answer["shown"]) == "The board at the station shows the platform. Safe travels!"


def test_what_stays_doubtful_after_the_second_look_is_not_shown(monkeypatch):
    """Four of six prices nobody gave were shown to the writer, two of them stayed, and the traveller read those."""
    told = []

    async def wrong(facts, question, answer):
        return [p for p in ("₹150", "₹260", "₹370", "₹480", "₹590", "₹700") if p in answer]

    async def model(task, contents, **kw):
        told.append(contents[-1]["parts"][0]["text"])
        return LLMResult(data=None, text="Eat at a mess. Tea is ₹150. The museum (₹260) is near.", model="m", raw={})
    monkeypatch.setattr(agent.grounded, "wrong", wrong)
    monkeypatch.setattr(agent, "generate", model)
    first = "Tea ₹150. Lunch ₹260. Bus ₹370. Boat ₹480. Room ₹590. Dinner ₹700."
    got = asyncio.run(agent._second_look(first, "facts", "a cheap day?", [], "be kind", 30))
    assert "₹590" in told[0] and "₹700" in told[0]
    assert got == "Eat at a mess. The museum is near."


def test_a_question_about_the_app_gets_the_button_too(monkeypatch):
    asked = []

    async def model(task, contents, on_text=None, tool_config=None, **kw):
        asked.append(tool_config["functionCallingConfig"])
        if len(asked) == 1:
            on_text("Share the ticket and Saarthi reads it. ")
            return LLMResult(data=None, text="Share the ticket and Saarthi reads it.", model="m", raw={})
        return LLMResult(data=[{"name": "app_action", "args": {"kind": "open_screen"}}], text="", model="m", raw={})

    async def call(ctx, name, args):
        ctx.actions.append({"kind": args["kind"]})
        return {}
    monkeypatch.setattr(agent, "generate", model)
    monkeypatch.setattr(tools, "call", call)
    ctx = tools.Ctx(s=None, user_id="u")

    async def run():
        return [e async for e in agent.think(ctx, [], "be kind", Look(intent="app", depth="line"), "how do I add my ticket", live=True)]
    events = asyncio.run(run())
    assert events[0] == {"delta": "Share the ticket and Saarthi reads it. "}       # the words did not wait for the button
    assert asked[1] == {"mode": "ANY", "allowedFunctionNames": ["app_action"]} and ctx.actions == [{"kind": "open_screen"}]


def test_proposals_without_an_answer_are_no_answer(monkeypatch):
    """"How do I add my ticket here?" got a button, two proposals and not a word."""
    events, answer = _think(monkeypatch, "NEXT: View my trip | Plan my day", "Your train leaves at 5:15 pm.")
    assert answer["text"] == "Your train leaves at 5:15 pm." and answer["next"] == ["View my trip", "Plan my day"]


def test_the_wait_for_first_words_gets_shorter_with_every_round(monkeypatch):
    asked, clock = [], [100.0]

    async def model(task, contents, words_s=None, deadline_s=None, tool_config=None, **kw):
        asked.append((round(words_s, 1), tool_config["functionCallingConfig"]["mode"]))
        clock[0] += 9
        call = {"name": "trip_read", "args": {}}
        return LLMResult(data=[call] if len(asked) < 3 else None, text="" if len(asked) < 3 else "At 5:15 pm.", model="m",
                         raw={"parts": [{"functionCall": call}]})

    async def call(ctx, name, args):
        return {}
    monkeypatch.setattr(agent, "generate", model)
    monkeypatch.setattr(tools, "call", call)
    monkeypatch.setattr(agent.time, "monotonic", lambda: clock[0])

    async def run():
        return [e async for e in agent.think(tools.Ctx(s=None, user_id="u"), [], "be kind", Look(intent="trip", depth="normal"),
                                             ASKED, facts=FACTS)]
    asyncio.run(run())
    whole, looking, words = agent.LIMITS["smart"]
    assert [m for _, m in asked] == ["AUTO", "AUTO", "NONE"], "after a while it writes from what it has"
    assert [w for w, _ in asked] == [words, 3.0, 3.0]


@pytest.mark.parametrize("message,look,rules", [
    ("Can I get on at Sawai Madhopur instead of Jaipur?", Look(intent="fact"), True), ("what is the lake like", Look(intent="fact"), False),
    ("instead of Jaipur?", Look(known=False), True)])
def test_the_railway_rules_come_along_when_the_plan_holds_a_train(message, look, rules):
    assert ("INDIAN RAILWAYS" in prompt.system(look, "Today: train 12399 from Jaipur", message=message)) == rules


def test_words_before_a_lookup_are_taken_back(monkeypatch):
    look_up = LLMResult(data=[{"name": "trip_read", "args": {}}], text="Let me look. ", model="m",
                        raw={"parts": [{"text": "Let me look. "}, {"functionCall": {"name": "trip_read", "args": {}}}]})
    events, answer = _think(monkeypatch, look_up, "It leaves from platform 4. Go now")
    kinds = [next(iter(e)) for e in events]
    assert kinds == ["delta", "tool", "tool", "replace", "delta"] and events[3] == {"replace": ""}
    assert (answer["shown"], answer["text"]) == ("It leaves from platform 4. ", "It leaves from platform 4. Go now")


def test_an_old_app_gets_the_answer_as_before(monkeypatch):
    events, answer = _think(monkeypatch, "Your train leaves at 5:15 pm. Safe travels!", live=False)
    assert events == [] and answer["shown"] == "" and gate.rest(answer["text"], "") == answer["text"]


@pytest.mark.parametrize("answer,shown,left", [("One. Two.", "One. ", "Two."), ("One.", "One. ", ""), ("Two.", "One. ", None),
                                               ("One.\n\nTwo", "One.\n\n", "Two")])
def test_what_is_left_to_show(answer, shown, left):
    assert gate.rest(answer, shown) == left
