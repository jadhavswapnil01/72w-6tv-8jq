"""Three ways to tell a trip with the photos there are, for somebody who can wait for the best (POST /v2/flex/plan): which look, which
photos in which order, the name and one line on it.

The phone looked at every photo itself and sends words about them only: the model never sees a picture, and nothing of it is kept here.
What it answers is checked; whatever does not hold is left out, and the phone fills it as it would have done alone."""
from __future__ import annotations

import logging
import re
from typing import Annotated, Any, Literal, Optional

from pydantic import BaseModel, BeforeValidator, Field

from ..llm.run import LLMError, asks_for, run_json, whole
from . import wish

logger = logging.getLogger(__name__)

TITLE, WORDS = 40, 60


class Stop(BaseModel):
    item: str = Field(max_length=64)
    name: str = Field(max_length=160)
    town: Optional[str] = Field(None, max_length=80)


class Photo(BaseModel):
    """[good]: 0 to 100 as the phone measured it. [shows]: what its models saw, the surest first."""
    n: int = Field(ge=0, le=5000)
    item: Optional[str] = Field(None, max_length=64)
    at: str = Field("", max_length=20, description="Fri 16:40")
    shows: list[Annotated[str, Field(max_length=30)]] = Field(default_factory=list, max_length=6)
    people: int = Field(0, ge=0, le=200)
    smile: bool = False
    golden: bool = False
    upright: bool = False
    film: bool = False
    good: int = Field(50, ge=0, le=100)


class Canvas(BaseModel):
    """A template the phone can fill. [photos]: how many places for photos it has."""
    id: str = Field(max_length=20)
    photos: int = Field(ge=0, le=40)


class Ask(BaseModel):
    kind: Literal["story", "post", "film"]
    label: str = Field(max_length=80)
    when: str = Field("", max_length=60)
    seconds: Optional[int] = Field(None, ge=3, le=60)
    style: Optional[str] = Field(None, max_length=20)
    mood: Optional[str] = Field(None, max_length=20)
    people: Optional[str] = Field(None, max_length=20)
    focus: Optional[str] = Field(None, max_length=20)
    title: Optional[str] = Field(None, max_length=60)
    words: Optional[str] = Field(None, max_length=80)
    language: str = Field("en", max_length=10)
    stops: list[Stop] = Field(max_length=60)
    photos: list[Photo] = Field(min_length=1, max_length=160)
    canvases: list[Canvas] = Field(min_length=1, max_length=20)


class Version(BaseModel):
    model_config = asks_for("look", "photos", "title", "line", "idea")
    look: str
    photos: list[int] = Field(default_factory=list, description="numbers of the photos in the order they are shown")
    title: str = ""
    line: str = ""
    idea: str = Field("", description="at most ten words: what this one tells")


class Versions(BaseModel):
    versions: Annotated[list[Version], BeforeValidator(lambda v: whole(Version, v))]


_SYSTEM = """You put together pictures and short films of somebody's trip out of their own photos. You do not see the photos: you get what was measured on each.
Make three versions that differ in what they tell, not only in their look: one the whole way, one a single morning, meal or view, one the people or the small things.
The first is the one you would send yourself; when they named a look it has that look, and the other two have others.
- Each version has another look out of the list, and as many photos as it has places (fewer only when there are not enough good ones).
- A story has an opening that shows where they are, a middle with people, food or small things, and an end: the last light, a rest, everybody together. In a film the
  order of the photos is the order on the screen; mostly it follows the days, but the strongest photo may open.
- Different places and moments. Never two photos of one place within a minute. Good photos (above 60) before poor ones, golden light and smiles before others.
- title: at most {title} characters, in sentence case. Of the first version the name of the trip or place; of the others two to four words for what is on their photos.
  line: one short line as they would write it to a friend, at most {words} characters, in {language}: something to see on these photos, with its place or hour.
  Not a summary, and none of the words journey, moments, memories, highlights, experience, adventure, vibes, collection: they fit every trip.
  Only from what stands here: no names, numbers, feelings, weather or events that are not given. No hashtags, no emojis, no quotation marks. Leave line empty when nothing honest fits.
  idea: at most ten words, for them to choose by: what this version shows and how it ends.
- What they asked for goes before all of this, in all three versions: "mostly food" means that most photos of each one show food or drink."""


def _photo(p: Photo, names: dict[str, str]) -> str:
    bits = [p.at, names.get(p.item or "", "on the way"), ", ".join(p.shows), f"{p.people} people" + (" smiling" if p.smile else "") if p.people else "",
            "golden light" if p.golden else "", "video" if p.film else "", f"good {p.good}"]
    return f"{p.n}: " + "; ".join(b for b in bits if b)


def _asked(a: Ask) -> str:
    names = {s.item: s.name for s in a.stops}
    want = [f"a {a.kind}", f"{a.seconds} seconds long" if a.seconds else "", f"look: {a.style}" if a.style else "", f"mood: {a.mood}" if a.mood else "",
            {"none": "without any people on it", "us": "with themselves on it"}.get(a.people or "", ""), f"mostly {a.focus}" if a.focus else "",
            f"called \"{a.title}\"" if a.title else "", f"the line \"{a.words}\"" if a.words else ""]
    looks = "\n".join(f"{c.id}: {wish.STYLES[c.id]}; {c.photos} photos" for c in a.canvases if c.id in wish.STYLES)
    stops = "\n".join(f"{s.name}" + (f", {s.town}" if s.town else "") for s in a.stops)
    return (f"They want {', '.join(w for w in want if w)}.\nIt is about: {a.label}" + (f", {a.when}" if a.when else "") +
            f"\n\nPlaces in the order they were there:\n{stops or '-'}\n\nLooks:\n{looks}\n\nPhotos:\n" + "\n".join(_photo(p, names) for p in a.photos))


_NOT_PLAIN = re.compile(r"[\"“”*_<>]|[\U0001F000-\U0001FAFF\u2600-\u27BF\uFE0F]")


_HOLLOW = re.compile(r"\b(?:journey|moments?|memor(?:y|ies)|highlights?|experiences?|adventures?|vibes?|collection|capturing|captured|visual|unforgettable|breathtaking|wanderlust)\b", re.I)
_COUNT = {w: i for i, w in enumerate("two three four five six seven eight nine ten eleven twelve".split(), 2)}
# Capitals a title may carry without being a name.
_ORDINARY = set("""a after all along among an and around at before between big blue boat boats breakfast by cliff cliffs clouds coffee colours dawn day days dinner down dusk early evening
evenings falls first flower flowers fog food for friends from garden gardens gold golden good green hill hills hour hours in into it lake lakes last late light lights little long
lunch meal meals mist misty more morning mornings mountain mountains night nights of old on one our out over park peak peaks people quiet rain red river road roads sea sky small smiles
sun sunrise sunset sunsets sweet table tea temple the through to together top town train trains trees trip under up us view views walk walks water waterfall way we weekend white with
yellow""".split())


def plain(text: str, most: int, facts: str, hours: frozenset[int] = frozenset()) -> str:
    """The text, or nothing when it says what is not known, a number or a name that stands nowhere in what the phone sent, or what fits
    every trip. [hours]: what may be said in words as well, "up at six"."""
    text = " ".join(_NOT_PLAIN.sub("", text or "").split()).strip(" -–:;,")
    if not text or len(text) > most or re.search(r"[#@]|https?:", text):
        return ""
    known = facts.lower()
    if _HOLLOW.search(text) or any(d not in known for d in re.findall(r"\d+", text)):
        return ""
    if any(n not in hours and str(n) not in re.findall(r"\d+", known) for w, n in _COUNT.items() if re.search(rf"\b{w}\b", text, re.I)):
        return ""
    out: list[str] = []
    for w in text.split():                      # a capital in the middle of a sentence is a name, unless an ordinary word is only written like one
        bare = re.sub(r"\W", "", w).lower()
        if out and re.match(r"[A-Z][a-z]{2}", w):
            before = re.sub(r"\W", "", out[-1])
            named = before[:1].isupper() and before.lower() not in _ORDINARY and before.lower() in known
            if bare in _ORDINARY and not (bare in known and named):
                w = w[0].lower() + w[1:]
            elif bare not in known and bare.removesuffix("s") not in known:
                return ""
        out.append(w)
    return " ".join(out)


def checked(got: list[Version], a: Ask) -> list[dict[str, Any]]:
    room = {c.id: c.photos for c in a.canvases if c.id in wish.STYLES}
    photos, out = {p.n: p for p in a.photos}, []
    facts = " ".join([a.label, a.when, a.title or "", a.words or "", *(f"{s.name} {s.town or ''}" for s in a.stops)])
    # The hours a photo was taken in, as people say them: 06:12 is six, 06:50 almost seven.
    clock = [(int(m[1]) + (int(m[2]) >= 40), m[0]) for p in a.photos if (m := re.search(r"\b(\d{1,2}):(\d\d)\b", p.at))]
    hours, facts = frozenset((h - 1) % 12 + 1 for h, _ in clock) | {len(a.stops)}, facts + " " + " ".join(t for _, t in clock)
    for v in got:
        look = v.look.strip().lower()
        if look not in room or any(o["style"] == look for o in out):
            continue
        own = [n for n in dict.fromkeys(v.photos) if n in photos and (a.people != "none" or photos[n].people == 0)][:room[look]]
        if room[look] and not own:
            continue
        out.append({"style": look, "photos": own, "title": a.title or plain(v.title, TITLE, facts, hours), "words": a.words or plain(v.line, WORDS, facts, hours),
                    "idea": plain(v.idea, 90, facts + " " + " ".join(w for p in a.photos for w in p.shows), hours)})
    out.sort(key=lambda o: o["style"] != a.style)                        # the look they named comes first
    return out[:3]


async def plan(a: Ask) -> list[dict[str, Any]]:
    """Empty when no model answered in time: the phone then chooses by itself."""
    language = {"hi": "Hindi", "mr": "Marathi", "ta": "Tamil", "te": "Telugu", "kn": "Kannada", "ml": "Malayalam", "bn": "Bengali", "gu": "Gujarati",
                "pa": "Punjabi"}.get(a.language.split("-")[0], "English")
    try:
        res = await run_json("flex_plan", _asked(a), Versions, system=_SYSTEM.format(title=TITLE, words=WORDS, language=language), deadline_s=40)
    except LLMError as exc:
        logger.info("flex plan: no answer (%s)", type(exc).__name__)
        return []
    out = checked(res.data.versions, a)
    logger.info("flex plan: %d of %d versions hold, %s", len(out), len(res.data.versions), res.model)
    return out
