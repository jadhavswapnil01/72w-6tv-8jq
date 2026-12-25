"""What is taught agrees with our own examples, comes from two readings, and never touches the test messages.
Run: python -m pytest training/tests -q"""
import json
import re
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import data  # noqa: E402
import labels as L  # noqa: E402
import patterns  # noqa: E402
import write  # noqa: E402


def _heading(k):
    return k["asks"], k["length"], frozenset(k["needs"]), "hard" in k["flags"]


HEADINGS = {_heading(k) for _, k in write.examples()}


def test_patterns_and_orders_mean_what_our_examples_mean():
    for r in patterns.rows():
        if "length" in r:
            assert _heading(r | {"flags": ["hard"] if r["hard"] else []}) in HEADINGS, r["text"]
    for spec in write.specs():
        if spec["known"].get("asks"):
            assert _heading(spec["known"]) in HEADINGS, spec["key"]


def test_kinds_are_the_servers():
    source = (write.ROOT / "Backend" / "server" / "intel" / "near.py").read_text(encoding="utf-8")
    since = ["view", "market"]                    # not taught yet; the server and the phone know them by their words
    assert [k for k in re.findall(r'^    "([a-z]+)": Kind\(', source, re.M) if k not in since] + ["other", "none"] == L.KINDS
    assert set(write.KIND_SAYS) == set(L.KINDS) - {"none"}


def test_marks_come_from_the_text_and_not_from_what_the_writer_was_offered(monkeypatch):
    monkeypatch.setattr(data, "_names", lambda: {"shop": .01, "sim's park": .99, "old fort": .5})
    monkeypatch.setattr(data, "_sights", lambda: {"dal": ["dal lake"]})

    def marked(text, **copied):
        found, all_ = data.marks_of({"text": text, **copied}, text)
        return [(text[s:e], m) for s, e, m in found], all_
    assert marked("Bus from Madurai to Rameswaram at 6?", town="Madurai", vehicle="Bus", when="") == (
        [("Bus", "vehicle"), ("Madurai", "town"), ("Rameswaram", "town")], True), "the second town counts too"
    assert marked("Any shop still open?", town="Valsad", vehicle="unknown", place="shop") == ([], True), "a kind of place, no name"
    assert marked("Is Sim's Park open?", place="Sim's Park") == ([("Sim's Park", "place")], True)
    assert marked("Is the old fort open?", place="old fort") == ([], False), "it may be a name: nothing is known"
    assert marked("from dal lake to Leh", town="Leh") == ([("dal lake", "place"), ("Leh", "town")], True), "a sight nobody copied"
    assert marked("अगली बस कब है?", vehicle="bus") == ([], False), "said in other letters: nothing is known about the rest"
    assert marked("மதுரைக்கு எப்படி போறது?", town="மதுரை") == ([("மதுரை", "town")], True)
    listed = {"text": "Parli situation? Anything shutting down? Parli, market, morning, bus", "town": "Parli", "place": "market",
              "when": "morning", "vehicle": "bus"}
    assert data.without_list(listed) == "Parli situation? Anything shutting down?"
    assert data.without_list({"text": "We are in Goa. Beach, food, bikes?", "town": "Goa"}) == "We are in Goa. Beach, food, bikes?"


def test_marks_stand_on_whole_words():
    for r in patterns.rows():
        for start, end, mark in r["marks"]:
            word = r["text"][start:end]
            assert word and word == word.strip() and mark in L.MARKS


FACT = {"asks": "fact", "length": "line", "needs": ["guide"], "flags": [], "kind": "none"}


@pytest.mark.parametrize("text,known,read,want", [
    ("When does the fort close?", FACT, {"asks": {"fact": .9}}, {"asks": "fact", "length": "line", "needs": ["guide"], "hard": 0,
                                                              "danger": 0, "leans": 0, "kind": "none"}),
    ("Where is the nearest ATM", FACT, {"asks": {"near": .97, "fact": .03}}, None),                 # it means something else
    ("किला कब बंद होता है", FACT, {"asks": {"fact": 1}}, None),                                         # not in English
    ("My feet are killing me", {"feels": ["tired"], "flags": [], "kind": None}, {"asks": {"chat": .6}, "feels": {"tired": .9}},
     {"feels": ["tired"]}),                                                                       # what it asks: unsure, so not taught
    ("What a lovely day", {"feels": ["tired"], "flags": []}, {"asks": {"chat": .99}, "feels": {"happy": .9, "tired": .1}}, None),
    ("a man keeps walking behind me", {"asks": None, "flags": ["danger"]}, {"asks": {"trouble": .95}, "danger": {"yes": .9}},
     {"asks": "trouble", "danger": 1, "length": "short"}),
])
def test_only_what_both_say_is_taught(text, known, read, want):
    got = data.taught({"text": text, "lang": "en", "job": "write0|x|en", "known": known}, read)
    if want is None:
        assert got is None
    else:
        assert {k: v for k, v in got.items() if k not in ("text", "src", "lang", "job", "chances")} == {"leans": 0, "marks": []} | want


def test_our_examples_said_in_another_language_are_kept_unless_the_meaning_is_lost():
    made = {"text": "ticket evlo", "lang": "tanglish", "job": "say|1|tanglish", "known": FACT, "says": "how much is the ticket"}
    assert data.taught(made, {"asks": {"way": .9, "fact": .1}})["asks"] == "fact"
    assert data.taught(made, {"asks": {"way": 1}}) is None


def test_no_test_message_is_taught():
    tests = [r["text"] for r in write.hand_labelled()]
    assert len(tests) > 350
    said = [{"text": t} for t in tests] + [{"text": t.upper() + " ??"} for t in tests] + [{"text": "a cobbler near me"}]
    assert data.fit_to_teach(said, tests) == [{"text": "a cobbler near me"}]


def test_no_example_is_close_to_a_test_message():
    examples = [data.grams(t) for t, _ in write.examples()]
    assert not [r["text"] for r in write.hand_labelled() if "before" not in r and data.close(data.grams(r["text"]), examples)]
    shown = " ".join(text.lower() for text, _ in write.IN_TALK)
    assert not [r["text"] for r in write.hand_labelled() if len(r["text"]) > 12 and r["text"].lower() in shown]


def test_a_call_to_the_writer_is_never_on_both_sides():
    rows = [{"text": f"{j} {i}", "src": "write", "job": f"j{j}"} for j in range(40) for i in range(10)]
    rows += [{"text": "p", "src": "patterns"}, {"text": "s", "src": "say", "job": "say|1|hi"}]
    train, val = data.split(rows)
    assert {r["job"] for r in val}.isdisjoint({r.get("job") for r in train})
    assert len(val) == 40 and len(train) + len(val) == len(rows) and {r["src"] for r in val} == {"write"}


def test_the_reader_is_asked_what_our_labels_mean():
    told, labels = write.question("asks")
    assert labels == L.ASKS and all(f"{write.LETTERS[i]}. {k}: " in told for i, k in enumerate(labels))
    assert "follow" not in write.question("asks", before=True)[1]
