"""What the knowledge base knows about: topics, canonical attribute keys and how fast each goes stale.

Facts from different sources merge on (place, key), so the model is asked to use these keys; free-form tips,
warnings and scams get a short slug after their prefix ("tip.go_before_9am").
"""
from __future__ import annotations

# topic -> (label, Material icon, days until a fact should be re-checked; 0 = never)
TOPICS: dict[str, tuple[str, str, int]] = {
    "overview": ("Overview", "info", 0),
    "history": ("History", "history_edu", 0),
    "how_to_reach": ("How to reach", "directions", 180),
    "getting_around": ("Getting around", "directions_bus", 180),
    "tickets": ("Tickets and fees", "confirmation_number", 60),
    "hours": ("Timings", "schedule", 60),
    "best_time": ("Best time", "wb_sunny", 365),
    "duration": ("Time needed", "timer", 365),
    "crowds": ("Crowds and queues", "groups", 120),
    "tips": ("Tips", "tips_and_updates", 180),
    "warnings": ("Warnings", "warning", 120),
    "scams": ("Scams", "report", 120),
    "safety": ("Safety", "health_and_safety", 120),
    "food": ("Food", "restaurant", 180),
    "shopping": ("Shopping", "shopping_bag", 180),
    "etiquette": ("Etiquette", "handshake", 0),
    "dress_code": ("Dress code", "checkroom", 365),
    "photography": ("Photography", "photo_camera", 365),
    "accessibility": ("Accessibility", "accessible", 365),
    "kids": ("With children", "child_care", 365),
    "facilities": ("Facilities", "wc", 180),
    "money": ("Money and payments", "payments", 180),
    "connectivity": ("Phone and internet", "signal_cellular_alt", 180),
    "health": ("Health", "medical_services", 180),
    "emergency": ("Emergency", "emergency", 365),
    "weather": ("Weather and seasons", "thermostat", 0),
    "festivals": ("Festivals and events", "celebration", 365),
    "nearby": ("Nearby and combine with", "near_me", 365),
    "accommodation": ("Where to stay", "hotel", 180),
}

KEYS = [
    "entry_fee.indian_adult", "entry_fee.indian_child", "entry_fee.foreigner", "entry_fee.student",
    "fee.camera", "fee.video", "fee.parking", "fee.activity", "hours.open", "hours.closed_days",
    "hours.last_entry", "hours.seasonal", "best_time.of_day", "best_time.season", "best_time.avoid",
    "duration.typical", "distance.from_centre", "how_to_reach.bus", "how_to_reach.train", "how_to_reach.road",
    "how_to_reach.air", "how_to_reach.walk", "how_to_reach.taxi_fare", "getting_around.auto_fare",
    "getting_around.taxi", "getting_around.bus", "getting_around.rental", "crowds.peak", "crowds.queue",
    "dress_code.rule", "photography.rule", "accessibility.wheelchair", "accessibility.steps",
    "facilities.toilets", "facilities.food", "facilities.parking", "money.atm", "money.upi", "money.cash_only",
    "connectivity.signal", "health.altitude", "health.water", "weather.temperature", "weather.rain",
    "overview.what", "overview.why_visit", "history.summary", "food.must_try", "food.where",
    "shopping.what", "shopping.where", "etiquette.rule", "emergency.number", "nearby.combine_with",
]
FREE_PREFIXES = ("tip.", "warning.", "scam.", "safety.", "food.", "festival.", "kids.", "etiquette.")

# How much a source kind is believed before agreement (official above video above comment).
SOURCE_QUALITY = {"official": 0.92, "wikivoyage": 0.7, "wikipedia": 0.75, "wikidata": 0.8, "osm": 0.75,
                  "youtube": 0.62, "youtube_comment": 0.45, "web": 0.55, "user": 0.5}

# What is said about these concerns the town, whatever place it names ("the airport is 12 km from the centre").
TOWN_TOPICS = frozenset({"how_to_reach", "getting_around", "weather", "festivals", "etiquette", "money", "connectivity", "health",
                         "emergency", "safety", "scams"})

GUIDE_SECTIONS = [
    # slug, title, icon, topics it is written from
    ("overview", "Overview", "info", ["overview", "history", "weather"]),
    ("when_to_go", "When to go", "event", ["best_time", "weather", "festivals", "crowds"]),
    ("getting_there", "Getting there", "flight_land", ["how_to_reach"]),
    ("getting_around", "Getting around", "directions_bus", ["getting_around"]),
    ("top_sights", "Top sights", "attractions", ["overview", "tickets", "hours", "duration", "tips"]),
    ("food", "Food", "restaurant", ["food"]),
    ("shopping", "Shopping", "shopping_bag", ["shopping"]),
    ("safety", "Safety and scams", "health_and_safety", ["safety", "scams", "warnings"]),
    ("etiquette", "Etiquette and dress", "handshake", ["etiquette", "dress_code", "photography"]),
    ("practical", "Money, phone and facilities", "payments", ["money", "connectivity", "facilities"]),
    ("health", "Health and emergencies", "medical_services", ["health", "emergency"]),
    ("day_plans", "Day plans", "route", ["nearby", "duration"]),
]


def topic_of(key: str) -> str:
    head = (key or "").split(".", 1)[0]
    head = {"entry_fee": "tickets", "fee": "tickets", "tip": "tips", "warning": "warnings", "scam": "scams",
            "distance": "how_to_reach", "festival": "festivals"}.get(head, head)
    return head if head in TOPICS else "tips"
