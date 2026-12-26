"""The chat agent's tools: declarations for the model and what each one does.

Each tool returns a compact result for the model (what it needs to write two or three sentences) and adds cards
(blocks), buttons (actions) and sources to the turn. Cards are built from the data, so prices, timings, phone
numbers and distances shown to the traveller never come from the model's memory.
"""
from __future__ import annotations

import asyncio
import logging
import re
import time
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from typing import Any, Optional, Union

from sqlalchemy import func, select, text
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import in_use, km, norm
from ..geo import names
from ..geo.names import same_place as _same_place
from ..flex import wish
from ..kb import build as kb_build
from ..kb import guide, serves
from ..kb.guide import SERVICE
from ..me import likes
from ..me.state import State
from ..me.taste import Taste
from ..models import City, Event, Fact, Place
from ..signals import zones as zone_mod
from ..signals.taxonomy import CATEGORIES
from ..trips.plan import Plan, day_of
from ..web.search import web_search
from .. import near, trace
from . import blocks, live, memory, thread, whereabouts
from . import day_plan as plans_of_a_day

logger = logging.getLogger(__name__)
IST = timezone(timedelta(hours=5, minutes=30))
LEVELS = ["clear", "caution", "avoid", "danger"]
ACTIONS = ["call", "open_map", "add_to_trip", "reminder", "place_reminder", "share_location", "show_sos", "open_screen"]
# How close counts as "there" for a place reminder (the app draws these as choices).
REACH = ["place", "area", "city"]
# Screens of the app a button can open (the app maps each to its route; "guide" and "arrival" take a city).
SCREENS = {
    "home": "Home: safety score, what matters now, the trip today",
    "trip": "the trip day by day: journeys, stays, places, what needs a look",
    "trip_import": "add tickets, bookings, photos, notes or a voice note to the trip",
    "guides": "the offline city guides on the phone",
    "guide": "one city's offline guide (give city)",
    "arrival": "the first hour in a city: getting out, SIM, cash, help numbers (give city)",
    "map": "the map with risk zones and the route",
    "groups": "travel groups and their live map",
    "chats": "conversations with people",
    "sos": "SOS",
    "walk_me_home": "check-in timer for a walk or ride back: Saarthi asks at the set time and tells the chosen group "
                    "where the traveller is only if they do not answer",
    "help": "help hub: helplines, the nearest hospital, police and pharmacy, and steps when a passport, phone or "
            "wallet is lost, after a scam, an injury, harassment or a road accident",
    "ride_check": "share a cab, auto or bike taxi's number plate (read from a photo) and destination with a group, "
                  "who also hear when the traveller arrives",
    "share_location": "share live location with someone",
    "mesh": "Bluetooth SOS between phones, without network",
    "medical": "medical records and their summaries",
    "emergency_profile": "emergency contacts and health notes that helpers see",
    "safety_settings": "protection, check-ins and alerts",
    "permissions": "location, notification and Bluetooth permissions",
    "privacy": "what is shared and with whom",
    "saarthi_settings": "what Saarthi remembers and what the chat may use",
    "tastes": "what Saarthi thinks they like, each with its reason, to change or delete",
    "offline_models": "the offline assistant that works without internet",
    "storage": "space used by guides, maps and models",
    "profile": "the traveller's profile",
    "update": "app update",
}
PROFILE_WHAT = ["contact", "health"]
ASK_DO = ["share_ticket", "add_trip_item", "open_screen", "reply"]
TRIP_MODES = ["flight", "train", "bus", "cab", "own_car", "own_bike", "rental", "auto", "metro", "ferry", "walk",
              "other"]


@dataclass
class Ctx:
    s: AsyncSession
    user_id: str                           # a hash: whose chat rows and memory these are
    account_id: str = ""                   # the account itself: whose trip it is
    use_trip: bool = True                  # the traveller lets the chat use their trip plans
    plan: Optional[Plan] = None            # their trip, once read (my_plan)
    lat: Optional[float] = None
    lng: Optional[float] = None
    accuracy_m: Optional[int] = None
    pos_age_s: Optional[int] = None        # seconds since the phone was at lat, lng; None: the app did not say
    city: Optional[City] = None            # where the traveller is (from their location or the city they shared)
    city_age_s: Optional[int] = None       # seconds since the phone was in the shared city
    trip: list[dict] = field(default_factory=list)
    health: list[str] = field(default_factory=list)
    language: str = "en"
    now: datetime = field(default_factory=lambda: datetime.now(IST))
    phone: dict = field(default_factory=dict)          # what is on the phone (guides, offline model, contacts)
    guide: Optional[Place] = None                      # the place Saarthi is guiding the traveller around
    guide_stop: Optional[int] = None                   # the tour stop they are at
    blocks: list[dict] = field(default_factory=list)
    actions: list[dict] = field(default_factory=list)
    sources: list[dict] = field(default_factory=list)
    used: list[str] = field(default_factory=list)
    places: dict[int, Place] = field(default_factory=dict)
    can_do: set[str] = field(default_factory=set)      # what this app carries out by itself (app_action kinds)
    can_ask: bool = False                              # this app draws questions with buttons (ask_user)
    can_locate: bool = False                           # this app says where it is when it is asked to (whereabouts.missing)
    heard: list[str] = field(default_factory=list)     # their own messages of this chat, the new one last
    around: str = ""                                   # the landmark and the town the first look read in the message
    about: str = ""
    last_day: Optional[dict] = None                    # the newest day plan of this chat, as it stands on their screen (day_plan.py)
    shown: list[dict] = field(default_factory=list)    # the cards of the last answers, the newest first (thread.cards)
    draws_plan: bool = False                           # this app draws a plan with its own map and puts it into the trip
    draws: Optional[set[str]] = None                   # the cards this app draws; None: all of them
    in_english: str = ""                               # what they asked for, in English, from the first look
    about_them: dict[str, str] = field(default_factory=dict)       # what Saarthi remembers, by kind (memory.KEYS)
    taste: Optional[Taste] = None          # what they like, from what they did (me/likes.py)
    wants: set[str] = field(default_factory=set)       # the reminder this message asks for (claims.wants)
    me: Optional[State] = None                         # where they are and what they are doing (intel/me), once known
    did: set[str] = field(default_factory=set)         # what was really done in this turn
    offered: set[str] = field(default_factory=set)     # what waits for a tap: a button or a preview

    def add_block(self, b: dict) -> None:
        if all(x["id"] != b["id"] for x in self.blocks):
            self.blocks.append(b)


def _s(desc: str, **props) -> dict:
    """An OpenAPI object schema; a property named with a trailing _ is required."""
    req = [k.rstrip("_") for k in props if k.endswith("_")]
    return {"type": "object", "description": desc,
            "properties": {k.rstrip("_"): v for k, v in props.items()}, **({"required": req} if req else {})}


STR = {"type": "string"}
NUM = {"type": "number"}

DECLARATIONS = [
    {"name": "search_guide", "description": "Search the city guide: places, timings, tickets, food, getting around, "
     "customs, scams and safety tips. Use it for any question about a city or what to do there.",
     "parameters": _s("", query_={**STR, "description": "what to look for, in English"},
                      city={**STR, "description": "city name; empty means where the traveller is"})},
    {"name": "place_info", "description": "Everything known about one place (a sight, temple, park, station...): "
     "summary, tickets, hours, time needed, best time, tips, warnings, with dates and sources.",
     "parameters": _s("", name_=STR, city=STR)},
    {"name": "nearby", "description": "What is really close to the traveller now, with the walk, opening, phone and rating. "
     "For anything they look for around them: medical shop, hospital, police, ATM, toilets, water, petrol, EV charging, "
     "vegetarian food, tea, hotel, luggage storage, laundry, bus stop, station, sights, or their own words (masala dosa, "
     "optician, gurdwara).",
     "parameters": _s("", kind_={**STR, "description": "what they look for, a few words in English"},
                      around={**STR, "description": "only a place, street, station or other town they named themselves, e.g. Charminar, "
                              "Hyderabad. Leave it out for what is close to them; never the town they are in, never your own guess"},
                      closest={"type": "boolean", "description": "true: only the way there counts; false: a good one close by"},
                      radius_km=NUM)},
    {"name": "safety_check", "description": "Safety now around the traveller or a named place: risk zones (caution, "
     "avoid, danger) with reasons and when they matter, and recent incidents in the city.",
     "parameters": _s("", place={**STR, "description": "a place or area; empty means where the traveller is"},
                      city=STR)},
    {"name": "weather", "description": "Weather now and for the next 12 hours, with air quality; with trip, the coldest, warmest and wettest it "
     "gets in each town of their trip on their own days (up to ten days ahead).",
     "parameters": _s("", place={**STR, "description": "a place or city; empty means where the traveller is"},
                      trip={"type": "boolean", "description": "true: the towns of their trip, for what to pack or wear"})},
    {"name": "web_search", "description": "Search the web for what the guide does not cover: news, events, "
     "current closures, opening of new places. Prefer search_guide for city knowledge.",
     "parameters": _s("", query_=STR, recent={"type": "boolean", "description": "only the last week"})},
    {"name": "plan_day", "description": "Work out a day (or up to five) in a town, shown as a card they can put into their trip: "
     "the best places that are open then, in a sensible order with times, ways, meals, the weather and what their trip holds that "
     "day. Every parameter is optional: give only what they said. To change the plan on their screen call it again with the change.",
     "parameters": _s("", places={"type": "array", "items": STR, "description": "only places they named, or that must stay; the "
                                  "others are chosen for them"},
                      city=STR, date={**STR, "description": "YYYY-MM-DD"}, days={**NUM, "description": "how many days, 1 to 5"},
                      start={**STR, "description": "HH:MM"}, end={**STR, "description": "HH:MM"},
                      pace={**STR, "enum": ["easy", "normal", "full"]},
                      wishes={**STR, "description": "what the day should be about, in English: temples, street food, sunset"},
                      without={"type": "array", "items": STR, "description": "places they do not want or have seen"},
                      stay={"type": "array", "items": STR, "description": "how long they want to be somewhere, in minutes: 'Old Fort 120'"},
                      keep_order={"type": "boolean", "description": "true: exactly these places in this order"},
                      whole_trip={"type": "boolean", "description": "true: all days of the trip in their plan, each in its own town"})},
    {"name": "best_plans", "description": "Ready day plans of a town with their stops, hours, whether today is a good day for them, and what the "
     "tours and day cars sold there cost. For questions about sightseeing tours, packages, a cab for the day, or which plan is best; "
     "plan_day works out a day of their own.",
     "parameters": _s("", city={**STR, "description": "empty means the town they are in"})},
    {"name": "checklist", "description": "Show an editable checklist (packing, documents, things to do). Before a packing list for their trip "
     "call weather with trip, and pack for its coldest night and its rain.",
     "parameters": _s("", title_=STR, items_={"type": "array", "items": STR})},
    {"name": "phrase_card", "description": "Show big text in the local language for the traveller to show someone "
     "(a driver, a shopkeeper). You write the translation in the local script.",
     "parameters": _s("", english_=STR, local_text_=STR, language_=STR,
                      transliteration={**STR, "description": "in Latin letters, for reading aloud"})},
    {"name": "fare_check", "description": "Is a ride's price fair? The fair range for an auto, taxi or bike taxi "
     "between two places (road distance, the state's meter fare, the night rate) and a verdict on a quoted price. "
     "Use it whenever the traveller mentions a fare, a quote or asks what a ride should cost.",
     "parameters": _s("", mode_={**STR, "enum": ["auto", "taxi", "bike_taxi"]},
                      to_={**STR, "description": "where they are going"},
                      origin={**STR, "description": "where from; empty means where the traveller is"},
                      quoted={**NUM, "description": "the price asked, in rupees"}, city=STR)},
    {"name": "price_check", "description": "Are these prices fair? For a photo (or a list) of a menu, a price board, "
     "a ticket counter or a shop's rates: read every item and price from the photo yourself and pass them; each comes "
     "back with the usual range in this city for that kind of place and a verdict, shown as a card. Use it whenever "
     "a photo shows prices or the traveller asks if something costs too much.",
     "parameters": _s("", items_={"type": "array", "items": {"type": "object", "properties": {
                          "name": STR, "price": {**NUM, "description": "rupees"}}, "required": ["name", "price"]}},
                      kind_={**STR, "enum": ["menu", "tickets", "shop", "rates"]},
                      venue={**STR, "description": "the kind of place, e.g. cafe at a viewpoint, roadside stall"},
                      place={**STR, "description": "for tickets: the attraction's name"}, city=STR)},
    {"name": "safe_route", "description": "The safest way to walk or drive somewhere: the ways there compared by the "
     "risk zones they pass at that hour (with a detour around an avoid or danger zone when there is one), with time "
     "and distance, drawn on a map. Use it for 'how do I get to', 'is it safe to walk to', 'best way back'.",
     "parameters": _s("", to_={**STR, "description": "where they are going"},
                      origin={**STR, "description": "where from; empty means where the traveller is"},
                      mode={**STR, "enum": ["walk", "drive", "two_wheeler"]},
                      when={**STR, "description": "HH:MM today if not now (for a walk back later)"}, city=STR)},
    {"name": "remember", "description": "Keep a lasting preference the traveller stated about themselves, so later "
     "answers fit (diet, pace, budget, interests, mobility, language, travelling_with, avoid). It is added to what is known.",
     "parameters": _s("", key_={**STR, "enum": list(memory.KEYS)}, value_={**STR, "description": "a few words, in English"},
                      instead={"type": "boolean", "description": "true when it corrects what was known before"})},
    {"name": "forget", "description": "Delete something remembered about the traveller (key, or 'all').",
     "parameters": _s("", key_=STR, what={**STR, "description": "only this one thing of that kind, e.g. forts"})},
    {"name": "trip_read", "description": "The traveller's trip plan: each travel leg with how they travel (train, "
     "bus, flight, own car or bike, cab...), stays and visits, with item ids, dates and times, and what needs sorting "
     "out (nights without a stay, clashes, tight connections, places closed that day). Read it before answering "
     "about or changing their trip.", "parameters": _s("")},
    {"name": "trip_change", "description": "Propose changes to the trip plan: add, change or remove legs, stays and "
     "visits. The traveller sees a preview of every change and keeps it with one tap; nothing changes before. Use "
     "ids from trip_read to change or remove. Dates YYYY-MM-DD, times YYYY-MM-DDTHH:MM local. The whole trip or the rest of it moves "
     "by some days (postponed, a day early, leaving later): move, not one change for each.",
     "parameters": _s("", summary_={**STR, "description": "what the change does, as something to do: 'Add the morning train to Agra', never 'Added'"},
                      changes={"type": "array", "items": {"type": "object", "properties": {
                          "op": {**STR, "enum": ["add", "update", "remove"]},
                          "id": {**STR, "description": "item id, for update and remove"},
                          "kind": {**STR, "enum": ["travel", "stay", "visit"]},
                          "place": {**STR, "description": "stay or visit: the place's name"},
                          "city": STR,
                          "mode": {**STR, "enum": TRIP_MODES},
                          "from": {**STR, "description": "travel: where from"},
                          "to": {**STR, "description": "travel: where to"},
                          "start": STR, "end": STR, "carrier": STR, "number": STR, "ref": STR, "notes": STR,
                          "status": {**STR, "enum": ["confirmed", "waitlist", "rac", "cancelled", "tentative"],
                                     "description": "of a ticket; waitlist when even one of several still waits"},
                          "seat": {**STR, "description": "class, coach and berths, or who has what: '2 confirmed, 1 WL 4'"},
                          "price": {**NUM, "description": "rupees they pay in all: per head times the travellers"}},
                          "required": ["op"]}},
                      move={"type": "object", "properties": {
                          "days": {"type": "integer", "description": "whole days: 2 later, -1 earlier"},
                          "from_day": {**STR, "description": "the first day that moves, as it stands in the plan now; leave out for everything ahead"},
                          "to_day": {**STR, "description": "the last day that moves, when the days after it stay"},
                          "booked_too": {"type": "boolean", "description": "true only when they say that tickets and bookings were changed as well"}},
                          "required": ["days"]},
                      day_plan={"type": "boolean", "description": "true: put the whole day plan on their screen into the trip"})},
    {"name": "app_action", "description": "Offer a button the traveller can tap: call a number, open the map, add a "
     "place to their trip, set a reminder at a time (reminder: date, time or minutes, note) or on reaching a place "
     "(place_reminder: note, place and/or city, reach = place for a shop or gate, area for about 1 km, city when "
     "entering the city; alarm true when they want it to ring; 'my hotel' or 'the station' is found in their plan). "
     "asked = true when the traveller asked for the reminder: it is then set at once, and the answer says so. "
     "Also: share live location, open the SOS screen, or open "
     "any screen of the app "
     "(open_screen with screen: " + "; ".join(f"{k} = {v}" for k, v in SCREENS.items()) + "). Except for a "
     "reminder they asked for, nothing happens until they tap it.",
     "parameters": _s("", kind_={**STR, "enum": ACTIONS}, label_={**STR, "description": "button text, 2-4 words"},
                      number=STR, place=STR, date=STR, time=STR,
                      minutes={**NUM, "description": "reminder: this many minutes from now"},
                      before_minutes={**NUM, "description": "reminder: this many minutes before date and time, e.g. 60 with "
                                      "the train's departure for 'an hour before my train'"}, note=STR,
                      screen={**STR, "enum": list(SCREENS)}, city=STR,
                      reach={**STR, "enum": REACH}, alarm={"type": "boolean"}, asked={"type": "boolean"})},
    {"name": "ask_user", "description": "Show one question with two to four buttons, when their answer decides what happens "
     "next or something of theirs is missing, such as a journey that is not in the plan. Buttons do things: share_ticket (they "
     "share the ticket or booking and Saarthi reads it), add_trip_item (opens the trip editor, filled with what you know), "
     "open_screen, reply (sends its label as their answer). Not for what you can answer or assume yourself.",
     "parameters": _s("", question_={**STR, "description": "short, in their language"},
                      options_={"type": "array", "items": {"type": "object", "properties": {
                          "label": {**STR, "description": "2 to 4 words"}, "do": {**STR, "enum": ASK_DO},
                          "screen": {**STR, "enum": list(SCREENS)},
                          "kind": {**STR, "enum": ["travel", "stay", "visit"]}, "mode": {**STR, "enum": TRIP_MODES},
                          "from": STR, "to": STR, "place": STR, "city": STR,
                          "start": {**STR, "description": "YYYY-MM-DD or YYYY-MM-DDTHH:MM"}, "end": STR, "number": STR},
                          "required": ["label", "do"]}})},
    {"name": "start_tour", "description": "Offer Saarthi's guided tour of a museum, fort, temple, church, garden, "
     "viewpoint or other sight: stops in visiting order, what to look for, stories read aloud, and a guide to ask. "
     "Use it when the traveller wants a guide, is at such a place, or asks to be shown around.",
     "parameters": _s("", place_={**STR, "description": "the place's name"}, city=STR)},
    {"name": "make_media", "description": "A story, a post, a short film or a trip book of their trip, one of its days, a town or a place, made on their "
     "phone out of their own photos. For whoever wants to show or share where they have been: a status, reel, video, collage, picture with a "
     "caption, a map of the trip. Give only what they said; the phone chooses the photos and the look. Nothing is posted by itself. Not for the legend or "
     "history of a place.",
     "parameters": _s("", kind_={**STR, "enum": list(wish.KINDS), "description": "story: upright picture (story, status); post: picture for "
                                 "the feed; film: it moves (video, reel, or a length in seconds was named); book: pages of the whole trip as a PDF "
                                 "to print or keep (photo book, album)"},
                      day={**STR, "description": "YYYY-MM-DD, when it is about one day"},
                      place={**STR, "description": "the sight or town it is about"},
                      trip={**STR, "description": "name of an earlier trip; empty for the one that is on or the last one"},
                      style={**STR, "enum": list(wish.STYLES), "description": "only when they describe the look: "
                             + "; ".join(f"{k} = {v}" for k, v in wish.STYLES.items())},
                      mood={**STR, "enum": list(wish.MOODS)},
                      people={**STR, "enum": list(wish.PEOPLE), "description": "none: without faces; us: they want to be in it"},
                      focus={**STR, "enum": list(wish.FOCUS), "description": "what the photos should show, when they said it"},
                      seconds={**NUM, "description": "length of the film, when they said it"},
                      title={**STR, "description": "the title they gave it"},
                      words={**STR, "description": "a line written on it, at most 60 characters, only when they gave or asked for one"},
                      pace={**STR, "enum": list(wish.PACES), "description": "now: they are in a hurry; best: they said they can wait"})},
    {"name": "profile_change", "description": "Propose changes to the traveller's emergency profile: add or remove "
     "an emergency contact (name, phone, relation) or a health note (a condition, allergy or medicine) that "
     "helpers and SOS responders see. The traveller sees a preview and keeps it with one tap; nothing changes "
     "before. Only for what the traveller asked for in this conversation.",
     "parameters": _s("", summary_={**STR, "description": "what the change does, in a few words"},
                      changes_={"type": "array", "items": {"type": "object", "properties": {
                          "op": {**STR, "enum": ["add", "remove"]},
                          "what": {**STR, "enum": PROFILE_WHAT},
                          "name": {**STR, "description": "contact: their name"},
                          "phone": {**STR, "description": "contact: their number"},
                          "relation": {**STR, "description": "contact: mother, friend, colleague..."},
                          "text": {**STR, "description": "health: the note, a few words"}},
                          "required": ["op", "what"]}})},
]


# What to take along: "kya leke jau", "kaunse kapde", "पैकिंग".
PACKING = (r"\b(?:pack(?:ing|ed)?|carry|bring|luggage|clothes|jackets?|sweaters?|umbrella|sa+ma+n|kapd[ae]|lek[ae]r? (?:ja+\w*|cha\w*)|le ja+\w*)\b"
           r"|पैक|सामान|कपड़े|ले(?:कर|के) जा")
_ASKS = {k: re.compile(rx, re.I) for k, rx in {
    "price_check": r"price|cost|₹|\brs\b|rupee|expensive|overcharg|menu|bill|cheat|worth",
    "profile_change": r"contact|allerg|medic|condition|health|blood|asthma|diabet",
    "checklist": rf"\b(?:lists?|check ?list)\b|{PACKING}",
    "phrase_card": r"\b(?:say|tell (?:him|her|them|the)|translat\w*|language|phrase|speak|word for|write|show (?:him|her|them|the))\b",
    "forget": r"\b(?:forget|delete|remove|clear)\b|भूल",
    "fare_check": r"fare|\bautos?\b|\bcabs?\b|taxi|rickshaw|uber|\bola\b|rapido|₹|\brs\b|rupee",
    "start_tour": r"guide|tour|show (?:me|us) around|story|history",
    "best_plans": r"\b(?:packages?|sight ?seeing|day (?:tours?|trips?)|(?:bus|city|local|half|full|one|1)[ -](?:day )?tours?|tour operators?|(?:ready|best) (?:day )?plans?"
                  r"|(?:cab|taxi|car|jeep|auto|driver) (?:for|hire)\b.{0,20}\bday|(?:kstdc|ttdc|mtdc|ktdc|hptdc|rtdc|gtdc|tourism (?:dept|department|corporation)))\b",
    "make_media": r"\b(?:(?<!tell me a )(?<!tell me the )stor(?:y|ies)(?! (?:behind|of) (?:this|that|the) (?!trip|day|journey|tour|week))|status|reels?|videos?|films?|movie|clips?|collage|posts?|insta\w*|whatsapp|photos?|pics?|pictures?|memories|"
                  r"albums?|captions?|postcard|(?:scrap|trip|travel|photo|memory) ?book|(?:book|pdf) (?:of|from) (?:my|our|the|this)|(?:into|as) an? (?:book|pdf)|magazine|share (?:my|our|the|this) (?:trip|day|journey)|show off|flex)\b"
                  r"|फोटो|फ़ोटो|वीडियो|विडियो|स्टोरी|रील|புகைப்பட|வீடியோ|ఫోటో|వీడియో|ഫോട്ടോ|ফটো|ভিডিও",
}.items()}
_FOR = {
    "price_check": ("trouble",), "profile_change": ("do", "app"), "checklist": ("plan", "do", "trip"),
    "phrase_card": ("way", "trouble", "do"), "forget": (), "fare_check": ("way", "plan", "trouble"), "start_tour": ("idea", "do"),
    "best_plans": (), "make_media": (),
    "safe_route": ("way", "near", "safety", "plan", "trouble", "idea"), "plan_day": ("plan", "idea", "trip", "trouble"),
}


# Ticket and running status: nobody can look them up here (rail/rules.py says where they can). Searching the web for them only
# costs time and finds somebody else's train.
LIVE_RAIL = re.compile(
    r"\bpnr\b|पीएनआर|\b(?:running|live) status\b|\bwhich platform\b|\b(?:my|our|this|meri|mera|hamari|apni) (?:train|ticket|gaadi|gadi)\b"
    r".{0,40}\b(?:late|delay\w*|on time|confirm\w*|platform|where|kahan?|kitni)\b|(?:ट्रेन|गाड़ी|टिकट).{0,30}(?:लेट|कन्फर्म|कंफर्म|प्लेटफ)", re.I)


def declared(ctx: Ctx, look, message: str, *, image: bool = False) -> list[dict]:
    """The tools this message can need: a short list is read faster and chosen from better than all of them."""
    def needed(n: str) -> bool:
        if n == "web_search" and LIVE_RAIL.search(message):
            return False
        if n == "ask_user":
            return ctx.can_ask
        if n == "make_media" and ctx.draws is not None and n not in ctx.draws:         # an app before 4.0 cannot make one
            return False
        return not look.known or image or n not in _FOR or look.intent in _FOR[n] or bool(n in _ASKS and _ASKS[n].search(message))
    return [d for d in DECLARATIONS if needed(d["name"])]


# ------------------------------------------------------------------------------------------------ lookups

async def find_city(ctx: Ctx, name: Optional[str]) -> Optional[City]:
    if not name or not name.strip():
        if whereabouts.town_is_current(ctx):
            return ctx.city
        name = whereabouts.here_name(ctx, ctx.now.date())     # not a town they left hours ago: where the plan has them
        if name is None:
            return None
    n = norm(name)
    if ctx.city and n in {norm(a) for a in [ctx.city.name, *(ctx.city.aliases or [])]}:
        return ctx.city
    rows = (await ctx.s.execute(select(City).where(City.kind != "destination_area"))).scalars().all()
    exact = [c for c in rows if n in {norm(a) for a in [c.name, *(c.aliases or [])]}]
    if exact:
        return max(exact, key=lambda c: (c.kb_version or 0, c.trip_count or 0))
    close = [c for c in rows if len(n) >= 4 and any(n in norm(a) or norm(a) in n for a in [c.name, *(c.aliases or [])]
                                                     if len(norm(a)) >= 4)]
    return close[0] if close else None


async def find_place(ctx: Ctx, name: str, city: Optional[City] = None, *, sure: bool = False) -> Optional[Place]:
    """The place of our own map that they mean. [sure]: only one that goes by this name, not the most similar one."""
    q = (name or "").strip()
    if len(q) < 3:
        return None
    where = "city_id = :c AND " if city else ""
    row = (await ctx.s.execute(text(
        f"SELECT id, name, similarity(lower(name), lower(:q)) AS sim FROM places WHERE {where}status = 'active' AND "
        "(similarity(lower(name), lower(:q)) > 0.3 OR lower(name) LIKE '%' || lower(:q) || '%') "
        "ORDER BY sim DESC, popularity DESC LIMIT 5"), {"q": q, **({"c": city.id} if city else {})})).all()
    if sure:
        towns = [city.name, *(city.aliases or [])] if city else []
        row = [r for r in row if _same_place(f"{q}, {city.name}" if city else q, r.name, *towns)]
    if not row:
        return None
    best = [r for r in row if r.sim >= row[0].sim - 0.05]
    places = [await ctx.s.get(Place, r.id) for r in best]
    if ctx.lat is not None and len(places) > 1:
        places.sort(key=lambda p: km(ctx.lat, ctx.lng, p.lat, p.lng) if p.lat is not None else 1e9)
    p = places[0]
    ctx.places[p.id] = p
    return p


async def my_plan(ctx: Ctx) -> Optional[Plan]:
    """The traveller's trip, read once a turn. None when they keep it out of the chat, or it cannot be read."""
    if not ctx.use_trip:
        return None
    if ctx.plan is None:
        from ...routers.trip_v2 import load_for
        try:
            ctx.plan = await load_for(ctx.account_id)
        except Exception as exc:  # noqa: BLE001 - an answer without the plan is better than none
            logger.warning("chat: the plan could not be read: %s", exc)
    return ctx.plan


NOT_SHARED = "They have not let Saarthi's chat use their trip plans. They can allow it in Saarthi settings (saarthi_settings)."


async def _facts(ctx: Ctx, place_id: Optional[int] = None, city_id: Optional[int] = None, limit: int = 15) -> list[Fact]:
    q = select(Fact).where(Fact.status.in_(["active", "conflicting"]))
    q = q.where(Fact.place_id == place_id) if place_id else q.where(Fact.city_id == city_id)
    return list((await ctx.s.execute(q.order_by(Fact.confidence.desc()).limit(limit))).scalars().all())


def _cite(ctx: Ctx, facts: list[Fact]) -> None:
    for f in facts:
        for c in (f.citations or [])[:1]:
            if c.get("url"):
                ctx.sources.append({"title": c.get("label") or "Source", "url": c["url"], "kind": c.get("kind"),
                                    "at": c.get("at"),
                                    "seen": f.observed_at.strftime("%b %Y") if f.observed_at else None})


def _fact_text(f: Fact) -> str:
    when = f" (as of {f.observed_at:%b %Y})" if f.observed_at else ""
    flag = " [sources disagree]" if f.status == "conflicting" else ""
    return f"{f.text}{when}{flag}"


def _point(ctx: Ctx, place: Optional[Place], city: Optional[City]) -> Optional[tuple[float, float, str]]:
    if place and place.lat is not None:
        return place.lat, place.lng, place.name
    if city and (not ctx.city or city.id != ctx.city.id or ctx.lat is None):
        return city.lat, city.lng, city.name
    if ctx.lat is not None:
        return ctx.lat, ctx.lng, (ctx.city.name if ctx.city else "your location")
    if city:
        return city.lat, city.lng, city.name
    return None


# --------------------------------------------------------------------------------------------------- tools

async def t_search_guide(ctx: Ctx, query: str, city: Optional[str] = None) -> dict:
    c = await find_city(ctx, city)
    if city and not c:
        return {"note": f"No guide for {city} yet. Use web_search."}
    if c and not c.kb_version and kb_build.set_aside(c):
        return {"city": c.name, "note": "There is no guide for this town. Use web_search."}
    if c and not c.kb_version and not in_use(c):
        return {"city": c.name, "note": "No guide: guides are written for towns on somebody's trip; it is written once this "
                                        "town is added to the trip. Use web_search."}
    if c and not c.kb_version:
        await kb_build.want(c.id)
        return {"city": c.name, "note": "The guide for this city is still being prepared. Use web_search, and say so."}
    res = await guide.search(ctx.s, c.id if c else None, query, k=5)
    if not res:
        return {"city": c.name if c else None, "passages": [], "note": "Nothing in the guide; try web_search."}
    for top in res[:4]:
        p = await ctx.s.get(Place, top["place_id"]) if top["kind"] == "place" and top.get("place_id") else None
        if p:
            ctx.places[p.id] = p
            ctx.add_block(blocks.place_card(p, await _facts(ctx, place_id=p.id, limit=6)))
    ids = [i for r in res[:3] for i in (r.get("fact_ids") or [])][:12]
    if ids:
        _cite(ctx, list((await ctx.s.execute(select(Fact).where(Fact.id.in_(ids)))).scalars().all()))
    return {"city": c.name if c else None,
            "passages": [{"title": r["title"], "text": r["text"][:700]} for r in res]}


async def t_place_info(ctx: Ctx, name: str, city: Optional[str] = None) -> dict:
    c = await find_city(ctx, city)
    p = await find_place(ctx, name, c) or (await find_place(ctx, name) if c else None)
    if not p:
        return {"found": False, "note": f"{name} is not in the guide. Try search_guide or web_search."}
    facts = await _facts(ctx, place_id=p.id, limit=15)
    if ctx.account_id and named_by_them(ctx, p.name):
        likes.behind(likes.heard(ctx.account_id, [("asked", serves.of(p), p.name, p.id)]))
    ctx.add_block(blocks.place_card(p, facts[:6]))
    _cite(ctx, facts[:4])
    card = (p.details or {}).get("card") or {}
    out = {"name": p.name, "category": p.category, "summary": card.get("summary") or p.summary,
           "card": {k: card.get(k) for k in ("tickets", "hours", "time_needed", "best_time", "how_to_reach")
                    if card.get(k)},
           "facts": [_fact_text(f) for f in facts]}
    if ctx.lat is not None and p.lat is not None:
        out["distance_km"] = round(km(ctx.lat, ctx.lng, p.lat, p.lng), 1)
    return out


NONE_NEAR = (" Say so, that the button under the answer looks further away in Google Maps, and one thing that helps meanwhile "
             "(who to ask, what does instead). Name no place, price or distance: none is known.")


@dataclass
class Middle:
    """Where a search starts: where they are ("" as its name), a place they named, or a town as a whole."""
    lat: float
    lng: float
    name: str = ""
    town: bool = False
    asked: bool = True                                 # they named it; False: a town, for want of anything closer
    missed: str = ""                                   # the place they named in this town, which is not on the map


def named_by_them(ctx: Ctx, place: str, kind: str = "") -> bool:
    """Whether they named this place in the chat, or pointed to one. A model also puts one in by itself."""
    if not ctx.heard or (ctx.about and names.plain(place) == names.plain(ctx.about)):
        return True
    now, towns = ctx.heard[-1], [ctx.city.name, *(ctx.city.aliases or [])] if ctx.city else []
    if names.names_it(now, place, kind, towns):
        return True
    if names.near_me(now):
        return False
    if any(c.isalpha() and ord(c) > 0x24F for c in now):       # not to be compared in another script: did the first look read one?
        return not whereabouts.is_here(ctx, ctx.around)
    before = ctx.heard[-3:-1] if ctx.lat is not None else ctx.heard[:-1]
    return names.points_back(now) or any(names.names_it(m, place, kind, towns) for m in before)


async def _middle(ctx: Ctx, around: str, kind: str) -> Union[Middle, dict]:
    """Where to look around, or what to ask them. That is where they are, unless they named a place: a list around any other
    point calls places close that are an hour away."""
    place, _, where = (x.strip() for x in around.partition(","))           # "Charminar, Hyderabad"
    if not whereabouts.is_here(ctx, place):
        if named_by_them(ctx, place, kind):
            if found := await _named_point(ctx, place, where or None):
                return Middle(*found)
            other = await find_city(ctx, where) if where else None
            if other is not None and other.lat is not None:
                return Middle(other.lat, other.lng, other.name, town=True, asked=False, missed=place)
            return {"error": f"{around} was not found on the map. Ask which place they mean, or use search_guide."}
        trace.step("not a place they named", {"around": around})
    if ctx.lat is not None and (ctx.pos_age_s or 0) <= whereabouts.HERE_S:
        return Middle(ctx.lat, ctx.lng)
    if ctx.guide is not None and ctx.guide.lat is not None:                # on a tour of this place
        return Middle(ctx.guide.lat, ctx.guide.lng, ctx.guide.name)
    if whereabouts.town_is_current(ctx) and ctx.city.lat is not None:
        return Middle(ctx.city.lat, ctx.city.lng, ctx.city.name, town=True, asked=False)
    return _where_are_they(ctx)


def _where_are_they(ctx: Ctx) -> dict:
    if ctx.lat is None:
        return {"error": "Their position is not shared for this question. Ask where they are, or to turn on location for Saarthi."}
    return {"error": f"Their position is {whereabouts.ago(ctx.pos_age_s)} old, too old for what is near them now. Ask "
                     "where they are, or ask them to turn on Location and ask again."}


def _from_them(ctx: Ctx, places: list[near.Near], town: bool) -> None:
    """Ways measured from a place they named become ways from there (from the middle of a town they say nothing), and how far
    each is from them is added."""
    here = ctx.lat is not None and (ctx.pos_age_s or 0) <= whereabouts.HERE_S
    for p in places:
        p.from_m, p.from_min = (None, None) if town else (p.distance_m, p.walk_min)
        straight = km(ctx.lat, ctx.lng, p.lat, p.lng) * 1000 if here else 1e9
        known = straight <= 60_000
        p.distance_m, p.walk_min = (int(straight * near.STREETS), near.walk_min(straight)) if known else (None, None)


async def t_nearby(ctx: Ctx, kind: str, radius_km: Optional[float] = None, closest: Optional[bool] = None,
                   around: Optional[str] = None) -> dict:
    mid = await _middle(ctx, (around or "").strip(), kind)
    if isinstance(mid, dict):
        return mid
    if mid.town and not mid.asked:
        key, _ = await near.kind_in_any_language(kind)
        if closest or (key and not near.KINDS[key].good):      # it is about the closest one, and only the town is known
            return {"error": f"{mid.missed} was not found on the map. Ask which place they mean."} if mid.missed else _where_are_they(ctx)
    reach = int(radius_km * 1000) if radius_km else near.reach_of(mid.town and await find_city(ctx, mid.name))
    got = await near.find(ctx.s, mid.lat, mid.lng, kind, limit=8, closest=closest, far_m=reach, whole=mid.town, taste=ctx.taste)
    if not got.places:
        where = mid.name or whereabouts.here_name(ctx, ctx.now.date())
        await t_app_action(ctx, "open_map", "Look in Google Maps", place=f"{got.label} near {where or 'me'}")
        return {"kind": got.label, "places": [], "note": f"None found within {near.distance_text(got.within_m)}."
                + ("" if got.google else " Only Saarthi's own map could be searched.") + NONE_NEAR}
    now, notes = ctx.now.replace(tzinfo=None), []
    rough = (ctx.accuracy_m or 0) > 300
    if mid.name:
        _from_them(ctx, got.places, mid.town)
    for p in got.places if rough else []:
        p.walk_min = None                                      # minutes would say more than is known

    def way(p: near.Near) -> Optional[str]:
        there = f"{near.distance_text(p.from_m, p.from_min)} from {mid.name}" if p.from_m is not None else None
        if p.distance_m is None or not mid.name:
            return there or (near.distance_text(p.distance_m, p.walk_min) if p.distance_m is not None else None)
        return "; ".join(x for x in (there, f"about {near.distance_text(p.distance_m)} from them") if x)
    ctx.add_block(blocks.near_list(got, {"name": mid.name, "town": mid.town} if mid.name else None, rough or bool(mid.name)))
    out = {"kind": got.label, "places": [{k: v for k, v in {
        "name": p.name, "distance": way(p), "open": near.open_text(p, now),
        "rating": f"{p.rating} from {p.ratings} people" if p.rating and p.ratings else None, "phone": p.phone,
        "emergency": "has an emergency ward" if p.emergency else None}.items() if v} for p in got.places[:6]]}
    if mid.missed:
        notes.append(f"{mid.missed} is not on the map: say so.")
    if mid.town:
        notes.append(f"These are the ones people like best in {mid.name} as a whole, not the closest ones: say that.")
        if all(p.distance_m is None for p in got.places):
            notes.append("How far they are is not known: give no distance and call none of them close. Where they are, or a street "
                         "they name, gives the closest.")
    elif mid.name:
        out["measured_from"] = mid.name
        notes.append(f"Say that the distance is from {mid.name}.")
    elif rough or (ctx.pos_age_s or 0) > 600:
        out["position"] = (f"{whereabouts.ago(ctx.pos_age_s or 0)} old, exact to {ctx.accuracy_m or '?'} m: say that the distances are "
                           "only about right")
    if not got.google:
        notes.append("From Saarthi's own map only; there may be closer ones it does not know.")
    if notes:
        out["note"] = " ".join(notes)
    return out


async def t_safety_check(ctx: Ctx, place: Optional[str] = None, city: Optional[str] = None) -> dict:
    c = await find_city(ctx, city)
    p = await find_place(ctx, place, c, sure=True) if place else None
    if place and not p and not c:
        c = await find_city(ctx, place)
    pt = _point(ctx, p, c)
    if not pt:
        return {"error": "No location: ask where the traveller is or which place they mean."}
    lat, lng, label = pt
    at_traveller = ctx.lat is not None and (lat, lng) == (ctx.lat, ctx.lng)
    radius = 2500 if (p or at_traveller) else 6000
    rows = await zone_mod.zones_at(ctx.s, lat, lng, at=datetime.now(timezone.utc), radius_m=radius)
    zones_out, lately, known, top = [], [], [], "clear"
    for z, lvl, d in sorted(rows, key=lambda r: r[2])[:12]:
        if z.kind == "past" and len(lately) < 3:
            lately.append({"title": z.title, "when": zone_mod.days_ago(z.valid_from, datetime.now(timezone.utc)), "distance_m": int(d),
                           "summary": z.summary})
        if z.kind == "note" and len(known) < 2 and z.title not in {x["title"] for x in known}:
            known.append({"title": z.title, "summary": z.summary, "advice": z.advice})
        if not lvl or len(zones_out) >= 8:
            continue
        cat = CATEGORIES.get(z.category)
        zones_out.append({"id": z.id, "level": lvl, "title": z.title, "distance_m": int(d), "whole_town": z.kind == "town",
                          "when": zone_mod.when_text(cat) if cat else None,
                          "reasons": (z.reasons or [])[:2], "advice": z.advice, "icon": cat.icon if cat else "warning",
                          **({"concerns_most": z.who} if z.who else {})})
        here = d <= 50
        eff = lvl if here else ("caution" if LEVELS.index(lvl) >= 2 else lvl)
        if LEVELS.index(eff) > LEVELS.index(top):
            top = eff
    city_row = c or ctx.city
    events = []
    if city_row:
        since = datetime.now(timezone.utc) - timedelta(days=3)
        evs = (await ctx.s.execute(select(Event).where(Event.city_id == city_row.id, Event.status != "refuted",
                                                       Event.last_signal_at > since)
                                   .order_by(Event.severity.desc()).limit(4))).scalars().all()
        events = [{"title": e.title, "status": e.status, "place": e.place_text,
                   "when": e.last_signal_at.astimezone(IST).strftime("%d %b %H:%M")} for e in evs]
    headline = {"clear": f"No active risk zones around {label} right now",
                "caution": f"Take care around {label}", "avoid": f"Parts of {label} are best avoided now",
                "danger": f"Stay away from the marked area near {label}"}[top]
    points = [{"icon": z["icon"], "text": f"{z['title']}" + (f" ({z['when']})" if z.get("when") else "")}
              for z in zones_out[:4]]
    points += [{"icon": "info", "text": f"{x['title']}, {x['when']}: happened once"} for x in lately[:2]]
    points += [{"icon": "info", "text": f"{x['title']}: {x['advice']}"} for x in known[:1]]
    if not points:
        points = [{"icon": "verified_user", "text": "Usual care: keep valuables close, use registered taxis at night."}]
    ctx.add_block(blocks.safety_brief(top, headline, points, zones_out))
    if zones_out:
        ctx.add_block(blocks.map_preview((lat, lng), [{"lat": lat, "lng": lng, "label": label, "icon": "place"}],
                                         zone_ids=[z["id"] for z in zones_out if not z["whole_town"]], title=f"Zones near {label}"))
    return {"where": label, "overall": top, "zones": zones_out, "recent_incidents": events, "happened_once": lately,
            "good_to_know": known,
            "note": "Zones come from news, official alerts and authorities; 'checking' ones are not confirmed. What is in "
                    "happened_once is over: tell it as information, not as a danger. What is in good_to_know can reach anybody "
                    "anywhere: it says nothing about this place."}


def trip_towns(plan: Plan, today: date) -> list[tuple[str, float, float, date, date]]:
    """(name, lat, lng, first day, last day) of the towns of the trip in the next ten days, in their order."""
    out: dict[str, tuple[str, float, float, date, date]] = {}
    for it in sorted((i for i in plan.items if i.start and i.status != "cancelled" and (i.town or i.kind == "stay")), key=lambda i: (i.start, not i.town)):
        sp, a = it.place, day_of(it.start)
        if sp is None or sp.lat is None or a is None:
            continue
        b, name = day_of(it.end) or a, sp.name if it.town else sp.city or sp.name
        if b < today or a > today + timedelta(days=9):
            continue
        near_by = next((k for k, t in out.items() if km(t[1], t[2], sp.lat, sp.lng) <= 12), None)
        if near_by is None:
            out[name] = (name, sp.lat, sp.lng, max(a, today), b)
        else:
            t = out[near_by]
            out[near_by] = (*t[:3], min(t[3], max(a, today)), max(t[4], b))
    return list(out.values())[:8]


async def _trip_weather(ctx: Ctx) -> dict:
    plan = await my_plan(ctx)
    towns = trip_towns(plan, ctx.now.date()) if plan else []
    if not towns:
        return {"error": "No towns with dates in the next ten days are in their trip." if ctx.use_trip else NOT_SHARED}
    out = []
    for (name, _, _, a, b), days in zip(towns, await asyncio.gather(*(live.days(t[1], t[2]) for t in towns))):
        theirs = [w for d, w in days.items() if a.isoformat() <= d <= b.isoformat()]
        cold, warm, wet = ([w[k] for w in theirs if w.get(k) is not None] for k in ("min_c", "max_c", "rain_pct"))
        if cold and warm:
            out.append({"town": name, "from": a.isoformat(), "to": b.isoformat(), "coldest_night_c": round(min(cold)), "warmest_day_c": round(max(warm)),
                        "rain_pct": max(wet or [0])})
    if not out:
        return {"error": "Weather is not available right now."}
    cold = min(out, key=lambda t: t["coldest_night_c"])
    return {"coldest": f"{cold['town']}, {cold['coldest_night_c']} °C at night", "towns": out,
            "note": "Name the coldest town with its night. What to pack is for the whole trip, not for one state or town."}


async def t_weather(ctx: Ctx, place: Optional[str] = None, trip: bool = False) -> dict:
    if trip and not place:
        return await _trip_weather(ctx)
    c = await find_city(ctx, place) if place else None
    p = await find_place(ctx, place, c or ctx.city) if place and not c else None
    pt = _point(ctx, p, c)
    if not pt:
        return {"error": "No location: ask which place."}
    lat, lng, label = pt
    w, aqi = await asyncio.gather(live.weather(lat, lng), live.air(lat, lng))
    if not w:
        return {"error": "Weather is not available right now."}
    ctx.add_block(blocks.weather_strip(label, w, aqi))
    hours = w.get("hours") or []
    rain = max([h.get("rain_pct") or 0 for h in hours] or [0])
    temps = [h["temp_c"] for h in hours if h.get("temp_c") is not None]
    return {"place": label, "now": w["now"], "next_12h": {"min_c": min(temps) if temps else None,
                                                           "max_c": max(temps) if temps else None,
                                                           "max_rain_pct": rain},
            "air": aqi}


async def t_web_search(ctx: Ctx, query: str, recent: bool = False) -> dict:
    res = await web_search(query, n=5, freshness="week" if recent else None)
    items = res.get("results") or []
    if items:
        ctx.add_block(blocks.source_list([{"title": r["title"], "url": r["url"], "kind": "web",
                                           "seen": r.get("published")} for r in items]))
    return {"results": [{"title": r["title"], "snippet": r["snippet"][:400], "site": r["domain"],
                         "published": r.get("published")} for r in items],
            "note": "Web results can be wrong or old; say where a claim comes from."}


def _hhmm(raw: Optional[str], default: str) -> datetime:
    t = re.match(r"^\s*(\d{1,2})(?::(\d{2}))?\s*(am|pm)?\s*$", (raw or default).lower()) or \
        re.match(r"(\d{1,2}):(\d{2})()", default)
    h, m = int(t.group(1)), int(t.group(2) or 0)
    if t.group(3) == "pm" and h < 12:
        h += 12
    return datetime(2000, 1, 1, min(h, 23), min(m, 59))


async def t_checklist(ctx: Ctx, title: str, items: list[str]) -> dict:
    items = [str(i).strip() for i in items or [] if str(i).strip()][:30]
    ctx.add_block(blocks.checklist(title.strip()[:80] or "Checklist", items))
    return {"shown": True, "items": len(items)}


async def t_phrase_card(ctx: Ctx, english: str, local_text: str, language: str,
                        transliteration: Optional[str] = None) -> dict:
    ctx.add_block(blocks.phrase_card(english.strip()[:300], local_text.strip()[:300], language.strip()[:30],
                                     (transliteration or "").strip()[:300] or None))
    return {"shown": True}


async def _spot(ctx: Ctx, name: str, city: Optional[City]) -> Optional[tuple[float, float, str]]:
    """The place they named: on our own map, else on Google's. None when what is found goes by another name: a way to some
    other place, or a list around it, is worse than asking which one they mean."""
    if re.match(r"\s*(?:my|our)\b", name, re.I):          # only their plan knows which one that is
        return None
    towns = [city.name, *(city.aliases or [])] if city else []
    said = f"{name}, {city.name}" if city else name

    def it_is(found: str) -> bool:
        found = re.sub(r"\bRd\b", "Road", re.sub(r"\bSt\b", "Street", found or ""))
        return not re.search(r"[A-Za-z]{2}", name) or _same_place(said, found, *towns)       # other scripts: as it is found
    p = await find_place(ctx, name, city, sure=True)
    if p and p.lat is not None:
        return p.lat, p.lng, p.name
    if city:
        from ..geo import google
        from ..geo.resolve import point_of
        r = await point_of(name, city)
        if r and it_is(r.label):                         # an address has the name of a street or an area, seldom of a shop
            c = r.geom.centroid
            return c.y, c.x, name.strip()
        hits = [g for g in await google.places_near(city.lat, city.lng, 20_000, words=said, by_distance=False) or []
                if it_is(g["name"]) and km(city.lat, city.lng, g["lat"], g["lng"]) <= 40]
        if hits:
            here = (ctx.lat, ctx.lng) if ctx.lat is not None else (hits[0]["lat"], hits[0]["lng"])
            g = min((g for g in hits if g["name"] == hits[0]["name"]), key=lambda g: km(*here, g["lat"], g["lng"]))   # one of a chain
            return g["lat"], g["lng"], g["name"]
    return None


async def t_fare_check(ctx: Ctx, mode: str, to: str, origin: Optional[str] = None, quoted: Optional[float] = None,
                       city: Optional[str] = None) -> dict:
    from .. import fares
    from ..geo.google import road_km

    if mode not in fares.MODES:
        return {"error": "mode must be auto, taxi or bike_taxi"}
    c = await find_city(ctx, city)
    dest = await _plan_point(ctx, to) or _shown_point(ctx, to) or await _spot(ctx, to, c)
    if not dest:
        return {"error": f"Could not find {to}. Ask for a better-known landmark near it."}
    if origin and origin.strip():
        start = await _plan_point(ctx, origin) or _shown_point(ctx, origin) or await _spot(ctx, origin, c)
        if not start:
            return {"error": f"Could not find {origin}."}
    elif ctx.lat is not None:
        start = (ctx.lat, ctx.lng, "Here")
    else:
        return {"error": "Where are they starting from? Ask, or ask them to share their location."}
    a, b = (start[0], start[1]), (dest[0], dest[1])
    road = await road_km(a, b)
    hill = fares.region(c.name if c else None, c.state if c else None)[1]
    km_ = road or fares.straight_km(a, b) * (1.5 if hill else 1.3)
    if km_ < 0.3:
        return {"error": "Those two places are next to each other: walking is quickest."}
    r = fares.check(mode, km_, ctx.now, c.name if c else None, c.state if c else None, quoted)
    tips = []
    if r.get("verdict") in ("a_bit_high", "too_high"):
        tips.append({"icon": "speed", "text": f"Ask for the meter, or offer \u20b9{r['high']}"})
        tips.append({"icon": "phone_android", "text": "Compare on a ride app before you agree"})
    if r["night"]:
        tips.append({"icon": "nights_stay", "text": "Night fare: 1.5 times the day fare, 10 pm to 5 am"})
    if hill and mode == "auto":
        tips.append({"icon": "handshake", "text": "Hill autos rarely run the meter: agree the fare first"})
    if r.get("verdict") == "low":
        tips.append({"icon": "info", "text": "Lower than usual: confirm it is the full fare, not per person"})
    if not road:
        tips.append({"icon": "straighten", "text": "Distance is approximate"})
    ctx.add_block(blocks.fare_check(r, start[2], dest[2], tips[:3]))
    return {**{k: r[k] for k in ("km", "low", "high", "verdict", "over", "night", "basis") if k in r},
            "note": "The card shows the range and tips. Say the verdict in one line; offer a phrase card in the local "
                    "language to ask for the meter or a fair price if they are negotiating."}


async def t_price_check(ctx: Ctx, items: list[dict], kind: str = "menu", venue: Optional[str] = None,
                        place: Optional[str] = None, city: Optional[str] = None) -> dict:
    from .. import prices

    if kind not in prices.KINDS:
        kind = "menu"
    items = [i for i in (items or []) if isinstance(i, dict)][:14]
    if not items:
        return {"error": "No prices were read. Ask for a clearer photo, closer and straight on."}
    c = await find_city(ctx, city)
    official = None
    if kind == "tickets" and place:
        p = await find_place(ctx, place, c)
        card = ((p.details or {}).get("card") or {}) if p else {}
        if card.get("tickets"):
            official = f"{p.name}: {card['tickets']}"
    n = await prices.norms(c.name if c else "", c.state if c else None, kind, venue, [i.get("name", "") for i in items])
    rows = prices.judge(items, n)
    if not rows:
        return {"error": "Could not read the prices. Ask for a clearer photo."}
    summ = prices.summary(rows)
    tips = prices.tips(kind, rows, summ)
    ctx.add_block(blocks.price_check(kind, venue or n.venue or None, rows, summ, tips, official))
    return {"summary": summ, "rows": rows, "official": official,
            "note": "The card shows each price against the usual range. Say the verdict in one line and name the "
                    "item that is most over; if all look fair, say so warmly. Ranges are estimates, not official."}


def _shown_place(ctx: Ctx, name: str) -> Optional[dict]:
    """The place on one of the last cards that goes by this name."""
    here = [ctx.city.name, *(ctx.city.aliases or [])] if ctx.city else []
    known = [p for p in thread.places(ctx.shown) if p.get("lat") is not None]
    return next((p for p in known if norm(p["name"]) == norm(name)), None) or next(
        (p for p in known if re.search(r"[A-Za-z]{2}", name) and _same_place(name, p["name"], *here)), None)


def _shown_point(ctx: Ctx, name: str) -> Optional[tuple[float, float, str]]:
    """Where it is: the very one they saw, not another of that name on the other side of the town."""
    p = _shown_place(ctx, name)
    return (p["lat"], p["lng"], p["name"]) if p else None


async def t_safe_route(ctx: Ctx, to: str, origin: Optional[str] = None, mode: str = "walk",
                       when: Optional[str] = None, city: Optional[str] = None) -> dict:
    from .. import routing

    if mode not in routing.GOOGLE_MODE:
        mode = "walk"
    c = await find_city(ctx, city)
    dest = await _plan_point(ctx, to) or _shown_point(ctx, to) or await _spot(ctx, to, c)
    if not dest:
        return {"error": f"Could not find {to}. Ask for a better-known landmark near it."}
    if origin and origin.strip():
        start = await _plan_point(ctx, origin) or _shown_point(ctx, origin) or await _spot(ctx, origin, c)
        if not start:
            return {"error": f"Could not find {origin}."}
    elif ctx.lat is not None:
        start = (ctx.lat, ctx.lng, "You")
    else:
        return {"error": "Where are they starting from? Ask, or ask them to share their location."}
    at = ctx.now
    if when:
        t = _hhmm(when, ctx.now.strftime("%H:%M"))
        at = ctx.now.replace(hour=t.hour, minute=t.minute, second=0, microsecond=0)
        if at < ctx.now - timedelta(hours=1):
            at += timedelta(days=1)
    found = await routing.safest(ctx.s, (start[0], start[1]), (dest[0], dest[1]), mode, at.astimezone(timezone.utc))
    if not found:
        return {"error": "No route found (or the map service is not set up). Offer to open directions in Maps."}
    o = {"lat": start[0], "lng": start[1], "label": start[2]}
    d = {"lat": dest[0], "lng": dest[1], "label": dest[2]}
    ctx.add_block(blocks.route_compare(o, d, mode, at.strftime("%H:%M"), found))
    return {"routes": [{k: r[k] for k in ("label", "minutes", "km", "worst")} | {"zones": [z["title"] for z in r["zones"]]}
                       for r in found],
            "note": "The card shows each way on a map with a Go button. Say in one line which way to take and why."}


async def t_remember(ctx: Ctx, key: str, value: str, instead: bool = False) -> dict:
    saved = await memory.put(ctx.s, ctx.user_id, key, value, instead=bool(instead))
    if saved:
        ctx.did.add("remembered")
    return {"saved": bool(saved), "note": "They can see and delete it in Saarthi settings."}


async def t_forget(ctx: Ctx, key: str, what: str = "") -> dict:
    n = await memory.forget(ctx.s, ctx.user_id, None if key.strip().lower() == "all" else key, what or "")
    return {"deleted": n}


async def t_app_action(ctx: Ctx, kind: str, label: str, **params) -> dict:
    if kind not in ACTIONS:
        return {"error": "unknown action"}
    # Asked for, and only theirs: done at once with Undo. Saarthi's own ideas stay buttons.
    asked = (bool(params.pop("asked", False)) or bool(ctx.wants)) and kind in ctx.can_do
    if kind == "call":
        num = re.sub(r"[^\d+]", "", str(params.get("number") or ""))
        if len(num) < 3:
            return {"error": "No number to call."}
        params["number"] = num
    if kind == "place_reminder":
        if not (params.get("place") or params.get("city")):
            return {"error": "Which place or city should it go off at?"}
        where = await _named_point(ctx, params.get("place"), params.get("city"))
        if where is not None:
            lat, lng, name, is_city = where
            reach = params.get("reach") if params.get("reach") in REACH else ("city" if is_city else "place")
            params.update({"lat": round(lat, 6), "lng": round(lng, 6), "place": name, "reach": reach})
        else:
            # Not in Saarthi's places: the phone searches it when they tap.
            params["place"] = str(params.get("place") or params.get("city")).strip()[:120]
        params["alarm"] = bool(params.get("alarm"))
        params["note"] = str(params.get("note") or label).strip()[:140]
        if asked and where is not None:
            return _did(ctx, kind, blocks.did(kind, "Reminder set", params["note"], lat=params["lat"],
                                              lng=params["lng"], place=params["place"], reach=params["reach"],
                                              alarm=params["alarm"]), f"on reaching {params['place']}")
    early = _num(params.pop("before_minutes", None)) if kind == "reminder" else None
    if early and not params.get("time"):          # "an hour before my train", and the model left out when that is: their plan knows
        params.update(_moment_of(await my_plan(ctx), " ".join([*ctx.heard[-1:], str(params.get("note") or ""), label]), ctx.now))
    if early and params.get("time"):
        if (event := _when(ctx.now, params.get("date"), params["time"])) is not None:   # the clock does the sum, not the model
            at = event - timedelta(minutes=early)
            params.update({"date": at.date().isoformat(), "time": f"{at:%H:%M}"})
            params.pop("minutes", None)
    if kind == "reminder" and asked:
        at = _when(ctx.now, params.get("date"), params.get("time"), params.get("minutes"))
        if at is None:
            return {"error": "Not set: give a time that is still to come (date YYYY-MM-DD, time HH:MM, or minutes). "
                             "Before something of their plan: before_minutes, and its date and time. If they did not say when, ask."}
        note = str(params.get("note") or label).strip()[:140]
        return _did(ctx, kind, blocks.did(kind, "Reminder set", note, at=at.isoformat(timespec="minutes"),
                                          minutes=_num(params.get("minutes"))), at.strftime("on %A %d %B at %H:%M"))
    if kind == "open_screen":
        if params.get("screen") not in SCREENS:
            return {"error": "screen must be one of " + ", ".join(SCREENS)}
        if params["screen"] in ("guide", "arrival") and not params.get("city"):
            here = whereabouts.here_name(ctx, ctx.now.date())
            if not here:
                return {"error": "give the city"}
            params["city"] = here
    action = {"id": f"act:{len(ctx.actions) + 1}", "kind": kind, "label": label.strip()[:40] or kind.title(),
              "params": {k: v for k, v in params.items() if v not in (None, "")},
              # Opening a map or a screen changes nothing; everything else asks first on the phone.
              "confirm": kind not in ("open_map", "open_screen")}
    ctx.actions.append(action)
    ctx.offered.add(kind)
    return {"button_shown": True, "note": "Nothing happens until the traveller taps it: say that, not that it is done."}


def _did(ctx: Ctx, kind: str, block: dict, when: str) -> dict:
    ctx.did.add(kind)
    ctx.add_block(block)
    return {"done": True, "note": f"The reminder is set, {when}, and shown with Undo. Say so in one short line."}


_GOES_BY = {"train": r"train|railway|gaa?di|ट्रेन|गाड़ी|गाडी|रेल", "flight": r"flight|plane|फ्लाइट|विमान|उड़ान", "bus": r"\bbus\b|बस"}


def _moment_of(plan: Optional[Plan], words: str, now: datetime) -> dict:
    """The date and time of what [words] name of their plan: the next train, a check out, a place by its name. {} when nothing fits: no guess."""
    mode = next((m for m, rx in _GOES_BY.items() if re.search(rx, words, re.I)), None)
    out = re.search(r"\bcheck(?:ing)?[ -]?out\b", words, re.I)
    found = []
    for it in plan.items if plan else []:
        v = it.end if out and it.kind == "stay" else it.start
        if not v or len(v) <= 10 or it.status == "cancelled" or (when := _when(now, v[:10], v[11:16])) is None:
            continue
        name = it.place.name if it.place else ""
        if (it.kind == "stay") if out else (it.kind == "travel" and it.mode == mode) if mode else (len(name) > 3 and name.lower() in words.lower()):
            found.append((when, v))
    return {"date": min(found)[1][:10], "time": min(found)[1][11:16]} if found else {}


def _num(v: Any) -> Optional[float]:
    try:
        return float(v) if v not in (None, "") else None
    except (TypeError, ValueError):
        return None


def _when(now: datetime, date: Optional[str] = None, time: Optional[str] = None,
          minutes: Any = None) -> Optional[datetime]:
    """The moment a reminder is for; None when it was not said or has passed. A day without a time means 9 in the
    morning; a time without a day means the next time the clock shows it."""
    m = _num(minutes)
    if m is not None:
        return now + timedelta(minutes=m) if 0 < m <= 60 * 24 * 60 else None
    t = re.match(r"^\s*(\d{1,2})(?:[:.](\d{2}))?\s*([ap])?\.?(?:m\.?)?\s*$", str(time or "").lower())
    if time and not t:
        return None
    day = str(date or "").strip().lower()[:10]
    if not t and not day:
        return None
    try:
        d = {"": now, "today": now, "tomorrow": now + timedelta(days=1)}.get(day) or datetime.fromisoformat(day)
        h, mi = (int(t.group(1)), int(t.group(2) or 0)) if t else (9, 0)
        if t and t.group(3):
            h = h % 12 + (12 if t.group(3) == "p" else 0)
        at = now.replace(year=d.year, month=d.month, day=d.day, hour=h, minute=mi, second=0, microsecond=0)
    except ValueError:
        return None
    if at <= now and not day:
        at += timedelta(days=1)
    return at if at > now else None


_STAY_WORDS = re.compile(r"\b(hotel|hostel|home ?stay|resort|stay|room|lodge|guest ?house|villa|airbnb)\b", re.I)
_HUB_WORDS = {"flight": re.compile(r"\b(airport|terminal)\b", re.I),
              "bus": re.compile(r"\bbus (?:stand|stop|station|depot)\b", re.I),
              "train": re.compile(r"\b(station|railway|junction|platform)\b", re.I)}

async def _plan_point(ctx: Ctx, place: str) -> Optional[tuple[float, float, str]]:
    """A place of their own plan: "my hotel" is the stay they are at or go to next, "the station" the one their next
    train leaves from (or arrives at, once under way), and any name on the plan is that place."""
    from ..trips.plan import at

    plan = await my_plan(ctx)
    if plan is None or not plan.items:                    # without the plan the name is looked up as before
        return None
    here = [(it, sp) for it in plan.items for sp in (it.origin, it.to, it.place) if sp and sp.lat is not None]
    for it, sp in here:
        if norm(sp.name) and (norm(sp.name) == norm(place) or _same_place(place, sp.name, sp.city)):
            return sp.lat, sp.lng, sp.name
    if [w for w in re.findall(r"[a-z]{2,}", place.lower()) if w not in names.LOOSE]:
        return None                                       # it has a name of its own, and the plan does not know it
    now = ctx.now.replace(tzinfo=None)
    if _STAY_WORDS.search(place):
        stays = sorted((it for it in plan.items if it.kind == "stay" and it.place and it.place.lat is not None
                        and (at(it.end, 23) or at(it.start, 23) or now) >= now), key=lambda it: at(it.start) or now)
        return (stays[0].place.lat, stays[0].place.lng, stays[0].place.name) if stays else None
    mode = next((m for m, rx in _HUB_WORDS.items() if rx.search(place)), None)
    legs = sorted((it for it in plan.items if it.kind == "travel" and it.mode == mode
                   and (at(it.end, 23) or at(it.start, 23) or now) >= now), key=lambda it: at(it.start) or now)
    if not mode or not legs:
        return None
    begun = (at(legs[0].start) or now) < now
    sp = legs[0].to if begun else legs[0].origin
    return (sp.lat, sp.lng, sp.name) if sp and sp.lat is not None else None


async def _town_names(ctx: Ctx) -> dict[str, City]:
    """Every name of every town Saarthi knows."""
    rows = (await ctx.s.execute(select(City).where(City.kind != "destination_area"))).scalars().all()
    return {n: x for x in rows for a in [x.name, *(x.aliases or [])] if len(n := norm(a)) >= 3}


async def _named_point(ctx: Ctx, place: Optional[str], city: Optional[str]) -> Optional[tuple[float, float, str, bool]]:
    """(lat, lng, name, is a town) of a place they named: a town by its own name (also when their hotel has it in its name),
    a place of their plan, else the named place in its town. None when it is not certain which place they mean."""
    c = await find_city(ctx, city) if city else None
    if not place or (c and norm(place) == norm(c.name)):
        return (c.lat, c.lng, c.name, True) if c else None
    known = await _town_names(ctx)
    if (n := names.plain(place)) in known:
        return known[n].lat, known[n].lng, known[n].name, True
    mine = await _plan_point(ctx, place) or _shown_point(ctx, place)
    if mine:
        return *mine, False
    inside = max((n for n in known if len(n) >= 4 and n in norm(place)), key=len, default=None)      # "Coimbatore railway station"
    towns = [c, known[inside] if inside else None, ctx.city if whereabouts.town_is_current(ctx) else None]
    for town in {t.name: t for t in towns if t}.values():
        if spot := await _spot(ctx, place, town):
            return *spot, False
    return None


async def t_trip_read(ctx: Ctx) -> dict:
    from ..trips import advice
    from ..trips import plan as plan_mod

    if not ctx.use_trip:
        return {"error": NOT_SHARED}
    plan = await my_plan(ctx)
    if plan is None:
        return {"error": "The trip could not be read just now. Say so; do not say it is empty."}
    if not plan.items:
        return {"plan": "The trip is empty.", "rev": plan.rev}
    found = await advice.checks(ctx.s, plan)
    return {"rev": plan.rev, "summary": plan_mod.summary(plan), "plan": plan_mod.brief(plan, 60),
            "to_sort_out": [f"{x['title']} ({x['line']})" for x in found[:8]]}


def _trip_spot(name: Optional[str], city: Optional[str], ctx: Optional[Ctx] = None):
    from ..trips.plan import Spot
    name = (name or "").strip()
    if ctx is not None and name and (p := _shown_place(ctx, name)):
        return Spot(name=p["name"][:160], city=(city or (ctx.city.name if ctx.city else None)), lat=p["lat"], lng=p["lng"], place_id=p.get("place_id"),
                    gplace=p.get("gid"), address=(p.get("address") or "")[:240] or None, category=(p.get("category") or "")[:40] or None)
    return Spot(name=name[:160], city=(city or None)) if name else None


# Nothing is done before they tap Keep, so the card does not say it is.
_DO = {"added": "Add", "moved": "Move", "changed": "Change", "updated": "Update", "removed": "Remove", "deleted": "Remove", "adding": "Add", "moving": "Move",
       "changing": "Change", "updating": "Update", "removing": "Remove", "replaced": "Replace", "set": "Set"}
_DONE = re.compile(rf"^({'|'.join(_DO)})\s+", re.I)


async def t_trip_change(ctx: Ctx, summary: str, changes: Optional[list] = None, day_plan: bool = False, move: Optional[dict] = None) -> dict:
    from ..trips import advice, places, towns
    from ..trips import plan as plan_mod
    from ..trips.plan import Item

    if not ctx.use_trip:
        return {"error": NOT_SHARED}
    base = await my_plan(ctx)
    if base is None:
        return {"error": "The trip could not be read."}
    new = base.model_copy(deep=True)
    by_id = {it.id: it for it in new.items}
    errors = []
    if day_plan and ctx.last_day:                      # all of the plan they see, in place of an earlier one for that day
        new.items = plans_of_a_day.into_trip(new.items, ctx.last_day, ctx.now.replace(tzinfo=None))
    stayed = []
    if isinstance(move, dict) and isinstance(move.get("days"), (int, float)) and 0 < abs(move["days"]) <= 400:
        clock = ctx.now.replace(tzinfo=None)
        first = plan_mod.day_of(plan_mod.norm_when(move.get("from_day"))) or clock.date()
        n, stayed = plan_mod.shift(new, int(move["days"]), first, plan_mod.day_of(plan_mod.norm_when(move.get("to_day"))),
                                   bool(move.get("booked_too")), clock)
        if not n:
            errors.append("nothing in the plan from that day on can move")
    for c in (changes or [])[:60]:
        if not isinstance(c, dict):
            continue
        op, cid = c.get("op"), str(c.get("id") or "")
        if op == "remove":
            if cid in by_id:
                new.items = [it for it in new.items if it.id != cid]
            else:
                errors.append(f"no item {cid}")
            continue
        fields = {k: c.get(k) for k in ("start", "end", "carrier", "number", "ref", "notes") if c.get(k)}
        if c.get("mode"):
            fields["mode"] = c["mode"]
        if c.get("seat"):
            fields["seat"] = str(c["seat"])[:80]
        if c.get("status") in plan_mod.STATUSES:
            fields["status"] = c["status"]
        if isinstance(c.get("price"), (int, float)) and 1 <= c["price"] <= 10**7:
            fields["price"] = round(c["price"] * 100)
        if op == "update":
            it = by_id.get(cid)
            if it is None:
                errors.append(f"no item {cid}")
                continue
            for k, v in fields.items():
                setattr(it, k, plan_mod.norm_when(v) if k in ("start", "end") else v)
            if c.get("place") and it.kind != "travel":
                it.place = _trip_spot(c["place"], c.get("city") or (it.place.city if it.place else None), ctx)
            if c.get("from") and it.kind == "travel":
                it.origin = _trip_spot(c["from"], None)
            if c.get("to") and it.kind == "travel":
                it.to = _trip_spot(c["to"], c.get("city"))
            continue
        if op == "add":
            kind = c.get("kind") or ("travel" if c.get("to") else "visit")
            try:
                it = Item(kind=kind, source="saarthi", **fields,
                          origin=_trip_spot(c.get("from"), None) if kind == "travel" else None,
                          to=_trip_spot(c.get("to"), c.get("city")) if kind == "travel" else None,
                          place=_trip_spot(c.get("place"), c.get("city"), ctx) if kind != "travel" else None)
            except Exception as exc:  # noqa: BLE001
                errors.append(f"could not add: {exc}"[:120])
                continue
            if (kind == "travel" and it.to is None) or (kind != "travel" and it.place is None):
                errors.append("an added item needs a place (or a 'to' for travel)")
                continue
            new.items.append(it)
    new = plan_mod.tidy(new)
    todo = [it for it in new.items if any(sp is not None and sp.lat is None for sp in (it.origin, it.to, it.place))]
    missing = await places.resolve_plan(ctx.s, todo) if todo else []
    towns.settle(base, new)
    diff = plan_mod.diff(base, new)
    if not diff:
        return {"error": "Nothing would change. " + "; ".join(errors)}
    found = await advice.checks(ctx.s, new)
    changed = {c["id"] for c in diff}
    notes = [{"icon": x["icon"], "text": x["title"]} for x in found if x["item"] in changed][:4]
    ctx.offered |= {"add_to_trip", "trip_preview"}
    title = _DONE.sub(lambda m: _DO[m[1].lower()] + " ", summary.strip()[:80]) or "Change to your trip"
    ctx.add_block(blocks.trip_change(title, base.rev, diff,
                                     plan_mod.dump(new), notes))
    opening = {}
    for it in new.items:                             # "at 5 pm" where the last jeep goes up at 5 pm
        if it.id in changed and it.sight and it.place and it.place.place_id:
            p = await ctx.s.get(Place, it.place.place_id)
            d = (p.details or {}) if p else {}
            if hours := (d.get("card") or {}).get("hours") or d.get("opening_hours"):
                opening[p.name] = str(hours)[:200]
    out = {"preview_shown": True, "changes": [f"{c['op']} {c['title']}" for c in diff[:20]], "how_many": len(diff),
           "booked_and_not_moved": [f"{it.label()}, {plan_mod.when_text(it.start)}: its ticket is for that day; to be changed or cancelled first"
                                    for it in stayed],
           "not_found_on_map": missing, "problems": errors, "clashes": [f"{x['title']}. {x['line']}" for x in found if x["item"] in changed][:4],
           "opening_times": opening, "note": "Nothing is changed until the traveller taps Keep on the preview: say that it waits for "
                                             "their Keep, not that it is added. If a clash or the opening times do not fit the hour, "
                                             "say that first."}
    return {k: v for k, v in out.items() if v}


_KINDS = {"temple": r"temple|mandir|devalaya|kovil|gudi", "mosque": r"mosque|masjid|dargah", "church": r"church|cathedral|basilica",
          "fort": r"fort|kil[ae]|qila", "palace": r"palace|mahal", "museum": r"museum", "garden": r"garden|park|bagh", "lake": r"lake|jheel|talav",
          "gurdwara": r"gurudwara|gurdwara", "monastery": r"monastery|stupa|vihara"}


def _of_kind(p: Place, said: str) -> bool:
    """Whether [p] is the "temple" or the "fort" they speak of."""
    kinds = [w for w in _KINDS.values() if re.search(rf"\b(?:{w})\b", said, re.I)]
    told = f"{p.name} {(p.summary or '')[:160]}"
    return any(re.search(rf"\b(?:{w})s?\b", told, re.I) for w in kinds)


async def _sight_here(ctx: Ctx, said: str) -> Optional[Place]:
    """The sight they stand at: the one they name; "this temple" is the temple here about which most is known; else what a visitor
    comes here for, not the nearest statue in its garden."""
    from ..kb import tour
    from .cards import named
    if ctx.lat is None:
        return None
    near = (await ctx.s.execute(select(Place).where(
        Place.status == "active", Place.category.in_(tour.TOUR_KINDS), Place.lat.between(ctx.lat - 0.008, ctx.lat + 0.008),
        Place.lng.between(ctx.lng - 0.008, ctx.lng + 0.008)).limit(60))).scalars().all()
    near = sorted((p for p in near if km(ctx.lat, ctx.lng, p.lat, p.lng) <= 0.7), key=lambda p: km(ctx.lat, ctx.lng, p.lat, p.lng))
    known = lambda p: (tour.current(p) is not None, len(p.summary or ""))         # noqa: E731
    return next((p for p in near if named(p.name, said)), None) \
        or max((p for p in near if _of_kind(p, said)), key=known, default=None) \
        or max((p for p in near if km(ctx.lat, ctx.lng, p.lat, p.lng) <= 0.25), key=known, default=None)


async def t_start_tour(ctx: Ctx, place: str = "", city: Optional[str] = None, here: bool = False) -> dict:
    from ..kb import tour
    c = await find_city(ctx, city) if city else ctx.city
    p = await _sight_here(ctx, place) if here else None
    p = p or await find_place(ctx, place, c) or (await find_place(ctx, place) if c else None)
    if p is None:
        return {"error": f"{place} is not in Saarthi's guide."}
    if not tour.is_tour_place(p):
        return {"error": f"{p.name} is a {p.category}; tours are for sights, museums and heritage places."}
    p = await tour.fuller(ctx.s, p)
    t = tour.current(p)
    ctx.add_block(blocks.tour_card(p, t))
    hours = ((p.details or {}).get("card") or {}).get("hours") or (p.details or {}).get("opening_hours")
    seen = {"card_shown": True, "place": p.name, **({"open": str(hours)[:120], "now": f"{ctx.now.astimezone(IST):%H:%M}"} if hours else {})}
    if t is None:
        return {**seen, "ready": False, "note": "The tour is written when they tap the card (under a minute). Say so briefly, with the "
                                                "name of the place; if it is shut now, say that first."}
    return {**seen, "ready": True, "hook": t.get("hook"), "stops": [x["title"] for x in t["stops"]],
            "note": "Name the place and say in one line what the tour covers. The card opens it with their tap: it is not open yet. If "
                    "the place is shut now, say that first."}


async def t_profile_change(ctx: Ctx, summary: str, changes: list) -> dict:
    """The phone holds the profile: this only checks the change and shows it; Keep on the card applies it."""
    rows, errors = [], []
    for c in changes[:10]:
        if not isinstance(c, dict) or c.get("op") not in ("add", "remove") or c.get("what") not in PROFILE_WHAT:
            errors.append("each change needs op add/remove and what contact/health")
            continue
        if c["what"] == "contact":
            name = re.sub(r"\s+", " ", str(c.get("name") or "")).strip()[:60]
            phone = re.sub(r"[^\d+]", "", str(c.get("phone") or ""))[:16]
            if c["op"] == "add" and (not name or len(re.sub(r"\D", "", phone)) < 8):
                errors.append("a contact needs a name and a full phone number")
                continue
            if c["op"] == "remove" and not (name or phone):
                errors.append("say which contact to remove")
                continue
            rows.append({"op": c["op"], "what": "contact", "name": name, "phone": phone,
                         "relation": str(c.get("relation") or "").strip()[:30]})
        else:
            # The profile keeps health notes as one comma-separated line: no commas inside a note.
            note = re.sub(r"\s+", " ", str(c.get("text") or "").replace(",", " ")).strip()[:60]
            if not note:
                errors.append("a health change needs its text")
                continue
            rows.append({"op": c["op"], "what": "health", "text": note})
    if not rows:
        return {"error": "Nothing to change. " + "; ".join(errors)}
    ctx.offered.add("profile")
    ctx.add_block(blocks.profile_change(summary.strip()[:80] or "Change to your emergency profile", rows))
    return {"preview_shown": True, "problems": errors,
            "note": "Nothing is changed until the traveller taps Keep on the preview."}


async def t_ask_user(ctx: Ctx, question: str, options: list) -> dict:
    kept = []
    for o in options or []:
        label, do = str(o.get("label") or "").strip()[:40], o.get("do")
        if not label or do not in ASK_DO or (do == "open_screen" and o.get("screen") not in SCREENS):
            continue
        keep = {"open_screen": ("screen",), "reply": (), "share_ticket": (),
                "add_trip_item": ("kind", "mode", "from", "to", "place", "city", "start", "end", "number")}[do]
        kept.append({"label": label, "do": do, "params": {k: str(o[k]).strip()[:80] for k in keep if o.get(k)}})
    if len(kept) < 2 or not question.strip():
        return {"error": "Give a question and two to four options, each with a label and what it does."}
    ctx.add_block(blocks.ask(question.strip()[:160], kept[:4]))
    ctx.offered.add("ask")
    return {"question_shown": True, "note": "The question and its buttons are under your answer: do not write them out again."}


async def t_best_plans(ctx: Ctx, city: Optional[str] = None) -> dict:
    from ... import switches
    from ..plans import shelf
    town = await find_city(ctx, city)
    if town is None or getattr(town, "id", None) is None:
        return {"error": f"No ready plans for {city}. plan_day can work out a day there." if city else "Ask which town they mean."}
    got = await shelf.listing(ctx.s, town, ctx.now, ctx.taste, switches.on("offers"))
    if not got["plans"]:
        return {"city": town.name, "plans": [], "note": "There are none yet. plan_day can work out a day there."}
    ctx.add_block(blocks.best_plans(got["city"], got["plans"][:4], got.get("holiday")))

    def costs(p: dict) -> str:
        return f"₹{p['amount']:,}" + (f" to {p['top']:,}" if p.get("top") else "") + f" per {p['per']}" + (f", {p['car']}" if p.get("car") else "")
    return {"city": town.name, "holiday": (got.get("holiday") or {}).get("text"),
            "plans": [{k: v for k, v in {"title": p["title"], "places": [x["name"] for x in p["stops"]], "hours": f"{p['start']} to {p['end']}",
                                         "today": (p.get("verdict") or {}).get("text"), "suits_them": p.get("why")}.items() if v} for p in got["plans"][:4]],
            "sold_there": [{k: v for k, v in {"title": o["title"], "by": (o.get("contact") or {}).get("name") or o["site"], "how": o.get("how"),
                                              "price": costs(o["prices"][0]) if o.get("prices") else None, "price_seen_on": o.get("seen_on")}.items() if v}
                           for o in got["offers"][:5]],
            "note": ("They see the plans as cards under your text; each opens with a map, times and who sells it. " if ctx.draws is None or "best_plans" in ctx.draws
                     else "Their app shows no cards for this: name the places of the one you suggest. ") +
                    "Say which one fits them and why, and what "
                    "it costs with the date the price was seen if you know one. Two or three sentences, no list. A price you were not given is not known."}


async def t_make_media(ctx: Ctx, kind: str = "story", day: Optional[str] = None, place: Optional[str] = None, trip: Optional[str] = None,
                       style: Optional[str] = None, mood: Optional[str] = None, people: Optional[str] = None, focus: Optional[str] = None,
                       seconds: Optional[float] = None, title: Optional[str] = None, words: Optional[str] = None, pace: Optional[str] = None) -> dict:
    from ..flex import photos
    from ..me.keep import wall
    from ..trips import split, store
    if not ctx.use_trip:
        return {"error": NOT_SHARED}
    plan = await my_plan(ctx)
    if plan is None:
        return {"error": "The trip could not be read just now. The Trip page has it under Memories: Story or post."}
    now = wall(ctx.now)
    w = wish.heard(ctx.heard[-1] if ctx.heard else "", ctx.in_english, now,
                   {"kind": kind, "day": day, "trip": trip, "style": style, "people": people, "seconds": seconds, "pace": pace}, before=" ".join(ctx.heard[-3:-1]))
    kind, day, style, people, seconds, pace = (w[k] for k in ("kind", "day", "style", "people", "seconds", "pace"))
    try:
        async with ctx.s.begin_nested():
            closed = await store.all_of(ctx.s, ctx.user_id)
    except Exception as exc:  # noqa: BLE001 - the trip that is on is enough
        logger.warning("chat: closed trips could not be read: %s", exc)
        closed = []
    ids = {t.id for t in closed}
    order = {"now": 0, "over": 1, "open": 2, "coming": 3}
    trips = sorted(((t, False) for t in split.split(plan, now) if t.id not in ids), key=lambda x: order[x[0].state(now)])
    trips += sorted(((t, True) for t in closed), key=lambda x: str(x[0].end), reverse=True)
    if not place and not trip and ctx.heard:
        place = wish.named(ctx.heard[-1], trips)
    day = {"today": now.date(), "yesterday": now.date() - timedelta(days=1)}.get((day or "").strip().lower(), day)
    try:
        a = wish.about(trips, now, trip=trip, day=str(day) if day else None, place=place)
    except wish.Nothing as none:
        return {"error": str(none), "note": "Tell them that in one or two sentences and stop there: nothing was made, nothing was changed, no other tool helps."}
    kind = kind if kind in wish.KINDS else "story"
    if kind == "book":
        style = seconds = None                           # it has its own looks, and they turn the pages themselves
    elif style in wish.FILMS or seconds:
        kind = "film"
    look, other = wish.style(style, kind, a)
    length, cut = wish.seconds(seconds, kind)
    ctx.offered.add("made")
    ctx.blocks[:] = [b for b in ctx.blocks if b["type"] != "make_media" or b["kind"] != kind]          # asked for twice in one turn: the last one counts
    ctx.add_block(blocks.make_media(
        kind, a.label, a.when, a.places, trip=a.trip.id, closed=a.closed or None, items=[it.id for it in a.items], whole=a.whole or None, style=look,
        mood=mood if mood in wish.MOODS else None, people=people if people in wish.PEOPLE[1:] else None, focus=focus if focus in wish.FOCUS else None,
        seconds=length, title=" ".join((title or "").split())[:48] or None, words=" ".join((words or "").split())[:60] or None,
        pace=pace if pace in wish.PACES else None))
    try:
        known = photos.said(await photos.of(ctx.account_id, a.trip.id), a.items)
    except Exception as exc:  # noqa: BLE001 - the phone counts them itself; here they only help to say something
        logger.warning("chat: the photo counts could not be read: %s", exc)
        known = None
    first, last = a.days
    ago = (now.date() - last).days if first == last and last else None
    when = {0: "today, ", 1: "yesterday, "}.get(ago, "") + a.when
    return {"made_of": a.label, "when": when, "places_in_it": a.places[:12], "photos_on_their_phone": known or "not read yet", "notes": [x for x in (other, cut) if x],
            "note": "They see a card under your text with a button that makes it on their phone. Nothing is made before they tap it, so never \"here is\" or "
                    "\"is ready\": say in one or two sentences what it will show, naming one or two of the places, like \"It will open with ... and end at ...\". "
                    "It shows only what is behind them, the places_in_it: name no place that is still to come (\"kal\" means yesterday here). "
                    "Say nothing of a look, it is on the card, and offer nothing else, no reminder and no plan for tomorrow. " + ("It is a book: a cover, the way on a map and a page for each day, to share as a PDF, print or save. "
                                                                   if kind == "book" else "" if pace else "The card asks how long they can wait. ") +
                    "If they wanted a caption to post with it, write one from these facts only."}


RUN = {
    "search_guide": t_search_guide, "place_info": t_place_info, "nearby": t_nearby, "safety_check": t_safety_check,
    "weather": t_weather, "web_search": t_web_search, "plan_day": plans_of_a_day.make, "checklist": t_checklist,
    "phrase_card": t_phrase_card, "remember": t_remember, "forget": t_forget, "app_action": t_app_action,
    "trip_read": t_trip_read, "trip_change": t_trip_change, "profile_change": t_profile_change,
    "start_tour": t_start_tour, "fare_check": t_fare_check, "safe_route": t_safe_route,
    "price_check": t_price_check, "ask_user": t_ask_user, "best_plans": t_best_plans,
    "make_media": t_make_media,
}

LABELS = {
    "search_guide": "Reading the city guide", "place_info": "Looking up the place", "nearby": "Finding places near you",
    "safety_check": "Checking safety", "weather": "Checking the weather", "web_search": "Searching the web",
    "plan_day": "Planning the day", "checklist": "Making a checklist", "phrase_card": "Writing it out",
    "remember": "Noting that", "forget": "Forgetting that", "app_action": "Adding a button",
    "trip_read": "Reading your trip", "trip_change": "Preparing the change",
    "profile_change": "Preparing the change",
    "start_tour": "Preparing your tour", "fare_check": "Checking the fare", "safe_route": "Finding the safest way",
    "price_check": "Checking the prices", "ask_user": "Asking you", "best_plans": "Looking at ready plans",
    "make_media": "Looking at your trip",
}


# What these bring comes from maps, guides and the web; the others speak of the traveller.
OF_THE_WORLD = {"search_guide", "place_info", "nearby", "safety_check", "weather", "web_search", "fare_check", "safe_route", "price_check", "best_plans"}


async def call(ctx: Ctx, name: str, args: dict[str, Any]) -> dict:
    began = time.monotonic()
    result = await _run(ctx, name, args)
    trace.step("tool", {"name": name, "args": args, "took": round(time.monotonic() - began, 2), "result": result},
               private=[args, None if name in OF_THE_WORLD else result])
    return result


async def _run(ctx: Ctx, name: str, args: dict[str, Any]) -> dict:
    fn = RUN.get(name)
    if fn is None:
        return {"error": f"no tool {name}"}
    ctx.used.append(name)
    try:
        return await asyncio.wait_for(fn(ctx, **{k: v for k, v in (args or {}).items() if v is not None}), 20)
    except TypeError as exc:
        return {"error": f"bad arguments: {exc}"}
    except asyncio.TimeoutError:
        return {"error": "took too long"}
    except Exception as exc:  # noqa: BLE001 - a failed tool is an answer, not a crash
        logger.warning("chat tool %s failed: %s", name, exc)
        await ctx.s.rollback()
        return {"error": "the tool failed"}
