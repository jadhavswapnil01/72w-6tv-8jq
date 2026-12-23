"""What the Reader learns, and how each thing is described to the model that writes and checks teaching sentences.

One sentence may know only some of these (a public data set knows what is asked, not the mood); what it does not know
is left out of the loss.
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
FLAGS = ["hard", "danger"]                      # hard: facts to be weighed; danger: in danger right now
FEELS = ["tired", "hungry", "bored", "afraid", "ill", "lonely", "lost", "angry", "happy"]
SAID = ["arrived", "left", "missed", "late", "finished", "booked", "cancelled", "changed"]
LIKES = ["likes", "dislikes", "rule"]
# ---- stretches of the text --------------------------------------------------------------------------------
MARKS = ["town", "place", "when", "vehicle", "who", "amount"]
BIO = ["O"] + [f"{p}-{m}" for m in MARKS for p in "BI"]

SINGLE = {"asks": ASKS, "length": LENGTH, "kind": KINDS}
MANY = {"needs": NEEDS, "flags": FLAGS, "feels": FEELS, "said": SAID, "likes": LIKES}

ASKS_MEANS = {
    "fact": "a question about a place, a rule, a price, a timing, a word or a story (for example entry fee, opening hours, "
            "dress code, permit, history of a monument, what a local dish is)",
    "idea": "what to see, eat or do in a town or area",
    "near": "the closest shop, service or place of a kind (pharmacy, ATM, toilet, petrol pump, food, hotel...)",
    "way": "how to get somewhere, how far it is, or what a ride costs",
    "plan": "arrange a day or several days: make or change an itinerary",
    "trip": "their own journeys, tickets, bookings or stays (my train, my seat, my hotel check-in, my waitlist)",
    "app": "where or how to do something in this app (SOS button, live location sharing, trip page, map, offline "
           "guides, offline model, reminders, groups, settings)",
    "do": "asking the app to do something now: set a reminder or alarm, call someone, share the location, add to the "
          "trip, book, open a screen",
    "safety": "whether a place, road, time or thing is safe, which areas to avoid, scams to watch for",
    "trouble": "something has gone wrong: missed or cancelled train, lost bag or phone, cheated, fell ill, hurt, stuck",
    "chat": "greeting, thanks, small talk, how are you, who are you, a joke",
    "other": "not about travel or this app at all (homework, maths, coding, politics, general knowledge)",
    "follow": "a short follow-up that only makes sense after an earlier message (and how much is it? what about the "
              "second one? is it open then?)",
}
LENGTH_MEANS = {
    "line": "one fact, a yes or no, a name, a time, the closest shop, a thing done in the app",
    "short": "a tip, a quick judgement, what to do right now",
    "normal": "a few options or reasons",
    "detailed": "explaining, comparing, telling a story, or advice where rules, money, health or permits matter",
    "plan": "steps over hours or days (also after a journey went wrong)",
}
FEELS_MEANS = {"tired": "tired, exhausted, feet hurting", "hungry": "hungry or thirsty", "bored": "bored, waiting with "
               "nothing to do", "afraid": "scared, uneasy, worried", "ill": "sick, feverish, stomach upset, injured",
               "lonely": "alone and feeling it, missing home", "lost": "does not know where they are", "angry":
               "annoyed, angry, fed up", "happy": "delighted, excited, having a great time"}
SAID_MEANS = {"arrived": "they say they have reached somewhere", "left": "they say they have set off or checked out",
              "missed": "they say they missed a train, bus, flight or tour", "late": "they say something is delayed or they "
              "are running late", "finished": "they say they are done with a visit or activity", "booked": "they say they "
              "have booked something", "cancelled": "they say they or the operator cancelled something", "changed": "they "
              "say their plan changed (another day, another town, skipping something)"}
LIKES_MEANS = {"likes": "they say what they like or enjoy", "dislikes": "they say what they do not like or want to avoid",
               "rule": "a rule for every suggestion (vegetarian, no alcohol, cannot climb stairs, travelling with a baby)"}

LANGUAGES = {
    "en": "English, the way people in India type it",
    "hing": "Hinglish: Hindi written in Latin letters, mixed with English words, as people type on phones",
    "hi": "Hindi in Devanagari script",
    "mr": "Marathi in Devanagari script",
    "ta": "Tamil in Tamil script",
    "tanglish": "Tamil written in Latin letters mixed with English, as people type on phones",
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
    "voice: long, rambling, no punctuation", "urgent and worried", "polite, complete sentences", "casual with slang and "
    "abbreviations", "giving some context first, then the question",
]
