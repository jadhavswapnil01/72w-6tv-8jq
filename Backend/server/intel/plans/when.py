"""Which day, and which part of it, somebody means: "tomorrow", "kal shaam", "the weekend", "from 10 to 4", "3 days". By rules, so
that a plan is never for a day nobody asked for. What a message says besides that are their [wishes], and how full the day may be."""
from __future__ import annotations

import re
from dataclasses import dataclass
from datetime import date, datetime, timedelta
from typing import Optional

from ..small.grounded import DAYS, NOT_A_PLACE
from . import hours

MOST_DAYS = 5
TOO_LATE = 15 * 60                                      # from three in the afternoon "my day" is tomorrow


@dataclass(frozen=True)
class When:
    days: tuple[date, ...]
    start: Optional[int] = None                         # minutes of the day, only when they said so
    end: Optional[int] = None
    said: bool = False                                  # they named the day


# Beginnings in Indian scripts, where endings are glued on; whole words elsewhere.
def _words(*lists: str) -> str:
    words = {w.replace("_", " ") for text in lists for w in text.split()}
    whole = [w for w in words if w.isascii() or "\u0600" <= w[0] <= "\u06ff"]
    rest = sorted(words - set(whole), key=len, reverse=True)
    return "(?:" + "|".join([rf"\b(?:{'|'.join(sorted(whole, key=len, reverse=True))})\b", *rest]) + ")"


_TODAY = _words("today tonight aaj आज આજ ਅੱਜ আজ ଆଜି இன்று இன்னைக்கு இன்றைக்கு ఈరోజు ఈ_రోజు నేడు ఇవాళ ಇಂದು ಇವತ್ತು ഇന്ന് آج this_(?:morning|afternoon|evening)")
_TOMORROW = _words("tomorrow tomorow tommorow tommorrow tmrw tmr kal कल उद्या આવતીકાલ કાલે ਕੱਲ੍ਹ ਕੱਲ ਭਲਕੇ আগামীকাল কাল ଆସନ୍ତାକାଲି କାଲି நாளை రేపు ನಾಳೆ നാളെ کل")
_AFTER = _words("(?:the_)?day_after(?:_tomorrow)? parson? परसों परसो परवा પરમ_દિવસ પરમદિવસ ਪਰਸੋਂ পরশু ପଅରଦିନ நாளை_மறுநாள் நாளன்னைக்கு ఎల్లుండి ನಾಡಿದ್ದು "
                "മറ്റന്നാൾ پرسوں")
_WEEKEND = _words("(?:this_|the_)?week[_-]?end next_week[_-]?end वीकेंड सप्ताहांत வார_இறுதி వారాంత ವಾರಾಂತ്യ വാരാന്ത്യ")
_PARTS = {
    "morning": (8 * 60, 12 * 60 + 30, "morning subah सुबह सकाळ સવાર ਸਵੇਰ সকাল ସକାଳ காலை ఉదయం పొద్దున ಬೆಳಗ್ಗೆ ಬೆಳಿಗ್ಗೆ രാവിലെ صبح"),
    "afternoon": (12 * 60 + 30, 18 * 60, "afternoon dopahar dopaher दोपहर दुपार બપોર ਦੁਪਹਿਰ দুপুর ଅପରାହ୍ନ மதியம் பிற்பகல் మధ్యాహ్నం ಮಧ್ಯಾಹ್ನ ഉച്ച دوپہر"),
    "evening": (17 * 60, 22 * 60, "evening shaam sham शाम संध्याकाळ સાંજ ਸ਼ਾਮ সন্ধ্যা বিকেল ସନ୍ଧ୍ୟା மாலை சாயங்காலம் సాయంత్రం ಸಂಜೆ വൈകുന്നേരം വൈകിട്ട് شام"),
    "night": (18 * 60, 22 * 60 + 30, "night tonight raat रात રાત ਰਾਤ রাত ରାତି இரவு రాత్రి ರಾತ್ರಿ രാത്രി رات"),
}
_PART = {k: re.compile(_words(w), re.I) for k, (_, _, w) in _PARTS.items()}
_GREETING = re.compile(r"\bgood (?:morning|afternoon|evening|night)\b", re.I)
_HALF = re.compile(r"\bhalf(?: a|[- ])? ?day\b|\baa?dha din\b|आधा दिन|आधे दिन|अर्धा दिवस|அரை நாள்", re.I)
_HOURS = re.compile(r"\b(\d{1,2}(?:\.5)?)\s*(?:hours?|hrs?|ghant[ae]|घंटे|घंटा|तास)", re.I)
_COUNT = re.compile(r"\b(\d{1,2}|two|three|four|five|do|teen|char|दो|तीन|चार|पाँच|दोन)[ -]*(?:full |whole )?(?:days?|din|दिन|दिवस|நாள்|రోజు)", re.I)
_COUNTS = {"two": 2, "do": 2, "दो": 2, "दोन": 2, "three": 3, "teen": 3, "तीन": 3, "four": 4, "char": 4, "चार": 4, "five": 5, "पाँच": 5}
_SPOKEN = ("som", "mangal", "budh", "guru|brihaspati", "shukra", "shani", "ravi|it")              # Hindi and Marathi in Latin letters: "ravivarcha"
_WEEKDAYS = [re.compile("(?:" + _words(" ".join(v.split()[i] for v in DAYS.values() if len(v.split()) == 7),
                                       ("mon mondays", "tue tues tuesdays", "wed wednesdays", "thu thur thurs thursdays", "fri fridays",
                                        "sat saturdays", "sun sundays")[i]) +
                        rf"|\b(?:{_SPOKEN[i]})[wv]aa?r(?:i|la|cha|chi|che)?\b){NOT_A_PLACE}", re.I) for i in range(7)]
_NEXT = re.compile(r"\b(?:next|coming|agle|agla)\b|अगले|अगला|पुढच्या", re.I)

_MONTHS = ("jan|january|जनवरी|जानेवारी feb|february|फरवरी|फ़रवरी|फेब्रुवारी mar|march|मार्च apr|april|अप्रैल|एप्रिल may|मई "
           "jun|june|जून jul|july|जुलाई|जुलै aug|august|अगस्त|ऑगस्ट sep|sept|september|सितंबर|सप्टेंबर oct|october|अक्टूबर|ऑक्टोबर "
           "nov|november|नवंबर|नोव्हेंबर dec|december|दिसंबर|डिसेंबर").split()
_MONTH_NO = {w: i for i, group in enumerate(_MONTHS, 1) for w in group.split("|")}
_MONTH = "(" + "|".join(sorted(_MONTH_NO, key=len, reverse=True)) + r")(?![a-z])"
_DATE = re.compile(rf"\b(\d{{1,2}})(?:st|nd|rd|th)?(?:\s+of)?\s*{_MONTH}(?:,?\s*(20\d\d))?|{_MONTH}\s*(\d{{1,2}})(?:st|nd|rd|th)?\b(?:,?\s*(20\d\d))?|"
                   r"\b(20\d\d)-(\d\d)-(\d\d)\b|\b(\d{1,2})[/.](\d{1,2})(?:[/.](20\d\d|\d\d))?\b(?!\s*(?:am|pm|km|hours?|hrs?))|"
                   r"\b(?:on )?the (\d{1,2})(?:st|nd|rd|th)\b", re.I)

_DATES = re.compile(rf"\b(\d{{1,2}})(?:st|nd|rd|th)?\s*(?:-|–|to|and|&|se)\s*(\d{{1,2}}(?:st|nd|rd|th)?(?:\s+of)?\s*{_MONTH})|"
                    rf"{_MONTH}\s*(\d{{1,2}})\s*(?:-|–|to|and|&|se)\s*(\d{{1,2}})\b", re.I)
_FEASTS = {r"christmas(?!\s*eve)|x-?mas(?!\s*eve)": (12, 25), r"(?:christmas|x-?mas) eve": (12, 24), r"new year'?s? eve": (12, 31),
           r"new year(?:'?s)?(?: day)?(?!'?s? eve)": (1, 1), "republic day": (1, 26), "independence day": (8, 15), "gandhi jayanti": (10, 2)}
_FEAST = re.compile(rf"\b(?:{'|'.join(f'({k})' for k in _FEASTS)})\b(?: day)?", re.I)

_CLOCK = r"(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|baje|बजे|वाजता)?"
_FROM = re.compile(rf"\b(?:after|from|starting(?: at| from)?|start(?: at)?|since)\s+{_CLOCK}\b|\b{_CLOCK}\s+(?:ke baad|onwards)\b|(\d{{1,2}})()\s*(बजे) के बाद", re.I)
_BETWEEN = re.compile(rf"\bbetween\s+{_CLOCK}\s+(?:and|to|-)\s+{_CLOCK}\b", re.I)
_TILL = re.compile(rf"\b(?:till|until|by|before|end(?:ing)?(?: at| by)?|be back (?:at|by))\s+{_CLOCK}\b|\b{_CLOCK}\s+(?:tak|se pehle)\b|(\d{{1,2}})()\s*(बजे) (?:तक|से पहले)", re.I)
# What takes them away at an hour, and how long before it the day must be over.
_LEAVES = {"flight": 150, "train": 60, "bus": 45, "check ?out": 30, "leave|leaving|depart(?:ing|s)?": 0}
_AWAY = [(re.compile(rf"\b(?:{w})\b(?:\s+(?:is|leaves|departs|home|back|goes))*\s+(?:at|by)\s+{_CLOCK}\b", re.I), n) for w, n in _LEAVES.items()]


def _minute(h: str, m: Optional[str], half: Optional[str], *, late: bool) -> Optional[int]:
    """[late]: a bare "5" is the afternoon ("till 5"), else also ("after 5"), but "from 9" is the morning."""
    hour, half = int(h), (half or "").lower()
    if hour > 24 or (m and int(m) > 59):
        return None
    if half in ("am", "pm"):
        hour = hour % 12 + (12 if half == "pm" else 0)
    elif not m and hour <= (8 if late else 6):
        hour += 12
    return hour * 60 + int(m or 0)


def _said_at(rx: re.Pattern, text: str, late: bool) -> Optional[int]:
    if not (m := rx.search(text)):
        return None
    g = m.groups()
    h, minute, half = next((g[i:i + 3] for i in range(0, len(g), 3) if g[i]), (None,) * 3)
    return _minute(h, minute, half, late=late) if h else None


_AT = re.compile(rf"\b(?:at|around|by)\s+{_CLOCK}\b|\b{_CLOCK}\s+ko\b", re.I)


def time_of_one(text: str) -> Optional[int]:
    """The hour they give for a place ("the fort at 5 pm"), not the one at which the day begins or their train leaves."""
    for rx in (*(rx for rx, _ in _AWAY), _BETWEEN, _FROM, _TILL):
        text = rx.sub(" ", text or "")
    return _said_at(_AT, text, True)


def _part(text: str) -> tuple[Optional[int], Optional[int]]:
    plain = _GREETING.sub(" ", text)
    parts = [k for k in _PARTS if _PART[k].search(plain)]
    if not parts or (len(parts) > 1 and "morning" in parts):              # "from morning till evening" is a whole day
        return None, None
    return _PARTS[parts[0]][0], _PARTS[parts[-1]][1]


def _window(text: str, today: bool, now: int) -> tuple[Optional[int], Optional[int]]:
    text = re.sub(r"\b(?:12 ?)?(?:noon|midday)\b", "12 pm", text, flags=re.I)
    if spans := hours.times_in(text):
        return spans[0]
    if (m := _BETWEEN.search(text)) and (a := _minute(*m.groups()[:3], late=False)) is not None:
        b = _minute(*m.groups()[3:], late=True)
        return a, b if b is None or b > a else b + 12 * 60
    start, end = _said_at(_FROM, text, False), _said_at(_TILL, text, True)
    for rx, early in _AWAY:
        if (t := _said_at(rx, text, True)) is not None:
            end = t - early
    if start is not None or end is not None:             # "my evening, the train is at 9"; but not "back by 7 in the evening"
        a, b = _part(re.sub(rf"{_CLOCK}\s+(?:in the|this|at)\s+\w+", " ", text))
        return a if start is None and a is not None and a + 90 <= end else start, b if end is None and b is not None and b >= start + 60 else end
    if (m := _HOURS.search(text)) and 1 <= float(m.group(1)) <= 12:
        begin = -(-now // 5) * 5 if today else 9 * 60
        return begin, begin + int(float(m.group(1)) * 60)
    if _HALF.search(text):
        begin = max(9 * 60, -(-now // 5) * 5) if today else 9 * 60
        return begin, begin + 270
    return _part(text)


def _dates(text: str, today: date) -> Optional[list[date]]:
    """The dates they wrote: "26 december", "27-28 december", "christmas"."""
    if m := _DATES.search(text):
        first, last, _, month, a, b = m.groups()
        x = _date(f"{first} {month}" if month else re.sub(r"^\d+(?:st|nd|rd|th)?", first, last), today) if first or month else None
        y = _date(f"{b} {month}" if month else last, today)
        if month:
            x = _date(f"{a} {month}", today)
        if x and y and 0 < (y - x).days < 31:
            return [x + timedelta(days=i) for i in range(min(MOST_DAYS, (y - x).days + 1))]
    if d := _date(text, today):
        return [d]
    if m := _FEAST.search(text):
        month, day_ = next(d for d, g in zip(_FEASTS.values(), m.groups()) if g)
        d = date(today.year, month, day_)
        return [d if d >= today else d.replace(year=today.year + 1)]
    return None


def _date(text: str, today: date) -> Optional[date]:
    for m in _DATE.finditer(text):
        d1, m1, y1, m2, d2, y2, y3, m3, d3, d4, m4, y4, d5 = m.groups()
        try:
            if y3:
                return date(int(y3), int(m3), int(d3))
            if d5:
                d = today.replace(day=int(d5))
                return d if d >= today else (d.replace(day=1) + timedelta(days=32)).replace(day=int(d5))
            day_, month, year = (d1, m1, y1) if d1 else (d2, m2, y2) if d2 else (d4, m4, y4)
            month = _MONTH_NO[month.lower()] if not month.isdigit() else int(month)
            if year:
                return date(int(year) + (2000 if len(year) == 2 else 0), month, int(day_))
            d = date(today.year, month, int(day_))
            return d if d >= today - timedelta(days=2) else d.replace(year=today.year + 1)
        except ValueError:                               # the 31st of a month that has none, "24/7"
            continue
    return None


def when_of(text: str, now: datetime) -> When:
    """The days a message is about. [now]: their wall clock."""
    text, today = " ".join((text or "").split()), now.date()
    minute = now.hour * 60 + now.minute
    coming = today if minute < TOO_LATE else today + timedelta(days=1)
    days: Optional[list[date]] = None
    if dates := _dates(text, today):
        days = dates
    elif re.search(_AFTER, text, re.I):
        days = [today + timedelta(days=2)]
    elif re.search(_TOMORROW, text, re.I):
        days = [today + timedelta(days=1)]
    elif re.search(_WEEKEND, text, re.I):
        sat = today + timedelta(days=5 - today.weekday())           # Sunday: the weekend that is on
        if _NEXT.search(text):
            sat += timedelta(days=7)
        days = [d for d in (sat, sat + timedelta(days=1)) if d >= coming] or [sat + timedelta(days=7), sat + timedelta(days=8)]
    elif re.search(_TODAY, text, re.I):
        days = [today]
    else:
        for i, rx in enumerate(_WEEKDAYS):
            if rx.search(text):
                d = today + timedelta(days=(i - today.weekday()) % 7)
                if d < coming or (_NEXT.search(text) and d <= today + timedelta(days=6 - today.weekday())):
                    d += timedelta(days=7)
                days = (days or []) + [d]
        days = sorted(days)[:MOST_DAYS] if days else None
    said = days is not None
    many = 1
    if m := _COUNT.search(text):
        many = min(MOST_DAYS, _COUNTS.get(m.group(1).lower()) or int(m.group(1) if m.group(1).isdigit() else 1) or 1)
    start, end = _window(text, days == [today] or (days is None and coming == today and many == 1), minute)
    if days is None:
        begins = coming
        if many > 1:
            begins = today + timedelta(days=1)
        elif start is not None and coming == today and end is not None and end <= minute + 60:
            begins = today + timedelta(days=1)           # "in the morning", asked at noon
        elif end is not None and end > minute + 60:
            begins = today                               # "this evening", asked at five
        days = [begins]
    if many > 1 and len(days) == 1:
        days = [days[0] + timedelta(days=i) for i in range(many)]
    return When(tuple(days), start, end, said)


# ------------------------------------------------------------------------------------------------- pace and wishes

_EASY = re.compile(_words("relax(?:ed|ing)? easy slow(?:er|ly)? light(?:er)? chill(?:ed)? calm less fewer not_too_much leisurely aaram_se aaram आराम हलका निवांत "
                          "with_(?:kids|children|my_parents|parents) elderly"), re.I)
_FULL = re.compile(_words("packed full(?!_day|-day) busy(?:er)? more_places everything maximum max as_much_as_possible zyada_se_zyada ज़्यादा_से_ज़्यादा ज्यादा_से_ज्यादा cover_all "
                          "cover_everything"), re.I)


def pace_of(text: str) -> Optional[str]:
    """How full they want the day: easy, full, or None when they do not say."""
    return "easy" if _EASY.search(text or "") else "full" if _FULL.search(text or "") else None


_NOISE = _words(
    # what a request for a plan is made of
    "a an the of on in at to with and or for from by near around about it is be as my me i we us our you your they please pls kindly can could would will "
    "should shall want wants need like love let lets let's give make create build prepare suggest recommend show tell help get have has do does go going "
    "plan plans planned planning planner itinerary schedule timetable program day days whole entire full trip tour tours outing sightseeing visit visiting see "
    "seeing explore exploring travel something some any few good nice best great perfect top famous popular place places thing things spot spots what where "
    "which how here there city town out new another again also only just first last then so if than that this these those hours hour time one may might "
    "between until till start starting end ending back rupees rs budget",
    # Hindi and Marathi in Latin letters and in their own
    "ka ki ke ko mein me se hai hain ho karo kar karna karni kare karu kariye bana banao banado banaye banaiye banana de do dijiye dikhao batao chahiye "
    "mujhe hume humein hamein mera meri mere hamara liye kya kaise ghumna ghumne ghoomna ghoomne jana jaana jaye jaaye jaayen jaye kahan kahaan kidhar jagah jagahen accha achha acchi aur ek",
    "का की के को में से है हैं हो करो कर करना करनी करें करूँ करू बना बनाओ बनाना बनाइए बनवा दो दे दीजिए दिखाओ बताओ चाहिए मुझे हमें मेरा मेरी मेरे हमारा लिए "
    "कहाँ कहां कुठे बघू जाऊ क्या कैसे घूमने घूमना जाना जगह जगहें अच्छा अच्छी और एक प्लान योजना दिन काय कसे करा द्या साठी माझा माझी आम्हाला मला आणि दिवस दिवसाचा")
_TIME_WORDS = [re.compile(p, re.I) for p in (
    _DATES.pattern, _DATE.pattern, _FEAST.pattern, _BETWEEN.pattern, *(rx.pattern for rx, _ in _AWAY), _FROM.pattern, _TILL.pattern, _HALF.pattern,
    _HOURS.pattern, _COUNT.pattern, _AFTER, _TOMORROW, _WEEKEND, _TODAY, *(rx.pattern for rx in _PART.values()), *(rx.pattern for rx in _WEEKDAYS),
    _NEXT.pattern, _EASY.pattern, _FULL.pattern, r"\b(?:noon|midday|midnight)\b", r"\b(?:rest|remainder|remaining \w+) of\b")]
_DROP = re.compile(_NOISE + r"(?!\w)", re.I)


def wishes(text: str, *names: str) -> str:
    """What is left of a request for a plan: "temples street food". [names]: what is known already, such as the town."""
    t = " ".join((text or "").split())
    for n in sorted((n for n in names if n), key=len, reverse=True):
        t = re.sub(rf"\b{re.escape(n)}\b", " ", t, flags=re.I)
    t = hours.without_times(t)
    for rx in _TIME_WORDS:
        t = rx.sub(" ", t)
    left = [w for w in re.findall(r"[^\W\d_][^\s,.;:!?।()\"]*", _DROP.sub(" ", t.lower())) if len(w) > 2]
    return " ".join(left)
