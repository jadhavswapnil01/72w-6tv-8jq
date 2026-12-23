"""The small models on our own server: what code decides around them, and how right they are when their files are here."""
import csv
from pathlib import Path

import numpy as np
import pytest

from server.intel.chat import answers, route
from server.intel.geo import towns
from server.intel.small import grounded, heads, meaning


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
    assert await route.own_look("and is it open?", talked=True) is None          # leans on what was said before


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
