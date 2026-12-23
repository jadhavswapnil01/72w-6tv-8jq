"""Sentences made from patterns and the town table, so that the words to be marked (town, place, when, vehicle, who,
amount) are known exactly, also in Indian scripts. Written by hand; no traveller's words."""
from __future__ import annotations

import random
import re
from functools import lru_cache
from pathlib import Path

HERE = Path(__file__).resolve().parent
SCRIPTS = {"hi": (0x0900, 0x097F), "mr": (0x0900, 0x097F), "bn": (0x0980, 0x09FF), "ta": (0x0B80, 0x0BFF),
           "te": (0x0C00, 0x0C7F), "kn": (0x0C80, 0x0CFF), "ml": (0x0D00, 0x0D7F), "gu": (0x0A80, 0x0AFF),
           "pa": (0x0A00, 0x0A7F)}

WHEN = {
    "en": ["today", "tomorrow", "tonight", "on Sunday", "at 5 pm", "this weekend", "next week", "in the morning",
           "on 26 January", "at 7:30", "this evening", "on Friday night"],
    "hing": ["aaj", "kal", "aaj raat", "subah", "shaam ko", "agle hafte", "5 baje", "ravivar ko", "is weekend"],
    "hi": ["आज", "कल", "आज रात", "सुबह", "शाम को", "अगले हफ्ते", "5 बजे", "रविवार को"],
    "mr": ["आज", "उद्या", "आज रात्री", "सकाळी", "संध्याकाळी", "रविवारी"],
    "ta": ["இன்று", "நாளை", "இன்று இரவு", "காலை", "மாலை", "ஞாயிறு அன்று"],
    "te": ["ఈరోజు", "రేపు", "ఈ రాత్రి", "ఉదయం", "సాయంత్రం", "ఆదివారం"],
    "kn": ["ಇಂದು", "ನಾಳೆ", "ಇಂದು ರಾತ್ರಿ", "ಬೆಳಿಗ್ಗೆ", "ಸಂಜೆ", "ಭಾನುವಾರ"],
    "ml": ["ഇന്ന്", "നാളെ", "ഇന്ന് രാത്രി", "രാവിലെ", "വൈകുന്നേരം", "ഞായറാഴ്ച"],
    "bn": ["আজ", "কাল", "আজ রাতে", "সকালে", "সন্ধ্যায়", "রবিবার"],
}
VEHICLE = {
    "en": ["train", "bus", "flight", "auto", "cab", "metro", "ferry", "toy train", "sleeper bus"],
    "hing": ["train", "bus", "flight", "auto", "cab", "metro", "toy train"],
    "hi": ["ट्रेन", "बस", "फ्लाइट", "ऑटो", "टैक्सी", "मेट्रो"],
    "mr": ["ट्रेन", "बस", "विमान", "रिक्षा", "टॅक्सी"],
    "ta": ["ரயில்", "பஸ்", "விமானம்", "ஆட்டோ", "டாக்ஸி"],
    "te": ["రైలు", "బస్సు", "విమానం", "ఆటో", "టాక్సీ"],
    "kn": ["ರೈಲು", "ಬಸ್", "ವಿಮಾನ", "ಆಟೋ", "ಟ್ಯಾಕ್ಸಿ"],
    "ml": ["ട്രെയിൻ", "ബസ്", "വിമാനം", "ഓട്ടോ", "ടാക്സി"],
    "bn": ["ট্রেন", "বাস", "ফ্লাইট", "অটো", "ট্যাক্সি"],
}
WHO = {
    "en": ["mom", "dad", "my wife", "my husband", "Priya", "Rahul", "the hotel", "my friend Arjun"],
    "hing": ["mummy", "papa", "bhai", "Priya", "Rahul", "hotel wale"],
    "hi": ["मम्मी", "पापा", "भैया", "प्रिया", "राहुल"],
    "mr": ["आई", "बाबा", "दादा", "प्रिया"],
    "ta": ["அம்மா", "அப்பா", "அண்ணன்", "பிரியா"],
    "te": ["అమ్మ", "నాన్న", "అన్నయ్య", "ప్రియ"],
    "kn": ["ಅಮ್ಮ", "ಅಪ್ಪ", "ಅಣ್ಣ", "ಪ್ರಿಯಾ"],
    "ml": ["അമ്മ", "അച്ഛൻ", "ചേട്ടൻ", "പ്രിയ"],
    "bn": ["মা", "বাবা", "দাদা", "প্রিয়া"],
}
AMOUNT = ["₹50", "₹200", "₹450", "Rs 120", "500 rupees", "1500", "₹2,000", "80 rupees"]
PLACES = ["Amber Fort", "Hawa Mahal", "Gateway of India", "Meenakshi temple", "Mysore Palace", "Charminar",
          "Golden Temple", "Qutub Minar", "Lalbagh", "Marina beach", "Sun Temple", "Ajanta caves", "Fort Kochi",
          "Victoria Memorial", "Elephanta caves", "Dal Lake", "Virupaksha temple", "Ooty lake", "Tiger Hill",
          "Sabarmati Ashram", "Baga beach", "Jagannath temple", "Kamakhya temple", "Brihadeeswara temple"]

# (asks, length, needs, language, sentence)
T = [
    ("fact", "line", "guide", "en", "what are the timings of {place}"),
    ("fact", "line", "guide", "en", "entry fee for {place}?"),
    ("fact", "line", "guide", "en", "is {place} open {when}"),
    ("fact", "line", "guide", "en", "how much is the ticket at {place} for children"),
    ("fact", "line", "guide", "hing", "{place} ka ticket kitne ka hai"),
    ("fact", "line", "guide", "hing", "{place} {when} khula rahega kya"),
    ("fact", "line", "guide", "hi", "{town} का महल कितने बजे खुलता है"),
    ("fact", "line", "guide", "mr", "{town} मधील किल्ला {when} उघडा असतो का"),
    ("fact", "line", "guide", "ta", "{town} கோவில் {when} திறந்திருக்குமா"),
    ("fact", "line", "guide", "te", "{town} లో కోట టికెట్ ఎంత"),
    ("fact", "line", "guide", "kn", "{town} ಅರಮನೆ {when} ತೆರೆದಿರುತ್ತದೆಯೇ"),
    ("fact", "line", "guide", "ml", "{town}-ലെ ക്ഷേത്രം {when} തുറക്കുമോ"),
    ("fact", "line", "guide", "bn", "{town} দুর্গের টিকিট কত"),
    ("idea", "normal", "guide", "en", "what to see in {town}"),
    ("idea", "normal", "guide", "en", "best things to do in {town} {when}"),
    ("idea", "normal", "guide", "en", "famous food in {town}, where should we try it"),
    ("idea", "normal", "guide", "hing", "{town} mein ghumne ki jagah batao"),
    ("idea", "normal", "guide", "hing", "{when} {town} me kya karein"),
    ("idea", "normal", "guide", "hi", "{town} में घूमने की क्या जगहें हैं"),
    ("idea", "normal", "guide", "mr", "{town} मध्ये काय पाहण्यासारखं आहे"),
    ("idea", "normal", "guide", "ta", "{town}-ல் என்ன பார்க்கலாம்"),
    ("idea", "normal", "guide", "te", "{town} లో చూడదగిన ప్రదేశాలు ఏమిటి"),
    ("idea", "normal", "guide", "kn", "{town} ನಲ್ಲಿ ನೋಡಬೇಕಾದ ಸ್ಥಳಗಳು ಯಾವುವು"),
    ("idea", "normal", "guide", "ml", "{town}-ൽ എന്തൊക്കെ കാണാനുണ്ട്"),
    ("idea", "normal", "guide", "bn", "{town}-এ কী কী দেখার আছে"),
    ("way", "short", "guide", "en", "how to reach {place} from {town}"),
    ("way", "short", "guide", "en", "how far is {town2} from {town}"),
    ("way", "short", "guide", "en", "{vehicle} fare from {town} to {town2}"),
    ("way", "short", "guide", "en", "is there a {vehicle} from {town} to {town2} {when}"),
    ("way", "short", "guide", "hing", "{town} se {town2} kaise jaaye"),
    ("way", "short", "guide", "hing", "{town} se {town2} {vehicle} ka kiraya kitna hai"),
    ("way", "short", "guide", "hi", "{town} से {town2} कैसे जाएँ"),
    ("way", "short", "guide", "hi", "{town} से {town2} की {vehicle} कब मिलेगी"),
    ("way", "short", "guide", "mr", "{town} हून {town2} ला कसं जायचं"),
    ("way", "short", "guide", "ta", "{town} இருந்து {town2} எப்படி போவது"),
    ("way", "short", "guide", "te", "{town} నుండి {town2} ఎలా వెళ్ళాలి"),
    ("way", "short", "guide", "kn", "{town} ಇಂದ {town2} ಗೆ ಹೇಗೆ ಹೋಗುವುದು"),
    ("way", "short", "guide", "ml", "{town}-ൽ നിന്ന് {town2} എങ്ങനെ പോകാം"),
    ("way", "short", "guide", "bn", "{town} থেকে {town2} কীভাবে যাব"),
    ("plan", "plan", "guide,trip,weather", "en", "plan 2 days in {town}"),
    ("plan", "plan", "guide,trip,weather", "en", "make a one day {town} itinerary for {when}"),
    ("plan", "plan", "guide,trip,weather", "hing", "{town} ka 3 din ka plan bana do"),
    ("plan", "plan", "guide,trip,weather", "hi", "{town} के लिए दो दिन की योजना बनाओ"),
    ("plan", "plan", "guide,trip,weather", "ta", "{town}-க்கு ஒரு நாள் திட்டம் போடுங்க"),
    ("plan", "plan", "guide,trip,weather", "te", "{town} కోసం 2 రోజుల ప్లాన్ చేయండి"),
    ("trip", "line", "trip", "en", "what time is my {vehicle} {when}"),
    ("trip", "line", "trip", "en", "which platform for my train to {town}"),
    ("trip", "line", "trip", "hing", "meri {town} wali {vehicle} kab hai"),
    ("trip", "line", "trip", "hi", "मेरी {town} वाली {vehicle} कितने बजे है"),
    ("trip", "line", "trip", "ta", "என் {town} {vehicle} எத்தனை மணிக்கு"),
    ("trip", "line", "trip", "te", "నా {town} {vehicle} ఎన్ని గంటలకు"),
    ("do", "line", "", "en", "remind me to leave for {town} {when}"),
    ("do", "line", "", "en", "call {who}"),
    ("do", "line", "", "en", "share my live location with {who}"),
    ("do", "line", "", "en", "set an alarm {when}"),
    ("do", "line", "", "en", "add {place} to my trip"),
    ("do", "line", "", "hing", "{who} ko call karo"),
    ("do", "line", "", "hing", "{when} ka alarm lagado"),
    ("do", "line", "", "hi", "{who} को फोन लगाओ"),
    ("do", "line", "", "mr", "{who} ला फोन करा"),
    ("do", "line", "", "ta", "{who}-க்கு கால் பண்ணு"),
    ("do", "line", "", "te", "{who} కి కాల్ చేయి"),
    ("do", "line", "", "ml", "{who}-നെ വിളിക്കൂ"),
    ("do", "line", "", "bn", "{who}-কে ফোন করো"),
    ("safety", "short", "safety", "en", "is {town} safe at night"),
    ("safety", "short", "safety", "en", "is it safe to walk near {place} {when}"),
    ("safety", "short", "safety", "hing", "{town} me raat ko ghumna safe hai kya"),
    ("safety", "short", "safety", "hi", "क्या {town} में रात को घूमना सुरक्षित है"),
    ("safety", "short", "safety", "ta", "{town}-ல் இரவில் நடப்பது பாதுகாப்பானதா"),
    ("safety", "short", "safety", "te", "{town} లో రాత్రి పూట సురక్షితమేనా"),
    ("safety", "short", "safety", "bn", "{town}-এ রাতে ঘোরা কি নিরাপদ"),
    ("trouble", "normal", "trip,near", "en", "I missed my {vehicle} to {town}"),
    ("trouble", "normal", "trip,near", "en", "my bag was stolen near {place}"),
    ("trouble", "normal", "trip,near", "hing", "meri {town} ki {vehicle} chhoot gayi"),
    ("trouble", "normal", "trip,near", "hi", "मेरी {town} की {vehicle} छूट गई"),
    ("trouble", "normal", "trip,near", "mr", "माझी {town} ची {vehicle} चुकली"),
    ("trouble", "normal", "trip,near", "ta", "என் {town} {vehicle}-ஐ தவறவிட்டேன்"),
    ("trouble", "normal", "trip,near", "te", "నేను {town} {vehicle} మిస్ అయ్యాను"),
    ("trouble", "normal", "trip,near", "kn", "ನನ್ನ {town} {vehicle} ತಪ್ಪಿಹೋಯಿತು"),
    ("trouble", "normal", "trip,near", "ml", "എന്റെ {town} {vehicle} പോയി"),
    ("trouble", "normal", "trip,near", "bn", "আমি {town}-এর {vehicle} ধরতে পারিনি"),
    ("way", "short", "guide", "en", "the {vehicle} driver asked {amount} to {place}, is that fair"),
    ("way", "short", "guide", "hing", "{vehicle} wala {place} ke {amount} maang raha hai, theek hai kya"),
]
# Things said, which the Reader notes for the trip: (said, asks or None, language, sentence)
SAID = [
    ("arrived", None, "en", "we reached {town}"), ("arrived", None, "hing", "hum {town} pahunch gaye"),
    ("arrived", None, "hi", "हम {town} पहुँच गए"), ("arrived", None, "ta", "{town} வந்து சேர்ந்தோம்"),
    ("left", None, "en", "just left {town} {when}"), ("left", None, "hing", "abhi {town} se nikle hain"),
    ("late", None, "en", "my {vehicle} to {town} is running 2 hours late"),
    ("late", None, "hi", "{town} वाली {vehicle} 2 घंटे लेट है"),
    ("finished", None, "en", "done with {place}, that was lovely"), ("finished", None, "hing", "{place} dekh liya"),
    ("booked", None, "en", "I booked the {vehicle} to {town} for {when}"),
    ("cancelled", "trouble", "en", "they cancelled our {vehicle} to {town}"),
    ("changed", "plan", "en", "we will go to {town} {when} instead"),
    ("changed", "plan", "hing", "plan change, {town} {when} jayenge"),
    ("missed", "trouble", "en", "we missed the {vehicle} to {town}"),
    ("missed", "trouble", "hi", "हमारी {town} की {vehicle} निकल गई"),
]
TIMES = 40                                        # sentences from each pattern


@lru_cache(maxsize=1)
def towns() -> list[dict[str, str]]:
    """Every town with its name in Latin letters and, where the table has it, in each script."""
    out = []
    for line in (HERE.parent / "Backend" / "server" / "intel" / "geo" / "towns.tsv").read_text(
            encoding="utf-8").splitlines():
        if not line or line.startswith("#"):
            continue
        name, _, _, others = line.split("\t")
        names = {"en": name.rstrip("*")}
        for other in others.split("|"):
            for lang, (lo, hi) in SCRIPTS.items():
                if other and lo <= ord(other[0]) <= hi:
                    names.setdefault(lang, other)
        out.append(names)
    return out


def fill(pattern: str, lang: str, rng: random.Random) -> tuple[str, list]:
    """The sentence and where each filled word stands in it."""
    script = lang if lang in SCRIPTS else "en"
    with_name = [t for t in towns()[:600] if script in t]          # the table lists better-known towns first
    values = {}
    out, marks, at = "", [], 0
    for m in re.finditer(r"\{(\w+)\}", pattern):
        out += pattern[at:m.start()]
        slot = m[1]
        if slot in ("town", "town2"):
            pick = rng.choice(with_name)[script]
            while slot == "town2" and pick == values.get("town"):
                pick = rng.choice(with_name)[script]
            mark = "town"
        elif slot == "place":
            pick, mark = rng.choice(PLACES), "place"
        elif slot == "when":
            pick, mark = rng.choice(WHEN.get(lang, WHEN["en"])), "when"
        elif slot == "vehicle":
            pick, mark = rng.choice(VEHICLE.get(lang, VEHICLE["en"])), "vehicle"
        elif slot == "who":
            pick, mark = rng.choice(WHO.get(lang, WHO["en"])), "who"
        else:
            pick, mark = rng.choice(AMOUNT), "amount"
        values[slot] = pick
        marks.append([len(out), len(out) + len(pick), mark])
        out += pick
        at = m.end()
    out += pattern[at:]
    return out, marks


def vary(text: str, marks: list, rng: random.Random) -> tuple[str, list]:
    """As people type: sometimes no capital or question mark."""
    if rng.random() < 0.4:
        text = text.lower()
    if rng.random() < 0.3 and not text.endswith("?"):
        text += "?"
    return text, marks


def rows() -> list[dict]:
    rng = random.Random(21)
    out = []
    for asks, length, needs, lang, pattern in T:
        for _ in range(TIMES):
            text, marks = vary(*fill(pattern, lang, rng), rng)
            row = {"text": text, "src": "patterns", "lang": lang, "asks": asks, "length": length,
                   "needs": [n for n in needs.split(",") if n], "marks": marks, "hard": int(asks in ("plan", "trouble")),
                   "danger": 0, "feels": [], "likes": []}
            if "near" not in row["needs"]:
                row["kind"] = "none"
            out.append(row)
    for said, asks, lang, pattern in SAID:
        for _ in range(TIMES):
            text, marks = vary(*fill(pattern, lang, rng), rng)
            row = {"text": text, "src": "patterns", "lang": lang, "said": [said], "marks": marks, "danger": 0,
                   "likes": []}
            if asks:
                row["asks"] = asks
            out.append(row)
    return out
