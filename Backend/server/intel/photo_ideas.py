"""Photo ideas for a stop of a trip: what to take, where to stand, and in which light, for the hour they will be there.

Nothing here asks a model. The light is worked out from the sun's place in the sky, the weather comes from the forecast, where people
stand from the positions of free photos (photo_spots.py), the names of gates and towers and the rules about cameras from the guide, and
how a picture is built from what photographers do at such places. So the ideas follow the plan at once: a viewpoint moved from five to
noon has no sunset any more."""
from __future__ import annotations

import math
import re
from datetime import date, datetime, timedelta
from typing import Any, Iterable, Literal, NamedTuple, Optional

from pydantic import BaseModel

from .kb import serves

Kind = Literal["wide", "you", "detail", "food", "people", "night", "road"]
MOST = 5


# ----------------------------------------------------------------------------------------------------- the sun

class Sun(NamedTuple):
    altitude: float             # degrees above the horizon
    azimuth: float              # where it stands, from the north over the east


def sun(lat: float, lng: float, at: datetime, zone: float = 5.5) -> Sun:
    """Where the sun stands at [at], the clock in India. Right to about half a degree, no service asked."""
    minute = at.hour * 60 + at.minute + at.second / 60
    g = 2 * math.pi / 365 * (at.timetuple().tm_yday - 1 + (minute / 60 - 12) / 24)
    equation = 229.18 * (0.000075 + 0.001868 * math.cos(g) - 0.032077 * math.sin(g) - 0.014615 * math.cos(2 * g) - 0.040849 * math.sin(2 * g))
    tilt = (0.006918 - 0.399912 * math.cos(g) + 0.070257 * math.sin(g) - 0.006758 * math.cos(2 * g) + 0.000907 * math.sin(2 * g)
            - 0.002697 * math.cos(3 * g) + 0.00148 * math.sin(3 * g))
    angle = math.radians((minute + equation + 4 * lng - 60 * zone) / 4 - 180)
    here = math.radians(lat)
    high = math.asin(max(-1.0, min(1.0, math.sin(here) * math.sin(tilt) + math.cos(here) * math.cos(tilt) * math.cos(angle))))
    side = math.atan2(math.sin(angle), math.cos(angle) * math.sin(here) - math.tan(tilt) * math.cos(here))
    return Sun(round(math.degrees(high), 1), round((math.degrees(side) + 180) % 360, 1))


# From below: what the light is like when the sun stands lower than this.
_LIGHTS = ((-7.0, "night"), (-1.0, "dusk"), (7.0, "golden"), (20.0, "low"), (48.0, "day"), (91.0, "hard"))
LIGHT_WORDS = {"night": "After dark", "dusk": "Blue light", "dawn": "First light", "golden": "Golden light", "low": "Low, warm sun", "day": "Clear daylight", "hard": "Strong sun from above",
               "soft": "Soft light from clouds", "wet": "Rain"}
LIGHT_ICONS = {"night": "nights_stay", "dusk": "wb_twilight", "dawn": "wb_twilight", "golden": "wb_twilight", "low": "clear_day", "day": "clear_day", "hard": "clear_day",
               "soft": "cloud", "wet": "umbrella"}


def light(altitude: float) -> str:
    return next(name for top, name in _LIGHTS if altitude < top)


_WINDS = ("north", "north-east", "east", "south-east", "south", "south-west", "west", "north-west")


def wind(degrees: float) -> str:
    return _WINDS[int((degrees + 22.5) % 360 // 45)]


def bearing(a: tuple[float, float], b: tuple[float, float]) -> float:
    """From [a] to [b], both (lat, lng)."""
    la, lb, d = math.radians(a[0]), math.radians(b[0]), math.radians(b[1] - a[1])
    return math.degrees(math.atan2(math.sin(d) * math.cos(lb), math.cos(la) * math.sin(lb) - math.sin(la) * math.cos(lb) * math.cos(d))) % 360


# --------------------------------------------------------------------------------------------------- the ideas

class Stand(BaseModel):
    """Where most people stood, as the free photos of a place tell."""
    lat: float
    lng: float
    metres: int
    side: str
    people: int                 # so many different ones


class Idea(BaseModel):
    kind: Kind
    title: str
    how: str
    frame: str                  # the drawing of it in the app
    where: Optional[str] = None
    at: Optional[str] = None    # "17:40"
    light: Optional[str] = None
    light_icon: Optional[str] = None
    helper: bool = False        # somebody has to take it
    solo: Optional[str] = None  # or how one does it alone
    warning: Optional[str] = None
    lat: Optional[float] = None
    lng: Optional[float] = None


class Ideas(BaseModel):
    ideas: list[Idea] = []
    first: Optional[dict] = None        # {"icon", "text"}: what is not allowed, before anything else
    fee: Optional[str] = None
    stay: Optional[str] = None          # "Ten minutes longer and the light turns golden"
    rises: Optional[str] = None
    sets: Optional[str] = None


class _Take(NamedTuple):
    kind: Kind
    title: str
    how: str
    frame: str
    at: str                             # what kinds of place, by _groups
    lights: str = "golden low day soft dusk"
    worth: float = 1.0
    helper: bool = False
    warning: Optional[str] = None
    toward: str = ""                    # sun: against the sun; away: the sun behind you
    alone: str = ""                     # how one does it without anybody


ASK = "Ask first, and show them the picture"
WET = "Wet rocks are slippery; keep out of the current"
EDGE = "@"                              # what to look out for depends on the place
EDGES = {"view": "Stay behind the railing and off loose rocks", "hike": "Stay behind the railing and off loose rocks", "falls": WET,
         "beach": "Keep an eye on the next wave"}
TAKES: tuple[_Take, ...] = (
    # Wide
    _Take("wide", "Light along the walls", "Let the sun come from one side: every stone gets its own shadow", "side_light", "built holy", "golden low", 1.5),
    _Take("wide", "Straight and still", "Stand exactly in the middle, hold the phone level, step back until all of it fits", "symmetry", "built holy city", "golden low day soft wet", 1.15),
    _Take("wide", "Through a gate", "Stay in the dark of a gate or window and let it frame what is behind", "through", "built holy", "golden low day soft hard", 1.25),
    _Take("wide", "Hills behind hills", "Zoom in two or three times: the hills move together like paper layers", "layers", "view hike", "golden low soft wet day", 1.35, warning=EDGE),
    _Take("wide", "Sun on the horizon", "Horizon on the lower third; tap the sky so that it keeps its colours", "low_horizon", "view beach lake", "golden", 1.7, toward="sun", warning=EDGE),
    _Take("wide", "Twice in the water", "Hold the phone just above the water: sky and shore stand on their head", "reflection", "lake", "golden low dusk soft", 1.35),
    _Take("wide", "Twice in a puddle", "Go right down to a puddle: the building stands in it upside down", "reflection", "built holy city market", "wet", 1.5),
    _Take("wide", "Down the path", "Crouch, and let the path run from a corner into the middle", "leading", "green city beach", "golden low day soft wet hard", 1.1),
    _Take("wide", "Something close, something far", "Put a flower or a rock large into a corner, the view behind it", "near_far", "view hike green beach lake falls", "golden low day soft hard", 1.0),
    _Take("wide", "All of the fall, and somebody small", "One person at its side shows how high it really is", "small_person", "falls", "low day soft wet hard", 1.35, True, WET, "",
          "Wait until somebody walks to its side: one person shows how high it really is"),
    _Take("wide", "Into the mist", "One dark thing in front, a tree or a hut, and the mist does the rest", "layers", "view hike green falls", "soft wet", 1.3),
    # You
    _Take("you", "Small in front of it", "Walk twenty steps away, stand in the lower third and look at it, not at the phone", "small_person", "built holy view hike beach city", "golden low day soft hard", 1.35, True,
          alone="Lean the phone on a wall, ten seconds on the timer, and walk twenty steps away"),
    _Take("you", "Walking away", "Walk slowly, and have them take ten in a row", "from_behind", "green beach hike market city", "golden low day soft", 1.2, True,
          alone="Lean the phone on your bottle, take a film, and pick the best moment from it later"),
    _Take("you", "Only your outline", "Stand between phone and sun, arms a little away from your body; tap the sky", "silhouette", "view beach lake hike", "golden", 1.55, True, EDGE, "sun",
          "Ten seconds on the timer, phone low on a rock, the sun right behind you"),
    _Take("you", "Warm light on your face", "Turn towards the low sun and look just past it", "portrait", "built holy view green beach lake city", "golden low", 1.3, True, None, "away",
          "Hold the phone a little above your eyes and turn until the shadows under them are gone"),
    _Take("you", "In open shade", "Step under a roof or tree and look outwards: no hard shadows on your face", "portrait", "built holy green market city beach animals inside view hike lake falls", "hard day", 1.25, True, None, "",
          "In the shade, look outwards, phone a little above your eyes"),
    _Take("you", "One bright umbrella", "A strong colour against the grey, taken from a step below", "umbrella", "built holy view green lake city market", "wet", 1.6, True, None, "",
          "Lean the phone in a dry corner, ten seconds on the timer"),
    _Take("you", "In a window", "Sit in the frame of a window and look out; the wall around you stays dark", "window", "built inside", "day low hard soft golden", 1.05, True, None, "",
          "Lean the phone in the window opposite, ten seconds on the timer"),
    # Details
    _Take("detail", "Carvings, close", "Fill the picture with one figure, light from the side", "close_side", "built holy", "golden low day soft hard", 1.2),
    _Take("detail", "Shadows make the pattern", "Under the high sun photograph what a lattice, stairs or pillars draw on the floor", "pattern", "built holy city", "hard", 1.6),
    _Take("detail", "Colours in rows", "Spices, bangles, flowers: straight from above until nothing else is in it", "pattern", "market", "day soft low golden dusk", 1.35),
    _Take("detail", "A leaf with drops", "Hold the phone a hand away and tap the drop until it is sharp", "close", "green hike falls", "wet soft golden low", 1.15),
    _Take("detail", "In your hand", "Hold your ticket or a snack in front of it and tap your hand", "in_hand", "built holy view city beach falls animals", "golden low day soft hard", 0.95),
    _Take("detail", "One piece, one light", "One thing alone, a step to the side so that the glass shows nothing of you", "close_side", "inside", "golden low day soft hard wet night dusk", 1.3, warning="No flash"),
    _Take("detail", "Waves drawing lines", "From above, just when the water runs back", "pattern", "beach", "golden low day soft", 1.1, warning="Keep an eye on the next wave"),
    # Food
    _Take("food", "The whole table", "Near a window or in the shade, phone flat above, plates cut at the edge", "above", "eat", "low day hard soft golden wet", 1.5),
    _Take("food", "Steam against the dark", "Something dark behind it and the light from the side: steam shows only so", "steam", "eat market", "dusk night soft wet golden", 1.4),
    _Take("food", "The first bite", "Hands and plate, no faces; take it while somebody reaches in", "bite", "eat market beach", "low day soft golden hard", 1.1),
    # People
    _Take("people", "Hands at work", "Go close to the hands: they tell more than a face", "hands", "market", "low day soft golden hard dusk", 1.25, warning=ASK),
    _Take("people", "One who walks through", "Find the light first, then wait until somebody walks into it", "small_person", "built holy city market", "golden low hard dusk", 1.05),
    _Take("people", "The one who rows", "Take them against the open water, a little from below", "portrait", "lake", "golden low day soft", 1.0, warning=ASK),
    _Take("people", "Colours at the steps", "Stay at the side and photograph the colours, not a person who prays", "from_behind", "holy", "golden low day soft", 0.9, warning="Many shrines allow no camera inside: look for the sign"),
    # Animals
    _Take("detail", "At eye level", "Go down to its height, the lens right at the fence or glass, and wait for the look", "eye_level", "animals", "golden low day soft wet", 1.6, warning="No flash, no feeding"),
    # Evening
    _Take("night", "Lights on, sky still blue", "Fifteen minutes after sunset; rest the phone on a wall and hold your breath", "lights", "view built holy city lake beach market", "blue", 1.7),
    _Take("night", "Lights on wet ground", "Low above the wet street: every lamp is there twice", "reflection", "built holy city market", "wetdark", 1.6),
    _Take("wide", "Before the sun", "A quarter of an hour before sunrise: a pink sky, and nobody else there", "low_horizon", "view beach lake built hike", "dawn", 1.6, warning=EDGE),
    _Take("night", "Lines of light", "Night mode, phone rested on a railing, above a road with cars", "trails", "view city market", "night", 1.4),
    _Take("night", "Lamps", "No flash: one lamp lights one face or one hand", "lamp", "holy market eat", "night dusk", 1.3, warning="Step aside for those who pray"),
    _Take("night", "Lit from below", "Middle of the front, night mode, phone against something firm", "symmetry", "built holy", "night", 1.3),
)
RIDES: tuple[_Take, ...] = (
    _Take("road", "The whole train in a curve", "At a window on the inner side of the curve, two or three times zoom", "curve", "train", worth=1.4, lights="golden low day soft hard wet", warning="Hands and head stay inside"),
    _Take("road", "Window seat", "Focus on the glass or on the face beside it, the land behind goes soft", "window", "train car", worth=1.2, lights="golden low day soft hard wet dusk"),
    _Take("road", "The name of the station", "The yellow board with you in front of it, before the crowd gets out", "board", "train", worth=1.1, lights="golden low day soft hard dusk", helper=True, warning="Stay behind the yellow line",
          alone="At arm's length, the board over your shoulder"),
    _Take("road", "The road ahead", "From the back seat, through the windscreen, the road in the middle", "leading", "car", worth=1.2, lights="golden low day soft hard wet", warning="Never while you drive"),
    _Take("road", "Over the clouds", "The wing low in a corner, lens close to the pane, no flash", "wing", "flight", worth=1.2, lights="golden low day soft hard dusk"),
)

_GROUPS: tuple[tuple[str, tuple[str, ...]], ...] = (
    ("eat", ("restaurants", "cafes", "street_food")), ("animals", ("wildlife",)), ("falls", ("falls",)), ("beach", ("beaches",)), ("lake", ("water",)),
    ("market", ("markets",)), ("holy", ("temples",)), ("built", ("history",)), ("inside", ("museums",)), ("hike", ("treks",)), ("view", ("views",)), ("green", ("gardens",)),
)
_KINDS = {"heritage": "built", "religious": "holy", "museum": "inside", "viewpoint": "view", "nature": "green", "trek": "hike", "park": "green", "lake": "lake",
          "waterfall": "falls", "beach": "beach", "market": "market", "shopping": "market", "zoo": "animals", "restaurant": "eat", "cafe": "eat", "food": "eat"}


def groups(name: str, category: str = "", does: Optional[dict[str, float]] = None) -> dict[str, float]:
    """What it is, for a photographer: {"built": 1.0, "view": 0.7}. The first thing counts most."""
    does = does or serves.by_words(name, category)
    out = {g: max(does[d] for d in dims if d in does) for g, dims in _GROUPS if any(d in does for d in dims)}
    if own := _KINDS.get(category):
        out[own] = 1.0
    return out or {"city": 1.0}


_NO = re.compile(r"\b(?:not (?:allowed|permitted)|prohibited|banned|forbidden|no (?:photo\w*|cameras?|phones?|mobiles?)|isn't allowed|aren't allowed)\b", re.I)
_CAMERA = re.compile(r"\b(?:photo\w*|cameras?|phones?|mobiles?|pictures?|filming|videos?|videography)\b", re.I)
_PART = re.compile(r"\b(?:inside|inner|sanctum|garbha|shrine|hall|galler\w+|interior|flash|tripods?|main temple)\b", re.I)
_VIEW = re.compile(r"\b(?:best (?:view|photo\w*|picture\w*|shot)|photo\w* (?:from|at|spot|point)|view(?:s)? (?:of|from)|good (?:view|photo\w*|picture\w*)|selfie)\b", re.I)


def rules(facts: Iterable[Any]) -> tuple[Optional[dict], Optional[str], bool]:
    """What the guide says about cameras: (what is forbidden, the fee, whether it is forbidden everywhere)."""
    first, fee, all_of_it = None, None, False
    for f in facts:
        text = " ".join((f.text or "").split())
        if f.key in ("fee.camera", "fee.video") and fee is None and not re.search(r"\bdrone", text, re.I):
            fee = _short(text)
        if re.search(r"\bdrone", text, re.I) or not _CAMERA.search(text):
            continue
        if first is None and _NO.search(text) and (f.topic == "photography" or f.topic in ("etiquette", "warnings", "dress_code")):
            all_of_it = not _PART.search(text)
            first = {"icon": "no_photography", "text": _short(text)}
    return first, fee, all_of_it


def _short(text: str, most: int = 140) -> str:
    """The first sentence, or as much of it as fits."""
    t = re.split(r"(?<=[a-z)\d])[.;]\s+(?=[A-Z])", text.strip())[0].rstrip(". ")
    return t if len(t) <= most else t[:most].rsplit(" ", 1)[0].rstrip(",;: ") + " ..."


def _told(facts: Iterable[Any]) -> Optional[str]:
    """A sentence of the guide that says where one sees it best."""
    for f in facts:
        t = _short(f.text or "", 150)
        if f.topic in ("photography", "tip", "overview", "best_time") and _VIEW.search(t) and not _NO.search(t) and not t.endswith("..."):
            return t
    return None


def _hm(t: datetime) -> str:
    return f"{t:%H:%M}"


def _seen(stand: Stand, place: tuple[float, float], s: Sun) -> str:
    """Where the sun is for somebody who stands there and looks at the place."""
    off = abs((s.azimuth - bearing((stand.lat, stand.lng), place) + 180) % 360 - 180)
    return "sun" if off < 55 else "away" if off > 125 else "side"


def ideas(name: str, category: str, lat: float, lng: float, start: datetime, end: datetime, *, facts: Iterable[Any] = (), does: Optional[dict[str, float]] = None,
          wx: Optional[dict] = None, stand: Optional[Stand] = None, spots: Iterable[dict] = (), likes: Optional[dict[str, float]] = None,
          most: int = MOST) -> Ideas:
    """Three to five ideas for a visit from [start] to [end] (the clock in India). [wx]: {"rain_pct", "icon"} of that day; [spots]: named
    things in it with their places; [likes]: what somebody likes, -1 to 1, by taste.DIMENSIONS."""
    facts, spots, likes = list(facts), list(spots), likes or {}
    end = max(end, start + timedelta(minutes=20))
    kind = groups(name, category, does)
    first, fee, never = rules(facts)
    wet, dull = _sky(wx)
    # The light of every ten minutes they are there: when each kind of it begins.
    steps = [start + timedelta(minutes=10 * i) for i in range(int((end - start).total_seconds() // 600) + 1)]
    when: dict[str, list[datetime]] = {}
    for t in steps:
        l = light(sun(lat, lng, t).altitude)
        when.setdefault("dawn" if l == "dusk" and t.hour < 12 else l, []).append(t)
    rises, sets = _edges(lat, lng, start.date())
    out = Ideas(first=first, fee=fee, rises=rises and _hm(rises), sets=sets and _hm(sets))
    if never:
        kind = {"city": 1.0}                             # only from outside
    told, gate = _told(facts), next((s for s in spots if re.search(r"\b(?:gate|darwaza|darwaja|arch|gopuram?|entrance|torana?)\b", s["name"], re.I)), None)
    found: list[tuple[float, datetime, Idea]] = []
    for x in TAKES:
        fit = max((kind[g] for g in x.at.split() if g in kind), default=0)
        if not fit or never and x.kind not in ("wide", "you"):
            continue
        for l in x.lights.split():
            got = _light_for(l, when, wet, dull, sheltered="inside" in kind or "eat" in kind, late=x.toward == "sun")
            if got is None:
                continue
            t, words, bonus = got
            s = sun(lat, lng, t)
            worth = x.worth * fit * bonus + _liked(x, likes)
            if stand is not None and x.toward and x.kind == "wide":
                worth *= 1.15 if _seen(stand, (lat, lng), s) == x.toward else 0.9
            made = _made(x, t, words, s, (lat, lng), stand, gate, told, sets)
            made.frame = _frame(x, kind)
            if x.warning == EDGE:
                made.warning = next((EDGES[g] for g in ("falls", "beach", "view", "hike") if g in kind and g in x.at.split()), None)
            found.append((worth, t, made))
            break
    out.ideas = _choose(found, most)
    if out.ideas and "golden" not in when and not wet and not dull and sets is not None and timedelta(0) < sets - end <= timedelta(minutes=75) and kind.keys() & {"view", "beach", "lake", "built", "hike"}:
        out.stay = f"Until {_clock(sets)} the sun goes down: the best light, if you can stay"
    return out


def _clock(t: datetime) -> str:
    return f"{t:%I:%M %p}".lstrip("0").lower()


def _sky(wx: Optional[dict]) -> tuple[bool, bool]:
    """(rain, clouds) of that day."""
    if not wx:
        return False, False
    icon, rain = wx.get("icon") or "", wx.get("rain_pct") or 0
    wet = icon in ("rainy", "thunderstorm", "ac_unit") and rain >= 40 or rain >= 60
    return wet, not wet and icon in ("cloud", "foggy")


def _light_for(l: str, when: dict[str, list[datetime]], wet: bool, dull: bool, sheltered: bool, late: bool) -> Optional[tuple[datetime, str, float]]:
    """When, during the visit, there is that light, and how much it is worth. Behind clouds no light is golden and no shadow hard.
    [late]: with the sun in the picture, so close to the horizon; the others take the light when it begins."""
    if l == "blue":
        return (when["dusk"][0], "dusk", 1.3) if not wet and "dusk" in when else None
    if l == "wetdark":
        dark = [*when.get("dusk", []), *when.get("night", [])]
        return (dark[0], "wet", 1.25) if wet and dark else None
    if l == "wet":
        day = [t for k in ("golden", "low", "day", "hard") for t in when.get(k, [])]
        return (min(day), "wet", 1.2) if wet and day else None
    if l == "soft":
        day = [t for k in ("low", "day", "hard", "golden") for t in when.get(k, [])]
        return (day[0], "soft", 1.05) if (wet or dull) and day else None
    if l in ("golden", "low", "day", "hard", "dawn") and (wet or dull) and not sheltered:
        return None
    if l not in when:
        return None
    times = when[l]
    evening = times[0].hour >= 12
    t = times[-1 if evening == late else 0] if l == "golden" else times[0]
    return t, l, {"golden": 1.3, "dusk": 1.3, "dawn": 1.2, "low": 1.08}.get(l, 1.0)


def _liked(x: _Take, likes: dict[str, float]) -> float:
    dims = {"food": ("street_food", "new_food", "restaurants"), "people": ("local_life",), "night": ("late",)}.get(x.kind, ())
    return 0.15 * max((likes.get(d, 0.0) for d in dims), default=0.0)


_SCENES = {"falls": "falls", "market": "town", "city": "town", "eat": "town", "view": "view", "hike": "view", "green": "view", "lake": "view", "beach": "view", "animals": "view"}
_WITH_SIGHT = ("side_light", "symmetry", "through", "reflection", "small_person", "umbrella", "in_hand")


def _frame(x: _Take, kind: dict[str, float]) -> str:
    """The drawing, with what stands in it where that is no building: "small_person:falls"."""
    scene = _SCENES.get(max(kind, key=kind.get)) if x.frame in _WITH_SIGHT else None
    return f"{x.frame}:{scene}" if scene else x.frame


def _made(x: _Take, t: datetime, words: str, s: Sun, at: tuple[float, float], stand: Optional[Stand], gate: Optional[dict], told: Optional[str],
          sets: Optional[datetime]) -> Idea:
    i = Idea(kind=x.kind, title=x.title, how=x.how, frame=x.frame, at=_hm(t), light=LIGHT_WORDS[words], light_icon=LIGHT_ICONS[words],
             helper=x.helper, solo=x.alone or None, warning=x.warning)
    if x.kind == "food":
        i.at = i.light = i.light_icon = None  # under a roof the hour says nothing
    if x.frame == "low_horizon" or x.frame == "silhouette":
        i.where = f"Look to the {wind(s.azimuth)}: there the sun {'goes down' if t.hour >= 12 else 'comes up'}"
    elif x.frame == "through" and x.kind == "wide" and gate:
        i.where, i.lat, i.lng = f"At {gate['name']}", gate.get("lat"), gate.get("lng")
    elif x.kind == "wide" and told:
        i.where = told
    elif x.kind == "wide" and stand is not None and x.frame in ("side_light", "symmetry", "near_far", "leading", "layers"):
        seen = _seen(stand, at, s)
        sunny = words in ("golden", "low", "day") and s.altitude < 40
        i.where = (f"Most people stand {stand.metres} m to the {stand.side}" if stand.metres >= 30 else "Most people stand right in front of it") + (
            {"sun": "; the sun is then in front of you", "away": "; the sun is then behind you", "side": "; the light comes from the side"}[seen] if sunny else "")
        i.lat, i.lng = stand.lat, stand.lng
    elif x.frame == "lights" and sets is not None:
        i.at = _hm(max(t, sets + timedelta(minutes=12)))
    return i


def _choose(found: list[tuple[float, datetime, Idea]], most: int) -> list[Idea]:
    """The best ones, each built differently: at most two of a kind, one of them, and in the order of the clock."""
    out: list[tuple[datetime, Idea]] = []
    kinds: dict[str, int] = {}
    frames: set[str] = set()
    ranked = sorted(found, key=lambda x: -x[0])

    def take(rows: Iterable[tuple[float, datetime, Idea]], until: int) -> None:
        for _, t, i in rows:
            if len(out) < until and i.frame not in frames and kinds.get(i.kind, 0) < 2:
                out.append((t, i))
                frames.add(i.frame)
                kinds[i.kind] = kinds.get(i.kind, 0) + 1

    for k in ("wide", "you"):                            # what every story needs
        take((x for x in ranked if x[2].kind == k), len(out) + 1)
    take((x for x in ranked if x[2].kind not in ("wide", "you")), len(out) + 1)
    take(ranked, most)
    return [i for _, i in sorted(out, key=lambda x: x[0])]


def on_the_way(mode: Optional[str], lat: Optional[float], lng: Optional[float], start: datetime, end: datetime) -> Ideas:
    """For a ride: two or three, when it is not dark."""
    group = {"train": "train", "flight": "flight", "bus": "car", "cab": "car", "car": "car", "bike": "", "metro": "train"}.get(mode or "", "")
    if not group or lat is None or lng is None:
        return Ideas()
    when: dict[str, list[datetime]] = {}
    for n in range(int(max(0, (end - start).total_seconds()) // 1200) + 1):
        t = start + timedelta(minutes=20 * n)
        when.setdefault(light(sun(lat, lng, t).altitude), []).append(t)
    best = next(((when[l][-1 if l == "golden" and when[l][0].hour >= 12 else 0], l) for l in ("golden", "low", "day", "hard") if l in when), None)
    if best is None:
        return Ideas()
    out = []
    for x in RIDES:
        if group in x.at.split() and best[1] in x.lights.split():
            out.append(Idea(kind=x.kind, title=x.title, how=x.how, frame=x.frame, at=_hm(best[0]), light=LIGHT_WORDS[best[1]], light_icon=LIGHT_ICONS[best[1]],
                            helper=x.helper, solo=x.alone or None, warning=x.warning))
    return Ideas(ideas=out)


def _edges(lat: float, lng: float, day: date) -> tuple[Optional[datetime], Optional[datetime]]:
    from .plans.hours import light_of
    midnight = datetime(day.year, day.month, day.day)
    a, b = light_of(lat, lng, day)
    return midnight + timedelta(minutes=a), midnight + timedelta(minutes=b)
