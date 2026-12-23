"""What the Reader learns, and how each thing is described to the models that write and read teaching sentences.

The meanings are those of the server (chat/route.py, Form) and of our own examples (intel/small/examples): change them
there first. One sentence may know only some of these (a public data set knows what is asked, not the mood); what it does
not know is left out of the loss.
"""
from __future__ import annotations

# ---- one of each ------------------------------------------------------------------------------------------
ASKS = ["fact", "idea", "near", "way", "plan", "trip", "app", "do", "safety", "trouble", "chat", "other", "follow"]
LENGTH = ["line", "short", "normal", "detailed", "plan"]
KINDS = ["pharmacy", "hospital", "clinic", "police", "atm", "exchange", "toilets", "shop", "fuel", "ev", "repair",
         "veg", "food", "tea", "bakery", "phone", "hotel", "hostel", "luggage", "laundry", "bus", "taxi", "station",
         "parking", "information", "sight", "other", "none"]           # the names of near.py KINDS, then two more
# ---- any number of them -----------------------------------------------------------------------------------
NEEDS = ["guide", "near", "trip", "weather", "news", "safety"]
# hard: facts to be weighed; danger: in danger right now; leans: cannot be understood without what was said before
FLAGS = ["hard", "danger", "leans"]
FEELS = ["tired", "hungry", "bored", "afraid", "ill", "lonely", "lost", "angry", "happy"]
SAID = ["arrived", "left", "missed", "late", "finished", "booked", "cancelled", "changed"]
LIKES = ["likes", "dislikes", "rule"]
# ---- stretches of the text --------------------------------------------------------------------------------
MARKS = ["town", "place", "when", "vehicle", "who", "amount"]
BIO = ["O"] + [f"{p}-{m}" for m in MARKS for p in "BI"]

SINGLE = {"asks": ASKS, "length": LENGTH, "kind": KINDS}
MANY = {"needs": NEEDS, "flags": FLAGS, "feels": FEELS, "said": SAID, "likes": LIKES}

ASKS_MEANS = {
    "fact": "wants to know something about a place, rule, price, timing, word, festival or story",
    "idea": "wants suggestions: what to see, eat or do",
    "near": "wants the closest shop, service or place of a kind, also when they only say what they need",
    "way": "how to get somewhere, which means of travel to take, how far or how long it is, what a ride costs",
    "plan": "wants free hours, a day or several days filled and arranged for them",
    "trip": "about what is already theirs: my train, our hotel, my seat, my ticket, my saved plan; asking its time, place or "
            "state, when to leave for it, and adding, moving, swapping or removing something in their own trip",
    "app": "a question about this app: where something is in it, how to use or change something in it",
    "do": "any other order to carry out: remind me, wake me, call or text someone, send my location, book this, save this for "
          "later, open that",
    "safety": "is a place, road, hour, water, animal, food or activity safe; what to watch out for; is there trouble in town",
    "trouble": "something is going wrong for them: missed, cancelled, lost, stolen, cheated or overcharged, ill, hurt, stuck",
    "chat": "greeting, thanks, small talk, a mood shared without a question, a joke, who or what Saarthi is",
    "other": "nothing to do with travelling or this app: homework, sums, coding, politics, sport results, general knowledge, "
             "money and shopping advice",
    "follow": "cannot be understood alone, because it points to something said before that is not given here",
}
LENGTH_MEANS = {
    "line": "one fact, a yes or no, a name, a time, the closest shop, a thing done in the app",
    "short": "a tip, a quick judgement, what to do right now",
    "normal": "a few options or reasons",
    "detailed": "explaining, comparing, telling a story, or advice where rules, money, health or permits matter",
    "plan": "steps over hours or days",
}
FEELS_MEANS = {"tired": "tired, exhausted, feet hurting", "hungry": "hungry or thirsty", "bored": "bored, waiting with "
               "nothing to do", "afraid": "scared, uneasy, worried", "ill": "sick, feverish, stomach upset, injured",
               "lonely": "alone and feeling it, missing home", "lost": "does not know where they are", "angry":
               "annoyed, angry, fed up", "happy": "delighted, excited, having a great time"}
SAID_MEANS = {"arrived": "they have reached a place", "left": "they have set off or checked out",
              "missed": "they missed a train, bus, flight or tour", "late": "something is delayed or they are running late",
              "finished": "they are done with a visit or activity", "booked": "they have booked something",
              "cancelled": "they or the operator cancelled something", "changed": "their plan has changed (another day, "
              "another town, something skipped)"}
LIKES_MEANS = {"likes": "what they like or enjoy", "dislikes": "what they do not like or want to avoid",
               "rule": "a rule for every suggestion (vegetarian, no alcohol, cannot climb stairs, travelling with a baby)"}

LANGUAGES = {
    "en": "English, the way people in India type it",
    "hing": "Hinglish: Hindi in Latin letters mixed with English words, as people type on phones",
    "hi": "Hindi in Devanagari script",
    "mr": "Marathi in Devanagari script",
    "ta": "Tamil in Tamil script, everyday spoken Tamil",
    "tanglish": "Tanglish: spoken Tamil in Latin letters mixed with English words, as people type on phones",
    "te": "Telugu in Telugu script",
    "kn": "Kannada in Kannada script",
    "ml": "Malayalam in Malayalam script",
    "bn": "Bengali in Bengali script",
    "gu": "Gujarati in Gujarati script",
    "pa": "Punjabi in Gurmukhi script",
    "or": "Odia in Odia script",
    "ur": "Urdu in Urdu script",
}
PERSONAS = [
    "a student backpacking on a tight budget", "a mother travelling with two small children", "an elderly couple on a "
    "pilgrimage", "a woman travelling alone", "a businessman with a few free hours", "a foreign tourist on a first visit "
    "to India", "a newly married couple", "friends on a bike road trip", "a family with grandparents", "a photographer",
    "a person with a knee problem who walks slowly", "a first-time train traveller from a small town",
]
STYLES = [
    "short and terse, a few words only", "with typos, missing letters and no punctuation", "spoken aloud and typed by "
    "voice, without punctuation", "urgent and worried", "polite, complete sentences", "casual, with slang and "
    "abbreviations", "some context first, then the question", "the way most people type: one plain sentence",
]
