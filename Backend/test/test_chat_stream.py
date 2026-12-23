"""An answer is shown while it is written, but nothing doubtful before it is checked (design 23.4)."""
import asyncio

import pytest

from server.intel.chat import agent, gate, prompt, tools
from server.intel.chat.route import Look
from server.intel.llm.run import LLMResult

ASKED = "where does my train leave"
FACTS = "Marudhar Express 14854, leaves Jaipur Junction at 17:15"


def _shown(text, settle=lambda s: s, size=5, restart_after=None, may_look=False, calls=None):
    """What a gate lets through when [text] arrives in small pieces, and what is left."""
    async def judge(sentence, before):
        await asyncio.sleep(0)
        return settle(sentence)

    async def run():
        door = gate.Gate(judge, enough=0)
        door.begin(may_look)

        async def write():
            for i in range(0, len(text), size):
                await asyncio.sleep(0)
                if restart_after is not None and i >= restart_after > i - size:
                    await asyncio.sleep(0.05)
                    told.append(door.restart())
                door.feed(text[i:i + size])
            return LLMResult(data=calls, text=text, model="m", raw={})
        writing = asyncio.create_task(write())
        return [s async for s in door.until(writing)], door
    told = []
    pieces, door = asyncio.run(run())
    assert "".join(pieces) == door.shown
    return pieces, door.unshown(), told


def test_whole_sentences_as_they_come():
    text = "Take the metro. It costs Rs. 40 from St. Thomas Mount!\n\n\n1. Get off at Egmore.\n2. Walk five minutes"
    pieces, left, _ = _shown(text)
    assert pieces == ["Take the metro. ", "It costs Rs. 40 from St. Thomas Mount!\n\n", "1. Get off at Egmore.\n"]
    assert left == "2. Walk five minutes"
    assert _shown("किला खुला है। टिकट ५० रुपये का है। आइए")[0] == ["किला खुला है। ", "टिकट ५० रुपये का है। "]


def test_what_is_wrong_is_put_right_where_it_stands():
    text = "It is near.\n\n1. Go to platform 4.\n2. Have fun.\nBye now "
    assert _shown(text, lambda s: s.replace("platform 4", "the board"))[0] == [
        "It is near.\n\n", "1. Go to the board.\n", "2. Have fun.\n"], "the number and the line stay"
    assert _shown(text, lambda s: "" if "4" in s else s)[0] == ["It is near.\n\n", "2. Have fun.\n"], "left out"
    pieces, left, _ = _shown("It is near. I set a reminder. Have fun. Bye", lambda s: None if "I set" in s else s)
    assert (pieces, left) == (["It is near. "], "I set a reminder. Have fun. Bye"), "judged when the model is through"
    assert _shown("Go early.\nNEXT: How far is it? | Any food? | Is it open?\n")[0] == ["Go early.\n"]


def test_a_few_words_never_stand_alone_while_the_rest_is_checked():
    """"Sure, here you go!", nothing for four seconds, then all the rest: each sentence waited until the one before was checked."""
    text = ("Sure, here you go! The closest one is Annapurna, 350 m away, about five minutes on foot. Govind is 520 m away. "
            "It is cheaper, too. Enjoy your dinner!\nNEXT: How do I get there?")
    busy, most, seen = [], [], []

    async def judge(sentence, before):
        busy.append(sentence)
        most.append(len(busy))
        seen.append((sentence, before))
        await asyncio.sleep(0.05 if "Annapurna" in sentence else 0.01)          # a later one is through before it
        busy.remove(sentence)
        return sentence

    async def run():
        door = gate.Gate(judge)
        door.begin()

        async def write():
            for i in range(0, len(text), 9):
                await asyncio.sleep(0)
                door.feed(text[i:i + 9])
            return LLMResult(data=None, text=text, model="m", raw={})
        return [s async for s in door.until(asyncio.create_task(write()))], door
    pieces, door = asyncio.run(run())
    assert "".join(pieces) == text.split("NEXT")[0] and door.unshown().startswith("NEXT"), "in their order, whoever is through first"
    assert pieces[0].startswith("Sure, here you go! The closest one is Annapurna, 350 m away, about five minutes on foot. ")
    assert max(most) >= 3, "side by side"
    assert all(before == text[:text.index(sentence)] for sentence, before in seen)


def test_an_item_goes_with_its_beginning():
    """"10:00 Visit the fort" cannot be, so "It is lovely there" has nothing to stand on."""
    text = "Your day:\n- **10:00** Visit the fort. It is lovely there.\n- **11:00** Eat. Take your time.\n12:00 The fort. Lovely. Go"
    out = lambda s: "" if "fort" in s else s  # noqa: E731
    pieces, left, _ = _shown(text, out)
    assert pieces == ["Your day:\n", "- **11:00** Eat. ", "Take your time.\n"] and left == ""
    assert _shown("See the fort. Bring water. Go", out)[:2] == (["Bring water. "], "Go"), "in a paragraph the others stay"


def test_after_a_look_it_does_not_open_a_second_time_in_other_words():
    """Seen on a phone: two nearly equal first sentences, one from before the plan was worked out and one from after."""
    before = "Tomorrow in Pune is a good day for history, with the old fort in the morning.\n"
    after = ("Tomorrow is a good day for history in Pune, starting with the old fort in the morning.\n"
             "The museum opens at ten and is a short walk away.\nTomorrow the old fort is quiet in the morning, so history is a good start.\n")

    async def fine(sentence, before):
        return sentence

    async def run():
        door, out = gate.Gate(fine, enough=0), []
        for text, calls in ((before, [{"name": "plan_day"}]), (after, None)):
            door.begin()
            door.feed(text)
            writing = asyncio.get_running_loop().create_future()

            async def read():
                out.extend([s async for s in door.until(writing)])
            reading = asyncio.create_task(read())
            for _ in range(20):
                await asyncio.sleep(0)
            writing.set_result(LLMResult(data=calls, text=text, model="m", raw={}))
            await reading
        return "".join(out)
    shown = asyncio.run(run())
    assert shown.startswith(before) and "starting with" not in shown and "museum opens at ten" in shown
    assert "so history is a good start" in shown, "only the opening is compared this freely"


def test_let_me_look_is_no_answer():
    assert _shown("Let me look that up. ", may_look=True, calls=[{"name": "x"}])[0] == []
    assert "".join(_shown("It opens at 9. Bring water. Then", may_look=True)[0]) == "It opens at 9. Bring water. "
    assert _shown("It opens at 9. ", may_look=True)[0] == ["It opens at 9. "]


def test_another_model_goes_on_from_what_they_have_read():
    pieces, left, told = _shown("Half of a sent|Go by bus. It is cheap. Really", restart_after=15, size=15)
    assert ("".join(pieces), left, told) == ("Go by bus. It is cheap. ", "Really", [None]), "nothing was read yet: it starts anew"
    pieces, left, told = _shown("Go by bus. It is |It is a short ride. Go by bus... Really", restart_after=18, size=9)
    assert pieces[0] == "Go by bus. " and "It is a short ride. " in pieces and "Go by bus." in told[0]
    text = "Take the blue line to Egmore. It Take the blue line to Egmore. Then walk. Bye"
    assert _shown(text, restart_after=33, size=33)[0] == ["Take the blue line to Egmore. ", "Then walk. "], "not twice"


def _think(monkeypatch, *answers, live=True, look=None, told=None):
    """The events of one answer; [answers]: what the model writes at each call, a str or an LLMResult with calls. [told]:
    takes the instructions of each call."""
    left = list(answers)

    async def model(task, contents, on_text=None, on_restart=None, system=None, **kw):
        said = left.pop(0)
        if told is not None:
            told.append(system)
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


def test_only_the_sentence_with_the_mistake_changes_and_before_it_is_shown(monkeypatch):
    """The first words stood there after 2 s; ten seconds later all of it was replaced because of one number."""
    events, answer = _think(monkeypatch, "Your train leaves at 5:15 pm. It goes from platform 4. Be there early. Safe travels!",
                            "The board at the station shows the platform.")
    assert "".join(e["delta"] for e in events) == "Your train leaves at 5:15 pm. The board at the station shows the platform. Be there early. "
    assert answer["text"] == "".join(e["delta"] for e in events) + "Safe travels!" and answer["put_right"] == 1
    assert gate.rest(answer["text"], answer["shown"]) == "Safe travels!"


def test_a_sentence_that_cannot_be_put_right_is_left_out(monkeypatch):
    long = "It goes from platform 4, and here is a lot more that nobody asked for. " * 6
    for again in ("It goes from platform 4.", long):
        events, answer = _think(monkeypatch, "Your train leaves at 5:15 pm. It goes from platform 4. Be there early. Bye", again)
        assert answer["text"] == "Your train leaves at 5:15 pm. Be there early. Bye"


def test_what_stays_doubtful_after_the_second_look_is_not_shown(monkeypatch):
    """Four of six prices nobody gave were shown to the writer, two of them stayed, and the traveller read those."""
    told = []

    async def wrong(facts, question, answer, before=""):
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
    assert events[-1]["answer"]["text"] == "Share the ticket and Saarthi reads it."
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
    assert [w for w, _ in asked] == [min(words, agent.WAIT_S), 3.0, 3.0]


@pytest.mark.parametrize("message,look,rules", [
    ("Can I get on at Sawai Madhopur instead of Jaipur?", Look(intent="fact"), True), ("what is the lake like", Look(intent="fact"), False),
    ("instead of Jaipur?", Look(known=False), True)])
def test_the_railway_rules_come_along_when_the_plan_holds_a_train(message, look, rules):
    assert ("INDIAN RAILWAYS" in prompt.system(look, "Today: train 12399 from Jaipur", message=message)) == rules


def _lookup(text):
    return LLMResult(data=[{"name": "trip_read", "args": {}}], text=text, model="m",
                     raw={"parts": [{"text": text}, {"functionCall": {"name": "trip_read", "args": {}}}]})


def test_the_answer_goes_on_after_a_lookup(monkeypatch):
    told = []
    events, answer = _think(monkeypatch, _lookup("Let me look. "), "It leaves from platform 4. Go now", told=told)
    assert [next(iter(e)) for e in events] == ["tool", "tool"] and "NOT SHOWN" in told[1]
    assert (answer["shown"], answer["text"]) == ("", "It leaves from platform 4. Go now"), "too short to be shown in two parts"
    told.clear()
    events, answer = _think(monkeypatch, _lookup("Your train leaves at 5:15 pm. Be there half an hour before that, and have your ticket "
                                                 "and an ID at hand. I look for the platform. "),
                            "It leaves from platform 4. Go now", told=told)
    assert [next(iter(e)) for e in events] == ["delta", "tool", "tool", "delta"]
    assert answer["text"].startswith("Your train leaves at 5:15 pm. ") and answer["text"].endswith("It leaves from platform 4. Go now")
    assert "Your train leaves at 5:15 pm." in told[1] and "Repeat none of it" in told[1] and told[0] == "be kind"


def test_an_old_app_gets_the_answer_as_before(monkeypatch):
    events, answer = _think(monkeypatch, "Your train leaves at 5:15 pm. Safe travels!", live=False)
    assert events == [] and answer["shown"] == "" and gate.rest(answer["text"], "") == answer["text"]


@pytest.mark.parametrize("answer,shown,left", [("One. Two.", "One. ", "Two."), ("One.", "One. ", ""), ("Two.", "One. ", None),
                                               ("One.\n\nTwo", "One.\n\n", "Two")])
def test_what_is_left_to_show(answer, shown, left):
    assert gate.rest(answer, shown) == left
