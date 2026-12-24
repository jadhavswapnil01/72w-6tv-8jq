"""The small models on our own server: what code decides around them, and how right they are when their files are here."""
import csv
from pathlib import Path

import numpy as np
import pytest

from server.intel.chat import agent, answers, route
from server.intel.geo import towns
from server.intel.llm import LLMError
from server.intel.small import grounded, heads, meaning, reader, shelf


def test_towns_are_found_in_every_script_and_everyday_words_are_not_towns():
    names = {"मुंबई से पुणे कितने घंटे लगते हैं?": ["Mumbai", "Pune"], "ஊட்டிக்கு நேரடி பேருந்து": ["Ooty"],
             "ആലപ്പുഴയ്ക്ക് എങ്ങനെ പോകാം?": ["Alappuzha"], "train chhoot gaya, puri raat wait kiya": [],
             "museum ko plan se hata do": [], "Bus from Gaya at 5": ["Gaya"]}
    for text, want in names.items():
        assert [t.name for _, t in towns.named(text)] == want, text
    assert towns.about("How do I get to Mysuru from Bengaluru").name == "Mysore"


def test_a_head_learns_from_its_examples():
    rng = np.random.default_rng(1)
    a, b = rng.normal(0.05, 0.03, (30, 64)), rng.normal(-0.05, 0.03, (6, 64))
    head = heads.Head.fit(np.vstack([a, b]), ["a"] * 30 + ["b"] * 6)
    p = head.chances(np.vstack([rng.normal(0.05, 0.03, (5, 64)), rng.normal(-0.05, 0.03, (5, 64))]))
    assert [head.labels[i] for i in p.argmax(1)] == ["a"] * 5 + ["b"] * 5


@pytest.mark.asyncio
async def test_our_own_look_counts_only_when_it_is_sure(monkeypatch):
    says = {}

    async def read(name, text):
        return says[name]
    monkeypatch.setattr(heads, "read", read)
    says["first_look"] = [("fact line guide", 0.55), ("fact detailed guide hard", 0.3), ("way short guide", 0.15)]
    look = await route.own_look("When does the palace in Udaipur close?")
    assert (look.intent, look.depth, look.needs, look.town, look.own) == ("fact", "line", ["guide"], "Udaipur", True)
    says["first_look"] = [("fact line guide", 0.6), ("way short guide", 0.4)]
    assert await route.own_look("When does the palace close?") is None
    says["first_look"] = [("near line near", 0.95)]
    says["near_kind"] = [("pharmacy", 0.4), ("shop", 0.3)]
    assert await route.own_look("इधर कुछ मिलेगा?") is None                       # not clear what they look for
    says["near_kind"] = [("pharmacy", 0.9)]
    assert (await route.own_look("यहाँ दवा कहाँ मिलेगी?")).kind == "pharmacy"
    assert await route.own_look("and is it open?", [("user", "City Palace"), ("assistant", "A palace.")]) is None    # leans


@pytest.mark.asyncio
async def test_danger_in_any_language_is_an_emergency_before_anything_is_looked_up(monkeypatch):
    chance = {"யாரோ என்னை பின்தொடர்ந்து வர்றாங்க": 0.98, "is it safe to walk back at night? is there an auto?": 0.6}

    async def read(message, before=None):
        p = 0.99 if before and "still" in message else chance.get(message, 0.0)     # "he is still there": clear only after the talk
        return reader.Reading(asks={"trouble": 0.7, "safety": 0.3}, flags={"danger": p, "leans": 0.0}, needs={}, marks={})
    monkeypatch.setattr(reader, "ready", lambda: True)
    monkeypatch.setattr(reader, "read", read)
    tamil, night = chance
    assert (await route.danger(tamil)).emergency and await route.danger(night) is None
    assert await route.danger("he is still there?? quickly!") is None
    look = await route.look("he is still there?? quickly!", before=[("user", "a man follows us"), ("assistant", "Go to a shop.")])
    assert look.emergency and look.depth == "short" and look.lane == "quick"


@pytest.mark.asyncio
async def test_the_reader_understands_what_leans_on_the_message_before(monkeypatch):
    got = {}

    async def read(message, before=None):
        got["before"] = before
        return got["reading"]
    monkeypatch.setattr(reader, "ready", lambda: True)
    monkeypatch.setattr(reader, "read", read)
    said = [("user", "How do I get to Hampi from Goa?"), ("assistant", "By the night train to Hosapete."),
            ("user", "Tell me about\nDoddabetta peak"), ("assistant", "The highest point of the Nilgiris, near Ooty.")]

    def reads(asks, sure=0.95, **kw):
        got["reading"] = reader.Reading(asks={asks: sure, "other": 1 - sure}, **kw)
    reads("fact", length="line", needs={"guide": 0.9, "weather": 0.2}, flags={"leans": 0.9, "hard": 0.1})
    look = await route.own_look("is it open on Monday?", said)
    assert got["before"] == ("Tell me about Doddabetta peak", "The highest point of the Nilgiris, near Ooty.")
    assert (look.intent, look.depth, look.needs, look.town, look.hard) == ("fact", "line", ["guide"], "Ooty", False)
    assert look.query == "Tell me about Doddabetta peak is it open on Monday?"
    assert await route.own_look("is it open on Monday?") is None, "nothing was said before it"
    reads("fact", needs={"guide": 0.9}, marks={"town": ["Tirthan"]})
    assert await route.own_look("is Tirthan open?") is None, "a town that is not known here"

    async def second(name, text):
        return got["second"]
    monkeypatch.setattr(heads, "read", second)
    got["second"] = [("trip line trip", 0.9), ("fact line guide", 0.1)]
    reads("fact", needs={"guide": 0.9})
    assert (await route.own_look("is it open on Monday?", said)).intent == "fact", "it is sure by itself"
    reads("fact", 0.7, needs={"guide": 0.9})
    assert await route.own_look("is it open on Monday?", said) is None, "not sure, and the other one reads it differently"
    got["second"] = [("follow line -", 0.8), ("fact line guide", 0.19), ("trip line trip", 0.01)]
    assert (await route.own_look("is it open on Monday?", said)).intent == "fact", "with what was said before nothing stands alone"
    got["second"] = []

    async def busy(*a, **kw):
        raise LLMError("busy")
    monkeypatch.setattr(route, "run_json", busy)
    reads("plan", 0.6, length="plan", needs={"guide": 0.9})
    look = await route.look("Two days in Hampi. We like slow mornings.")
    assert (look.intent, look.depth, look.lane, look.town, look.known) == ("plan", "plan", "best", "Hampi", False), "better than none"


@pytest.mark.asyncio
@pytest.mark.parametrize("message,place,args", [
    ("ATM near Charminar", "Charminar", {"kind": "atm", "around": "Charminar"}),
    ("चारमीनार के पास एटीएम", "चारमीनार", {"kind": "atm", "around": "चारमीनार"}),
    ("atm near Baga beach in Goa", "Baga beach", {"kind": "atm", "around": "Baga beach"}),
    ("ATM near Ram Jhula Rishikesh", "Ram Jhula", {"kind": "atm", "around": "Ram Jhula, Rishikesh"}),
    ("nearest railway station", "railway station", {"kind": "station"}), ("Natraj Dining Hall kidhar hai", "Natraj Dining Hall", None)])
async def test_what_is_near_a_landmark_is_looked_for_there(monkeypatch, message, place, args):
    async def read(m, before=None):
        return reader.Reading(asks={"near": 0.99}, needs={"near": 0.99}, marks={"place": [place]},
                              kind=("station" if "station" in m else "atm", 0.95))
    monkeypatch.setattr(reader, "ready", lambda: True)
    monkeypatch.setattr(reader, "read", read)
    look = await route.own_look(message)
    from server.intel.chat import tools
    assert (look and agent.lookups(tools.Ctx(s=None, user_id="u"), look, message)[0][1]) == args


@pytest.mark.asyncio
async def test_our_own_checker_is_asked_about_everything_that_can_be_wrong_and_nothing_else(monkeypatch):
    asked = []

    def made_up(facts, question, answer, spans):
        asked[:] = [answer[s:e] for s, e in spans]
        return [w in ("Friday", "₹150") for w in asked]
    monkeypatch.setattr(grounded, "own_ready", lambda: True)
    monkeypatch.setattr(grounded, "_made_up", made_up)
    facts = '{"name": "City Palace", "ticket_adult": "300 rupees", "ticket_child": "150 rupees", "closed_on": "Monday"}'
    answer = ("Adults pay **₹150**, so two pay ₹600. It is closed on Friday and not free. An auto costs about ₹90. "
              "Call 112 in need, and see 3 rooms in 30 minutes.")
    assert await grounded.wrong(facts, "Ticket for two?", answer) == ["₹150", "Friday"], "a child's price told to adults"
    assert grounded.spoken('"far_m": 2400, 1500 m, until "17:30"') == '"far_m": 2400 (2.4 km), 1500 m (1.5 km), until "17:30 (5:30 pm)"'
    for said, words in (("அரண்மனை திங்கட்கிழமை மூடப்பட்டிருக்கும்", 2), ("দুর্গ সোমবার বন্ধ, প্রবেশ বিনামূল্যে।", 3), ("Kila somwar ko band rehta hai", 2)):
        assert len(grounded.checkable(said)) == words, "days, open and closed in our languages"
    assert asked == ["₹150", "closed", "Friday", "not free"]


def test_marked_words_are_joined_and_a_long_message_keeps_its_beginning():
    names = ["O", "B-town", "I-town", "B-place", "I-place"]

    def spans(text, *pieces):
        places, scores, at = [], [], 0
        for piece, best, how_much in pieces:
            at = text.index(piece, at)
            places.append((at, at + len(piece)))
            scores.append([how_much if n == best else 0. for n in names])
            at += len(piece)
        return reader._spans(text, np.array(scores), places, names)

    assert spans("ATM near Baga beach, Goa", ("ATM", "O", 5), ("near", "O", 5), ("Ba", "B-place", 5), ("ga", "O", 1), ("beach", "I-place", 5),
                 (",", "O", 5), ("Goa", "I-town", 5)) == {"place": ["Baga beach"], "town": ["Goa"]}, "half a word is no name"
    assert spans("Manali Kasol bus", ("Manali", "B-town", 5), ("Kasol", "B-town", 5), ("bus", "O", 5)) == {"town": ["Manali", "Kasol"]}
    assert spans("चारमिनारजवळ चहा", ("चार", "B-place", 5), ("मिनार", "I-place", 5), ("जवळ", "O", 5), ("चहा", "O", 5)) == {
        "place": ["चारमिनार"]}, "what is glued to a name is no part of it"
    parts = [None] + [0] * 6 + [None] + [1] * 4 + [None]
    assert reader._keep(parts, 10) == [0, 1, 2, 3, 4, 5, 6, 7, 8, 12]
    assert reader._keep(parts, 7) == [0, 1, 2, 3, 4, 7, 12]


def test_what_answers_need_is_loaded_ahead_and_stays_while_there_is_memory(monkeypatch):
    """Loading a model stops the whole server for seconds. It happened in the middle of the first answer after every quiet hour."""
    free = [6000]
    monkeypatch.setattr(shelf, "_all", [])
    monkeypatch.setattr(shelf, "free_mb", lambda: free[0])
    needed, absent = shelf.lazy(lambda: "a model", "needed", lambda: True), shelf.lazy(lambda: 1 / 0, "absent", lambda: False)
    broken = shelf.lazy(lambda: 1 / 0, "broken", lambda: True)
    shelf.warm()
    shelf._LOADER.submit(lambda: None).result(5)
    assert (needed.loaded, absent.loaded, broken.loaded) == (True, False, False)

    def after_a_quiet_hour(answers_here):
        monkeypatch.setattr(shelf, "_answers_here", answers_here)
        needed.get()
        needed._used -= shelf.IDLE_S + 1
        return needed.release_if_idle()
    assert not after_a_quiet_hour(True), "it stays"
    assert after_a_quiet_hour(False), "a worker needs it for one task only"
    free[0] = 1000
    assert after_a_quiet_hour(True), "others need the memory more"


def test_a_pack_with_another_file_in_it_is_not_opened(tmp_path, monkeypatch):
    monkeypatch.setattr(shelf, "ROOT", tmp_path)
    folder = tmp_path / "own" / "reader"
    folder.mkdir(parents=True)
    (folder / "model.onnx").write_bytes(b"not what was packed")
    (folder / "card.json").write_text('{"files": {"model.onnx": "00"}}')
    assert shelf.has_own("reader")
    with pytest.raises(shelf.NotNow):
        shelf.own_pack("reader", 1)


@pytest.mark.asyncio
async def test_only_numbers_and_open_or_closed_without_a_source_are_doubted(monkeypatch):
    async def doubts(facts, question, answer):                                   # doubts every word
        return [grounded.Doubt(answer, 0, len(answer), 0.99)]
    monkeypatch.setattr(grounded, "doubts", doubts)
    facts = 'City Palace: tickets 400 rupees, 09:30 to 17:30. {"distance_m": 1180}'
    for right in ("A ticket is ₹400.", "It is open until 5:30 pm.", "It is **1.2 km** away.", "An auto costs about 150 rupees.",
                  "Call 112.", "Be there 30 minutes before and see 3 rooms."):
        assert await grounded.wrong(facts, "City Palace?", right) == [], right
    assert await grounded.wrong(facts, "City Palace?", "A ticket is **300 rupees**.") == ["300 rupees"]
    assert await grounded.wrong(facts, "City Palace?", "It is open until 6:30 pm.") == ["6:30 pm"]
    # A price that only happens to be near a helpline, or is one, is still a price.
    for price in ("₹135", "₹100", "₹1,100", "₹1,900"):
        assert await grounded.wrong(facts, "City Palace?", f"A ticket is {price}.") == [price]


@pytest.mark.asyncio
@pytest.mark.parametrize("question,answer,wrong", [
    ("we are 4 adults", "That is ₹1,200 in all.", []), ("we are 4 adults", "That is ₹1,500 in all.", ["₹1,500"]),
    ("2 adults and 2 kids", "It comes to ₹900.", []), ("total?", "Two adults and a child pay ₹750.", []),
    ("total?", "₹340 with a camera.", []), ("नाम बताओ", "तीन बड़ों के ₹900 होंगे।", []), ("எவ்வளவு", "இரண்டு பேருக்கு ₹600 ஆகும்.", []),
    ("ఎంత", "ముగ్గురికి ₹900 అవుతుంది.", []), ("কত", "তিনজনের ₹1,000 লাগবে।", ["₹1,000"]),
])
async def test_totals_are_worked_out_by_code(monkeypatch, question, answer, wrong):
    async def doubts(f, q, a):
        return [grounded.Doubt(a, 0, len(a), 0.99)]
    monkeypatch.setattr(grounded, "doubts", doubts)
    facts = '{"name": "City Palace", "ticket_adult": "300 rupees", "ticket_child": "150 rupees", "camera": "40 rupees", "opens": "09:30"}'
    assert await grounded.wrong(facts, question, answer) == wrong


@pytest.mark.asyncio
async def test_a_sentence_is_read_with_what_stands_before_it(monkeypatch):
    """An answer is checked sentence by sentence: "₹900 in all" is right when the one before spoke of three people."""
    async def doubts(f, q, a):
        return [grounded.Doubt(a, 0, len(a), 0.99)]
    monkeypatch.setattr(grounded, "doubts", doubts)
    facts = '{"name": "City Palace", "ticket_adult": "300 rupees"}'
    assert await grounded.wrong(facts, "total?", "That is ₹900 in all.") == ["₹900"]
    assert await grounded.wrong(facts, "total?", "That is ₹900 in all.", before="**Three** of you go. ") == []
    assert await grounded.wrong(facts, "total?", "It closes early.", before="It costs ₹777 and is open. ") == [], "judged before"


@pytest.mark.asyncio
async def test_what_the_record_of_a_place_says_about_its_hours_needs_no_model(monkeypatch):
    """Every sentence about a place nearby says "open until": a model read the whole list again for each, seconds long."""
    asked = []

    async def doubts(f, q, a):
        asked.append(a)
        return []
    monkeypatch.setattr(grounded, "doubts", doubts)
    facts = ('{"places": [{"name": "Annapurna Bhojanalay", "distance": "350 m, 5 min walk", "open": "open until 23:00"}, '
             '{"name": "Govind Thali", "distance": "520 m", "open": "closed, opens Thu 09:00"}, {"name": "Lake Mess", "open": "hours: 9-5"}]}')

    async def goes_to_the_model(answer, before=""):
        asked.clear()
        assert await grounded.wrong(facts, "veg food near me", answer, before) == []
        return bool(asked)
    for told in ("**Annapurna Bhojanalay** is 350 m away and open until 11 pm.", "**Govind Thali** is closed now, it opens at 9 am.",
                 "Annapurna Bhojanalay रात 11 बजे तक खुला है.", "Annapurna Bhojanalay is open, Govind Thali is closed."):
        assert not await goes_to_the_model(told), told
    assert not await goes_to_the_model("It is open until 11 pm.", before="**Annapurna Bhojanalay** is the closest. ")
    for else_ in ("**Annapurna Bhojanalay** is closed now.", "**Govind Thali** is open until 11 pm.", "Lake Mess is open.", "It is open until 11 pm.",
                  "Annapurna Bhojanalay is open and entry is free."):
        assert await goes_to_the_model(else_), else_

    async def doubts_all(f, q, a):
        return [grounded.Doubt(a[i:i + 4], i, i + 4, 0.99) for w in ("open", "free") if (i := a.find(w)) >= 0]
    monkeypatch.setattr(grounded, "doubts", doubts_all)
    assert await grounded.wrong(facts, "veg food near me", "Annapurna Bhojanalay is open and entry is free.") == ["free"], "read, not guessed"


def test_alike_questions_that_are_not_the_same():
    assert answers.same_points("best time for Doddabetta", "when should I go to Doddabetta peak")
    for a, b in (("bus from Mysore to Ooty", "bus from Ooty to Mysore"), ("Leh in October", "Leh in January"),
                 ("Is it open on Monday?", "Is it open on Sunday?"), ("ticket for adults", "ticket for children")):
        assert not answers.same_points(a, b)


@pytest.mark.skipif(not meaning.ready(), reason="the model files are not on this machine")
def test_the_first_look_is_right_on_messages_it_never_saw():
    rows = list(csv.reader(open(Path(__file__).parent / "small" / "first_look.tsv", encoding="utf-8"), delimiter="\t"))
    learned = {e.text for e in heads.examples("first_look")}
    rows = [r for r in rows if r[2] not in learned][::3]
    head = heads.learn("first_look")
    sure = right = 0
    for intent, p in zip((r[0] for r in rows), head.chances(meaning.numbers([r[2] for r in rows], "sort"))):
        by: dict[str, float] = {}
        for heading, c in zip(head.labels, p):
            by[heading.split()[0]] = by.get(heading.split()[0], 0) + c
        best = max(by, key=by.get)
        if by[best] >= route.SURE:
            sure += 1
            right += best == intent
    assert sure >= 0.7 * len(rows) and right >= 0.95 * sure
