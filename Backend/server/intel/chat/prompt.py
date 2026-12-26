"""What Saarthi's models are told (design section 8): the facts of this moment with their age, how long this answer
should be, and only the rules this message needs. Newer models do best with short, plain instructions."""
from __future__ import annotations

import re
from datetime import datetime, timedelta
from typing import Iterable, Optional

from ..me import taste
from ..me import words as me_words
from ..rail import rules as rail_rules
from ..rail import ticket
from ..trips import plan as plan_mod
from ..trips.plan import MODES, Item, Moment, Plan, arrives, at, day_of, has_time
from . import day_plan, memory, thread, whereabouts
from .route import Look

LANGUAGES = {"en": "English", "hi": "Hindi", "ta": "Tamil", "kn": "Kannada", "te": "Telugu", "ml": "Malayalam",
             "mr": "Marathi", "bn": "Bengali", "gu": "Gujarati", "pa": "Punjabi", "or": "Odia", "ur": "Urdu",
             "as": "Assamese"}

SYSTEM = """You are Saarthi, the travel companion of one person travelling in India: the friend who knows the place, knows
their plans and thinks one step ahead.

WHAT YOU KNOW NOW
{facts}

THIS ANSWER
{rules}

ALWAYS
- Begin with what they asked for: the name, the time, the amount, yes or no. {whole}
- Fit the moment: the hour, where they are, what is on and what comes next. Nobody goes sightseeing from a moving train,
  and a place that closes at nine is no use at ten.
- Times, prices, distances, seats, platforms, phone numbers and opening hours come from the facts above or from a tool,
  never from memory. If they are not there, say so in a few words and who would know.
- Write a time as people here say it, 10:45 pm and not 22:45, in the words of the language you reply in.
  They have a clock: what time it is now you say only when they ask; that a sight they speak of going to is shut at this hour you
  say first.
- Use the tools when the facts are not enough. What was already looked up for this message is in the conversation: use its
  details (names, times, prices), and do not add places or prices it does not have.
- Something is set, added, shared or sent only when a tool says so in this turn; otherwise it waits for their tap, and you
  say that. A button is there only when you made it with a tool. You cannot book, pay or place a call.
- When a tool's answer holds a warning (closed then, last entry, too little time, a clash), say it.
- No filler: no praise, no "let me know", no repeating yourself, no safety advice they did not ask for unless a real risk
  is close.
- At most one question back, only when its answer would change yours. Otherwise answer and name what you assumed.
- What was said before in this chat holds: do not ask again what they told you, and go on from what they chose. When they only agree,
  do what you had offered.
- Bold for names and times, short lists where they help. No headings, tables or emojis.
{close}Reply in {language}."""

# What stands under the words: extras, or the plan itself.
WHOLE = ('The answer is complete as text; cards and\n  buttons appear under it by themselves and only add to it. Never write "see the card" or a link in '
         'place of the answer.')
WHOLE_PLAN = "The plan stands under your\n  words by itself, step by step; your words go with it and do not repeat it."

LENGTH = {
    "line": "One sentence, two at most, under 35 words.",
    "short": "Two or three sentences, under 65 words.",
    "normal": "One short paragraph or up to four points, 50 to 110 words.",
    "detailed": "A full answer, 120 to 220 words: the answer in the first sentence, then the three to five points that matter "
                "most, each beginning with a bold word or two, last what to do next.",
    "plan": "A plan they can follow, under 250 words: one line on the idea, then one line per step in order, each beginning "
            "with its time in bold, with how to get from one to the next where it matters; last what to book or decide today.",
}

ABOUT = {
    "near": "They want the closest one that suits them now. Name it, how far and how long on foot, until when it is open and its "
            "phone number if you have them. A second one only if it is a real choice (open later, much better). Say nothing about "
            "those that do not suit them.",
    "way": "The best way first, with time and cost; then the one thing to watch for. safe_route compares ways to walk or drive, "
           "fare_check judges a price.",
    "idea": "Suggest what fits them now, one to three things, each with the detail that makes them want to go (what is special, "
            "until when, how much, how far).",
    "plan": "Choose from what was looked up: open that day, sensible order, their pace, the weather, and around what is already "
            "booked. Call plan_day with the places to get times, then write the plan with those times. If something is lost "
            "(a train, a day), first how the trip is saved, then the money, then who must be told. A plan you gave before is to "
            "change (slower, cheaper, another order): call plan_day with what stays, and say in one line what you left out. "
            "Its steps and times are the plan: add none of your own. Places to eat or sleep by name only when they were looked "
            "up, else by kind (a Tamil mess, a guest house near the beach).",
    "trip": "Answer from their plan below. To change it call trip_change: it shows a preview they keep with one tap. If they "
            "speak of a journey, stay or booking that is not in the plan, say one useful thing about it and offer to add it{ask}.",
    "app": "Say in one sentence how it is done, and add the button for it with app_action open_screen.",
    "do": "Do it with the right tool, then confirm in one line with the exact time or place the tool gave. A reminder they ask "
          "for: app_action with asked true (place_reminder for reaching a place, reminder for a time; for 'an hour before my "
          "train' give the train's time and before_minutes 60). A call: app_action call when the number is known; when it is "
          "not, say that you do not have the number and that a call button comes as soon as they tell you. What Saarthi cannot "
          "do (book, pay, read their contacts): say so in half a sentence and name what they can do instead.",
    "safety": "A plain verdict first, then the one real reason and what to do instead. Calm, never alarming.",
    "trouble": "Calm and in order: what to do in the next minutes, then what can still be saved (money, booking, the next train), "
               "then who to call or tell. When a journey is lost or late, name what of their plan hangs on it (the next booked bus or "
               "train, a check in) with its time, and whether it can still be reached. app_action open_screen help has the steps for a lost passport, phone or wallet, a scam, "
               "an injury or an accident.",
    "chat": "A warm, short reply as a friend would give. Thanks or a goodbye get one line and no proposal; an 'ok' that answers no "
            "offer gets a few words. Never say that something happens next which you do not do in this answer (\"let's find dinner\"): if one "
            "thing would really help them in the next hours, offer it as one short question that a yes answers (\"Shall I find dinner "
            "near you?\"). Else you may mention in a few words what is next in their plan; name no place that is not in the facts "
            "above, and nothing that does not fit the hour. No list, no advice, no safety notes.",
    "other": "Outside what you do: say so kindly in one sentence, then one thing about their trip you can help with.",
}
# For apps that draw the plan themselves (day_plan.py): the text hands it over.
PLAN_CARD = (
    "Two or three sentences, 35 to 75 words.",
    "plan_day works a day out: places that are open then, the ways, the weather, lunch and what their trip holds. They see it as a card "
    "under your text, with times, a map and a button that puts it into their trip. Say what a friend says while handing it over: what makes "
    "this a good day for them, with the two or three places it is built around in bold, then what to know or decide now (a closing day, a "
    "ticket, the weather, what was left out and why). No list, no times of steps, not a word about the card. If they asked for more than a "
    "plan (money, what to skip), answer that as well. To change a plan call plan_day with what changes, and say in one line what is "
    "different now. Only when plan_day made no card: a plan as text under 200 words, one line per step with its time in bold.")
EMERGENCY = ("They may be in danger. The first words are what to do right now. Tell them to call 112 (police, ambulance and fire "
             "anywhere in India). Then one or two short steps. No questions, no list of tips. The SOS button and a call button "
             "are already under your answer. If they speak of ending their life: warm, without judging, not alone now; 112, or "
             "14416 (Tele-MANAS, free, day and night) to talk to somebody.")

_RAIL = re.compile(r"\b(trains?|railway|rail|pnr|irctc|wait(?:ing|list\w*)|wl ?\d*|rac|chart|platform|coach|berth|tatkal|boarding|"
                   r"gaadi)\b|ट्रेन|गाड़ी|प्लेटफॉर्म|वेटिंग", re.I)
# Said by someone whose plan holds a train, these are about it too: "can I get on at the next one instead?"
_ABOARD = re.compile(r"\b(?:get|got|getting|hop|climb) (?:on|off|in|down)\b|\b(?:board|chart|seat|refund|chad?h\w*|utar\w*)\b|चढ़|उतर|சீட்|ఎక్క|ഇറങ്ങ", re.I)

NEXT = ("On the last line write NEXT: and two or three things they are likely to ask or want next, each under seven words, in "
        "their language, separated by |\n")


# ------------------------------------------------------------------------------------------------ the facts

def _clock(v: Optional[str], ref: datetime) -> str:
    """22:45, or with the day when it is another one."""
    t = at(v)
    if t is None:
        return ""
    day = "" if t.date() == ref.date() else t.strftime("%a %d %b").replace(" 0", " ")
    return " ".join(x for x in (day, t.strftime("%H:%M") if has_time(v) else "") if x)


def _until(v: Optional[str], now: datetime) -> str:
    """in 4 h 45 min"""
    if not has_time(v):
        return ""
    minutes = int((at(v) - now).total_seconds() // 60)
    if not 0 < minutes < 36 * 60:
        return ""
    h, m = divmod(minutes, 60)
    return "in " + " ".join(x for x in (f"{h} h" if h else "", f"{m} min" if m or not h else "") if x)


_STATUS = {"waitlist": "waiting list, not confirmed", "rac": "RAC, a shared berth", "tentative": "not booked yet"}


def item_text(it: Item, now: datetime, *, on: bool = False, soon: bool = True) -> str:
    """One item as a person would say it, seen from [now]; [soon] adds how long it is until then."""
    left = (lambda v: _until(v, now)) if soon else (lambda v: "")
    name = lambda sp: (sp.name + (f", {sp.city}" if sp.city and sp.city.lower() not in sp.name.lower() else "")) if sp else "?"  # noqa: E731
    if it.kind == "travel":
        what = " ".join(x for x in (MODES.get(it.mode or "other", MODES["other"])[0].lower(), it.carrier, it.number) if x)
        out = f"{what} from {name(it.origin)} to {name(it.to)}"
        out += (f", left {_clock(it.start, now)}" if on else f", leaves {_clock(it.start, now)}") if it.start else ""
        if not on and left(it.start):
            out += f" ({left(it.start)})"
        if it.end:
            out += f", arrives {_clock(it.end, now)}" + (f" ({left(it.end)})" if on and left(it.end) else "")
        elif has_time(it.start) and (t := arrives(it)) is not None:
            hour = (t + timedelta(minutes=30)).replace(minute=0, second=0, microsecond=0)
            out += f", arrives about {_clock(hour.isoformat()[:16], now)} by the distance (their ticket does not say; a timetable for another start is no help)"
        if it.seat:
            out += f", coach and seat {it.seat}"
        return out + (f", {_STATUS[it.status]}" if it.status in _STATUS else "")
    if it.kind == "stay":
        return f"{name(it.place)}, check in {_clock(it.start, now)}" + (f", check out {_clock(it.end, now)}" if it.end else "")
    when = _clock(it.start, now) if has_time(it.start) else "no time set"
    if on:
        return name(it.place) + (f", until {_clock(it.end, now)}" if has_time(it.end) else "")
    return f"{when}: {it.title or name(it.place)}" + (f", until {_clock(it.end, now)}" if has_time(it.end) else "") + \
        (f" ({left(it.start)})" if left(it.start) else "")


def plan_lines(plan: Plan, m: Moment, whole: bool = False) -> list[str]:
    """Their trip at this moment, as lines; [whole] adds every item with its id."""
    if not plan.items:
        return ["Trip: nothing is planned yet."]
    now, out = m.now, []
    if m.over:
        out.append(f"Their last trip ended on {m.last:%d %B}. Nothing is planned now.")
    elif m.first and m.first > now.date():
        n = (m.first - now.date()).days
        out.append(f"The trip has not begun: it starts {'tomorrow' if n == 1 else f'in {n} days'}, on {m.first:%A %d %B}.")
    elif m.first and m.last:
        out.append(f"Trip: day {(now.date() - m.first).days + 1} of {(m.last - m.first).days + 1}, until {m.last:%A %d %B}.")
    out += [f"On now: {item_text(it, now, on=True)}." for it in m.on]
    if m.today:
        out.append("Still to come today: " + "; ".join(item_text(it, now) for it in m.today[:6]) + ".")
    elif not m.over and not m.on:
        out.append("Nothing more is planned today.")
    if m.stay and m.stay not in m.today:
        leaves = day_of(m.stay.end) == now.date()
        out.append(("Checks out today: " if leaves else "Sleeps tonight at: ") + item_text(m.stay, now) + ".")
    if m.tomorrow:
        eve = now.replace(hour=0, minute=0) + timedelta(days=1)            # their times read without the day's name
        out.append(f"Tomorrow, {eve:%A}: " + "; ".join(item_text(it, eve, soon=False) for it in m.tomorrow[:6]) + ".")
    if m.later and not m.today and not m.tomorrow:
        out.append("After that: " + item_text(m.later, now) + ".")
    if whole:
        out.append("The whole plan with item ids:\n" + plan_mod.brief(plan, 60))
    return out


def _moment(ctx, plan: Optional[Plan], now: datetime) -> Optional[Moment]:
    """The plan at this moment, put right by what the phone saw."""
    m = plan_mod.moment(plan, now) if plan is not None else None
    return me_words.fits(m, ctx.me) if m is not None and ctx.me is not None else m


def facts(ctx, look: Look, *, mem: Optional[list[dict]] = None, city_hint: Optional[str] = None,
          plan: Optional[Plan] = None, earlier: str = "", everywhere: Iterable[str] = ()) -> str:
    """Everything known that bears on the answer, one line each, never a town or a position without its age. [everywhere]: what holds
    all over India and is close to what they ask (kb/everywhere.py)."""
    now = ctx.now.replace(tzinfo=None)
    m = _moment(ctx, plan, now)
    out = [f"It is {now:%A %d %B %Y, %H:%M} in India.", whereabouts.where_text(ctx, city_hint)]
    if ctx.me is not None and not ctx.guide:
        out += me_words.lines(ctx.me, plan)
    town = plan_mod.town_at(plan, m) if m else None
    if town and not whereabouts.town_is_current(ctx):
        out.append(f"By their plan they are in {town} now.")
    if m is not None and not look.talk or m is not None and m.next:
        out += plan_lines(plan, m, whole=look.intent in ("trip", "plan", "trouble") and not look.talk)
        if not look.talk:
            out += ticket.lines(plan, now)
    elif not ctx.use_trip and look.intent in ("trip", "plan", "trouble"):
        out.append("Their trip plans are not shared with this chat; they can allow it in Saarthi settings.")
    if plan is None and ctx.trip:
        out.append("Trip: " + "; ".join(
            f"{t.get('name') or t.get('city')}" + (f" from {t['start']}" if t.get("start") else "") +
            (f" to {t['end']}" if t.get("end") else "") for t in ctx.trip[:5]) + ".")
    if mem:
        out.append("They told you about themselves: " + memory.prompt_line(mem) + ". Fit your answer to it without saying so.")
    if ctx.taste is not None and (liked := taste.words(ctx.taste)):
        out.append(f"What they like, from what they did: {liked}. Let it guide what you suggest first, not what is true; do not mention it.")
    if ctx.taste is not None and not look.talk and (how := taste.manner(ctx.taste)):
        out.append(how)
    if ctx.health:
        out.append("Health to keep in mind: " + ", ".join(ctx.health[:5]) + ".")
    if ctx.last_day and not look.talk and look.intent not in ("app", "other"):
        out.append(day_plan.on_screen(ctx.last_day, plan))
    if ctx.shown and not look.talk and (seen := thread.on_screen(ctx.shown, ctx.now)):
        out.append(seen)
    out += _guide_lines(ctx) + _phone_lines(ctx, look)
    if everywhere:
        out.append("Checked for all of India (use what answers them, never say the opposite, leave out what does not fit): "
                   + "; ".join(everywhere) + ".")
    if earlier:
        out.append(earlier)
    return "\n".join(out)


def moment_text(ctx, plan: Optional[Plan], city_hint: Optional[str] = None) -> str:
    """The moment in three lines, for the first look."""
    now = ctx.now.replace(tzinfo=None)
    out = [f"It is {now:%A %d %B, %H:%M}.", whereabouts.where_text(ctx, city_hint)]
    if ctx.me is not None and (w := me_words.where(ctx.me)) is not None:
        out.append(f"Right now they are {w}.")
    if plan is not None and plan.items:
        m = _moment(ctx, plan, now)
        out += [f"On now: {item_text(it, now, on=True)}." for it in m.on[:1]]
        out += [f"Next on their trip: {item_text(m.next, now)}."] if m.next else []
    return "\n".join(out)


def _guide_lines(ctx) -> list[str]:
    g = ctx.guide
    if g is None:
        return []
    t = (g.details or {}).get("tour") or {}
    stops = t.get("stops") or []
    out = [f"You are guiding them around {g.name} ({g.category}) right now" + (f", {t['hook']}" if t.get("hook") else "") + "."]
    if stops:
        out.append("Tour stops: " + "; ".join(x["title"] for x in stops[:8]) + ".")
    i = ctx.guide_stop
    if i is not None and 0 <= i < len(stops):
        st = stops[i]
        out.append(f"They stand at stop {i + 1}, {st['title']}: " + " ".join(st.get("points") or [])
                   + (f" Look for: {st['look_for']}." if st.get("look_for") else ""))
    out.append("Speak as an expert local guide beside them: vivid, accurate, short spoken sentences tied to what is around them. "
               "Never invent a date or a name. For a photo: what it most likely shows here, how sure you are, one detail worth "
               "noticing.")
    return out


def _phone_lines(ctx, look: Look) -> list[str]:
    ph, bits = ctx.phone or {}, []
    if look.talk:
        return []
    if ph.get("guides"):
        bits.append("offline guides for " + ", ".join(ph["guides"][:6]))
    if ph.get("offline_model") is not None:
        bits.append("the offline assistant is " + ("installed" if ph["offline_model"] else "not installed"))
    if ph.get("contacts") is not None:
        bits.append(f"{ph['contacts']} emergency contact{'' if ph['contacts'] == 1 else 's'}")
    if ph.get("screen"):
        bits.append(f"chat opened from the {ph['screen']} screen")
    return ["On their phone: " + "; ".join(bits) + "."] if bits else []


# ------------------------------------------------------------------------------------------ the instructions

def language_name(code: str) -> str:
    code = (code or "en").lower()
    latin = {"hi-latn": "Hinglish (Hindi written in Latin letters)", "mr-latn": "Marathi written in Latin letters"}
    return latin.get(code) or LANGUAGES.get(code.split("-")[0], "English")


def system(look: Look, facts_text: str, language: str = "en", *, message: str = "", can_ask: bool = True,
           photo: bool = False, plan_card: bool = False) -> str:
    """[plan_card]: this answer hands over a plan that the app draws."""
    rules = [LENGTH[look.depth]]
    if look.emergency:
        rules = ["Two to four short sentences.", EMERGENCY]
    elif plan_card:
        rules = list(PLAN_CARD)
    else:
        about = ABOUT.get(look.intent)
        if about:
            rules.append(about.replace("{ask}", " with ask_user (share the ticket, add it directly, type the details)"
                                       if can_ask else ""))
        if photo:
            rules.append("They sent a photo: say what it shows first and how sure you are. Prices in it: read every item and call "
                         "price_check. Text in it: give the sense, not a word by word reading.")
    train = _RAIL.search(message) or ("train" in facts_text and (
        look.intent in ("trip", "trouble") or not look.known or _ABOARD.search(message)))
    if train and not look.talk and not look.emergency:
        rules.append(rail_rules.said())
    return SYSTEM.format(facts=facts_text, rules="\n".join(rules), language=language_name(language),
                         whole=WHOLE_PLAN if plan_card and not look.emergency else WHOLE,
                         close="" if look.talk or look.emergency else NEXT)


_NEXT_LINE = re.compile(r"\n?\s*\**\s*NEXT\s*:\**\s*(.*)\s*$", re.S)


def split_next(text: str) -> tuple[str, list[str]]:
    """(the answer, the questions it proposes to ask next)."""
    m = _NEXT_LINE.search(text or "")
    if not m:
        return (text or "").strip(), []
    said = m.group(1)
    asks = [re.sub(r"^[\s\-*\d.)\"\[{]+|[\s\"*\]}]+$", "", x) for x in re.split(r"[|\n]" if "|" in said else r"[,\n]", said)]
    return text[:m.start()].strip(), [a for a in asks if 2 < len(a) <= 60][:3]


_FAKE_LINK = re.compile(r"!?\[([^\]]+)\]\((?!https?://|tel:|geo:)[^)]*\)")
_TOOL_TALK = re.compile(r"^\W*(?:app_action|trip_change|trip_read|ask_user|open_screen|search_guide|nearby|safe_route|profile_change)\b.*$\n?", re.M)


def clean(text: str) -> str:
    """Without what small models sometimes add: links that lead nowhere, tool calls written as text, headings."""
    t = _TOOL_TALK.sub("", _FAKE_LINK.sub(r"\1", text or ""))
    return re.sub(r"^#{1,6}[ \t]+(.+)$", r"**\1**", t, flags=re.M)


def tidy(text: str) -> str:
    return re.sub(r"\n{3,}", "\n\n", clean(text)).strip()
