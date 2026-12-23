"""Invented facts, in the shapes in which our tools and the traveller's plan reach the chat (chat/tools.py, chat/prompt.py).
The Checker learns on them what an answer may say. Nothing here is real, and nothing comes from a traveller."""
from __future__ import annotations

import json
import random

DAYS = ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"]
SIGHTS = ["Fort", "Palace", "Museum", "Cave Temple", "Botanical Garden", "Stepwell", "Zoo", "Planetarium", "Tribal Museum",
          "Bird Sanctuary", "Clock Tower", "Tea Museum", "Science Centre", "Art Gallery", "Water Park", "Sound and Light Show"]
SHOPS = {"medical shop": ["Shree Medicos", "Life Care Pharmacy", "Jan Aushadhi Kendra", "Balaji Medical Store", "City Chemist"],
         "ATM": ["Canara Bank ATM", "SBI ATM", "Axis Bank ATM", "Indian Bank ATM", "ICICI ATM"],
         "restaurant": ["Hotel Annapoorna", "Shri Krishna Bhavan", "Punjab Rasoi", "Spice Court", "Udupi Upahar", "Malabar Kitchen"],
         "petrol pump": ["HP Petrol Pump", "Indian Oil", "Bharat Petroleum", "Nayara Energy"],
         "hospital": ["District Hospital", "Sanjeevani Hospital", "St. Joseph Hospital", "Civil Hospital"]}
TRAINS = ["Intercity Express", "Superfast Express", "Passenger", "Jan Shatabdi", "Vande Bharat", "Mail", "Garib Rath"]


def clock(rng, lo: int, hi: int, step: int = 15) -> str:
    m = rng.randrange(lo * 60, hi * 60 + 1, step)
    return f"{m // 60 % 24:02d}:{m % 60:02d}"


def rupees(rng, lo: int, hi: int) -> int:
    v = rng.randint(lo, hi)
    return round(v / 50) * 50 if v > 400 else max(5, round(v / 5) * 5)


def _name(rng, towns) -> str:
    return f"{rng.choice(towns)} {rng.choice(SIGHTS)}"


def place(rng, towns) -> str:
    adult = rupees(rng, 10, 600)
    p = {"name": _name(rng, towns), "timings": f"{clock(rng, 6, 10, 30)}-{clock(rng, 16, 20, 30)}",
         "tickets": {"adult": adult, "child": rupees(rng, 5, max(10, adult // 2))}}
    if rng.random() < .5:
        p["tickets"]["foreigner"] = adult * rng.choice([2, 5, 10])
    if rng.random() < .4:
        p["tickets"]["camera"] = rupees(rng, 20, 200)
    p["closed"] = rng.choice([*DAYS, "never"])
    if rng.random() < .6:
        p["distance"] = f"{rng.randint(1, 18)}.{rng.randint(1, 9)} km"
    if rng.random() < .4:
        p["last_entry"] = "45 minutes before closing"
    if rng.random() < .5:
        p["time_needed"] = rng.choice(["1 hour", "1 to 2 hours", "2 to 3 hours", "half a day"])
    return json.dumps(p, ensure_ascii=False)


def passages(rng, towns) -> str:
    town = rng.choice(towns)
    texts = [
        f"{_name(rng, towns)}: open {clock(rng, 7, 10, 30)} to {clock(rng, 16, 19, 30)}, closed on {rng.choice(DAYS)}s, entry {rupees(rng, 10, 300)} rupees.",
        f"Boat rides from the main jetty, {rupees(rng, 50, 400)} rupees a person for {rng.choice([20, 30, 45, 60])} minutes, from {clock(rng, 8, 10, 30)} to {clock(rng, 16, 18, 30)}.",
        f"Evening aarti at the river steps at {clock(rng, 17, 19)}, free; places fill up half an hour before.",
        f"Folk dance every evening from {clock(rng, 18, 20, 30)}, about an hour, tickets {rupees(rng, 60, 500)} rupees at the gate.",
        f"{rng.choice(SHOPS['restaurant'])}: vegetarian thali {rupees(rng, 80, 350)} rupees, lunch from {clock(rng, 11, 12, 30)} to {clock(rng, 14, 16, 30)}, closed on {rng.choice(DAYS)}s.",
        f"Shared jeeps to the viewpoint leave when full from {clock(rng, 5, 8, 30)}, {rupees(rng, 40, 250)} rupees a seat, {rng.randint(20, 90)} minutes each way.",
        f"Bicycles for hire near the bus stand, {rupees(rng, 50, 200)} rupees a day, deposit {rupees(rng, 500, 2000)} rupees.",
        f"The weekly market is on {rng.choice(DAYS)}, best before {clock(rng, 9, 12, 30)}.",
    ]
    return json.dumps({"city": town, "passages": [{"title": rng.choice(["Seeing", "Food", "Evenings", "Getting around", "Do"]), "text": t}
                                                  for t in rng.sample(texts, rng.randint(1, 3))]}, ensure_ascii=False)


def nearby(rng, towns) -> str:
    kind = rng.choice(list(SHOPS))
    out, at = [], 0
    for name in rng.sample(SHOPS[kind], rng.randint(2, 3)):
        at += rng.randint(6, 60) * 10
        out.append({"name": name, "distance": f"{at} m, {max(1, round(at / 75))} min walk" if at < 1000 else f"{at / 1000:.1f} km",
                    "open": rng.choice([f"open until {clock(rng, 20, 23, 30)}", "open 24 hours", "open now",
                                        f"closed now, opens {clock(rng, 6, 10, 30)} tomorrow"]), "rating": round(rng.uniform(3.4, 4.8), 1)})
    return json.dumps({"kind": kind, "places": out}, ensure_ascii=False)


def journey(rng, towns) -> str:
    a, b = rng.sample(towns, 2)
    now, go = rng.randint(5, 17), rng.randint(2, 6)
    leaves, takes = clock(rng, now + 1, now + go, 5), rng.randint(2, 9)
    h, m = map(int, leaves.split(":"))
    m2 = h * 60 + m + takes * 60 + rng.choice([5, 10, 20, 35, 50])
    what = rng.choice([f"train {rng.randint(11000, 22999)} {rng.choice(TRAINS)}", "bus (state transport)", "sleeper bus"])
    seat = f", coach and seat {rng.choice(['S', 'B', 'A', 'D'])}{rng.randint(1, 9)}, {rng.randint(1, 72)}" if what.startswith("train") else f", seat {rng.randint(1, 40)}"
    day = rng.choice(DAYS)
    lines = [f"It is {day}, {now:02d}:{rng.choice(['00', '10', '25', '40'])}.",
             f"Still to come today: {what} from {a} to {b}, leaves {leaves}, arrives {m2 // 60 % 24:02d}:{m2 % 60:02d}{' the next day' if m2 >= 1440 else ''}{seat}."]
    if rng.random() < .6:
        lines.append(f"The {'station' if what.startswith('train') else 'bus stand'} is {rng.randint(1, 14)}.{rng.randint(1, 9)} km from them, {rng.randint(10, 50)} minutes by auto.")
    if rng.random() < .3:
        lines.append(f"The ticket cost {rupees(rng, 90, 1900)} rupees.")
    return "\n".join(lines)


def stay(rng, towns) -> str:
    town = rng.choice(towns)
    lines = [f"Sleeps tonight at: {rng.choice(['Hotel', 'Homestay', 'Lodge', 'Resort'])} {rng.choice(['Green Valley', 'Sagar', 'Hill Top', 'Blue Moon', 'Shanti', 'Lotus'])}, {town}, "
             f"check in from {clock(rng, 11, 15, 30)}, check out by {clock(rng, 9, 12, 30)}, {rupees(rng, 600, 5500)} rupees a night."]
    if rng.random() < .6:
        lines.append(f"Breakfast from {clock(rng, 7, 8, 30)} to {clock(rng, 9, 11, 30)}{rng.choice([', included', f', {rupees(rng, 100, 350)} rupees'])}.")
    if rng.random() < .5:
        lines.append(f"Tomorrow, {rng.choice(DAYS)}: {clock(rng, 9, 11, 30)}: {_name(rng, towns)}; {clock(rng, 15, 18, 30)}: bus to {rng.choice(towns)}.")
    return "\n".join(lines)


def fare(rng, towns) -> str:
    low = rupees(rng, 40, 380)
    f = {"mode": rng.choice(["auto", "taxi", "bike taxi"]), "from": rng.choice(["Railway Station", "Bus Stand", "Airport", "Hotel"]),
         "to": _name(rng, towns), "km": round(rng.uniform(1.2, 24), 1), "fair_low": low, "fair_high": low + rupees(rng, 20, 150),
         "minutes": rng.randint(8, 60)}
    if rng.random() < .5:
        f["bus"] = f"{rupees(rng, 10, 40)} rupees"
    if rng.random() < .3:
        f["night"] = "a quarter more after 23:00"
    return json.dumps(f, ensure_ascii=False)


def weather(rng, towns) -> str:
    low = rng.randint(4, 26)
    w = {"place": rng.choice(towns), "now": {"temp_c": low + rng.randint(2, 8), "text": rng.choice(["Clear", "Cloudy", "Light rain", "Haze"])},
         "next_12h": {"min_c": low, "max_c": low + rng.randint(6, 13), "max_rain_pct": rng.randrange(0, 101, 10)},
         "sunrise": clock(rng, 5, 7, 7), "sunset": clock(rng, 17, 19, 7)}
    if w["next_12h"]["max_rain_pct"] >= 50:
        w["rain_from"] = clock(rng, 12, 20, 60)
    return json.dumps(w, ensure_ascii=False)


KINDS = [place, place, passages, passages, nearby, journey, journey, stay, fare, weather]


def situation(rng: random.Random, towns: list[str]) -> str:
    """One or two sets of facts, as they would stand before the chat's model."""
    picked = [rng.choice(KINDS)]
    if rng.random() < .4:
        picked.append(rng.choice([k for k in KINDS if k is not picked[0]]))
    return "\n".join(k(rng, towns) for k in picked)


if __name__ == "__main__":
    r = random.Random(3)
    for _ in range(6):
        print(situation(r, ["Hampi", "Shimla", "Madurai", "Puri"]), "\n")
