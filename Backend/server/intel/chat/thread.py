"""Where a conversation stands: what Saarthi offered or asked last, which places it showed, and which messages belong to the talk.
"Ok" after "shall I look for dinner?" asks for dinner; after an answer that offered nothing it is only a nod."""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import datetime
from typing import Any, Iterable, Literal, Optional

# ------------------------------------------------------------------------------------------------ yes, no, and to what

# A message made of nothing but these is an answer to what was said before. No \b: Indian scripts end words in signs it does not know.
_WORDS = {
    "nod": r"no (?:problem|worries|issues?)|cool|nice|great|good|perfect|awesome|super|got it|i see|acc?h+a|hmm+|oh",
    "yes": r"ok(?:ay|ie|k+)?|kk?|yes+|yeah|yea|yep|yup|ya+|sure(?: thing)?|fine|al?right|all right|of course|absolutely|definitely|"
           r"go (?:ahead|on|for it)|do (?:it|that|so)|sounds (?:good|great|nice|perfect)|let'?s (?:go|do it|do that)|why not|that works|"
           r"haa?n?|ji|th[ie]+k|hai|ahe|aahe|chalo|chale?ga|chalel|karo|kar (?:do|dijiye|de)|kara|bilkul|zaroor|sahi|ho|hoy|barobar|"
           r"aama|s[ae]ri|avunu|haudu|athe|"
           r"हाँ|हां|हा|जी|ठीक|है|आहे|चलो|चलेगा|चालेल|करो|करा|कर दो|कर दीजिए|बिल्कुल|ज़रूर|जरूर|सही|हो|होय|बरं|ஆமா(?:ம்)?|சரி|అవును|సరే|ಹೌದು|ಸರಿ|"
           r"അതെ|ശരി|হ্যাঁ|হাঁ|ঠিক আছে|আচ্ছা|હા|ઠીક છે|સારું|ਹਾਂ|ਠੀਕ ਹੈ|ହଁ|ଠିକ ଅଛି|ہاں|جی|ٹھیک ہے|হয়|\U0001F44D[\U0001F3FB-\U0001F3FF]?|\U0001F44C|✅",
    "no": r"no+|nope|nah|not (?:now|yet|today|needed|really)|(?:maybe )?later|leave it|skip it|don'?t|nah[ie]+n?|nako|mat karo|rehne do|"
          r"नहीं|नही|नको|मत करो|रहने दो|இல்லை|வேண்டாம்|వద్దు|లేదు|ಬೇಡ|ಇಲ್ಲ|വേണ്ട|ഇല്ല|না|ના|ਨਹੀਂ|ନା|نہیں",
    "thanks": r"thanks?(?: a lot| so much)?|thank you(?: so much)?|thx|ty|shukriya|dhanyavaa?d|धन्यवाद|शुक्रिया",
    "fill": r"please|pls|then|now|saarthi|bro|dear|yaar|and|that|it",
}
_PART = re.compile("(?:" + "|".join(f"(?P<{k}>{rx})" for k, rx in _WORDS.items()) + r")(?=[\s,.!;…।-]|$)[\s,.!;…।-]*", re.I)

# What makes a sentence an offer: an initiative that waits for them. Not what is done ("I'll remind you at five") nor what they can do.
_OFFERS = re.compile(
    r"\blet'?s\b|\b(?:shall|should|can|could|may) (?:i|we)\b(?=[^.!]*[?？؟])|\b(?:i|we) (?:can|could)\b(?! ?(?:'t|not|’t))(?=.*\bif you\b)|"
    r"\b(?:want|would you like|do you want|like) (?:me|us) to\b|\bwould you like\b|\bif you(?:'d| would)? (?:want|like|wish|prefer)\b|"
    r"\bhow about\b|\bjust say\b|\bsay (?:yes|the word)\b|"
    r"\bkya (?:main|mai|hum)\b|\b(?:chaho|chahe|chahein) to\b|\b(?:chalo|chaliye)\b|\w{2,} (?:doon|dun|dein)\b(?=[^.!]*\?)|"
    r"क्या (?:मैं|हम)|चाहें तो|चाहो तो|चलिए|(?:दूँ|दूं|ूँ|ूं)\s*\?|मी .{2,60}(?:का|ू)\s*\?", re.I)
_ASKS = re.compile(r"[?？؟]")
_SENTENCES = re.compile(r"(?<=[.!?。।？؟])\s+|\n+")


def _said_with(message: str) -> set[str]:
    """What kinds of words the message is made of; empty when it says more than yes, no, thanks or a nod."""
    m, at, kinds = (message or "").strip(), 0, set()
    while at < len(m):
        part = _PART.match(m, at)
        if part is None:
            return set()
        kinds.add(part.lastgroup)
        at = part.end()
    return kinds


def _open(answer: str) -> list[str]:
    """The sentences at the end of an answer that wait for a word from them."""
    ends = [x.strip(" *_-•") for x in _SENTENCES.split((answer or "").strip()) if x.strip(" *_-•")][-3:]
    return [x for x in ends if _ASKS.search(x) or _OFFERS.search(x)]


def offered(answer: str) -> str:
    """What an answer offers or asks at its end; "" when it leaves nothing open."""
    return " ".join(_open(answer))[-300:]


@dataclass(frozen=True)
class Reply:
    kind: Literal["yes", "no", "answer"]       # "answer": to a question that offered nothing ("Do you eat meat?")
    offer: str


def reply(message: str, talk: Iterable[tuple[str, str]], asked: str = "") -> Optional[Reply]:
    """What a message of a word or two answers. [talk]: the (who, text) pairs before it. [asked]: the question on the last answer's card.
    None when it says something of its own, or nothing is open."""
    kinds = _said_with(message)
    if not kinds & {"yes", "no", "nod"}:
        return None
    last = next(iter(reversed(list(talk))), None)
    offer = " ".join(x for x in (offered(last[1]) if last and last[0] != "user" else "", asked.strip()) if x)
    if not offer:
        return None
    question = bool(_ASKS.search(offer))
    if kinds & {"thanks", "nod"} and "no" not in kinds and not question:      # "ok thanks", "cool": heard, no more
        return None
    if question and not _OFFERS.search(offer):
        return Reply("answer", offer)
    return Reply("no" if "no" in kinds else "yes", offer)


def note(r: Reply, means: str = "") -> str:
    """What the model that writes the answer is told beside a yes or a no."""
    if r.kind == "no":
        return f'(This is their no to: "{r.offer}" Accept it in a few words and do not offer it again.)'
    if r.kind == "answer":
        return (f'(This answers what you asked: "{r.offer}"{f" It means: {means}." if means else ""} Go on with what they wanted. If you had left a '
                "choice to them and they leave it to you, take the best one and say which.)")
    return (f'(This is their yes to what you offered: "{r.offer}"{f" It means: {means}." if means else ""} Do it now, with the tools, and give the '
            "result. Do not offer it again or ask whether you should.)")


# ------------------------------------------------------------------------------------------- the messages of the talk

def _key(text: str) -> str:
    return "".join(re.findall(r"\w+", text or "")).lower()[:60]


def _same(a: str, b: str) -> bool:
    return bool(_key(a)) and _key(a) == _key(b)


def together(rows: list[Any], phone: list[dict]) -> tuple[list[dict], list[Any]]:
    """(the talk, oldest first; the stored messages that belong to it). The phone knows what was edited, asked again or answered without
    internet; the server has all the words, the cards, and what was said before the phone's part begins."""
    def turn(r) -> dict:
        return {"role": r.role, "content": r.text}
    said = [("assistant" if h.get("role") in ("assistant", "model") else "user", str(h.get("content") or "")) for h in phone]
    said = [(who, text) for who, text in said if text.strip()]
    if not said:
        return [turn(r) for r in rows], rows
    found, end = {}, len(rows)
    for i in range(len(said) - 1, -1, -1):               # from the newest on: "Ok" may be said more than once
        j = next((j for j in range(end - 1, -1, -1) if rows[j].role == said[i][0] and _same(rows[j].text, said[i][1])), None)
        if j is not None:
            found[i], end = rows[j], j
    if not found:
        return [{"role": who, "content": text} for who, text in said], rows
    mine = rows[:end] + [r for i, r in sorted(found.items())]
    last = rows.index(found[max(found)])
    news = [r for r in rows[last + 1:] if r.role == "event"] if last == max(i for i, r in enumerate(rows) if r.role != "event") else []
    turns = [turn(r) for r in rows[:end]] + [turn(found[i]) if i in found else {"role": who, "content": text} for i, (who, text) in enumerate(said)]
    return turns + [turn(r) for r in news], mine + news


# --------------------------------------------------------------------------------------------- what stands on their screen

_PLACES = ("place_list", "place_card", "tour_card")
_IN_WORDS = ("route_compare", "fare_check", "price_check", "weather_strip", "safety_brief", "checklist", "phrase_card")


def cards(rows: Iterable[Any], most: int = 6) -> list[dict]:
    """The cards of the last answers, the newest first."""
    out = [b for r in reversed(list(rows)) if r.role == "assistant" for b in r.blocks or [] if b.get("type") in (*_PLACES, *_IN_WORDS)]
    return out[:most]


def question(rows: Iterable[Any]) -> str:
    """The question on a card of the last answer (tools.t_ask_user)."""
    last = next((r for r in reversed(list(rows)) if r.role == "assistant"), None)
    return next((str(b.get("question") or "") for b in (last.blocks or [] if last else []) if b.get("type") == "ask"), "")


def places(shown: Iterable[dict]) -> list[dict]:
    """Every place on these cards, once."""
    out: dict[str, dict] = {}
    for c in shown:
        for p in (c.get("items") or [] if c["type"] == "place_list" else [c] if c["type"] in _PLACES else []):
            if p.get("name"):
                out.setdefault(_key(p["name"]), p)
    return list(out.values())


def _place(p: dict, now: datetime) -> str:
    m, bits = p.get("distance_m"), [p["name"]]
    if m is not None:
        bits.append(f"{m} m" if m < 1000 else f"{m / 1000:.1f} km")
    try:
        closes = datetime.fromisoformat(p["closes"]).replace(tzinfo=None) if p.get("closes") else None
    except ValueError:
        closes = None
    if closes and closes > now.replace(tzinfo=None):
        bits.append(f"open until {closes:%H:%M}")
    return ", ".join(bits + ([f"phone {p['phone']}"] if p.get("phone") else []))


def on_screen(shown: list[dict], now: datetime) -> str:
    """The cards in words, so that "the second one", "is it far?" and "take me there" have something to stand for."""
    out = []
    listed = next((c for c in shown if c["type"] == "place_list" and c.get("items")), None)
    if listed:
        rows = "; ".join(f"{i}. {_place(p, now)}" for i, p in enumerate(listed["items"][:6], 1))
        out.append(f'The list on their screen from an earlier answer ({listed.get("title") or "Places"}), in this order: {rows}. '
                   '"The second one" is number 2; "there" or "it" is the one you spoke of last.')
    named = {_key(p.get("name", "")) for p in (listed or {}).get("items") or []}
    single = [p for p in places(c for c in shown if c["type"] != "place_list") if _key(p["name"]) not in named][:3]
    if single:
        out.append("Places on cards from earlier answers: " + "; ".join(_place(p, now) for p in single) + ".")
    words = [str(c.get("fallback") or "") for c in shown if c["type"] in _IN_WORDS]
    if words := [w[:200] for w in words if w][:3]:
        out.append("Also shown to them before: " + " / ".join(words) + ".")
    return "\n".join(out)
