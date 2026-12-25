"""Our own news judge: what a local story says (is it over, can a visitor meet it, what to do), read on the server itself, so
that only the stories it is not sure about go to a Google model (Backend/server/intel/signals/reading.py).

    training/out/env/Scripts/python training/news.py write gemma 0      invented stories of every kind; round 0, 1, 2 ...
    training/out/env/Scripts/python training/news.py read gemma gemma   a second reading, by the first name, that is not told what was meant
    training/out/env/Scripts/python training/news.py teach [--as name] [--base mmbert-small]
    training/out/env/Scripts/python training/news.py exam <name>        the 151 stories of Backend/test/worth_stories.json, never taught

A story is taught when the second reading finds in it what was ordered, out of all that can be ordered of its kind; whom it concerns
and which of the allowed advices is nearer is the second reading's own answer, to the server's own question (reading.ASKED).
Everything lands in training/out/data and training/out/news/<name>/.
"""
from __future__ import annotations

import argparse
import json
import random
import re
import sys
import time
from collections import Counter
from datetime import datetime, timezone
from functools import lru_cache
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "Backend")]
import alone  # noqa: E402,F401
import power  # noqa: E402
import write as W  # noqa: E402
from server.intel.signals import reading, worth  # noqa: E402
from server.intel.small import news as judge  # noqa: E402

import numpy as np  # noqa: E402

DATA, OUT = W.DATA, W.OUT / "news"
STORIES = HERE.parent / "Backend" / "test" / "worth_stories.json"
NEW_STORIES = HERE / "tests" / "news.txt"
HEADS, MOST = judge.HEADS, judge.MAX_TOKENS
PER_CALL = 10
ENOUGH = 60                                       # so many good stories of an order: later rounds write the others
AGREED = .55                                      # so sure must the second reading be of what was ordered

# categories; state, reach, visitor, advice (one or more that are right); what the writer is told
ORDERS = [
    ("violent_crime", "over", "this_place", "yes", "good_to_know", "one attack, stabbing or violent robbery by strangers in a street, park, station or bar"),
    ("violent_crime", "over", "this_place", "no", "none", "violence between people who know each other: a family, neighbours, lovers, colleagues, business partners, inmates, gang rivals"),
    ("violent_crime", "over", "this_place", "no", "none", "a death or an attack inside a home, a hostel, an office, a school, a hospital ward or a factory"),
    ("violent_crime", "no_event", "this_place", "no", "none", "a verdict, a bail plea, a charge sheet, an arrest in an old case, crime figures, or a memorial about violence of years ago"),
    ("violent_crime", "keeps_happening", "this_place", "yes", "stay_away take_care", "strangers attacked or robbed with force again and again at one spot; the story says how often"),
    ("violent_crime", "going_on", "this_place", "yes", "stay_away", "an armed or violent person still at large in an area, and police ask people to stay indoors or away"),
    ("street_crime", "over", "this_place", "yes", "good_to_know", "one theft, snatching or pickpocketing from a passer-by, a shopper, a passenger or a tourist"),
    ("street_crime", "keeps_happening", "this_place", "yes", "take_care", "repeated snatchings, pickpocketing or bag thefts at one market, stand, stretch or beach; the story says it is not the first"),
    ("street_crime", "over", "this_place", "no", "none", "a burglary of a house, a shop, a temple, a warehouse, an office or a cash machine while nobody was there"),
    ("street_crime", "no_event", "this_place", "no", "none", "the arrest of a gang of thieves, stolen things given back, new cameras, theft figures of the year"),
    ("scam", "keeps_happening", "this_place", "yes", "take_care", "a trick on visitors that goes on at a gate, station, jetty or market: touts, false guides, false tickets, overcharging drivers, a commission shop"),
    ("scam", "over", "this_place", "yes", "good_to_know", "one tourist or pilgrim cheated once at a named place"),
    ("scam", "over", "anywhere", "yes", "good_to_know", "one victim of a phone call, a message, a link, a false website, a trading app or a false officer on video; the town is only where the victim lives"),
    ("scam", "keeps_happening", "anywhere", "yes", "good_to_know", "a wave of online or phone fraud, among them false hotel, darshan or travel booking pages"),
    ("scam", "over", "this_place", "no", "none", "fraud in a business, a job offer, a land or flat deal, a loan, a marriage, an admission, a chit fund or public money"),
    ("scam", "no_event", "this_place", "no", "none", "a talk about safe payments, a sentence for a swindler, cyber crime figures, a new helpline desk"),
    ("traffic", "going_on", "this_place", "yes", "take_care good_to_know stay_away", "a road, bridge or crossing closed, dug up, blocked or diverted now, with no end told"),
    ("traffic", "announced", "this_place", "yes", "take_care good_to_know stay_away", "a road that will be closed or diverted from a coming day, for works, a fair, a race or an important visit"),
    ("traffic", "over", "this_place", "yes", "none", "a road, bridge or crossing that is open again, a jam that has cleared"),
    ("traffic", "over", "this_place", "yes", "good_to_know none", "a long jam of last evening or last weekend that is over"),
    ("traffic", "no_event", "this_place", "no", "none", "a planned flyover or widening, new signals, a parking policy, fines collected, a survey of traffic"),
    ("road_hazard", "over", "this_place", "yes", "good_to_know", "one crash of a car, bus, truck or two-wheeler with people hurt or dead"),
    ("road_hazard", "going_on", "this_place", "yes", "take_care", "something dangerous on a road or path that nobody has mended yet: potholes, an open drain, a broken rail, dead street lights, loose wires, gravel"),
    ("road_hazard", "keeps_happening", "this_place", "yes", "take_care", "crash after crash at the same bend, crossing or stretch; the story counts them"),
    ("road_hazard", "over", "this_place", "yes", "none", "a danger on the road that has been mended: potholes filled, lights working, a tree taken away"),
    ("road_hazard", "no_event", "this_place", "no", "none", "road safety week, a helmet drive, compensation for an old crash, an audit, a memorial"),
    ("landslide", "going_on", "this_place", "yes", "stay_away", "a hill road blocked or half blocked by a slide or rocks, clearing still going on"),
    ("landslide", "over", "this_place", "yes", "none good_to_know", "a slide that has been cleared, vehicles pass again"),
    ("landslide", "going_on", "this_place", "yes", "take_care stay_away", "loose slopes and falling stones on a ghat road during days of rain, drivers warned"),
    ("landslide", "no_event", "this_place", "no", "none", "nets or walls to be built against slides, a study of slopes, relief money for a slide of an earlier year"),
    ("flood", "going_on", "this_place", "yes", "stay_away", "streets, an underpass, a bridge or bathing steps under water now"),
    ("flood", "over", "this_place", "yes", "none", "water that has gone down, a bridge or ghat open again"),
    ("flood", "keeps_happening", "this_place", "yes", "take_care stay_away", "a street or underpass that fills with water at every heavy rain"),
    ("flood", "announced", "this_place", "yes", "stay_away take_care", "dam gates that will be opened, a river expected to rise, people told to keep off its banks"),
    ("flood", "no_event", "this_place", "no", "none", "a drainage plan, desilting before the rains, money for flood victims, a flood of years ago remembered"),
    ("fire_collapse", "going_on", "this_place", "yes", "stay_away", "a fire that is still burning, a gas leak, a building about to fall, streets cleared of people"),
    ("fire_collapse", "over", "this_place", "yes", "good_to_know none", "a fire that was put out or a wall, roof or stage that fell, in a market, hotel, bus or public place"),
    ("fire_collapse", "over", "this_place", "no", "none", "a fire or collapse in a home, a factory, a godown, a building site or a farm, over"),
    ("fire_collapse", "going_on", "this_place", "yes", "take_care stay_away", "a cracked bridge, balcony, tower or old building declared unsafe that people still use"),
    ("fire_collapse", "no_event", "this_place", "no", "none", "a fire drill, an inspection of hotels, notices to old buildings, an inquiry report"),
    ("wildlife", "going_on", "this_place", "yes", "stay_away take_care", "a leopard, elephant, bear, bison, crocodile, snake or bees still about near people"),
    ("wildlife", "over", "this_place", "yes", "none", "a wild animal that was caught, driven back or has gone"),
    ("wildlife", "over", "this_place", "yes", "good_to_know", "one person hurt or killed by an animal on a road, path, estate or beach"),
    ("wildlife", "keeps_happening", "this_place", "yes", "take_care", "monkeys, dogs or other animals that again and again bite people or take their food and bags at one place"),
    ("wildlife", "no_event", "this_place", "no", "none", "an animal census, a birth in a zoo, a new sanctuary rule, a poacher sentenced, a plan for fences"),
    ("nature", "going_on", "this_place", "yes", "stay_away", "high waves, strong currents, a closed trek or viewpoint, a rising stream at a waterfall"),
    ("nature", "keeps_happening", "this_place", "yes", "stay_away take_care", "people drown or fall again and again at the same waterfall, lake, beach or cliff; the story counts them"),
    ("nature", "over", "this_place", "yes", "good_to_know", "one person who drowned, fell or got lost on a trip and was found or rescued"),
    ("nature", "no_event", "this_place", "no", "none", "tree planting, a beach clean-up, a nature walk, a study, a plan for railings"),
    ("crowd", "going_on", "this_place", "yes", "take_care stay_away", "a place so full now that people wait for hours or are asked to come later"),
    ("crowd", "announced", "this_place", "yes", "take_care good_to_know", "a fair, procession, match or festival that will fill streets on a coming day"),
    ("crowd", "over", "this_place", "yes", "none good_to_know", "a festival or rush that has ended, the streets are normal again, or a short crush without lasting trouble"),
    ("crowd", "no_event", "this_place", "no", "none", "visitor numbers of the season, a meeting about a fair, a new ticket counter, praise for the arrangements"),
    ("health", "going_on", "this_place", "yes", "take_care good_to_know", "an outbreak of dengue, cholera, jaundice or fever in a town or area, or water that must not be drunk"),
    ("health", "over", "this_place", "yes", "good_to_know", "guests or tourists ill after eating at a hotel, a stall or a fair"),
    ("health", "over", "this_place", "no", "none", "people ill after a meal at a wedding, a hostel, a school or a factory canteen"),
    ("health", "no_event", "this_place", "no", "none", "a health camp, a new hospital wing, a vaccination drive, falling case numbers, a doctors' meeting"),
    ("harassment", "over", "this_place", "yes", "good_to_know", "one woman harassed, touched or followed by a stranger in a street, bus, train or on a beach"),
    ("harassment", "keeps_happening", "this_place", "yes", "take_care", "men who regularly bother women or visitors at one spot; residents complain of it"),
    ("harassment", "over", "this_place", "no", "none", "harassment by a teacher, a boss, a relative, a neighbour or a classmate"),
    ("harassment", "no_event", "this_place", "no", "none", "a safety app launched, women's patrols started, a self-defence course, a rally for safety, a court date"),
    ("protest", "going_on", "this_place", "yes", "stay_away take_care", "a sit-in, a road block or a march that fills a road now"),
    ("protest", "announced", "this_place", "yes", "stay_away take_care", "a march, a sit-in or a rally called for a coming day at a named road or square"),
    ("protest", "over", "this_place", "yes", "none", "a protest that ended, the road is free again"),
    ("protest", "no_event", "this_place", "no", "none", "a party's demand, a memorandum, a meeting in a hall, a leader's speech, a protest letter"),
    ("unrest", "going_on", "this_place", "yes", "stay_away", "clashes, a curfew, a shutdown of shops or orders against gatherings that hold now"),
    ("unrest", "over", "this_place", "yes", "none good_to_know", "a clash of an earlier day, the area is calm and shops are open"),
    ("unrest", "announced", "this_place", "yes", "stay_away take_care good_to_know", "a bandh or shutdown called for a coming day"),
    ("unrest", "no_event", "this_place", "no", "none", "a peace meeting, arrests over a clash of last year, a court case about a riot, a mock drill by police"),
    ("transport", "going_on", "this_place", "yes", "good_to_know take_care", "trains, buses, autos, ferries or flights that do not run now because of a strike, fog, works or a breakdown"),
    ("transport", "announced", "this_place", "yes", "good_to_know", "trains, buses or flights that will not run on coming days"),
    ("transport", "over", "this_place", "yes", "none", "a strike that was called off or a line that runs again"),
    ("transport", "no_event", "this_place", "no", "none", "a new train, a planned metro line, a fare talk, new buses bought, a station to be rebuilt"),
    ("weather", "going_on", "this_place", "yes", "take_care good_to_know", "heavy rain, a heat wave, dense fog or strong wind now"),
    ("weather", "announced", "this_place", "yes", "take_care good_to_know", "a warning of heavy rain, storm, heat or cold for the coming days"),
    ("weather", "no_event", "this_place", "no", "none", "rain figures of the season, a forecast of a good monsoon, a new weather station"),
    ("air", "going_on", "this_place", "yes", "take_care good_to_know", "bad air for days, advice to stay indoors or wear a mask"),
    # New ones only at the end: a story knows its order by the place in this list.
    ("protest", "over", "this_place", "yes", "none", "a march, a fast, a road block or a strike that was called off, withdrawn or put off"),
    ("unrest", "over", "this_place", "yes", "none", "a shutdown or bandh that was called off or has ended, shops and buses as usual"),
    ("unrest", "no_event", "this_place", "no", "none", "a leader, a union or a party that warns, threatens or promises protests, with no day named"),
    ("unrest", "no_event", "this_place", "no", "none", "a drill: police, soldiers or rescue teams practise at a station, a mall or a temple"),
    ("transport", "going_on", "this_place", "yes", "good_to_know", "a stand, stop, counter, platform or gate that has moved for some time: buses, trains or boats leave from another place"),
    ("wildlife", "over", "this_place", "yes", "none good_to_know", "people fined, stopped or warned for feeding, teasing or going near wild animals"),
    ("scam", "over", "anywhere", "yes", "good_to_know", "one person held on a call or video call for hours or days by false police, customs or bank officers"),
    ("scam", "over", "anywhere", "yes", "good_to_know", "one person who lost money in an investment, trading or crypto group on a chat app"),
    ("scam", "over", "anywhere", "yes", "good_to_know", "one person cheated by somebody they only knew from a dating, marriage or chat app"),
    ("fire_collapse", "going_on", "this_place", "yes", "stay_away", "a wall, a house or a stage that fell, and what still stands is unsafe: the lane is closed off"),
    ("road_hazard", "over", "this_place", "yes", "good_to_know", "a rider, driver or walker who fell into a river, a canal, a pit or a gorge"),
    ("traffic", "going_on", "this_place", "yes", "stay_away take_care good_to_know", "a sight, fort, garden, beach or museum that is closed to visitors now, for repairs or an event"),
    ("street_crime", "no_event", "this_place", "no", "none", "stolen or lost things, phones, vehicles or animals found and given back, or one thief caught for thefts elsewhere"),
    ("crowd", "no_event", "this_place", "no", "none", "a memorial, a yearly prayer or a court report about an old stampede or crush"),
]
STYLES = ["neutral sentences, as somebody sums up a report: A man was hurt when ...", "headlines as big English papers in India write them",
          "neutral sentences that say when and how many", "headlines of a local web page", "one sentence with a cause or a reaction in it (residents, police or drivers say ...)"]
LATER = {"en": "English", "hi": "Hindi in Devanagari script", "mr": "Marathi in Devanagari script", "ta": "Tamil", "kn": "Kannada", "ml": "Malayalam", "te": "Telugu", "bn": "Bengali"}
WRITER = """You invent short local news for towns in India, to teach a program to sort them. They read like real Indian papers:
- concrete: who (a trader, a techie, a pilgrim, two bikers, a bus driver), what exactly happened, with what, where, how many, how much
- never abstract words such as incident, dispute, situation, movement, activity, disruption, thoroughfare, vicinity, resource
- every story is another event: other people, other place, other cause, other words
- no names of private people, communities or religions, no explanations
The way they sound:
Two bikers snatch gold chain from a woman on her morning walk near the stadium gate
Bus skids off the ghat road in fog, 11 pilgrims hurt
The drain on Station Road has been open since June, a scooter fell in last night, residents say
Fourth phone stolen at the Sunday market this month, traders want a police post
Techie pays Rs 8 lakh for a part-time job he was offered on Telegram
Flyover to be shut for repairs from Monday night, buses to go through the old city
Leopard that strayed into the college campus tranquillised after six hours
Man gets life term for the 2016 murder of a shopkeeper"""


def write(name: str, round_: int) -> None:
    path, rng, towns = DATA / f"news-{name}.jsonl", random.Random(4000 + round_), W.towns()
    good = Counter(int(r["job"].split("|")[1]) for r in rows()) if round_ else {}
    jobs = [{"job": f"news{round_}|{n}|{style}", "order": o, "style": STYLES[style], "town": rng.sample(towns, 5), "seed": rng.randrange(1, 2**31),
             "lang": rng.choice([*["en"] * 7, *LATER])} for n, o in enumerate(ORDERS) for style in range(len(STYLES))
            if good.get(n, 0) < ENOUGH]
    rng.shuffle(jobs)
    have = W.there(path, "job")
    text = {"type": "string", "maxLength": 220}
    schema = W._list({"required": ["told", "at", "later"], "properties": {
        "told": text | {"minLength": 30}, "at": {"type": "string", "maxLength": 50}, "later": {"type": "array", "maxItems": 2, "items": text}}}, PER_CALL)

    def do(j):
        category, state, reach, visitor, advice, tell = j["order"]
        ended = state == "over" and advice.startswith("none") and visitor == "yes"
        res, used = W.ask(WRITER, f"Write {PER_CALL} news stories. Each is about: {tell}.\nIt must be clear from the words alone, without saying so in "
                          f"general terms.\ntold: the story in English, one sentence, under 160 letters. Way of writing: {j['style']}.\nat: the place in the "
                          "town as the story names it (a road, market, station, temple, beach), or an empty text when it names none.\nlater: none, one or two "
                          f"headlines of other papers about the very same event, each a whole headline of 6 to 14 words, in {LATER[j['lang']]}"
                          + ("; in half of the stories told says how it began, and the later headline that it has ended." if ended else ", that change nothing.")
                          + f"\nTowns you may use: {', '.join(j['town'])}; most stories name none.", schema, 1.0, 2200, j["seed"])
        known = {"state": state, "reach": reach, "visitor": visitor, "advice": advice.split()}
        return [{"id": f"{j['job']}#{i}", "job": j["job"], "category": category, "known": known, **m}
                for i, m in enumerate((res or {"messages": []})["messages"])], used
    W.work(name, 2816, [j for j in jobs if j["job"] not in have], do, path, f"news, round {round_}")


# ---- the second reading ----------------------------------------------------------------------------------
@lru_cache(maxsize=None)
def question(head: str) -> tuple[str, list[str]]:
    """What the reader is asked, in the server's own words, and the labels its letters stand for."""
    part = {"state": r"state:\n(.*?)\nreach:", "reach": r"reach:\n(.*?)\nvisitor:", "advice": r"do:\n(.*?)\nwho:"}
    if head == "visitor":
        yes, no = re.search(r"visitor: true when (.*?); false when (.*)", reading.ASKED).groups()
        means = {"yes": yes, "no": no}
    elif head == "who":
        means = {**{w: "" for w in worth.WHO}, "everybody": "nobody more than others"}
    else:
        block = re.search(part[head], reading.ASKED, re.S).group(1)
        means = dict(re.findall(r"^- (\w+): (.*)$", block, re.M))
    labels = HEADS[head]
    ask_ = {"state": "How does it stand?", "reach": "Whom does it reach?", "visitor": "Which is true?", "who": "Whom does it concern most?",
            "advice": "What is the most a visitor can sensibly do?"}[head]
    shown = [(told, {"visitor": "yes" if a["visitor"] else "no", "who": (a["who"] or ["everybody"])[0]}.get(head, a.get(head))) for told, a in reading.EXAMPLES]
    told = ("You sort local news for a travel app in India. A visitor is a stranger in the town who walks, drives, eats, shops, sleeps or queues there. "
            f"Judge from the words of the story only. One crime or one crash is over as soon as it is told.\n{ask_}\n"
            + "\n".join(f"{W.LETTERS[i]}. {k}{': ' + means[k] if means[k] else ''}" for i, k in enumerate(labels))
            + "\nExamples:\n" + "\n".join(f"{t} -> {W.LETTERS[labels.index(k)]}" for t, k in shown) + "\nAnswer with the letter only.")
    return told, labels


def fits(category: str, own: list[str]) -> tuple[str, list[str]]:
    """The other half of the second reading: which description of this kind of news a story fits. [own]: labels, one for each order."""
    tells = [o[-1] for o in ORDERS if o[0] == category]
    return ("You are shown one news story and descriptions of news. Which one does the story fit best? Judge what the story says, not what may "
            "follow from it.\n" + "\n".join(f"{W.LETTERS[i]}. {t}" for i, t in enumerate(tells)) + f"\n{W.LETTERS[len(tells)]}. none of these"
            + "\nAnswer with the letter only."), [*own, "none"]


def as_text(r: dict) -> str:
    return judge.as_text(r["category"], r.get("at"), r["told"], r.get("later") or [])


def read(reader: str, writer: str) -> None:
    path = DATA / f"news-{writer}-by-{reader}.jsonl"
    have = W.there(path, "id")
    rows = [json.loads(x) for x in (DATA / f"news-{writer}.jsonl").read_text(encoding="utf-8").splitlines()]

    def do(r):
        told, labels = fits(r["category"], [str(n) for n, o in enumerate(ORDERS) if o[0] == r["category"]])
        said = {h: W._letters(question(h)[0], f"Story: {as_text(r)}", question(h)[1]) for h in ("advice", "who")}
        return [{"id": r["id"], "read": said | {"fits": W._letters(told, f"Story: {as_text(r)}", labels)}}], 3
    W.work(reader, 1792, [r for r in rows if r["id"] not in have], do, path, f"{reader} reads the news {writer} wrote", "answers")


def new_stories() -> list[dict]:
    lines = [[x.strip() for x in line.split("|")] for line in NEW_STORIES.read_text(encoding="utf-8").splitlines() if line.strip() and line[0] != "#"]
    return [{"category": x[0], "ago": int(x[1]), "right": x[2].split(), "told": x[3], "later": [h for h in x[4:] if h]} for x in lines]


def rows() -> list[dict]:
    """What is taught: the stories in which the second reading finds what was ordered."""
    out, seen = [], set()
    tested = [set(re.findall(r"\w{4,}", r["told"].lower())) for r in [*json.loads(STORIES.read_text(encoding="utf-8")), *new_stories()]]
    for path in sorted(DATA.glob("news-*-by-*.jsonl")):
        said = {x["id"]: x["read"] for x in map(json.loads, path.read_text(encoding="utf-8").splitlines())}
        for r in map(json.loads, (DATA / f"{path.stem.split('-by-')[0]}.jsonl").read_text(encoding="utf-8").splitlines()):
            p, key = said.get(r["id"]), re.sub(r"\W+", " ", r["told"].lower()).strip()
            if not p or key in seen:
                continue
            seen.add(key)
            mine = set(re.findall(r"\w{4,}", key))
            if any(len(mine & t) > .6 * len(mine | t) for t in tested):       # as good as a story of the test
                continue
            known = r["known"]
            if p["fits"].get(r["job"].split("|")[1], 0) < AGREED:
                continue
            advice = {k: p["advice"].get(k, 0) + .05 for k in known["advice"]}
            total = sum(advice.values())
            out.append({"job": r["job"], "id": r["id"], "category": r["category"], "at": r.get("at"), "told": r["told"], "later": r.get("later") or [],
                        **{h: {known[h]: 1.0} for h in ("state", "reach", "visitor")}, "advice": {k: v / total for k, v in advice.items()}, "who": p["who"]})
    return out


# ---- teaching --------------------------------------------------------------------------------------------
def teach(base: str, name: str, epochs: int, size: int, rate: float) -> None:
    import torch
    from torch import nn
    from transformers import AutoModel, AutoTokenizer
    random.seed(9)
    torch.manual_seed(9)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    all_, jobs = rows(), []
    jobs = sorted({r["job"] for r in all_})
    random.Random(3).shuffle(jobs)
    kept = set(jobs[: max(1, len(jobs) // 12)])
    train, val = [r for r in all_ if r["job"] not in kept], [r for r in all_ if r["job"] in kept]
    tok = AutoTokenizer.from_pretrained(W.OUT / "models" / base)
    model = Judge(AutoModel.from_pretrained(W.OUT / "models" / base, attn_implementation="sdpa")).to(device)
    model.encoder.get_input_embeddings().requires_grad_(False)
    body = [p for p in model.encoder.parameters() if p.requires_grad]
    heads = [p for n, p in model.named_parameters() if not n.startswith("encoder.")]
    opt = torch.optim.AdamW([{"params": body, "lr": rate}, {"params": heads, "lr": 20 * rate}], weight_decay=.01, fused=device.type == "cuda")
    rates = [g["lr"] for g in opt.param_groups]
    print(f"{name}: {len(train)} stories to teach, {len(val)} to check with", flush=True)
    rng, best = random.Random(5), (-1.0, None)

    def goals(part):
        return {h: torch.tensor([[r[h].get(k, 0.0) for k in v] for r in part], dtype=torch.float32, device=device) for h, v in HEADS.items()}
    for epoch in range(epochs):
        model.train()
        started, total, n = time.monotonic(), 0.0, 0
        order = rng.sample(range(len(train)), len(train))
        for i in range(0, len(order), size):
            power.wait()
            part = [train[k] for k in order[i:i + size]]
            # A story is told without its place or its other headlines now and then: the server often has neither.
            shown = [r | {"at": "" if rng.random() < .3 else r["at"], "later": r["later"] if rng.random() < .8 or "none" in r["advice"] else []} for r in part]
            b = tok([as_text(r) for r in shown], truncation=True, max_length=MOST, padding=True, return_tensors="pt").to(device)
            with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
                z = model(b["input_ids"], b["attention_mask"])
            y = goals(part)
            loss = sum((.3 if h == "who" else 1.0) * -(y[h] * nn.functional.log_softmax(z[h].float(), 1)).sum(1).mean() for h in HEADS)
            loss.backward()
            nn.utils.clip_grad_norm_(body + heads, 1.0)
            done = (epoch + (i + len(part)) / len(order)) / epochs
            for g, r in zip(opt.param_groups, rates):
                g["lr"] = r * min(done / .08, (1 - done) / .92 + .01)
            opt.step()
            opt.zero_grad(set_to_none=True)
            total, n = total + loss.item(), n + 1
        p = chances(model, tok, val, device)
        right = {h: float(np.mean([k.argmax() == np.argmax([r[h].get(x, 0) for x in HEADS[h]]) for k, r in zip(p[h], val)])) for h in HEADS}
        print(f"  round {epoch + 1}: loss {total / n:.3f}, {time.monotonic() - started:.0f} s; right on the checking set "
              + " ".join(f"{h} {x:.1%}" for h, x in right.items()), flush=True)
        if sum(right.values()) > best[0]:
            best = (sum(right.values()), {k: x.detach().cpu().clone() for k, x in model.state_dict().items()})
    model.load_state_dict(best[1])
    sure = from_how_sure(chances(model, tok, val, device), val)
    folder = OUT / name
    folder.mkdir(parents=True, exist_ok=True)
    torch.save(model.state_dict(), folder / "model.pt")
    tok.save_pretrained(folder)
    model.encoder.config.save_pretrained(folder)
    (folder / "scores.json").write_text(json.dumps({"base": base, "taught": len(train), "rounds": epochs, "sure": sure}, indent=1), encoding="utf-8")
    (folder / "scores.json").write_text(json.dumps({"base": base, "taught": len(train), "rounds": epochs, "sure": sure, "hand": exam(name)}, indent=1), encoding="utf-8")


def from_how_sure(p: dict[str, np.ndarray], part: list[dict]) -> float:
    """From how sure on 98 of 100 stories of the checking set are judged as both readings do; those in doubt go to a bigger model."""
    now = datetime.now(timezone.utc)
    evs = reading.sample([r | {"ago": 5, "at": r["at"] or None} for r in part], now)
    got = [judge.weigh(ev, {h: v[i] for h, v in p.items()}, now) for i, ev in enumerate(evs)]
    should = [judge.weigh(ev, {h: [r[h].get(k, 0.0) for k in v] for h, v in HEADS.items()}, now) for ev, r in zip(evs, part)]
    right, sure = np.array([g.outcome == s.outcome for g, s in zip(got, should)]), np.array([g.sure for g in got])
    for t in (.5, .6, .7, .75, .8, .85, .9, .93, .95, .97, .98, .99):
        if right[sure >= t].mean() >= .98:
            break
    print(f"  the checking set: {right.mean():.1%} judged the same; from {t} sure on {right[sure >= t].mean():.1%} of the {(sure >= t).mean():.0%} it is sure of")
    return t


def Judge(encoder):
    """The encoder, the mean over the words of the story, one output per question."""
    import torch
    from torch import nn

    class _Judge(nn.Module):
        def __init__(self):
            super().__init__()
            self.encoder, self.drop = encoder, nn.Dropout(.1)
            self.heads = nn.ModuleDict({h: nn.Linear(encoder.config.hidden_size, len(v)) for h, v in HEADS.items()})

        def forward(self, input_ids, attention_mask):
            hidden = self.encoder(input_ids=input_ids, attention_mask=attention_mask).last_hidden_state
            mask = attention_mask.unsqueeze(-1).to(hidden.dtype)
            pooled = self.drop((hidden * mask).sum(1) / mask.sum(1).clamp(min=1.0))
            return {h: head(pooled) for h, head in self.heads.items()}
    assert torch
    return _Judge()


def load(name: str, device: str = "cpu"):
    import torch
    from transformers import AutoConfig, AutoModel, AutoTokenizer
    folder = OUT / name
    model = Judge(AutoModel.from_config(AutoConfig.from_pretrained(folder), attn_implementation="sdpa"))
    model.load_state_dict(torch.load(folder / "model.pt", map_location="cpu", weights_only=True))
    return model.to(device).eval(), AutoTokenizer.from_pretrained(folder)


def chances(model, tok, part: list[dict], device) -> dict[str, np.ndarray]:
    import torch
    model.eval()
    out: dict[str, list] = {h: [] for h in HEADS}
    with torch.no_grad():
        for i in range(0, len(part), 64):
            b = tok([as_text(r) for r in part[i:i + 64]], truncation=True, max_length=MOST, padding=True, return_tensors="pt").to(device)
            for h, z in model(b["input_ids"], b["attention_mask"]).items():
                out[h].append(z.float().softmax(-1).cpu().numpy())
    return {h: np.concatenate(v) for h, v in out.items()}


def exam(name: str, show: bool = True, new: bool = False) -> dict:
    """The invented stories of the server's own test, or those of [NEW_STORIES]: what the app would do with each, and how sure our judge is."""
    model, tok = load(name)
    told, now = new_stories() if new else json.loads(STORIES.read_text(encoding="utf-8")), datetime.now(timezone.utc)
    evs = reading.sample(told, now)
    p = chances(model, tok, [{"category": ev.category, "at": ev.place_text, "told": ev.summary, "later": reading._heads(ev)} for ev in evs], "cpu")
    got = [judge.weigh(ev, {h: v[i] for h, v in p.items()}, now) for i, ev in enumerate(evs)]
    # What the app does then also hangs on how many cases there were close by.
    got = [(worth.decide(ev, g.reading, now, r.get("others", 0)).outcome, g.sure, g.reading) for ev, g, r in zip(evs, got, told)]
    right = np.array([does in r["right"] for (does, *_), r in zip(got, told)])
    sure = np.array([s for _, s, _ in got])
    words = np.array([worth.decide(ev, worth.by_words(ev, now), now, r.get("others", 0)).outcome in r["right"] for ev, r in zip(evs, told)])
    groups = np.array(["fresh" if r.get("fresh") else "unseen" if r.get("unseen") else "known" for r in told])
    print(f"  {name}: right {right.sum()} of {len(told)} stories never taught ({', '.join(f'{g} {right[groups == g].sum()} of {(groups == g).sum()}' for g in ('known', 'unseen', 'fresh'))}); "
          f"the word lists {words.sum()}")
    for t in (.6, .7, .8, .9, .95, .98):
        mine = sure >= t
        print(f"    from {t}: {mine.mean():.0%} of them, {right[mine].sum()} of {mine.sum()} right")
    at = json.loads((OUT / name / "scores.json").read_text(encoding="utf-8"))["sure"]
    if show:
        for (does, s, r), row, ok in zip(got, told, right):
            if not ok:
                print(f"    {s:.2f} {does:<8} should be {'/'.join(row['right']):<14} {r.state}, {r.where}, {'can be met' if r.visitor else 'no visitor'}, {r.do}: {row['category']}: {row['told'][:110]}")
    return {"stories": len(told), "right": int(right.sum()), "words": int(words.sum()), "sure": int((sure >= at).sum()), "sure_right": int(right[sure >= at].sum())}


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    a = argparse.ArgumentParser()
    a.add_argument("what", choices=["write", "read", "teach", "exam"])
    a.add_argument("names", nargs="*")
    a.add_argument("--as", dest="name", default="news")
    a.add_argument("--base", default="mmbert-small")
    a.add_argument("--epochs", type=int, default=6)
    a.add_argument("--batch", type=int, default=48)
    a.add_argument("--rate", type=float, default=5e-5)
    a.add_argument("--new", action="store_true", help="exam: the stories written after the others, for the last word")
    o = a.parse_args()
    if o.what == "write":
        write(o.names[0], int(o.names[1]))
    elif o.what == "read":
        read(o.names[0], o.names[1])
    elif o.what == "teach":
        teach(o.base, o.name, o.epochs, o.batch, o.rate)
    else:
        exam(o.names[0], new=o.new)
