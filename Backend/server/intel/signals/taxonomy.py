"""Event categories (plan section 7.1): default shape spread, decay, time-of-day pattern and traveller impact."""
from __future__ import annotations

from dataclasses import dataclass, field


def _hours(*ranges: tuple[int, int, float], base: float = 1.0) -> list[float]:
    """24 hourly weights from (start_hour, end_hour, weight) ranges; normalised to mean 1."""
    w = [base] * 24
    for start, end, weight in ranges:
        h = start
        while h != end:
            w[h] = weight
            h = (h + 1) % 24
    mean = sum(w) / 24
    return [round(x / mean, 3) for x in w]


@dataclass(frozen=True)
class Category:
    key: str
    label: str
    icon: str                      # app icon name (Material symbol), never an emoji
    spread_m: float                # buffer around a point / line, or Gaussian sigma outside a polygon
    half_life_h: float             # decay after the event ends
    default_duration_h: float      # when the text gives no end
    hours: list[float] = field(default_factory=lambda: [1.0] * 24)   # when it tends to matter (mean 1)
    tourist_weight: float = 1.0    # how much it concerns a traveller
    min_level_score: float = 0.12  # below this an event makes no zone
    advice: str = ""


NIGHT = _hours((20, 6, 2.2), (17, 20, 1.3), base=0.6)
EVENING = _hours((17, 23, 2.0), (11, 17, 1.2), base=0.6)
DAY = _hours((8, 20, 1.6), base=0.4)
DUSK_DAWN = _hours((5, 8, 2.6), (17, 20, 2.6), (20, 5, 1.4), base=0.5)
RUSH = _hours((8, 11, 1.8), (17, 21, 1.8), base=0.8)

CATEGORIES: dict[str, Category] = {c.key: c for c in [
    Category("violent_crime", "Violent crime", "gpp_maybe", 250, 14 * 24, 2, NIGHT, 1.0, 0.12,
             "Avoid walking here alone late; use a booked cab."),
    Category("street_crime", "Theft and snatching", "back_hand", 200, 30 * 24, 2, EVENING, 1.0, 0.12,
             "Keep phone and bag in front; avoid displaying valuables."),
    Category("harassment", "Harassment", "front_hand", 300, 30 * 24, 2, NIGHT, 1.0, 0.12,
             "Prefer busy, lit streets; share your live location."),
    Category("scam", "Scams", "currency_rupee", 150, 180 * 24, 24, DAY, 0.9, 0.12,
             "Agree prices first; use official counters and metered or app cabs."),
    Category("protest", "Protest or march", "campaign", 40, 3, 3, DAY, 0.8, 0.15,
             "Expect crowds and closed roads; keep away from the route."),
    Category("unrest", "Unrest or prohibitory orders", "local_police", 0, 12, 24, [1.0] * 24, 1.0, 0.1,
             "Follow police instructions; avoid gatherings and stay indoors if advised."),
    Category("traffic", "Road closure or diversion", "traffic", 25, 1, 4, RUSH, 0.6, 0.15,
             "Allow extra time or take another road."),
    Category("road_hazard", "Road hazard", "warning", 30, 72, 24, _hours((19, 6, 1.8), base=0.8), 0.8, 0.12,
             "Drive slowly; avoid this stretch after dark or in rain."),
    Category("landslide", "Landslide or rockfall", "landslide", 60, 96, 48, [1.0] * 24, 1.0, 0.1,
             "Avoid the ghat road in heavy rain; check before you set out."),
    Category("flood", "Flooding or waterlogging", "flood", 60, 12, 12, [1.0] * 24, 0.9, 0.12,
             "Do not walk or drive through water; take higher roads."),
    Category("fire_collapse", "Fire or collapse", "local_fire_department", 150, 6, 6, [1.0] * 24, 0.8, 0.15,
             "Keep clear for emergency vehicles."),
    Category("weather", "Weather warning", "thunderstorm", 0, 3, 24, [1.0] * 24, 0.9, 0.1,
             "Check the forecast before travel; carry rain gear and keep plans flexible."),
    Category("air", "Poor air quality", "masks", 0, 2, 12, _hours((5, 10, 1.6), base=0.9), 0.6, 0.15,
             "Limit long outdoor activity; a mask helps."),
    Category("wildlife", "Wild animal sightings", "pets", 300, 7 * 24, 48, DUSK_DAWN, 1.0, 0.1,
             "Do not stop, feed or approach animals; stay in the vehicle on forest roads."),
    Category("nature", "Natural hazard", "landscape", 200, 7 * 24, 48, DAY, 0.9, 0.12,
             "Stay on marked paths and away from edges and water currents."),
    Category("crowd", "Heavy crowds", "groups", 100, 2, 6, DAY, 0.7, 0.15,
             "Expect queues and crowding; mind children and belongings."),
    Category("health", "Health alert", "medical_services", 0, 7 * 24, 14 * 24, [1.0] * 24, 0.8, 0.12,
             "Drink bottled water and use mosquito repellent."),
    Category("transport", "Transport disruption", "directions_bus", 0, 2, 24, RUSH, 0.8, 0.15,
             "Book ahead and check the status of trains and buses."),
    Category("night_isolation", "Isolated after dark", "nights_stay", 40, 0, 0, NIGHT, 0.7, 0.2,
             "Avoid walking here after dark."),
]}

# Risks that stay with a place for days or weeks (and follow the time of day), unlike a one-off incident.
LASTING = {"violent_crime", "street_crime", "harassment", "scam", "wildlife", "nature", "road_hazard",
           "night_isolation"}

# These can concern a whole town at once (a bandh, a transport strike). Anything else needs a place in it.
TOWNWIDE = {"weather", "health", "transport", "unrest", "air"}

ALIASES = {
    "crime": "street_crime", "theft": "street_crime", "robbery": "street_crime", "assault": "violent_crime",
    "murder": "violent_crime", "rally": "protest", "march": "protest", "bandh": "unrest", "strike": "transport",
    "curfew": "unrest", "accident": "road_hazard", "rain": "weather", "storm": "weather", "fog": "weather",
    "heat": "weather", "cold": "weather", "earthquake": "nature", "fire": "fire_collapse", "animal": "wildlife",
    "elephant": "wildlife", "leopard": "wildlife", "festival": "crowd", "outbreak": "health",
}


def category(key: str | None) -> Category | None:
    if not key:
        return None
    k = key.strip().lower()
    return CATEGORIES.get(k) or CATEGORIES.get(ALIASES.get(k, ""))


# Prefilter: words that make a headline worth reading (English and the pilot cities' languages, plus Hindi).
INCIDENT_WORDS = [
    # English
    "police", "protest", "march", "rally", "bandh", "strike", "curfew", "section 144", "section 163", "prohibitory",
    "accident", "crash", "collision", "killed", "injured", "dead", "death", "landslide", "rockfall", "flood",
    "waterlog", "inundat", "rain", "downpour", "storm", "cyclone", "fog", "cold wave", "heat wave", "alert",
    "warning", "orange alert", "red alert", "yellow alert", "traffic", "diversion", "divert", "closed", "closure",
    "shut", "block", "jam", "fire", "blaze", "collapse", "theft", "stolen", "robbery", "robbed", "snatch",
    "pickpocket", "loot", "murder", "stab", "assault", "attack", "molest", "harass", "rape", "kidnap", "scam",
    "fraud", "cheat", "fake", "tout", "overcharg", "elephant", "leopard", "tiger", "bison", "gaur", "bear",
    "wild animal", "snake", "stampede", "crowd", "rush", "festival", "outbreak", "dengue", "cholera", "fever",
    "earthquake", "tremor", "ban", "banned", "restriction", "suspended", "cancelled", "vip", "convoy",
    # Tamil
    "காவல்", "போலீஸ்", "விபத்து", "போராட்டம்", "மறியல்", "மழை", "நிலச்சரிவு", "வெள்ள", "போக்குவரத்து",
    "தீ ", "திருட்டு", "கொலை", "யானை", "சிறுத்தை", "காட்டெருமை", "கரடி", "எச்சரிக்கை", "மூடல்", "ஊரடங்கு",
    "கனமழை", "மண்சரிவு", "தடை",
    # Kannada
    "ಪೊಲೀಸ್", "ಅಪಘಾತ", "ಪ್ರತಿಭಟನೆ", "ಮಳೆ", "ಪ್ರವಾಹ", "ಸಂಚಾರ", "ಬೆಂಕಿ", "ಕಳ್ಳತನ", "ಕೊಲೆ", "ಆನೆ", "ಚಿರತೆ",
    "ಎಚ್ಚರಿಕೆ", "ಬಂದ್", "ಮುಷ್ಕರ", "ನಿಷೇಧಾಜ್ಞೆ", "ಟ್ರಾಫಿಕ್",
    # Malayalam
    "പോലീസ്", "അപകടം", "പ്രതിഷേധം", "മഴ", "വെള്ളപ്പൊക്കം", "ആന", "പുലി", "മണ്ണിടിച്ചിൽ",
    # Hindi
    "पुलिस", "हादसा", "दुर्घटना", "प्रदर्शन", "बारिश", "बाढ़", "जाम", "आग", "चोरी", "हत्या", "चेतावनी", "बंद",
    "कर्फ्यू", "भूस्खलन",
]


def looks_like_incident(text: str) -> bool:
    t = (text or "").lower()
    return any(w in t for w in INCIDENT_WORDS)
