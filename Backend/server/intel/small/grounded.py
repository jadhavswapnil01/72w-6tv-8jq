"""The words of an answer that its facts do not support: a wrong price, a closing time that belongs to another place,
"closed on Mondays" for a place that is open.

A small checker reads the facts and the answer together. The one taught for Saarthi (training/teach_checker.py) says for
every price, time, day and "open" how likely it is made up, also when the number stands in the facts but belongs to
something else. Until it is on the server, a ready-made one marks doubtful words. Code writes the facts in the way people
say them ("14:00" also as "2 pm") and decides which doubts count. What the answer knows from general knowledge ("carry
water") is nobody's business here.
"""
from __future__ import annotations

import asyncio
import json
import logging
import re
from concurrent.futures import ThreadPoolExecutor
from typing import NamedTuple, Optional

from ... import switches
from .. import helplines
from . import shelf

logger = logging.getLogger(__name__)

DOUBT = 0.9
MOST_TOKENS = 1100
_model = shelf.model(shelf.GROUNDED, "onnx/model_quantized.onnx", "onnx/tokenizer.json", wanted=lambda: ready() and not (_here() and switches.who("own_checker") == "everyone"))
_CLOCK = re.compile(r"(?<![\d:.])([01]?\d|2[0-3]):([0-5]\d)(?::[0-5]\d)?(?!\d|\s*[ap]\.?m)", re.I)


JOB = "checker"
OWN_TOKENS = 640                        # as it was taught (training/teach_checker.py)
OWN_MB = 620
BEFORE = 500                            # letters of the answer so far that a sentence is read with


def _load_own():
    folder = shelf.own_pack(JOB, OWN_MB)
    session, tokenizer = shelf.open_model(folder / "model.onnx", folder / "tokenizer.json")
    tokenizer.no_truncation()
    tokenizer.no_padding()
    return session, tokenizer, float(json.loads((folder / "labels.json").read_text(encoding="utf-8"))["from"])


_own = shelf.lazy(_load_own, "checker", wanted=lambda: _here() and switches.who("own_checker") != "nobody")
_READERS = ThreadPoolExecutor(2, "checker")            # so many sentences are read at a time: the others need the processor too


def ready() -> bool:
    return shelf.enabled() and shelf.GROUNDED.ready()


def _here() -> bool:
    return shelf.enabled() and shelf.has_own(JOB)


def own_ready() -> bool:
    """For the one who asks (server/switches.py)."""
    return _here() and switches.on("own_checker")


# A distance as the maps give it: "distance_m": 2400, "2400 m".
_FAR = re.compile(r'_m"?\s*:\s*(?P<a>\d{4,6})\b|(?<![\d.,])(?P<b>\d{4,6})\s?m(?:et(?:er|re)s?)?\b')


def said(clock: str) -> str:
    """"14:00" as people say it: "2 pm"."""
    h, m = int(clock.split(":")[0]), clock.split(":")[1][:2]
    return f"{h % 12 or 12}{'' if m == '00' else ':' + m} {'am' if h < 12 else 'pm'}"


def spoken(text: str) -> str:
    """The facts with every time and every longer distance in both ways, so "2 pm" and "2.4 km" are not taken for new."""
    text = _CLOCK.sub(lambda m: f"{m.group()} ({said(m.group())})", text or "")
    return _FAR.sub(lambda m: f"{m.group()} ({float(m['a'] or m['b']) / 1000:.1f} km)".replace(".0 km", " km"), text)


_WORD = re.compile(r"[^\W_]{3,}|\d+")


def _relevant(facts: str, answer: str) -> str:
    """The lines of the facts that share words or numbers with the answer, in their order. For one sentence fewer of them: it finds
    as much, and a model reads each letter."""
    want = {w.lower() for w in _WORD.findall(answer)}
    lines = [x.strip() for x in re.split(r"\n+|(?<=\})\s*,\s*(?=\{)", facts) if x.strip()]
    scored = sorted(range(len(lines)), key=lambda i: -len(want & {w.lower() for w in _WORD.findall(lines[i])}) / (len(lines[i]) + 80) ** 0.35)
    keep, room = [], min(3000, 900 + 2 * len(answer))
    for i in scored:
        part = lines[i][:1500]
        if not want & {w.lower() for w in _WORD.findall(part)} or len(part) > room:
            continue
        keep.append(i)
        room -= len(part)
    return "\n".join(lines[i][:1500] for i in sorted(keep))


def source(facts: str, question: str, answer: str) -> str:
    """What a checker reads before the answer."""
    return f"{spoken(_relevant(facts, answer))}\n\nQuestion: {question}"


def _made_up(facts: str, question: str, answer: str, spans: list[tuple[int, int]]) -> list[bool]:
    """Our own checker: is what stands at each of [spans] of the answer told without a source?"""
    import numpy as np
    session, tokenizer, at = _own.get()
    e = tokenizer.encode(source(facts, question, answer), answer)
    over = len(e.ids) - OWN_TOKENS
    first = [i for i, part in enumerate(e.sequence_ids) if part == 0]
    drop = set(first[max(0, len(first) - over):]) if over > 0 else set()          # the end of the facts goes, never the answer
    keep = [i for i in range(len(e.ids)) if i not in drop]
    ids = np.array([[e.ids[i] for i in keep]], np.int64)
    z = session.run(None, {"input_ids": ids, "attention_mask": np.ones_like(ids)})[0][0]
    p = 1 / (1 + np.exp(z[:, 0] - z[:, 1]))
    out = []
    for start, end in spans:
        mine = [float(p[n]) for n, i in enumerate(keep) if e.sequence_ids[i] == 1 and e.offsets[i][0] < end and e.offsets[i][1] > start]
        out.append(bool(mine) and sum(mine) / len(mine) >= at)
    return out


async def _by_own(facts: str, question: str, answer: str, spans: list[tuple[int, int]]) -> Optional[list[bool]]:
    if not own_ready() or not facts.strip():
        return None
    try:
        return await asyncio.get_running_loop().run_in_executor(_READERS, _made_up, facts, question, answer, spans) if spans else []
    except shelf.NotNow as exc:
        logger.info("grounded: %s", exc)
    except Exception as exc:  # noqa: BLE001 - a helper, never the reason an answer fails
        logger.warning("grounded: our own checker failed: %s", str(exc)[:200])
    return None


class Doubt(NamedTuple):
    words: str
    start: int
    end: int
    chance: float


def _doubts(facts: str, question: str, answer: str) -> list[Doubt]:
    import numpy as np
    session, tokenizer = _model.get()
    given = source(facts, question, answer)
    e = tokenizer.encode(given, answer)
    ids = e.ids
    if len(ids) > MOST_TOKENS:
        cut = given[: int(len(given) * (MOST_TOKENS - 60) / len(ids))]
        e = tokenizer.encode(cut, answer)
        ids = e.ids
    a = np.array([ids], np.int64)
    logits = session.run(None, {"input_ids": a, "attention_mask": np.ones_like(a)})[0][0]
    p = 1 / (1 + np.exp(logits[:, 0] - logits[:, 1]))
    out: list[tuple[int, int, float]] = []
    for i, part in enumerate(e.sequence_ids):
        if part != 1 or p[i] < DOUBT:
            continue
        start, end = e.offsets[i]
        if out and start <= out[-1][1] + 1:
            out[-1] = (out[-1][0], end, max(out[-1][2], float(p[i])))
        else:
            out.append((start, end, float(p[i])))
    return [Doubt(answer[s:t].strip(), s, t, c) for s, t, c in out if answer[s:t].strip()]


async def doubts(facts: str, question: str, answer: str) -> list[Doubt]:
    """The words of the answer the facts do not support; empty when the checker is not here."""
    if not ready() or not facts.strip() or not answer.strip():
        return []
    try:
        return await asyncio.get_running_loop().run_in_executor(_READERS, _doubts, facts, question, answer)
    except shelf.NotNow as exc:
        logger.info("grounded: %s", exc)
    except Exception as exc:  # noqa: BLE001 - a helper, never the reason an answer fails
        logger.warning("grounded: failed: %s", str(exc)[:200])
    return []


# Numbers with what they count, as people write them.
_NUMBER = re.compile(
    r"(?P<money>(?:₹|\brs\.?|\binr)\s?)?(?<![\w.,:/-])(?P<n>\d+(?:,\d+)*(?:[:.]\d+)?)(?:\s?(?P<unit>[ap]\.?m\b\.?|km\b|k?m\b|met(?:er|re)s?\b|"
    r"min(?:ute)?s?\b|h(?:ou)?rs?\b|days?\b|rupees?\b|rs\b|/-|%|baje\b|बजे|रुपये|रुपए|मिनट|घंटे))?", re.I)
_ABOUT = re.compile(r"(?:\b(?:about|around|roughly|approximately|approx\.?|usually|often|typically|nearly|almost|up to|at least|under|over|"
                    r"between|lagbhag|karib|kareeb|say)|लगभग|क़रीब|करीब|~)\s*(?:₹|rs\.?|\d[\d,.:]*\s*(?:to|-|–|and)\s*)?\s*$", re.I)
# "open" and "closed" in our languages. In Indian scripts the beginning of the word: endings are glued on.
OPEN = {"en": "open", "hing": "khula khuli khule", "hi": "खुला खुली खुले", "mr": "उघडे उघडा उघडी", "gu": "ખુલ્લ", "pa": "ਖੁੱਲ੍ਹ ਖੁਲ੍ਹ ਖੁੱਲ",
        "bn": "খোলা", "or": "ଖୋଲା", "ta": "திறந்தி", "te": "తెరిచి తెరచి", "kn": "ತೆರೆದಿ", "ml": "തുറന്നി", "ur": "کھلا کھلی کھلے"}
CLOSED = {"en": "closed shut", "hing": "band", "hi": "बंद", "gu": "બંધ", "pa": "ਬੰਦ", "bn": "বন্ধ", "or": "ବନ୍ଦ", "ta": "மூடப்பட்டி மூடியி", "te": "మూసి",
          "kn": "ಮುಚ್ಚಿ", "ml": "അടച്ചി", "ur": "بند"}
FREE = {"en": "free", "hi": "मुफ़्त मुफ्त", "mr": "मोफत", "gu": "મફત", "pa": "ਮੁਫ਼ਤ ਮੁਫਤ", "bn": "বিনামূল্যে", "ta": "இலவச", "te": "ఉచిత", "kn": "ಉಚಿತ", "ml": "സൗജന്യ",
        "ur": "مفت"}
# From Monday to Sunday.
DAYS = {"en": "monday tuesday wednesday thursday friday saturday sunday", "hing": "somwar mangalwar budhwar guruwar shukrawar shaniwar raviwar",
        "hi": "सोमवार मंगलवार बुधवार गुरुवार शुक्रवार शनिवार रविवार", "mr": "सोमवार मंगळवार बुधवार गुरुवार शुक्रवार शनिवार रविवार",
        "gu": "સોમવાર મંગળવાર બુધવાર ગુરુવાર શુક્રવાર શનિવાર રવિવાર", "pa": "ਸੋਮਵਾਰ ਮੰਗਲਵਾਰ ਬੁੱਧਵਾਰ ਵੀਰਵਾਰ ਸ਼ੁੱਕਰਵਾਰ ਸ਼ਨੀਵਾਰ ਐਤਵਾਰ",
        "bn": "সোমবার মঙ্গলবার বুধবার বৃহস্পতিবার শুক্রবার শনিবার রবিবার", "or": "ସୋମବାର ମଙ୍ଗଳବାର ବୁଧବାର ଗୁରୁବାର ଶୁକ୍ରବାର ଶନିବାର ରବିବାର",
        "ta": "திங்கட்கிழமை செவ்வாய்க்கிழமை புதன்கிழமை வியாழக்கிழமை வெள்ளிக்கிழமை சனிக்கிழமை ஞாயிற்றுக்கிழமை",
        "te": "సోమవారం మంగళవారం బుధవారం గురువారం శుక్రవారం శనివారం ఆదివారం", "kn": "ಸೋಮವಾರ ಮಂಗಳವಾರ ಬುಧವಾರ ಗುರುವಾರ ಶುಕ್ರವಾರ ಶನಿವಾರ ಭಾನುವಾರ",
        "ml": "തിങ്കളാഴ്ച ചൊവ്വാഴ്ച ബുധനാഴ്ച വ്യാഴാഴ്ച വെള്ളിയാഴ്ച ശനിയാഴ്ച ഞായറാഴ്ച", "ur": "سوموار منگل بدھ جمعرات جمعہ سنیچر اتوار"}


# "Shaniwar Wada", "Raviwar Peth": a place that is named after a day.
NOT_A_PLACE = r"(?!\s*(?:(?:[wv]aa?da|peth|tala[ovb]|chowk)\b|वाड|वाडा|पेठ|तलाव|तालाब|चौक))"


def _any_of(*lists: dict[str, str]) -> str:
    """Latin and Arabic words stand alone, the others are beginnings."""
    words = {w for words in lists for w in " ".join(words.values()).split()}
    whole = [w for w in words if w.isascii() or "\u0600" <= w[0] <= "\u06ff"]
    return rf"\b(?:{'|'.join(sorted(whole, key=len, reverse=True))})\b|{'|'.join(sorted(words - set(whole), key=len, reverse=True))}"


_STATE = re.compile(rf"{_any_of(OPEN, CLOSED, FREE)}|\b(?:allowed|banned|prohibited|forbidden)\b|मना", re.I)
# The same for the ready-made checker, which was not tried on the other languages.
_OPEN_OR_NOT = re.compile(r"\b(?:closed|shut|open|free|allowed|banned|prohibited|forbidden)\b|बंद|खुला|खुली|मुफ़्त|मना", re.I)
_NOT_THAT = re.compile(r"\bnot (?:allowed|open|permitted|needed|required|closed|free)\b", re.I)
_DAY = re.compile(rf"(?:{_any_of({k: v for k, v in DAYS.items() if k not in ('en', 'hing')})}|\b(?:mon|tues|wednes|thurs|fri|satur|sun)days?\b|"
                  rf"\b(?:som|mangal|budh|guru|shukra|shani|ravi)[wv]?aa?r\b){NOT_A_PLACE}", re.I)
# Numbers everybody may be told, only as they are and never as a price.
_HELPLINES = {float(n) for n in helplines.NUMBERS}
_MIDNIGHT = 1e6


def _values(m: re.Match) -> set[float]:
    """What a number can mean: "2:30 pm" is the minute of the day, "1.2 km" is metres, "₹1,200" is 1200."""
    n, unit = m["n"].replace(",", ""), (m["unit"] or "").lower().replace(".", "")
    clock = unit in ("am", "pm", "baje", "बजे") or ":" in n
    if clock:
        h, _, rest = n.replace(".", ":").partition(":")
        minute = int(h or 0) * 60 + int((rest or "0")[:2].ljust(2, "0"))
        if unit == "am":
            return {1e6 + minute % 720}
        if unit == "pm":
            return {1e6 + minute % 720 + 720}
        return {1e6 + minute % 1440} | ({1e6 + (minute + 720) % 1440} if minute < 780 else set())
    try:
        v = float(n)
    except ValueError:
        return set()
    if unit == "km":
        return {v, v * 1000}
    if unit.startswith(("h", "घ")):
        return {v, v * 60}
    return {v}


def _counts(m: re.Match) -> bool:
    """A price, a time of day, a distance or a longer number. "2 cafes" is only counting, "30 minutes before" advice."""
    unit = (m["unit"] or "").lower()
    if re.match(r"min|h|day|मि|घ", unit):
        return False
    return bool(m["money"] or unit or ":" in m["n"]) or len(m["n"].replace(",", "")) >= 3


def checkable(answer: str) -> list[tuple[int, int]]:
    """What an answer can have wrong: its prices, times, distances and longer numbers, days, "open", "closed", "free"."""
    out = [m.span() for m in _NUMBER.finditer(answer) if _counts(m)]
    for rx in (_NOT_THAT, _STATE, _DAY):
        out += [m.span() for m in rx.finditer(answer) if not any(s < m.end() and m.start() < e for s, e in out)]
    return sorted(out)


# What a lookup says about one place, and its hours as near.open_text writes them.
_RECORD = re.compile(r'\{[^{}]*?"name": ?"((?:[^"\\]|\\.){3,})"[^{}]*\}')
_HOURS = re.compile(r':\s*"((open)(?: until [^"]+| now| 24 hours)|closed(?: now|, opens [^"]+))"')
_IS_OPEN, _IS_CLOSED = re.compile(_any_of(OPEN), re.I), re.compile(_any_of(CLOSED), re.I)
_SENTENCE_END = re.compile(r"(?<!\b[ap]\.m)[.!?।]+[\s\"'”’)]+|\n+", re.I)


def _on_record(plain: str, spans: list[tuple[int, int]], facts: str) -> set[tuple[int, int]]:
    """Those of [spans] that are "open" or "closed", with their hour, exactly as the record of the very place says. The place is the
    last one named before it, at the beginning of a sentence the first one after it. Code reads this at once and without a mistake;
    a model read the whole list again for every sentence."""
    named = sorted((m.start(), m.end(), record) for name, record in {(r[1], r.group()) for r in _RECORD.finditer(facts)}
                   for m in re.finditer(r"[\W_]+".join(map(re.escape, re.findall(r"[^\W_]+", name))) or r"(?!)", plain, re.I))
    out = set()
    for s, e in spans:
        begins = max((m.end() for m in _SENTENCE_END.finditer(plain, 0, s)), default=0)
        ends = m.start() if (m := _SENTENCE_END.search(plain, e)) else len(plain)
        before, behind = [x for x in named if x[1] <= s], [x for x in named if e <= x[0] < ends]
        last = behind[0] if behind and not (before and before[-1][1] > begins) else before[-1] if before else None
        if last is None:
            continue
        number = _NUMBER.match(plain, s)
        for told, is_open in (x for name in named if name[:2] == last[:2] for x in _HOURS.findall(name[2])):
            if {v for m in _NUMBER.finditer(told) for v in _values(m) if v >= _MIDNIGHT} & _values(number) if number else (
                    _IS_OPEN if is_open else _IS_CLOSED).fullmatch(plain, s, e):
                out.add((s, e))
    return out


def _same(a: float, have: set[float], price: bool = False) -> bool:
    """Times exactly, a price nearly so (1,199 is said as 1,200), everything else as people round it."""
    return any(a == b if a >= 1e6 or b >= 1e6 else abs(a - b) <= (0.02 if price else 0.08) * max(abs(b), 1) for b in have)


# How many, said in words: the beginnings of the number words, with what may follow ("இரண்டு", "ముగ్గురికి", "তিনজন").
_MANY = {w: n for n, words in {
    2: "two both couple दो दोन दोघ இரண்டு ரெண்டு இருவ రెండు ఇద్ద ಎರಡು ಇಬ್ಬ രണ്ട দুই দুটি দুজন બે ਦੋ ଦୁଇ دو do",
    3: "three तीन तिघ மூன்று மூணு மூவ మూడు ముగ్గు ಮೂರು ಮೂವ മൂന്ന তিন ત્રણ ਤਿੰਨ ତିନି تین teen",
    4: "four चार चौघ நான்கு நாலு நால்வ నాలుగు నలుగు ನಾಲ್ಕು ನಾಲ್ವ നാല চার ચાર ਚਾਰ ଚାରି چار chaar char",
    5: "five पाँच पांच पाच ஐந்து அஞ்சு ఐదు ಐದು ಐವ അഞ്ച পাঁচ પાંચ ਪੰਜ ପାଞ୍ଚ پانچ paanch panch",
    6: "six छह छः सहा ஆறு ఆరు ಆರು ആറ ছয় છ ਛੇ ଛଅ چھ chhe",
    7: "seven सात ஏழு ఏడు ಏಳು ഏഴ সাত સાત ਸੱਤ ସାତ سات saat", 8: "eight आठ எட்டு ఎనిమిది ಎಂಟು എട്ട আট આઠ ਅੱਠ ଆଠ آٹھ aath",
    10: "ten दस दहा பத்து పది ಹತ್ತು പത്ത দশ દસ ਦਸ ଦଶ دس das"}.items() for w in words.split()}
_LONGEST = max(map(len, _MANY))
_TOKEN = re.compile(r"[^\s.,;:!?।()\[\]\"'₹/*+=-]+")


def _counts_said(text: str) -> set[int]:
    """The numbers of people, tickets, nights ... a text speaks of: "4 adults", "two nights", "तीन लोग"."""
    out = {int(m["n"]) for m in _NUMBER.finditer(text) if not m["money"] and m["n"].isdigit() and 2 <= int(m["n"]) <= 60
           and (m["unit"] or "").lower() not in ("am", "pm", "km", "m", "%", "baje", "बजे")}
    for token in _TOKEN.findall(text.lower()):
        # Latin words must be whole ("do", not "door"); in Indian scripts endings are glued on.
        n = _MANY.get(token) if token.isascii() else next((_MANY[token[:k]] for k in range(min(len(token), _LONGEST), 1, -1)
                                                          if token[:k] in _MANY), None)
        if n:
            out.add(n)
    return out


def _reckoned(value: float, amounts: set[float], counts: set[int]) -> bool:
    """A total that follows from what was told: four times 300, or two times 300 and two times 150. Up to three prices,
    each of them once."""
    def left(rest: float, prices: list[float], most: int) -> bool:
        return any(rest == n * a or (most > 1 and rest > n * a and left(rest - n * a, prices[i + 1:], most - 1))
                   for i, a in enumerate(prices) for n in counts | {1})
    return left(value, sorted(amounts)[:40], 3)


def _told(facts: str, question: str, plain: str) -> tuple[list[re.Match], set[float], set[int]]:
    """The numbers of the facts, the prices among them, and how many people, nights or tickets are spoken of."""
    told = [m for m in _NUMBER.finditer(f"{facts}\n{question}")]
    return told, {v for m in told for v in _values(m) if 5 <= v < 1e5 and ":" not in m["n"]}, _counts_said(f"{question}\n{plain}")


def to_ask(facts: str, question: str, plain: str, at: int = 0) -> tuple[list[tuple[int, int]], set[tuple[int, int]]]:
    """(what of an answer our own checker is asked about, what the record of the very place says already). Estimates, helplines and
    right sums need no model. Teaching chooses on the same ones from when a doubt counts."""
    _, amounts, counts = _told(facts, question, plain)
    spans = [(s, e) for s, e in checkable(plain) if s >= at and not ((m := _NUMBER.match(plain, s)) and (
        _ABOUT.search(plain[max(0, s - 40):s]) or not m["unit"] and not m["money"] and _values(m) & _HELPLINES
        or m["money"] and any(_reckoned(v, amounts, counts) for v in _values(m) if v not in amounts)))]
    true = _on_record(plain, spans, facts)
    return [x for x in spans if x not in true], true


async def wrong(facts: str, question: str, answer: str, before: str = "") -> list[str]:
    """Numbers and "open", "closed", "free" of the answer that the checker doubts; with the ready-made one only those the
    facts do not have, with our own also a number that belongs to something else, and the day. Numbers said as an estimate
    ("about 150 rupees") are not meant as facts. [before]: what stands before it in the same answer and was judged already;
    it tells what "it" is, and how many."""
    before = before.replace("*", "")[-BEFORE:]
    plain, at = before + answer.replace("*", ""), len(before)
    spans, true = to_ask(facts, question, plain, at)
    if (made_up := await _by_own(facts, question, plain, spans)) is not None:
        return list(dict.fromkeys(plain[s:e].strip(" .") for (s, e), bad in zip(spans, made_up) if bad))
    told, amounts, counts = _told(facts, question, plain)
    have = {_MIDNIGHT} | {v for m in told for v in _values(m)}

    def known(m: re.Match) -> bool:
        values, price = _values(m), bool(m["money"]) or (m["unit"] or "").lower().startswith(("r", "र", "/"))
        return any(_same(v, have, price) for v in values) or (not price and not m["unit"] and bool(values & _HELPLINES)) \
            or price and any(_reckoned(v, amounts, counts) for v in values)
    new = [m for m in _NUMBER.finditer(plain) if m.start() >= at and _counts(m) and not known(m)
           and not _ABOUT.search(plain[max(0, m.start() - 40):m.start()])]
    if not new and not any(m.span() not in true for rx in (_NOT_THAT, _OPEN_OR_NOT) for m in rx.finditer(plain, at)):
        return []                                       # nothing in it that would count: the checker need not read it
    found = [d for d in await doubts(facts, question, plain) if d.end > at and not any(s <= d.start and d.end <= e for s, e in true)]
    if not found:
        return []
    out = [m.group().strip(" .") for m in new if any(d.start < m.end() and d.end > m.start() for d in found)]
    for d in found:
        near = plain[max(at, d.start - 4):d.end + 12]
        if not re.search(r"\d", d.words) and (_OPEN_OR_NOT.search(d.words) or d.words.lower() == "not" and _NOT_THAT.search(near)):
            out.append(_NOT_THAT.search(near).group() if d.words.lower() == "not" else d.words)
    return list(dict.fromkeys(out))
