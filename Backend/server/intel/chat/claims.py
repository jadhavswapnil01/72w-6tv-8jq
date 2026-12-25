"""What an answer says was done, against what really was (design section 8, step 4).

A model may write "I've set a reminder" without calling a tool. Asking it not to does not stop that, so this is code:
`claimed` finds the sentences that say something was done, `unsupported` compares them with what ran, and `settle`
rewrites what is still not true as the offer it is. English, Hinglish, Hindi and Marathi sentences are read; a reminder
the traveller asked for (`wants`) is noticed in every language Saarthi answers in.
"""
from __future__ import annotations

import re
import unicodedata
from typing import Optional

from ..helplines import NUMBERS as HELPLINES

REMINDERS = frozenset({"place_reminder", "reminder"})
# The tool that can make a claim true after the answer was written.
TOOL = {"place_reminder": "app_action", "reminder": "app_action", "add_to_trip": "trip_change", "made": "make_media",
        "profile": "profile_change", "remembered": "remember"}

_EXTRA = r"(?: (?:now|just|already|also|then|gladly|happily|certainly|definitely|successfully|go ahead and|" \
         r"gone ahead and|make sure to|be sure to))*"
_WILL = r"\b(?:i|we|saarthi)(?:'ll| will| shall|(?:'m| am|'re| are) going to)" + _EXTRA
_DID = r"\b(?:i|we)(?:'ve| have|'m| am)?" + _EXTRA


def _says(base: str, past: str, rest: str = "") -> str:
    """'I'll <base> ...' or 'I('ve) <past> ...'"""
    return rf"(?:{_WILL} (?:{base})|{_DID} (?:{past}))\b{rest}"


_PEOPLE = r"contacts?|family|group|friends?|parents?|mother|father|mom|mum|dad|wife|husband|brother|sister"

_MEDIA = r"stor(?:y|ies)|films?|reels?|videos?|clips?|collages?|scrapbooks?|postcards?|(?:trip|photo|travel) ?(?:books?|albums?)|(?:insta\w*|whatsapp) (?:post|status)"

# "kar diya", "kar dunga", "kar deta hoon", "kar raha hoon": done, or said to be done right away. "aap kar rahe hain" is about them.
_KAR = r"(?:diya|di|liya|li|dunga|doonga|dungi|doongi|denge|(?:det[ai]|rah[ai]|let[ai]) (?:hoon|hun|hu|hoo))"
_KAR_HI = r"(?:दिया|दी|लिया|ली|दूंगा|दूँगा|दूंगी|दूँगी|देंगे|(?:देता|देती|रहा|रही|लेता|लेती)\s(?:हूं|हूँ))"

_CLAIMS: dict[str, str] = {
    "reminder": "|".join([
        _says("remind|nudge|ping", "remind(?:ing)", r" you\b(?! that)"),
        _says("alert|notify", "alerting", r" you (?:when|once|as soon as|on|at|before)\b"),
        _says("set(?: up)?|add|create|schedule|put", "set(?: up)?|setting|added|created|scheduled|saved|put",
              r"[^.]{0,40}\b(?:reminder|alarm)s?\b"),
        r"\b(?:reminder|alarm)s?\b[^.]{0,60}(?:'s| is| are| has been| have been) (?:now |all )?"
        r"(?:set|saved|scheduled|added|created|in place)\b",
        r"^(?:done|okay|ok|sure)?[,:!\s-]*(?:your |the |a )?(?:reminder|alarm) (?:set|saved|added|created|scheduled)\b",
        r"\byou(?:'ll| will) (?:get|hear|receive|see) (?:a |an |my |the )?(?:reminder|nudge)\b",
        r"\byou(?:'ll| will) be (?:reminded|nudged)\b",
        r"\byaad (?:dila|kara|dilwa)\w*(?: \w+)?(?:unga|oonga|ungi|oongi|enge|ega|egi)\b",
        rf"\b(?:reminder|alarm) (?:set|laga|add)\w*(?: kar)? (?:{_KAR}|gaya|ho gaya)\b",
        r"याद (?:दिला|करा)\S*(?:\s\S+)?ग[ाीे](?=[\s.,!।]|$)",
        r"(?:रिमाइंडर|अलार्म) (?:सेट|लगा|जोड़)\S*(?:\sकर)?\s(?:दिया|दी|लिया|गया|हो गया|दूंगा|दूँगा)",
        r"आठवण (?:करून )?दे(?:ईन|ईल|तो|ते|ऊ)|(?:रिमाइंडर|अलार्म) (?:सेट|लाव)\S*\s?(?:केला|केले|केलं|ला|ले)",
    ]),
    "add_to_trip": "|".join([
        _says("add|put|save|move|include", "added|saved|put|included|moved|slotted",
              r"[^.]{0,90}\b(?:to|in|into|on|onto) (?:your (?:trip|plan|itinerary)|the (?:trip|itinerary))\b"),
        _says("update|change|reschedule|edit|adjust", "updated|changed|rescheduled|edited|adjusted",
              r"[^.]{0,60}\b(?:your|the) (?:trip|itinerary)\b"),
        _says("remove|delete|drop", "removed|deleted|dropped",
              r"[^.]{0,90}\bfrom (?:your (?:trip|plan|itinerary)|the (?:trip|itinerary))\b"),
        r"\b(?:has|have) been (?:added|moved|saved)\b[^.]{0,20}\byour (?:trip|plan|itinerary)\b",
        r"\byour (?:trip|itinerary) (?:is|has been) (?:now )?(?:updated|changed)\b",
        r"^(?:done|okay|ok|sure)?[,:!\s-]*(?:added|moved|removed)\b[^.]{0,90}\byour (?:trip|plan|itinerary)\b",
        rf"\b(?:trip|plan|itinerary|yatra)\b[^.]{{0,50}}\b(?:add|jod|daal|dal|badl\w*|badal|change|update|shift|move|edit|hata|remove|theek|thik|set)\w*"
        rf"(?: \w+)?(?: kar)? {_KAR}\b",
        rf"(?:ट्रिप|यात्रा|प्लान)[^।.]{{0,50}}(?:जोड़|ऐड|डाल|बदल|अपडेट|शिफ्ट|हटा|ठीक)\S*(?:\s\S+)?(?:\sकर)?\s{_KAR_HI}",
    ]),
    "share_location": "|".join([
        _says("share|send", "shared|sharing|sent|sending", r"[^.]{0,40}\blocation\b"),
        _says("tell|inform|alert|notify|message|text", "told|informed|alerted|notified|messaged|texted",
              rf"[^.]{{0,30}}\b(?:{_PEOPLE})\b"),
        r"\byour (?:live )?location (?:has been|is being|is now(?: being)?) (?:shared|sent)\b",
        rf"\b(?:your|the) (?:{_PEOPLE}) (?:has|have) been (?:told|informed|alerted|notified)\b",
        r"\bsos (?:has been|is now|is) (?:sent|activated|triggered|raised)\b",
        rf"\blocation (?:share|bhej)\w*(?: kar)? {_KAR}\b",
        rf"लोकेशन (?:शेयर|भेज)\S*(?:\sकर)?\s{_KAR_HI}",
    ]),
    "call": "|".join([
        _says("call|phone|ring|dial|contact", "called|calling|phoned|phoning|rang|dialled|dialed|contacted|contacting",
              r"(?! (?:it|this|that)\b)"),
        r"\bhelp is (?:on (?:the|its) way|coming)\b",
        r"\b(?:police|ambulance|fire brigade|responders?) (?:is|are|has been|have been) "
        r"(?:on (?:the|its|their) way|coming|called|informed|alerted|notified)\b",
        rf"\bcall kar {_KAR}\b",
    ]),
    "profile": _says("add|save|update|remove|put", "added|saved|updated|removed|changed|put",
                     r"[^.]{0,60}\b(?:emergency (?:contacts?|profile|list)|sos contacts?|health notes?|"
                     r"medical (?:profile|notes?))\b"),
    "remembered": "|".join([
        _says("remember|note (?:that|this|it|your)|keep (?:that|this|it|your [a-z ]{2,30}) in mind",
              "noted|made a note|saved (?:that|this|your (?:preference|taste|diet|choice)s?)"),
        r"\b(?:yaad rakh(?:unga|oonga|ungi|oongi|enge)|note kar (?:liya|diya|lunga|loonga))\b",
        r"याद रख(?:ूंगा|ूँगा|ूंगी|ूँगी|ेंगे)|नोट कर (?:लिया|दिया|लूंगा|लूँगा)|लक्षात ठेव(?:ेन|ेल|तो|ते|लं|ले)|नोंद (?:केली|घेतली)",
    ]),
    # A story or film of their photos is made on the phone, by their tap.
    "made": "|".join([
        _says("make|create|prepare|put together|set up|build|design|generate", "made|created|prepared|put together|set up|built|designed|generated",
              rf"[^.]{{0,60}}\b(?:{_MEDIA})\b"),
        rf"\bhere(?:'s| is| are) your\b[^.]{{0,40}}\b(?:{_MEDIA})\b",
        rf"\byour\b[^.]{{0,40}}\b(?:{_MEDIA})\b[^.]{{0,40}}\b(?:is|are) (?:now |all )?ready\b(?! (?:to|once|when|after|as))",
        rf"\b(?:{_MEDIA})\b(?: \w+)? (?:bana (?:di|diya|li|liya)|(?:tai?yy?aa?r|ready) (?:hai|ho gay[ia]))\b",
        r"(?:स्टोरी|रील|वीडियो|विडियो|पोस्ट)\S*\s(?:बना (?:दी|दिया|ली|लिया)|तैयार (?:है|हो गई|हो गया))|(?:स्टोरी|रील|व्हिडिओ)\S*\s(?:बनवली|बनवला|तयार (?:आहे|झाली))",
    ]),
    "booked": "|".join([
        _says("book|reserve|order|buy|purchase|pay|cancel", "booked|booking|reserved|reserving|ordered(?! .{0,30}\\bby\\b)|ordering|"
              "bought|purchased|paid|cancelled|canceled"),
        _says("confirm", "confirmed", r" (?:your|the) (?:booking|reservation|tickets?|seats?|room)\b"),
        rf"\b(?:book|cancel|order) kar {_KAR}\b",
        rf"(?:बुक|कैंसल|ऑर्डर) कर {_KAR_HI}",
    ]),
}
_FOUND = {k: re.compile(p, re.I) for k, p in _CLAIMS.items()}

# A sentence that offers, asks or explains what a tap would do is not a claim.
_OFFER = re.compile(
    r"\?\s*$|\b(?:tap|press|button|would you like|do you want|want me to|shall i|should i|let me know|say the word|"
    r"say yes|just say|just ask|preview|keep (?:it|them|the change)|"
    r"if you(?:'d| would)? (?:want|like|wish|need|prefer|tell|share|give|say|confirm|agree|allow|set|add|turn|pick))\b|"
    r"^\W*(?:share|tell|give|send|turn on|allow|pick|choose|say|open)\b.{0,60}\band (?:i|we)(?:'ll| will)\b", re.I)

_AT_PLACE = re.compile(
    r"\b(?:when|once|as soon as|the moment|on|as|after|before) (?:(?:you|i|we)(?:'re| are|'m| am)? )?(?:\w+ )?"
    r"(?:reach\w*|arriv\w*|get (?:to|there|near|close|off)|near|close to|enter\w*|land\w*|at|in|pass)\b|"
    r"\bnear\b|\bat (?:the|my|your) (?!time|moment|right)\w|\bpahu?n?ch\w*|पहु[ंँ]च|पोहोच|पोहच", re.I)

# "Remind me", in the languages Saarthi answers in.
_WANTS = re.compile(
    r"\bremind me\b|\b(?:set|add|create|make|put)\b.{0,20}\b(?:reminder|alarm)\b|\bwake me\b|"
    r"\b(?:alert|notify|tell|nudge|ping|let) me\b(?: know)?.{0,20}\b(?:when|once|as soon as|before) (?:i|we)\b|"
    r"\bdon'?t let me (?:forget|miss)\b|"
    r"\byaad (?:dila|kara|dilwa)\w*|\b(?:reminder|alarm) (?:laga|set|add)\w*|"
    r"याद (?:दिला|करा)|(?:रिमाइंडर|अलार्म)|आठवण (?:कर|दे)|நினைவூட்ட|ஞாபகப்படுத்த|గుర్తు ?చే|ನೆನಪಿಸ|ನೆನಪು ಮಾಡ|"
    r"ഓർമ്മിപ്പിക്ക|ഓർമിപ്പിക്ക|মনে করি|মনত পেলা|યાદ (?:કરાવ|અપાવ)|ਯਾਦ (?:ਕਰਵਾ|ਦਿਵਾ|ਕਰਾ)|ମନେ ପକା|یاد (?:دل|کرا)", re.I)

_BARE = re.compile(r"^\W*(?:(?:yes|yeah|yep|sure|okay|ok|great|haan|ji|हाँ|हां|जी|हो)\W+)?(?:(?:it|that)(?:'?s| is|'?s all| is all) (?:now )?|all )?"
                   r"(?:done|ready|set|sorted|consider it done|you'?re all set|ho gay[ai]|हो गया|हो गई|झाले|झालं|झाली)[^\w?]*$", re.I)
_CLAUSE = re.compile(r",? (?:and|but) (?=(?:your|the|it|you|there|this|that)\b)|; ", re.I)
_BULLET = re.compile(r"^(\s*(?:[-*•]|\d+[.)])\s+)")


def _plain(s: str) -> str:
    """The sentence without markdown and without what it only quotes (a phrase to say at a desk)."""
    s = re.sub(r"\"[^\"]*\"|“[^”]*”|«[^»]*»", " ", s)
    s = re.sub(r"[*_`]+", "", s.replace("’", "'"))
    return re.sub(r"\s+", " ", s).strip()


def _sentences(text: str) -> list[tuple[str, str]]:
    """(sentence, the space after it): joined again they give the text back."""
    out, pos = [], 0
    for m in re.finditer(r"(?<=[.!?।])\s+|\n+", text):
        out.append((text[pos:m.start()], m.group()))
        pos = m.end()
    return out + [(text[pos:], "")]


def _in_sentence(sentence: str) -> set[str]:
    s = _plain(sentence)
    if not s or _OFFER.search(s):
        return set()
    out = {k for k, rx in _FOUND.items() if rx.search(s)}
    if "reminder" in out and _AT_PLACE.search(s):
        out = (out - {"reminder"}) | {"place_reminder"}
    return out


def claimed(text: str) -> set[str]:
    """What the text says Saarthi did or will do by itself."""
    return set().union(*(_in_sentence(s) for s, _ in _sentences(text or "")))


def _not_done(kinds: set[str], done: set[str]) -> set[str]:
    return {k for k in kinds if k not in done and not (k in REMINDERS and done & REMINDERS)}


def unsupported(text: str, done: set[str], offered: set[str] = frozenset()) -> set[str]:
    """What it says was done but was not. "Yes, it is done" names nothing: it is about the story or book whose card waits for a tap."""
    out = _not_done(claimed(text), done)
    if "made" in offered and not done and any(_BARE.match(_plain(s)) for s, _ in _sentences(text or "")):
        out.add("made")
    return out


def wants(message: str) -> set[str]:
    """The reminder the traveller asks for in this message, if any."""
    m = (message or "").replace("’", "'")
    if not _WANTS.search(m):
        return set()
    return {"place_reminder"} if _AT_PLACE.search(m) else {"reminder"}


_TAP = {
    "en": {"reminder": "Tap the button below to set the reminder.",
           "add_to_trip": "Keep the change on the card to put it in your trip.",
           "share_location": "Tap the button below to share your location.",
           "call": "Tap the button below to call.",
           "made": "Tap the card below to make it.",
           "profile": "Keep the change on the card to save it."},
    "hi": {"reminder": "रिमाइंडर लगाने के लिए नीचे का बटन दबाएं।",
           "add_to_trip": "यात्रा में जोड़ने के लिए कार्ड पर बदलाव रखें।",
           "share_location": "लोकेशन भेजने के लिए नीचे का बटन दबाएं।",
           "call": "कॉल करने के लिए नीचे का बटन दबाएं।",
           "made": "बनाने के लिए नीचे के कार्ड पर टैप करें।",
           "profile": "सेव करने के लिए कार्ड पर बदलाव रखें।"},
    "hinglish": {"reminder": "Reminder lagane ke liye neeche ka button dabaiye.",
                 "add_to_trip": "Trip mein jodne ke liye card par Keep dabaiye.",
                 "share_location": "Location bhejne ke liye neeche ka button dabaiye.",
                 "call": "Call karne ke liye neeche ka button dabaiye.",
                 "made": "Banane ke liye neeche ke card par tap kijiye.",
                 "profile": "Save karne ke liye card par Keep dabaiye."},
    "mr": {"reminder": "रिमाइंडर लावण्यासाठी खालचे बटण दाबा.",
           "add_to_trip": "सहलीत जोडण्यासाठी कार्डवरील बदल ठेवा.",
           "share_location": "लोकेशन पाठवण्यासाठी खालचे बटण दाबा.",
           "call": "कॉल करण्यासाठी खालचे बटण दाबा.",
           "made": "बनवण्यासाठी खालच्या कार्डवर टॅप करा.",
           "profile": "जतन करण्यासाठी कार्डवरील बदल ठेवा."},
}
_NOT_YET = {
    "en": {"reminder": "The reminder is not set yet: tell me the time or the place.",
           "add_to_trip": "It is not in your trip yet: tell me the place and the day.",
           "share_location": "Nobody has been told yet: share your location from the SOS screen.",
           "call": "I can't make calls myself. If you are in danger, call 112.",
           "made": "Nothing is made yet: tell me the day or the place it should show.",
           "profile": "It is not saved yet: tell me what to add.",
           "remembered": "That counts for this chat.",
           "booked": "I can't make bookings or payments myself."},
    "hi": {"reminder": "रिमाइंडर अभी नहीं लगा है: समय या जगह बताएं।",
           "add_to_trip": "यह अभी आपकी यात्रा में नहीं है: जगह और दिन बताएं।",
           "share_location": "अभी किसी को नहीं बताया गया है: SOS स्क्रीन से लोकेशन भेजें।",
           "call": "यहाँ से कॉल अपने आप नहीं लगती। खतरे में 112 पर कॉल करें।",
           "made": "अभी कुछ नहीं बना है: बताएं किस दिन या जगह का चाहिए।",
           "profile": "यह अभी सेव नहीं है: बताएं क्या जोड़ना है।",
           "remembered": "इस चैट में इसका ध्यान रहेगा।",
           "booked": "यहाँ से बुकिंग या भुगतान नहीं होता।"},
    "hinglish": {"reminder": "Reminder abhi nahi laga hai: time ya jagah bataiye.",
                 "add_to_trip": "Yeh abhi aapki trip mein nahi hai: jagah aur din bataiye.",
                 "share_location": "Abhi kisi ko nahi bataya gaya hai: SOS screen se location bhejiye.",
                 "call": "Yahan se call apne aap nahi lagti. Khatre mein 112 par call kijiye.",
                 "made": "Abhi kuch nahi bana hai: bataiye kis din ya jagah ka chahiye.",
                 "profile": "Yeh abhi save nahi hai: bataiye kya jodna hai.",
                 "remembered": "Is chat mein iska dhyan rahega.",
                 "booked": "Yahan se booking ya payment nahi hota."},
    "mr": {"reminder": "रिमाइंडर अजून लावलेला नाही: वेळ किंवा ठिकाण सांगा.",
           "add_to_trip": "हे अजून तुमच्या सहलीत नाही: ठिकाण आणि दिवस सांगा.",
           "share_location": "अजून कोणालाही कळवलेले नाही: SOS स्क्रीनवरून लोकेशन पाठवा.",
           "call": "इथून कॉल आपोआप लागत नाही. धोक्यात असाल तर 112 वर कॉल करा.",
           "made": "अजून काही बनवलेले नाही: कोणत्या दिवसाचे किंवा ठिकाणाचे हवे ते सांगा.",
           "profile": "हे अजून जतन केलेले नाही: काय जोडायचे ते सांगा.",
           "remembered": "या चॅटमध्ये हे लक्षात राहील.",
           "booked": "इथून बुकिंग किंवा पैसे भरता येत नाहीत."},
}


# "Tap Add ticket below", "the button below", "neeche ka button".
_POINTS = re.compile(r"\b(?:tap|press|click|use|choose|pick)\b[^.!?\n]{0,70}\b(?:below|button)\b|\b(?:buttons?|cards?|options?|preview)\b"
                     r"[^.!?\n]{0,25}\bbelow\b|\bneeche (?:ka|ke|ki|diye)\b[^.!?\n]{0,25}\b(?:button|card)\b|नीचे (?:का|के|दिए|दिया)[^।\n]{0,25}(?:बटन|कार्ड)", re.I)


def points_down(text: str) -> bool:
    """Whether the answer speaks of a button or card under it."""
    return bool(_POINTS.search(_plain(text or "")))


def without_pointing(text: str) -> str:
    """The answer without the sentences that send them to a button that is not there; when that is all of it, as it was."""
    kept = "".join(s + g for s, g in _sentences(text) if not _POINTS.search(_plain(s))).strip()
    return kept or text


def _tongue(sentence: str, language: str) -> str:
    if re.search(r"[\u0900-\u097f]", sentence):
        return "mr" if language.lower().startswith("mr") else "hi"
    hindi = re.search(r"\b(?:diya|liya|dunga|doonga|dungi|denge|gaya|aapko|aapki|yaad|hai|liye)\b", sentence, re.I)
    return "hinglish" if hindi else "en"


def _line(kind: str, offered: set[str], tongue: str) -> str:
    key = "reminder" if kind in REMINDERS else kind
    ready = kind in offered or (kind in REMINDERS and offered & REMINDERS)
    return (_TAP[tongue].get(key) if ready else None) or _NOT_YET[tongue][key]


_KEEPS = re.compile(r"\b(?:keep|tap|card|preview|confirm|below|neeche|rakh\w*)\b|नीचे|कार्ड|रखें|खाल|ठेवा", re.I)


def waits_for_keep(text: str, read: str, language: Optional[str] = "en") -> str:
    """[text], the end of an answer about a change of the trip that is only on a card so far ([read] is what came before it). "Added the fort
    at 5 pm" alone sounds as if it were in the trip: then one sentence says what is left to do."""
    whole = f"{read} {text}"
    if not whole.strip() or _KEEPS.search(_plain(whole)) or whole.rstrip().endswith("?") or re.search(r"[\u0980-\u0dff]", whole):
        return text
    gap = " " if text.strip() or not read[-1:].isspace() else ""
    return f"{text.rstrip()}{gap}{_TAP[_tongue(whole, language or 'en')]['add_to_trip']}"


def settle(text: str, done: set[str], offered: set[str], language: Optional[str] = "en") -> str:
    """The answer with every claim that is not true said as what it is: a button to tap, or not done."""
    wrong_ones = unsupported(text, done, offered)
    if not wrong_ones:
        return text
    out: list[tuple[str, str]] = []
    said: set[str] = set()
    for sentence, gap in _sentences(text):
        wrong = _not_done(_in_sentence(sentence), done)
        if not wrong:
            out.append((sentence, gap))
            continue
        lead = m.group(1) if (m := _BULLET.match(sentence)) else ""
        tongue = _tongue(sentence, language or "en")
        lines = [x for x in dict.fromkeys(_line(k, offered, tongue) for k in sorted(wrong)) if x not in said]
        said.update(lines)
        # The part of the sentence that says something else stays ("..., and your train leaves at 18:05").
        parts = _CLAUSE.split(sentence[len(lead):])
        rest = [p.strip() for p in parts if not _in_sentence(p)] if len(parts) > 1 else []
        if rest and len(rest) < len(parts):
            lines += [p[:1].upper() + p[1:] + ("" if p[-1:] in ".!?।" else ".") for p in rest if p]
        if lines:
            out.append((lead + " ".join(lines), gap))
        elif out and not out[-1][1]:
            out[-1] = (out[-1][0], gap)
    left = "".join(s + g for s, g in out if not _BARE.match(_plain(s) or "x")).strip()
    return left or _line(min(wrong_ones), offered, _tongue(text, language or "en"))


# ---------------------------------------------------------------------------- numbers that must come from somewhere

_PLATFORM = re.compile(r"\bplatform(?: (?:no\.?|number|is|will be|:|#))*\s*\**(\d{1,2}[A-Z]?)\b|\b(?:pf|प्लेटफ[़ॉ]?ॉ?र्म)\W*(?:no\.?|नंबर)?\s*(\d{1,2})\b", re.I)
_SEAT = re.compile(r"\b(?:coach|berth|seat)(?: (?:no\.?|number|is|:))*\s*\**([A-Z]{0,2}\d{1,3})\b", re.I)
_PHONE = re.compile(r"(?<![\w.,:/-])(\+?\d[\d\s()-]{6,16}\d)(?![\w:/-]|[.,]\d)")

_DATES = re.compile(r"(?:19|20)\d{2}\D+(?:19|20)\d{2}|(?:19|20)\d{2}-\d{2}-\d{2}|\d{1,2}[- ]\d{1,2}[- ](?:19|20)\d{2}")


def _digits(t: str) -> str:
    return re.sub(r"\D", "", t)


def invented(text: str, known: str) -> list[str]:
    """Platforms, seats and phone numbers in the answer that neither the facts, the tools nor the traveller gave: a wrong
    one costs a train or reaches a stranger. As they stand in the text."""
    low, out = known.lower(), []
    for m in _PLATFORM.finditer(text or ""):
        n = (m.group(1) or m.group(2)).lower()
        if not re.search(rf"(?:platform|pf|प्लेटफ)\D{{0,20}}{re.escape(n)}\b", low):
            out.append(m.group().strip("* "))
    for m in _SEAT.finditer(text or ""):
        if not re.search(rf"\b{re.escape(m.group(1).lower())}\b", low):
            out.append(m.group().strip("* "))
    have = _digits(known)
    for m in _PHONE.finditer(text or ""):
        n = _digits(m.group())
        if 8 <= len(n) <= 13 and n not in HELPLINES and n[-8:] not in have and not _DATES.fullmatch(m.group()):
            out.append(m.group())
    return list(dict.fromkeys(out))


_BOLD = re.compile(r"\*\*([^*\n]{3,60})\*\*(\s*:)?")
_JOINS = {"of", "the", "and", "on", "by", "at", "in", "de", "des", "du", "di", "da", "la", "le", "el"}
# Words in a name that say what a place is, or that are no name at all: they tell nobody which one is meant.
_ANY_PLACE = set("""restaurant cafe coffee hotel hostel house guest dining hall mess dhaba kitchen bakery sweets shop store stores mart
    medical medicals pharmacy chemist hospital clinic police station stand stop bank market food court point place centre center public
    toilet toilets open closed today tonight tomorrow monday tuesday wednesday thursday friday saturday sunday walk vegetarian veg thali
    cash only free""".split())


def _letters(text: str) -> str:
    """Lower case without accents: "Café" and "cafe" are one word."""
    return "".join(c for c in unicodedata.normalize("NFKD", text.lower()) if not unicodedata.combining(c))


def strangers(text: str, known: str) -> list[str]:
    """Places in bold that nobody named: not in the facts, the lookups or the question. Only Latin letters can be compared."""
    have, out = _letters(known), []
    for m in _BOLD.finditer(text or ""):
        name = m.group(1).strip()
        words = name.split()
        if m.group(2) or name.endswith(":") or any(c.isdigit() or ord(c) > 0x24F and c not in "’‘" for c in name) \
                or not all(w[0].isupper() or w.lower() in _JOINS or not w[0].isalpha() for w in words):
            continue
        telling = [w for w in re.findall(r"[a-z]{4,}", _letters(name)) if w not in _ANY_PLACE]
        if telling and not any(w in have for w in telling):
            out.append(name)
    return list(dict.fromkeys(out))


_STEP = re.compile(r"^[\s\-•*\d.)]*?\**(\d{1,2}:\d{2})", re.M)
_TIME = re.compile(r"\b(\d{1,2}):(\d{2})\b")


def off_plan(text: str, plan: list[str], known: str) -> list[str]:
    """Steps of the answer at a time that neither the planner gave nor anybody else: they do not fit between the others."""
    have = {(int(h), m) for h, m in _TIME.findall("\n".join(plan) + "\n" + known)}
    return [t for t in dict.fromkeys(_STEP.findall(text or "")) if plan and (int(t.split(":")[0]), t.split(":")[1]) not in have]


def without_steps(text: str, times: list[str]) -> str:
    """The plan without the lines that begin at one of [times]."""
    return "\n".join(x for x in text.split("\n") if not ((m := _STEP.match(x)) and m.group(1) in times)).strip()


def without(text: str, made_up: list[str], all_of_it: bool = True) -> str:
    """The answer without the sentences that hold them; in brackets, without the brackets only; when nothing else is left,
    without the numbers only. [all_of_it]: False for a part of the answer, of which nothing has to be left."""
    for x in made_up:
        text = re.sub(rf"\s?\([^()\n]*{re.escape(x)}[^()\n]*\)", "", text)
    kept = "".join(s + g for s, g in _sentences(text) if not any(x in s for x in made_up)).strip()
    if kept or not all_of_it:
        return kept
    for x in made_up:
        text = text.replace(x, "").replace("****", "")
    return re.sub(r" {2,}", " ", text).strip()
