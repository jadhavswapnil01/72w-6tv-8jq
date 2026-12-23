"""When a place is open on a day, from the map's notation ("Tu-Su 09:00-17:00; Mo off") and from what people write ("9 am to
5:30 pm, closed on Mondays"). Times are minutes of that day; a bar that closes at two at night has its end behind 24:00."""
from __future__ import annotations

import math
import re
from datetime import date
from typing import Iterable, NamedTuple, Optional

Span = tuple[int, int]
ALL_DAY: Span = (0, 24 * 60)
LIGHT: Span = (6 * 60 + 15, 18 * 60 + 30)                 # sunrise and sunset when nobody says better
WEEK = set(range(7))

_MONTHS = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]


def light_of(lat: float, lng: float, day: date, zone: float = 5.5) -> Span:
    """Sunrise and sunset there, as minutes of the day in Indian time: worked out, right to some minutes, no service asked."""
    g = 2 * math.pi / 365 * (day.timetuple().tm_yday - 0.5)
    equation = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g) - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g))
    tilt = (0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g) - 0.006758 * math.cos(2 * g) + 0.000907 * math.sin(2 * g)
            - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g))
    x = math.cos(math.radians(90.833)) / (math.cos(math.radians(lat)) * math.cos(tilt)) - math.tan(math.radians(lat)) * math.tan(tilt)
    half, noon = math.degrees(math.acos(max(-1.0, min(1.0, x)))), 720 - 4 * lng - equation + zone * 60
    return round(noon - 4 * half), round(noon + 4 * half)


def join(spans: Iterable[Span]) -> list[Span]:
    """In order, those that touch as one."""
    out: list[Span] = []
    for a, b in sorted(spans):
        if out and a <= out[-1][1]:
            out[-1] = (out[-1][0], max(out[-1][1], b))
        else:
            out.append((a, b))
    return out


def open_on(day: date, *, osm: str = "", texts: Iterable[str] = (), light: Span = LIGHT) -> Optional[list[Span]]:
    """When it is open on [day]: [] closed all day, None when nobody says. [texts]: what the guide says, the best first; it is
    read before the map's [osm], but closed in either is closed. [light]: sunrise and sunset."""
    said = [s for t in texts if t and (s := _read(t, day, light))]
    by_map = _osm(osm, day, light) if osm else None
    if by_map == [] or any(s.closed for s in said):
        return []
    if spans := next((s.spans for s in said if s.spans), None) or by_map:
        return spans
    return [] if any(s.other_days for s in said) else None


# --------------------------------------------------------------------------------------------- the map's notation

_OSM_DAYS = {d: i for i, d in enumerate(("Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"))}
_OSM_DAY = r"(?:Mo|Tu|We|Th|Fr|Sa|Su)"
_OSM_DAYLIST = re.compile(rf"^({_OSM_DAY}(?:\s*[-,]\s*{_OSM_DAY})*)(?=[\s:]|$)")
_OSM_MONTH = r"(?:Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec)"
_OSM_MONTHS = re.compile(rf"^({_OSM_MONTH})(?:\s*-\s*({_OSM_MONTH}))?\s*:?\s+")
_OSM_END = r"(\d{1,2}:\d{2}|sunrise|sunset|dawn|dusk)"
_OSM_SPAN = re.compile(rf"{_OSM_END}\s*-\s*{_OSM_END}")


def _months(first: str, last: Optional[str]) -> set[int]:
    a, b = _MONTHS.index(first[:3].lower()), _MONTHS.index((last or first)[:3].lower())
    return {(a + i) % 12 + 1 for i in range((b - a) % 12 + 1)}


def _osm(value: str, day: date, light: Span) -> Optional[list[Span]]:
    if value.strip() == "24/7":
        return [ALL_DAY]
    found: Optional[list[Span]] = None
    named: set[int] = set()                               # days some rule speaks of
    for rule in (r.strip() for r in value.split("||")[0].split(";")):
        if m := _OSM_MONTHS.match(rule):
            if day.month not in _months(m.group(1), m.group(2)):
                continue
            rule = rule[m.end():]
        days = WEEK
        if m := _OSM_DAYLIST.match(rule):
            days = set()
            for part in re.split(r"\s*,\s*", m.group(1)):
                a, _, b = (x.strip() for x in part.partition("-"))
                days |= {(_OSM_DAYS[a] + i) % 7 for i in range((_OSM_DAYS[b or a] - _OSM_DAYS[a]) % 7 + 1)}
            rule = rule[m.end():]
        elif not re.match(rf"{_OSM_END}|off\b|closed\b", rule):
            continue                                      # holidays, "the first Monday", words: nothing to go by
        spans = [_span(_osm_time(a, light), _osm_time(b, light)) for a, b in _OSM_SPAN.findall(rule)]
        off = bool(re.search(r"\b(?:off|closed)\b", rule))
        if not spans and not off:
            continue
        named |= days
        if day.weekday() in days:
            found = [] if off else join(spans)            # a later rule replaces an earlier one
    return [] if found is None and named else found


def _osm_time(t: str, light: Span) -> int:
    if t in ("sunrise", "dawn"):
        return light[0]
    if t in ("sunset", "dusk"):
        return light[1]
    h, m = t.split(":")
    return int(h) * 60 + int(m)


def _span(a: int, b: int) -> Span:
    return (a, b if b > a else b + 24 * 60)


# --------------------------------------------------------------------------------------------- as people write them

class _Said(NamedTuple):
    spans: list[Span]
    closed: bool = False                                  # it says so
    other_days: bool = False                              # it speaks of other days only: "Tuesday to Sunday 10 to 5"


_DAY = (r"(?:mon(?:day)?|tue(?:s(?:day)?)?|wed(?:nesday)?|thu(?:rs?(?:day)?)?|fri(?:day)?|sat(?:urday)?|sun(?:day)?)s?")
_DAY_NO = {d: i for i, d in enumerate(("mon", "tue", "wed", "thu", "fri", "sat", "sun"))}
_TO = r"\s*(?:-|–|—|to|till|until|through)\s*"
_ONE = rf"{_DAY}(?:{_TO}{_DAY})?"
_DAYS = re.compile(rf"\b(?:{_ONE}(?:\s*(?:,|&|/|and)\s*(?:and\s+)?{_ONE})*|week ?days?|week ?ends?|daily|every ?day|all (?:the )?days|"
                   r"all (?:the )?week|7 days(?: a week)?|other days)\b", re.I)
_CLOSED = r"(?:closed|shut|holiday|off|except|excluding|barring)"
_CLOSED_DAYS = re.compile(rf"\b{_CLOSED}\b(?:\s*(?:on|every|for|day|:|the))*\s*({_DAYS.pattern})|"
                          rf"({_DAYS.pattern})\s*[:(–—-]?\s*(?:is\s+|are\s+|as\s+(?:a\s+)?)?(?:closed|shut|holiday|off)\b", re.I)
_CLOCK = r"(?:(\d{1,2})(?:[:.](\d{2}))?\s*(am|pm|noon|midnight)?|(noon|midday|midnight|sunrise|sunset|dawn|dusk))"
_RANGE = re.compile(rf"(?<![\d.:₹])\b{_CLOCK}(?:\s*(?:hrs?|hours))?{_TO}{_CLOCK}\b(?![:.]\d|\s*(?:min|hours?\b|hrs?\b(?!\s*[,;.)]|$)|km|days?|years?|rupees|rs))",
                    re.I)
_ALWAYS = re.compile(r"\b(?:24 ?(?:x|/|\*) ?7|24[ -]hours?|round the clock|always open|at all (?:hours|times)|open all day|day and night)\b", re.I)
# Hours of something that goes on there, not of the place.
_SHOW = re.compile(r"[^,;.()]*\b(?:shows?|aart[iy]s?|arat[iy]|po?oja|puja|mass|prayers?|namaz|ceremony|last (?:entry|admission|ticket)s?|"
                   r"boating|safari|tickets? counter)\b[^,;.()]*", re.I)
_BREAK = re.compile(rf"\b(?:closed|shut|break|lunch)\b[^,;.\d]{{0,20}}{_RANGE.pattern}", re.I)
_OPEN = re.compile(r"\b(?:open|from|hours|timings?)\b\s*:?\s*$", re.I)
_ARMY = re.compile(r"\b([01]\d|2[0-4])([0-5]\d)(?=\s*(?:hrs?\b|hours\b|-|–|to\b))", re.I)
_SEASONS = {"winter": {10, 11, 12, 1, 2, 3}, "summer": {4, 5, 6, 7, 8, 9}, "monsoon": {6, 7, 8, 9}}
_SEASON = re.compile(r"\b(?:winters?|summers?|monsoons?)\b", re.I)
_MONTH = r"(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]*"
_FROM_TO_MONTH = re.compile(rf"\b({_MONTH}){_TO}({_MONTH})\b", re.I)
_TIME_OF_YEAR = re.compile(rf"{_SEASON.pattern}(?:\s*\([^)]*\))?|\(?\b{_MONTH}{_TO}{_MONTH}\b\)?", re.I)


def _weekdays(words: str) -> set[int]:
    w = re.sub(r"\s+", " ", words.lower())
    if re.match(r"week ?day", w):
        return {0, 1, 2, 3, 4}
    if re.match(r"week ?end", w):
        return {5, 6}
    out: set[int] = set()
    for m in re.finditer(rf"({_DAY})(?:{_TO}({_DAY}))?", w):
        a = _DAY_NO[m.group(1)[:3]]
        b = _DAY_NO[m.group(2)[:3]] if m.group(2) else a
        out |= {(a + i) % 7 for i in range((b - a) % 7 + 1)}
    return out or WEEK                                    # daily, every day


def _minute(h: str, m: Optional[str], half: Optional[str]) -> int:
    hour = int(h) % 12 if half else int(h)
    return (hour + (12 if half in ("pm", "noon") else 0)) * 60 + int(m or 0)


def _clock(word: str, light: Span) -> int:
    return {"noon": 720, "midday": 720, "midnight": 1440, "sunrise": light[0], "dawn": light[0]}.get(word, light[1])


def _range(m: re.Match, light: Span, bare: bool) -> Optional[Span]:
    """One "9 am to 5:30 pm". [bare]: numbers alone count too, as they stand right after a weekday ("Mon-Fri 9-5")."""
    h1, m1, x1, w1, h2, m2, x2, w2 = (g.lower() if g else None for g in m.groups())
    if not (bare or x1 or x2 or w1 or w2 or (m1 and m2)):
        return None
    if any(h and int(h) > 24 or n and int(n) > 59 for h, n in ((h1, m1), (h2, m2))):
        return None
    if w1 or w2:                                          # sunrise, noon: the other end needs its half, or is clear without it
        a = _clock(w1, light) if w1 else _minute(h1, m1, x1 or ("am" if int(h1) < 12 else None))
        b = _clock(w2, light) if w2 else _minute(h2, m2, x2 or ("pm" if int(h2) < 12 else None))
        return _span(a, b)
    if x2 and not x1:                                     # "9 to 5 pm" begins in the morning, "4 to 8 pm" does not
        b = _minute(h2, m2, x2)
        a = next((t for t in (_minute(h1, m1, x2), _minute(h1, m1, "am" if x2 == "pm" else "pm")) if t < b), None) \
            if int(h1) <= 12 else _minute(h1, m1, None)
        return None if a is None else _span(a, b)
    a = _minute(h1, m1, x1)
    b = _minute(h2, m2, x2)
    if not x2 and b <= a and int(h2) <= 12:               # "10 am to 5", "9-5"
        b += 12 * 60
    return _span(a, b)


def times_in(text: str) -> list[Span]:
    """The "from 10 am to 4 pm" of a message, in order."""
    return [s for m in _RANGE.finditer(_plain(text)) if (s := _range(m, LIGHT, bool(_OPEN.search(text[:m.start()])))) and s[1] - s[0] >= 30]


def without_times(text: str) -> str:
    return _RANGE.sub(lambda m: " " if _range(m, LIGHT, False) else m.group(), _plain(text))


def _plain(text: str) -> str:
    t = re.sub(r"\b([ap])\.\s?m\b\.?", r"\1m", text, flags=re.I)
    return re.sub(r"\b12 ?(noon|midnight)\b", r"\1", t, flags=re.I)


def _apart(t: str) -> str:
    """Each season its own sentence: "summer 8 to 6, winter 9 to 5", or with the hours before the season."""
    marks = list(_TIME_OF_YEAR.finditer(t))
    if len(marks) < 2:
        return t
    hours_first = (m := _RANGE.search(t)) is not None and m.start() < marks[0].start()
    for m in reversed(marks):
        at = m.end() if hours_first else m.start()
        t = f"{t[:at]}; {t[at:]}"
    return t


def _without(spans: list[Span], breaks: list[Span]) -> list[Span]:
    for x, y in breaks:
        spans = [s for a, b in spans for s in ((a, min(b, x)), (max(a, y), b)) if s[0] < s[1]]
    return spans


def _read(text: str, day: date, light: Span) -> Optional[_Said]:
    t = _plain(text)
    if re.search(r"\b\d{4}\s*(?:hrs?|hours)\b", t, re.I):
        t = _ARMY.sub(r"\1:\2", t)
    t = _apart(t)
    closed: set[int] = set()
    named: set[int] = set()
    every: list[Span] = []
    by_day: dict[int, list[Span]] = {}
    breaks: list[Span] = []
    for part in re.split(r"[;\n|]|\.\s+|\.$", t):
        months = set().union(*(_months(m.group(1), m.group(2)) for m in _FROM_TO_MONTH.finditer(part)))
        if not months and (s := _SEASON.search(part)):
            months = _SEASONS[s.group().lower().rstrip("s")]
        if months and day.month not in months:
            continue
        part = _SHOW.sub(" ", _FROM_TO_MONTH.sub(" ", part))
        for m in _CLOSED_DAYS.finditer(part):
            closed |= _weekdays(m.group(1) or m.group(2))
        part = _CLOSED_DAYS.sub(" ", part)
        breaks += [s for m in _BREAK.finditer(part) if (s := _range(m, light, True))]
        part = _BREAK.sub(" ", part)
        if _ALWAYS.search(part):
            every.append(ALL_DAY)
            continue
        # Days and hours in the order they stand: "Mon-Fri 9-5, Sat 9-1" or "10 to 5 (Tuesday to Sunday)".
        marks = [(m.start(), m.end(), _weekdays(m.group())) for m in _DAYS.finditer(part)]
        named |= set().union(*(d for _, _, d in marks if d != WEEK))
        times = [(m.start(), span) for m in _RANGE.finditer(part)
                 if (span := _range(m, light, any(0 <= m.start() - e <= 3 for _, e, _ in marks) or bool(_OPEN.search(part[:m.start()]))))
                 and span[1] - span[0] >= 30]
        days_first = bool(marks) and bool(times) and marks[0][0] < times[0][0]
        for at, span in times:
            on = next((d for s, _, d in reversed(marks) if s < at), None) if days_first else \
                next((d for s, _, d in marks if s > at), None)
            if on is None or on == WEEK:
                every.append(span)
            else:
                for d in on:
                    by_day.setdefault(d, []).append(span)
    wd = day.weekday()
    if wd in closed:
        return _Said([], closed=True)
    if wd in by_day or every:
        return _Said(_without(join(by_day.get(wd) or every), breaks))
    return _Said([], other_days=True) if by_day and wd not in named else None
