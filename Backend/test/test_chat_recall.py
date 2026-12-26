"""What is brought back out of a long chat (server/intel/chat/recall.py)."""
from server.intel.chat import recall
from server.intel.chat.recall import Said


def test_meaning_leads_words_help_and_the_later_word_counts():
    said = [Said(1, "budget for rooms", "2,000 a night", 0.78), Said(2, "a joke", "Why did the bus stop?", 0.60),
            Said(3, "budget for rooms", "Now 2,500 a night", 0.78), Said(4, "which hotel", "Pearl Haveli has a lift", 0.80)]
    assert [x.id for x in recall.best("what is our budget for rooms", said)] == [3, 1, 4]
    assert recall.best("is the sea warm", [Said(1, "a joke", "Why did the bus stop?", 0.66)]) == []


def test_what_is_not_filed_yet_is_found_by_its_words():
    said = [Said(1, "suggest a hotel in Jaipur", "**Pearl Haveli** near the station"), Said(2, "is it hot there", "Warm by day, cold at night")]
    assert [x.id for x in recall.best("which hotel in jaipur", said)] == [1]


def test_they_ask_for_what_was_said():
    for back in ["which hotel did you suggest in jaipur", "you said something about a jeep", "aapne kya bataya tha", "आपने क्या बताया था"]:
        assert recall.looks_back(back), back
    for new in ["suggest a hotel in jaipur", "did it rain yesterday", "how do I get there", "kal ka plan batao"]:
        assert not recall.looks_back(new), new


def test_an_answer_without_its_marks():
    answer = "Two that fit:\n\n- **Pearl Haveli**, lift\n- [Lake Corner](https://x.in), ground floor\n\n_From the Jaipur guide on your phone._"
    assert recall.plain(answer) == "Two that fit: Pearl Haveli, lift Lake Corner, ground floor"
    assert recall.told([Said(1, "hotels?", answer, 0.9, True)], lambda t, n: t[:n]) == [
        'They asked: "hotels?" You said (their phone, without internet): "Two that fit: / Pearl Haveli, lift / Lake Corner, ground floor"']
