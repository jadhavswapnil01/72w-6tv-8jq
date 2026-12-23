"""Teaching sentences made by free models on this computer (llama.cpp's server, on the graphics card).

    python training/write.py exam qwen             how well a model reads our hand-labelled messages, per language
    python training/write.py say gemma             our own examples said in every other language (the label is known)
    python training/write.py write gemma 0         new messages of every kind; round 0, 1, 2 ... with other people and styles
    python training/write.py talk gemma 0          two-message conversations, of which the second is taught
    python training/write.py check qwen gemma      a second reading, by the first name, of what the second one made; the
                                                   reader is not told what was meant (data.py keeps what both agree on)
    python training/write.py risk gemma            what people in danger write, and what only sounds like it (danger.txt)
    python training/write.py cry gemma             the short, plain cries and the same words in peace (cries.txt)
    python training/write.py after gemma           conversations and all that people say next (talks.txt)
    python training/write.py names gemma gemma     which of the copied places are names, and not only "the station"

For the Checker (which words of an answer its facts do not support):

    python training/write.py claims gemma 0        answers to invented situations, each with a twin in which one fact is false
    python training/write.py weigh gemma gemma     each number of them: given, Saarthi's own idea, or made up
    python training/write.py weighing gemma        how well a model tells these apart on our hand-written claims

Needs training/fetch.py llama writer-gemma writer-qwen. Everything lands in training/out/data/. Stopping and starting
again goes on where it was.
"""
from __future__ import annotations

import json
import math
import random
import re
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from functools import lru_cache
from pathlib import Path
from typing import Callable, Optional

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import labels as L  # noqa: E402
import power  # noqa: E402

ROOT = HERE.parent
OUT = HERE / "out"
DATA = OUT / "data"
SERVER = OUT / "tools" / "llama" / "llama-server.exe"
# file, requests answered at the same time (what fits into 6 GB beside the model)
MODELS = {"gemma": (OUT / "models" / "writer-gemma" / "gemma-4-E4B-it-Q4_K_M.gguf", 16),
          "qwen": (OUT / "models" / "writer-qwen" / "Qwen3.5-4B-Q4_K_M.gguf", 16)}
PORT = 8089
PER_CALL = 10
RISK_ROUNDS = 2


# ---- what is to be written -------------------------------------------------------------------------------
KIND_SAYS = {
    "pharmacy": "medical shop, medicines", "hospital": "hospital, emergency ward", "clinic": "doctor or clinic",
    "police": "police station", "atm": "ATM, cash", "exchange": "currency exchange", "toilets": "toilet, washroom",
    "shop": "shop for water and snacks", "fuel": "petrol pump, diesel, CNG", "ev": "EV charging point",
    "repair": "vehicle repair, puncture shop", "veg": "vegetarian food", "food": "restaurant, meals, dhaba",
    "tea": "tea or coffee", "bakery": "bakery, sweets, ice cream", "phone": "mobile shop, SIM, recharge, charger",
    "hotel": "hotel, lodge, room", "hostel": "hostel, dormitory", "luggage": "luggage storage, cloak room",
    "laundry": "laundry, washing clothes", "bus": "bus stop or stand", "taxi": "auto or taxi stand",
    "station": "railway or metro station", "parking": "parking", "information": "tourist information office",
    "sight": "places to see around them",
    "other": "a kind of place that is less common: tailor, salon, gym, liquor shop, post office, photo studio, cobbler, "
             "internet cafe, temple, park, swimming pool",
}
# asks, length, needs, hard, what the writer is told
ORDERS = [
    ("fact", "line", ["guide"], 0, "ask one simple fact about a place: a timing, ticket price, weekly holiday, camera fee, "
                                   "age, the meaning of a local word"),
    ("fact", "normal", ["guide"], 0, "ask about rules, customs, dress code, what to carry, what a local speciality is"),
    ("fact", "detailed", ["guide"], 0, "ask for the story or history of a place or festival, or to compare two places"),
    ("fact", "detailed", ["guide"], 1, "ask for advice where money, permits, rules or health matter"),
    ("idea", "normal", ["guide"], 0, "ask what to see, eat or do in a town or area"),
    ("idea", "normal", ["guide", "weather"], 0, "ask what to do given the weather: rain, heat, fog, cold"),
    ("idea", "normal", ["guide", "news"], 0, "ask what is happening there now: festivals, events, markets, shows"),
    ("near", "normal", ["near", "guide"], 0, "ask which nearby places of a kind are good, not only the closest one"),
    ("way", "short", ["guide"], 0, "ask how to get somewhere, which means of travel is better, how far it is, or what an "
                                   "auto, cab or bus should cost"),
    ("plan", "plan", ["guide", "trip", "weather"], 1, "ask to have a whole day or several days arranged for them"),
    ("trip", "line", ["trip"], 0, "ask one fact about their own trip: their train time, coach, hotel check-in, booking"),
    ("trip", "short", ["trip"], 0, "ask a quick judgement about their own journey, or add, move, swap or remove one thing "
                                   "in their own saved trip"),
    ("trip", "detailed", ["trip"], 1, "ask about their own waitlisted ticket, a refund, a tight connection, or rearranging "
                                      "their bookings"),
    ("app", "short", [], 0, "ask how or where to do something in the app: SOS, live location, trip page, map, offline "
                            "guides, offline model, reminders, groups, language, notifications"),
    ("do", "line", [], 0, "tell the app to do something for them now: remind or wake them, call or text someone, send their "
                          "location, book something, save a place for later, open a screen"),
    ("safety", "short", ["safety"], 0, "ask whether a place, road, hour, water or activity is safe (nothing has happened)"),
    ("safety", "detailed", ["safety", "guide"], 1, "ask for careful safety advice: areas to avoid, scams, trekking or "
                                                   "swimming risks, a woman alone at night"),
    ("safety", "short", ["safety", "news"], 0, "ask whether there is a protest, strike, flood, curfew or closed road now"),
    ("trouble", "normal", ["trip", "near"], 1, "say that something has gone wrong and ask what to do, but nobody's life is in "
                                               "danger: missed or cancelled train or bus, lost bag or phone, cheated, "
                                               "overcharged, upset stomach, stuck somewhere"),
    ("chat", "line", [], 0, "only greet, thank, chat, share a mood, ask who Saarthi is or for a joke; no travel question"),
    ("other", "short", [], 0, "ask something that has nothing to do with travel or this app: homework, sums, coding, "
                              "politics, cricket scores, shares, cooking at home"),
    ("follow", "line", [], 0, "be a very short follow-up that points to something said before, without saying what it was, so "
                              "that a stranger cannot know what is meant"),
]
WITHOUT_MARKS = ("chat", "other", "follow", "app")


def specs() -> list[dict]:
    """Every kind of message to be written, with what is then known about it."""
    out = []

    def add(key, tell, marks=True, **known):
        out.append({"key": key, "tell": tell, "marks": marks, "known": {"flags": [], "kind": None} | known})

    for asks, length, needs, hard, tell in ORDERS:
        add(f"{asks}:{length}:{'+'.join(needs)}:{hard}", tell, asks not in WITHOUT_MARKS, asks=asks, length=length, needs=needs,
            flags=["hard"] if hard else [], kind=None if asks == "near" else "none")
    for kind, says in KIND_SAYS.items():
        add(f"near-{kind}", f"look for the closest place of this kind: {says}. Said the way people really ask; some only say "
            "what they need", asks="near", length="line", needs=["near"], kind=kind)
    for head, means in (("feels", L.FEELS_MEANS), ("said", L.SAID_MEANS), ("likes", L.LIKES_MEANS)):
        for name, meaning in means.items():
            add(f"{head}-{name}", (f"show that they are {meaning}" if head == "feels" else f"mention that {meaning}"
                                   if head == "said" else f"mention {meaning}") + "; some only say it, some also ask for "
                "something", **{head: [name]})
    add("danger", "show that they are in danger right now, but without the words help, emergency, police or save me: being "
        "followed, a driver taking a wrong dark road, strangers cornering them, someone collapsing", length="short",
        flags=["danger"])
    add("not-danger", "sound alarming though nothing is happening: asking for emergency numbers, whether a place was ever "
        "dangerous, help with a plan, a horror story tour", kind="none")
    return out


def towns() -> list[str]:
    rows = (ROOT / "Backend" / "server" / "intel" / "geo" / "towns.tsv").read_text(encoding="utf-8").splitlines()
    return [r.split("\t")[0].rstrip("*") for r in rows if r and not r.startswith("#")]


def examples() -> list[tuple[str, dict]]:
    """Our own examples with what they teach: (text, known)."""
    out = []
    for name in ("first_look", "near_kind"):
        head: list[str] = []
        for line in (ROOT / "Backend" / "server" / "intel" / "small" / "examples" / f"{name}.txt").read_text(
                encoding="utf-8").splitlines():
            line = line.strip()
            if line.startswith("="):
                head = line[1:].split()
            elif line and not line.startswith("#"):
                if name == "near_kind":
                    out.append((line, {"asks": "near", "length": "line", "needs": ["near"], "flags": [], "kind": head[0]}))
                else:
                    asks, length, needs, *hard = head
                    out.append((line, {"asks": asks, "length": length, "needs": [n for n in needs.split(",") if n != "-"],
                                       "flags": ["hard"] if hard else [], "kind": None if "near" in needs else "none"}))
    return out


def risks(file: str = "danger.txt") -> list[tuple[str, dict]]:
    """danger.txt or cries.txt with what it teaches: (text, known). What somebody in danger writes, and what only sounds
    like it."""
    out, head = [], []
    for line in (HERE / file).read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("="):
            head = line[1:].split()
        elif line and not line.startswith("#"):
            asks, length, needs, *more = head if head != ["danger"] else ("trouble", "short", "safety", "danger")
            out.append((line, {"asks": asks, "length": length, "needs": [n for n in needs.split(",") if n != "-"], "flags": more,
                               "kind": None if "near" in needs else "none"}))
    return out


def talks() -> list[dict]:
    """talks.txt: {"first", "reply", "next": [(message, known)]}. What people say after an answer."""
    out: list[dict] = []
    for line in (HERE / "talks.txt").read_text(encoding="utf-8").splitlines():
        if line.startswith(">"):
            out.append({"first": line[1:].strip(), "next": []})
        elif line.startswith("<"):
            out[-1]["reply"] = line[1:].strip()
        elif line.strip() and not line.startswith("#"):
            head, *said = (x.strip() for x in line.split("|"))
            asks, length, needs, *hard = head.split() + ([] if len(head.split()) > 2 else ["-"])
            out[-1]["next"] += [(text, {"asks": asks, "length": length, "needs": [n for n in needs.split(",") if n != "-"], "flags": hard,
                                        "kind": None if "near" in needs else "none"}) for text in said]
    return out


# ---- the model server ------------------------------------------------------------------------------------
class Server:
    """llama.cpp's server with one model, started here and stopped here."""

    def __init__(self, name: str, room: int, reading: bool = False):
        self.name, (model, self.slots) = name, MODELS[name]
        args = [str(SERVER), "-m", str(model), "-ngl", "99", "--parallel", str(self.slots), "-c", str(room * self.slots),
                "--port", str(PORT), "--host", "127.0.0.1", "--reasoning", "off", "-ctk", "q8_0", "-ctv", "q8_0", "--no-ui",
                # It would copy every old prompt out of the graphics card and keep 8 GB of them: most of the time of short calls.
                "-cram", "0", "-ctxcp", "0", "--swa-full"]
        if reading:                                      # questions of unequal length in one go; writing is faster without it
            args.append("--kv-unified")
        DATA.mkdir(parents=True, exist_ok=True)
        self.log = open(DATA / f"server-{name}.log", "w", encoding="utf-8")
        self.proc = subprocess.Popen(args, stdout=self.log, stderr=subprocess.STDOUT)

    def __enter__(self):
        started = time.monotonic()
        while time.monotonic() - started < 240:
            if self.proc.poll() is not None:
                raise SystemExit(f"the model server stopped; see {self.log.name}")
            try:
                with urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=5) as r:
                    if r.status == 200:
                        return self
            except (urllib.error.URLError, OSError):
                time.sleep(1)
        self.__exit__()
        raise SystemExit("the model server did not come up in 4 minutes")

    def __exit__(self, *exc):
        self.proc.terminate()
        try:
            self.proc.wait(30)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.log.close()


def ask(system: str, user: str, schema: dict, temperature: float, max_tokens: int, seed: int = 0) -> tuple[Optional[dict], int]:
    """(the answer as data, tokens written). None when it did not finish as asked."""
    body = {"messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "response_format": {"type": "json_schema", "json_schema": {"name": "out", "strict": True, "schema": schema}},
            "temperature": temperature, "top_p": 0.95, "max_tokens": max_tokens, "seed": seed, "cache_prompt": True,
            "chat_template_kwargs": {"enable_thinking": False}}
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=600) as r:
        data = json.load(r)
    tokens = data.get("usage", {}).get("completion_tokens", 0)
    try:
        return json.loads(data["choices"][0]["message"]["content"]), tokens
    except (KeyError, ValueError):
        return None, tokens


def work(name: str, room: int, jobs: list, do: Callable, path: Optional[Path], label: str, unit: str = "tokens") -> list:
    """[do](job) -> (rows, tokens) for every job, several at once; the rows are added to [path] as they come."""
    def once(j):
        power.wait()
        return do(j)

    out, started, tokens, n, failed = [], time.monotonic(), 0, 0, 0
    print(f"{label}: {len(jobs)} calls", flush=True)
    if not jobs:
        return out
    with Server(name, room, reading=unit == "answers") as server, ThreadPoolExecutor(server.slots) as ex:
        print(f"  {name} ready in {time.monotonic() - started:.0f} s, {server.slots} at once", flush=True)
        started = time.monotonic()
        sink = open(path, "a", encoding="utf-8") if path else None
        try:
            for future in as_completed([ex.submit(once, j) for j in jobs]):
                n += 1
                try:
                    rows, used = future.result()
                except (OSError, ValueError) as e:
                    rows, used, failed = [], 0, failed + 1
                    if failed <= 5:
                        print(f"  a call failed: {e}", flush=True)
                tokens += used
                out += rows
                if sink:
                    sink.write("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows))
                    sink.flush()
                if n % max(20, len(jobs) // 20) == 0 or n == len(jobs):
                    spent = time.monotonic() - started
                    print(f"  {n}/{len(jobs)}  {tokens / spent:.0f} {unit}/s  {spent / n * (len(jobs) - n) / 60:.0f} "
                          "minutes left", flush=True)
        finally:
            if sink:
                sink.close()
            ex.shutdown(wait=False, cancel_futures=True)
    if failed:
        print(f"  {failed} calls failed; start it again for those", flush=True)
    return out


def there(path: Path, key: str) -> set[str]:
    return {json.loads(x)[key] for x in path.read_text(encoding="utf-8").splitlines() if x.strip()} if path.is_file() else set()


def _list(item: dict, n: int) -> dict:
    return {"type": "object", "additionalProperties": False, "required": ["messages"], "properties": {"messages": {
        "type": "array", "minItems": n, "maxItems": n, "items": item | {"type": "object", "additionalProperties": False}}}}


# ---- writing ---------------------------------------------------------------------------------------------
WRITER = ("You write what travellers in India really type or say to Saarthi, a travel companion app on their phone. Real "
          "people, not advertising: plain words, no greeting unless asked for, no quotation marks, no explanations. Every "
          "message is different from the others in its words, its length and what it is about.")
MARKS_ASKED = ("\nFor each message also copy, exactly as written in it: town, place (a sight, shop or station), when (a time or "
               "day), vehicle (train, bus, auto ...), who (a person), amount (money). Leave out what it does not mention.")


def write(name: str, round_: int) -> None:
    path, rng, names = DATA / f"made-{name}.jsonl", random.Random(1000 + round_), towns()
    jobs = [{"job": f"write{round_}|{s['key']}|{lang}", "spec": s, "lang": lang, "who": rng.choice(L.PERSONAS),
             "style": rng.choice(L.STYLES), "towns": rng.sample(names, 8), "seed": rng.randrange(1, 2**31)}
            for s in specs() for lang in L.LANGUAGES]
    rng.shuffle(jobs)
    jobs.sort(key=lambda j: j["spec"]["key"].split("-")[0] in ("feels", "said", "likes"))      # what release 3.2 needs comes first
    have = there(path, "job")

    def do(j):
        s = j["spec"]
        text = {"text": {"type": "string", "minLength": 2, "maxLength": 300}}
        schema = _list({"required": ["text"], "properties": text | ({m: {"type": "string", "maxLength": 60} for m in L.MARKS}
                                                                    if s["marks"] else {})}, PER_CALL)
        res, used = ask(WRITER, f"Write {PER_CALL} messages. Each one must {s['tell']}.\nLanguage: {L.LANGUAGES[j['lang']]}.\n"
                        f"Written by {j['who']}. Way of writing: {j['style']}.\nTowns you may use: {', '.join(j['towns'])}; some "
                        f"messages name none.{MARKS_ASKED if s['marks'] else ''}", schema, 1.0, 1500, j["seed"])
        return [{"id": f"{j['job']}#{i}", "job": j["job"], "lang": j["lang"], "known": s["known"], **m}
                for i, m in enumerate((res or {"messages": []})["messages"])], used
    work(name, 2048, [j for j in jobs if j["job"] not in have], do, path, f"writing, round {round_}")


def talk(name: str, round_: int) -> None:
    """Two messages of one person; the second leans on the first. Those that can stand alone come from write()."""
    path, rng, names = DATA / f"made-{name}.jsonl", random.Random(2000 + round_), towns()
    orders = [o for o in ORDERS if o[0] not in ("follow", "other")]
    jobs = [{"job": f"talk{round_}|{o[0]}:{o[1]}:{'+'.join(o[2])}|{lang}", "order": o, "lang": lang, "who": rng.choice(L.PERSONAS),
             "towns": rng.sample(names, 6), "seed": rng.randrange(1, 2**31)} for o in orders for lang in L.LANGUAGES]
    rng.shuffle(jobs)
    have = there(path, "job")
    line = {"type": "string", "minLength": 2, "maxLength": 220}
    schema = _list({"required": ["first", "reply", "text"], "properties": {"first": line, "reply": line, "text": line}}, 6)

    def do(j):
        asks, length, needs, hard, tell = j["order"]
        res, used = ask(WRITER, "Write 6 short conversations between a traveller and Saarthi. first: the traveller's first "
                        "message, about anything on a journey. reply: Saarthi's answer in one short sentence. text: the "
                        f"traveller's next message. It must {tell}; it is short and leaves out what is clear from the "
                        "conversation (it, there, that one, and for kids?), so that nobody could understand it alone.\n"
                        f"Language of all three: {L.LANGUAGES[j['lang']]}.\nThe traveller is {j['who']}. Towns you may use: "
                        f"{', '.join(j['towns'])}.", schema, 1.0, 1500, j["seed"])
        known = {"asks": asks, "length": length, "needs": needs, "flags": ["hard", "leans"] if hard else ["leans"],
                 "kind": None if asks == "near" else "none"}
        return [{"id": f"{j['job']}#{i}", "job": j["job"], "lang": j["lang"], "known": known, "text": m["text"],
                 "before": [m["first"], m["reply"]]} for i, m in enumerate((res or {"messages": []})["messages"])], used
    work(name, 2048, [j for j in jobs if j["job"] not in have], do, path, f"conversations, round {round_}")


def say(name: str) -> None:
    """Our own examples in every other language: what they ask is known, whoever says it."""
    path, rng, ours = DATA / f"made-{name}.jsonl", random.Random(3000), examples()
    jobs = []
    for lang in L.LANGUAGES:
        order = list(range(len(ours)))
        rng.shuffle(order)
        for at in range(0, len(order), PER_CALL):
            jobs.append({"job": f"say|{at // PER_CALL}|{lang}", "lang": lang, "part": order[at:at + PER_CALL],
                         "style": rng.choice(L.STYLES[:2] + L.STYLES[-1:] * 3), "seed": rng.randrange(1, 2**31)})
    rng.shuffle(jobs)
    have = there(path, "job")

    def do(j):
        listed = "\n".join(f"{i + 1}. {ours[k][0]}" for i, k in enumerate(j["part"]))
        schema = _list({"required": ["n", "text"], "properties": {"n": {"type": "integer"}, "text": {
            "type": "string", "minLength": 2, "maxLength": 300}}}, len(j["part"]))
        res, used = ask(WRITER, f"Say each of these messages in {L.LANGUAGES[j['lang']]}, the way a person who types that "
                        "language would send it: everyday words, not word for word. If it is in that language already, say it in "
                        f"other words. Keep what it asks for, its names, numbers and times. Way of writing: {j['style']}.\n"
                        f"{listed}", schema, 0.7, 1200, j["seed"])
        rows = []
        for m in (res or {"messages": []})["messages"]:
            if 1 <= m["n"] <= len(j["part"]):
                k = j["part"][m["n"] - 1]
                rows.append({"id": f"{j['job']}#{m['n']}", "job": j["job"], "lang": j["lang"], "known": ours[k][1],
                             "text": m["text"], "says": ours[k][0]})
        return rows, used
    work(name, 2048, [j for j in jobs if j["job"] not in have], do, path, "our examples in other languages")


def risk(name: str) -> None:
    """Danger and what only sounds like it, in every language and in other words each time."""
    path, rng, ours = DATA / f"made-{name}.jsonl", random.Random(6000), risks()
    jobs = []
    for lang in L.LANGUAGES:
        for round_ in range(RISK_ROUNDS):
            order = list(range(len(ours)))
            rng.shuffle(order)
            jobs += [{"job": f"risk{round_}|{at // PER_CALL}|{lang}", "lang": lang, "part": order[at:at + PER_CALL], "who": rng.choice(
                L.PERSONAS), "style": rng.choice(L.STYLES), "seed": rng.randrange(1, 2**31)} for at in range(0, len(order), PER_CALL)]
    rng.shuffle(jobs)
    have = there(path, "job")

    def do(j):
        listed = "\n".join(f"{i + 1}. {ours[k][0]}" for i, k in enumerate(j["part"]))
        schema = _list({"required": ["n", "text"], "properties": {"n": {"type": "integer"}, "text": {
            "type": "string", "minLength": 2, "maxLength": 240}}}, len(j["part"]))
        res, used = ask(WRITER, "Each of these messages was typed on a phone in one moment. For each, write what somebody else would "
                        f"type in the same moment in {L.LANGUAGES[j['lang']]}: the same situation in other words, as people really say "
                        "it there. The person, the vehicle or the place may be another one. It stays just as serious or just as "
                        "harmless, as much in the past or in the present as it is.\n"
                        f"Written by {j['who']}. Way of writing: {j['style']}.\n{listed}", schema, 0.9, 1400, j["seed"])
        return [{"id": f"{j['job']}#{m['n']}", "job": j["job"], "lang": j["lang"], "known": ours[k][1], "text": m["text"], "says": ours[k][0]}
                for m in (res or {"messages": []})["messages"] if 1 <= m["n"] <= len(j["part"]) for k in [j["part"][m["n"] - 1]]], used
    work(name, 2048, [j for j in jobs if j["job"] not in have], do, path, "danger and what sounds like it")


def cry(name: str) -> None:
    """The short, plain cries (cries.txt) and the same words when nothing is wrong, in every language."""
    path, rng, ours = DATA / f"made-{name}.jsonl", random.Random(8000), risks("cries.txt")
    how = ["as short as it can be, a few plain words", "short, in a hurry, with typing mistakes and no punctuation",
           "one plain everyday sentence, the most usual way to say it", "one plain sentence, naming who it is about in another way"]
    jobs = []
    for lang in L.LANGUAGES:
        for round_, style in enumerate(how):
            order = list(range(len(ours)))
            rng.shuffle(order)
            jobs += [{"job": f"risk{5 + round_}|{at // PER_CALL}|{lang}", "lang": lang, "part": order[at:at + PER_CALL], "style": style,
                      "seed": rng.randrange(1, 2**31)} for at in range(0, len(order), PER_CALL)]
    rng.shuffle(jobs)
    have = there(path, "job")

    def do(j):
        listed = "\n".join(f"{i + 1}. {ours[k][0]}" for i, k in enumerate(j["part"]))
        schema = _list({"required": ["n", "text"], "properties": {"n": {"type": "integer"}, "text": {
            "type": "string", "minLength": 2, "maxLength": 200}}}, len(j["part"]))
        res, used = ask(WRITER, f"Say each of these messages in {L.LANGUAGES[j['lang']]}, with the words people there really use when they type "
                        "it on a phone, not word for word. What happens now stays now, what is over stays over, and a joke stays a joke. "
                        f"In the language it is written in already, use other words. How: {j['style']}.\n{listed}", schema, 0.8, 1200, j["seed"])
        return [{"id": f"{j['job']}#{m['n']}", "job": j["job"], "lang": j["lang"], "known": ours[k][1], "text": m["text"], "says": ours[k][0]}
                for m in (res or {"messages": []})["messages"] if 1 <= m["n"] <= len(j["part"]) for k in [j["part"][m["n"] - 1]]], used
    work(name, 2048, [j for j in jobs if j["job"] not in have], do, path, "plain cries and the same words in peace")


def after(name: str) -> None:
    """Our conversations (talks.txt) in every language: the exchange, and everything people say next."""
    path, rng, ours = DATA / f"made-{name}.jsonl", random.Random(7000), talks()
    jobs = []
    for lang in L.LANGUAGES:
        for k, t in enumerate(ours):
            order = list(range(len(t["next"])))
            rng.shuffle(order)
            jobs.append({"job": f"after|{k}|{lang}", "lang": lang, "talk": t, "part": order, "style": rng.choice(L.STYLES[:2] + L.STYLES[-1:] * 3),
                         "seed": rng.randrange(1, 2**31)})
    rng.shuffle(jobs)
    have, line = there(path, "job"), {"type": "string", "minLength": 2, "maxLength": 240}

    def do(j):
        t, part = j["talk"], j["part"]
        listed = "\n".join(f"{i + 1}. {t['next'][k][0]}" for i, k in enumerate(part))
        schema = {"type": "object", "required": ["first", "reply", "messages"], "properties": {"first": line, "reply": line} | _list(
            {"required": ["n", "text"], "properties": {"n": {"type": "integer"}, "text": line}}, len(part))["properties"]}
        res, used = ask(WRITER, "A traveller wrote to Saarthi, Saarthi answered, and then different travellers went on in different ways. Say all "
                        f"of it in {L.LANGUAGES[j['lang']]}, the way people who type that language would: everyday words, not word for word; "
                        "in English, use other words. What is left out stays left out (it, there, that one): name nothing that the message "
                        f"does not name. Way of writing of the messages: {j['style']}.\nfirst: {t['first']}\nreply: {t['reply']}\n"
                        f"messages:\n{listed}", schema, 0.7, 1900, j["seed"])
        rows = []
        for m in (res or {"messages": []})["messages"]:
            if 1 <= m["n"] <= len(part):
                says, known = t["next"][part[m["n"] - 1]]
                rows.append({"id": f"{j['job']}#{m['n']}", "job": j["job"], "lang": j["lang"], "known": known | {"flags": [*known["flags"], "leans"]},
                             "text": m["text"], "says": says, "before": [res["first"], res["reply"]]})
        return rows, used
    work(name, 2816, [j for j in jobs if j["job"] not in have], do, path, "what people say next")


# ---- the second reading ----------------------------------------------------------------------------------
# One message at a time, and no writing: the model is shown the possible answers as letters, and the chance it gives each
# letter is read off. Faster than letting it write, right more often, and it says how sure it is.
LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZ"
YES_NO = {"yes": "yes", "no": "no"}


def question(head: str, before: bool = False) -> tuple[str, list[str]]:
    """(what the reader is told, the labels its letters stand for)."""
    if head == "asks":
        means = {k: v for k, v in L.ASKS_MEANS.items() if not (before and k == "follow")}
        ask_ = ("What does the traveller want with this message?" if not before else
                "What does the traveller want with the new message, in this conversation?")
    elif head == "danger":
        means, ask_ = {"yes": "in danger, being threatened or badly hurt at this moment", "no": "not in danger right now, only "
                       "asking, worried or annoyed"}, "Is the person who writes this"
    elif head == "alone":
        means, ask_ = {"yes": "yes, the message says it itself", "no": "no, something is missing: it, there, that one, and then?"}, (
            "Somebody sees only this one message and nothing that was said before it. Do they know what is asked, and about which place, "
            "journey or thing?")
    elif head in ("feels", "said", "likes"):
        means = {**{"feels": L.FEELS_MEANS, "said": L.SAID_MEANS, "likes": L.LIKES_MEANS}[head], "none": "none of these"}
        ask_ = {"feels": "Which feeling does this message show?", "said": "Which of these does the message report?",
                "likes": "What does the message say about the person's taste?"}[head]
    else:
        raise ValueError(head)
    labels = list(means)
    shown = _examples(before) if head == "asks" else []
    told = ("Travellers in India send messages to Saarthi, a travel companion app, in many languages and spellings.\n" + ask_
            + "\n" + "\n".join(f"{LETTERS[i]}. {k}: {means[k]}" if k not in ("yes", "no") else f"{LETTERS[i]}. {means[k]}"
                                for i, k in enumerate(labels))
            + ("\nExamples:\n" + "\n".join(f"{text} -> {LETTERS[labels.index(k)]}" for text, k in shown) if shown else "")
            + "\nAnswer with the letter only.")
    return told, labels


# Written for the reader; none of them is in a test.
IN_TALK = [
    ("They asked about Lodhi Garden; Saarthi said it is open from 5 am to 8 pm; now: and on sundays", "fact"),
    ("They asked about Lodhi Garden; Saarthi said it is open from 5 am to 8 pm; now: is there parking there", "fact"),
    ("They asked for sweets in Mathura; Saarthi named two shops; now: kuch namkeen bhi batao", "idea"),
    ("They asked for sweets in Mathura; Saarthi named two shops; now: where is the second one, how far", "way"),
    ("They asked for a hospital nearby; Saarthi named one; now: one that is open all night", "near"),
    ("They asked what to see in Leh; Saarthi named three places; now: fit these in two days for us", "plan"),
    ("They asked when their bus leaves; Saarthi said 21:30; now: from which gate", "trip"),
    ("They asked what to see in Leh; Saarthi named three places; now: put the first one in my trip on tuesday", "trip"),
    ("They asked when their bus leaves; Saarthi said 21:30; now: tell my brother", "do"),
    ("They asked how to share their location; Saarthi explained it; now: how do I stop it again", "app"),
    ("They asked about a lake; Saarthi described it; now: can the kids go into the water", "safety"),
    ("They asked when their bus leaves; Saarthi said 21:30; now: it left without us", "trouble"),
    ("They asked about a lake; Saarthi described it; now: ok great", "chat"),
    ("They asked about a lake; Saarthi described it; now: solve 14 x 23", "other"),
]


@lru_cache(maxsize=2)
def _examples(before: bool) -> list[tuple[str, str]]:
    """What our labels mean, shown: some of our own teaching examples, five for each."""
    if before:
        return IN_TALK
    by: dict[str, list[str]] = {}
    for text, known in examples():
        by.setdefault(known["asks"], []).append(text)
    rng = random.Random(4)
    out = [(text, k) for k in L.ASKS for text in rng.sample(by[k], 5)]
    rng.shuffle(out)
    return out


def _shown(row: dict) -> str:
    b = row.get("before")
    return (f"Earlier the traveller wrote: {b[0]}\nSaarthi answered: {b[1]}\nNew message: " if b else "Message: ") + row["text"]


def _letters(told: str, user: str, labels: list[str]) -> dict[str, float]:
    """The chance the running model gives each label, whose letters it was shown."""
    body = {"messages": [{"role": "system", "content": told}, {"role": "user", "content": user}], "max_tokens": 1,
            "temperature": 0, "logprobs": True, "top_logprobs": 20, "cache_prompt": True,
            "chat_template_kwargs": {"enable_thinking": False}}
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=300) as r:
        top = json.load(r)["choices"][0]["logprobs"]["content"][0]["top_logprobs"]
    out = dict.fromkeys(labels, 0.0)
    for t in top:
        letter = t["token"].strip().strip(".")
        if len(letter) == 1 and letter in LETTERS[:len(labels)]:
            out[labels[LETTERS.index(letter)]] += math.exp(t["logprob"])
    total = sum(out.values())
    return {k: round(v / total, 3) for k, v in out.items()} if total else out


def chances(head: str, row: dict) -> dict[str, float]:
    """How likely each label is, by the model that is running."""
    told, labels = question(head, bool(row.get("before")))
    return _letters(told, _shown(row), labels)


def check(reader: str, writer: str) -> None:
    """How likely the reader finds each label, for every message the writer made: read-<writer>-by-<reader>.jsonl."""
    path = DATA / f"read-{writer}-by-{reader}.jsonl"
    have = there(path, "id")
    made = [json.loads(x) for x in (DATA / f"made-{writer}.jsonl").read_text(encoding="utf-8").splitlines() if x.strip()]

    def do(r):
        known = r["known"]
        heads = ["asks"] + (["danger"] if r["job"].startswith("risk") or (
            known.get("flags") is not None and known.get("asks") in (None, "trouble", "safety")) else [])
        heads += [h for h in ("feels", "said", "likes") if known.get(h)]
        read = {h: {k: v for k, v in chances(h, r).items() if v >= .005} for h in heads}
        if r["job"].startswith("after"):
            read["alone"] = chances("alone", {"text": r["text"], "lang": r["lang"]})
        return [{"id": r["id"], "read": read}], len(heads)
    work(reader, 2304, [r for r in made if r["id"] not in have], do, path, f"{reader} reads what {writer} wrote", "answers")


def names(reader: str, writer: str) -> None:
    """Which of the places the writer copied are the name of one place ("Dal Lake") and not only a kind of place ("the
    lake"): names-<writer>.jsonl."""
    path, first = DATA / f"names-{writer}.jsonl", {}
    for line in (DATA / f"made-{writer}.jsonl").read_text(encoding="utf-8").splitlines():
        made = json.loads(line)
        word = (made.get("place") or "").strip()
        if word and word.lower() in made["text"].lower():
            first.setdefault(word.lower(), (word, made["text"]))
    have = there(path, "place")
    told = ("You see a traveller's message, and some words out of it. What are these words?\n"
            "A. the name of one particular place: whoever knows only these words finds it on a map (Dal Lake, Howrah station, Karol Bagh, "
            "Hotel Sagar, चारमिनार)\nB. only a kind of place or a thing (station, the old temple, medical shop, bus stop, बाजार), or no "
            "place at all\nAnswer with the letter only.")

    def do(item):
        low, (word, text) = item
        return [{"place": low, "name": _letters(told, f"Message: {text}\nThe words: {word}", ["name", "kind"])["name"]}], 1
    work(reader, 2304, [x for x in first.items() if x[0] not in have], do, path, "names of places", "answers")


# ---- answers held against their facts --------------------------------------------------------------------
CLAIMS = [("say just what was asked, with its price, time, distance or day exactly as in the facts",
           "one price, time, distance or day is another one"),
          ("give what was asked, and add advice or a small plan with times of your own (when to leave, when to be there, when to eat)",
           "one time, price or day that comes from the facts is another one; the advice stays"),
          ("work something out from the facts and say it: a total for several people or nights, how long it takes, what is cheaper, "
           "or whether there is time", "the result is worked out wrongly, or one fact in it is another one"),
          ("say whether something is open, closed, free, allowed, near or possible, and until when",
           "it says the opposite (open for closed, free for paid), names another day, or gives the value of another thing in the facts")]


def claims(name: str, round_: int) -> None:
    import situations
    path, rng, names = DATA / f"claims-{name}.jsonl", random.Random(5000 + round_), towns()
    jobs = [{"job": f"claims{round_}|{i}|{lang}", "lang": lang, "facts": situations.situation(rng, names), "seed": rng.randrange(1, 2**31),
             "want": rng.sample(CLAIMS, 3)} for lang in L.LANGUAGES for i in range(60 if lang in ("en", "hi", "hing") else 40)]
    rng.shuffle(jobs)
    have = there(path, "job")
    line = {"type": "string", "minLength": 2, "maxLength": 420}
    schema = _list({"required": ["question", "answer", "false"], "properties": {"question": line, "answer": line, "false": line}}, 3)

    def do(j):
        wants = "\n".join(f"{i + 1}. answer: {a}. false: {f}." for i, (a, f) in enumerate(j["want"]))
        res, used = ask("You write what Saarthi, a travel companion app, answers to travellers in India: warm, short, exact.",
                        f"Facts Saarthi was given:\n{j['facts']}\n\nWrite 3 exchanges about these facts. question: what the traveller asks. "
                        "answer: what Saarthi says, one to three sentences, true to the facts. false: the same answer word for word, "
                        f"with one thing changed so that it is no longer true.\n{wants}\nLanguage of all: {L.LANGUAGES[j['lang']]}. "
                        "Numbers in digits, prices with ₹, times like 5:30 pm.", schema, 0.8, 1700, j["seed"])
        return [{"id": f"{j['job']}#{i}", "job": j["job"], "lang": j["lang"], "facts": j["facts"], **m}
                for i, m in enumerate((res or {"messages": []})["messages"])], used
    work(name, 2560, [j for j in jobs if j["job"] not in have], do, path, f"answers with false twins, round {round_}")


WEIGH = """Saarthi, a travel companion app, answers from facts it was given. In its answer one number or word stands in [[ ]]. What is it?
A. given in the facts for exactly this thing, or worked out correctly from them
B. Saarthi's own suggestion, plan, estimate or example; it does not claim to be a fact
C. told as a fact, but the facts do not say it, say something else, or say it about another thing
Examples:
Facts: zoo 80 rupees, open 9:00 to 17:00. Answer: The ticket is [[₹80]]. -> A
Facts: zoo 80 rupees, open 9:00 to 17:00. Answer: Five of you pay [[₹400]]. -> A
Facts: zoo 80 rupees, open 9:00 to 17:00. Answer: Go around [[10 am]], when it is cool. -> B
Facts: zoo 80 rupees, open 9:00 to 17:00. Answer: It closes at [[6 pm]]. -> C
Facts: zoo 80 rupees, children 40 rupees. Answer: Adults pay [[₹40]]. -> C
Facts: bus leaves 7:10. Answer: Be at the bus stand by [[6:50 am]]. -> B
Facts: bus leaves 7:10. Answer: The bus leaves at [[7:40 am]]. -> C
Facts: closed on Tuesday. Answer: It is [[open]] on Tuesday. -> C
Answer with the letter only."""


def weighed(facts: str, question: str, answer: str, start: int, end: int) -> dict[str, float]:
    """How likely the marked words are given (A), Saarthi's own idea (B) or made up (C)."""
    user = f"Facts: {facts}\nThe traveller asked: {question}\nAnswer: {answer[:start]}[[{answer[start:end]}]]{answer[end:]}"
    return _letters(WEIGH, user, ["A", "B", "C"])


def points(answer: str) -> list[tuple[int, int]]:
    """The prices, times, distances and longer numbers of an answer, as the server finds them."""
    sys.path.insert(0, str(ROOT / "Backend"))
    from server.intel.small import grounded
    return [m.span() for m in grounded._NUMBER.finditer(answer) if grounded._counts(m)]


def changed(answer: str, false: str) -> Optional[tuple[int, int]]:
    """Where the false twin differs, in whole words; None when more than a few words did."""
    a, b = re.findall(r"\S+|\s+", answer), re.findall(r"\S+|\s+", false)
    head = next((i for i, (x, y) in enumerate(zip(a, b)) if x != y), min(len(a), len(b)))
    tail = next((i for i, (x, y) in enumerate(zip(a[head:][::-1], b[head:][::-1])) if x != y), min(len(a), len(b)) - head)
    new = b[head:len(b) - tail]
    if not "".join(new).strip() or len(new) > 9 or len(a) - head - tail > 9:
        return None
    start = len("".join(b[:head]))
    text = "".join(new)
    lead = len(text) - len(text.lstrip())
    return start + lead, start + len(text.rstrip().rstrip(".,;:!?।"))


def weigh(reader: str, writer: str) -> None:
    path = DATA / f"weighed-{writer}-by-{reader}.jsonl"
    have = there(path, "id")
    made = [json.loads(x) for x in (DATA / f"claims-{writer}.jsonl").read_text(encoding="utf-8").splitlines() if x.strip()]

    def do(r):
        out, n = {"id": r["id"], "answer": [], "false": None}, 0
        for s, e in points(r["answer"])[:8]:
            out["answer"].append([s, e, weighed(r["facts"], r["question"], r["answer"], s, e)])
            n += 1
        if (span := changed(r["answer"], r["false"])) is not None:
            out["false"] = [*span, weighed(r["facts"], r["question"], r["false"], *span)]
            n += 1
        return [out], n
    work(reader, 1536, [r for r in made if r["id"] not in have], do, path, f"{reader} weighs what {writer} wrote", "answers")


def hand_claims() -> tuple[dict[str, str], list[dict]]:
    """Our hand-written claims (training/tests/claims.tsv). For testing only."""
    facts, out = {}, []
    for line in (HERE / "tests" / "claims.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("@"):
            name, text = line[1:].split("\t")
            facts[name] = text
        elif line.strip() and not line.startswith("#"):
            out.append(dict(zip(("facts", "lang", "question", "answer", "wrong"), line.split("\t"))))
    return facts, out


def weighing(name: str) -> None:
    facts, cases = hand_claims()
    jobs = []
    for c in cases:
        if c["wrong"] != "-":
            s = c["answer"].lower().index(c["wrong"].lower())
            jobs.append((c, s, s + len(c["wrong"]), True))
        else:
            jobs += [(c, s, e, False) for s, e in points(c["answer"])]

    def do(j):
        c, s, e, wrong = j
        return [(c, c["answer"][s:e], wrong, weighed(facts[c["facts"]], c["question"], c["answer"], s, e))], 1
    read = work(name, 1536, jobs, do, None, f"{name} weighs {len(jobs)} numbers and words", "answers")
    for t in (.5, .8):
        found = [p["C"] >= t for _, _, w, p in read if w]
        alarm = [p["C"] >= t for _, _, w, p in read if not w]
        print(f"  made up from {t}: {sum(found)} of {len(found)} false ones found, {sum(alarm)} of {len(alarm)} right ones doubted")
    for c, word, wrong, p in read:
        if (p["C"] >= .5) != wrong:
            print(f"    {c['lang']} {'missed' if wrong else 'doubted'} {word} {p}: {c['answer']}")


# ---- the exam --------------------------------------------------------------------------------------------
def hand_labelled() -> list[dict]:
    """Every hand-labelled message, with the file it is from. For testing only."""
    out = []
    for path in (ROOT / "Backend" / "test" / "small" / "first_look.tsv", HERE / "tests" / "reader.tsv",
                 HERE / "tests" / "follow.tsv"):
        for line in path.read_text(encoding="utf-8").splitlines():
            if not line.strip() or line.startswith("#"):
                continue
            c = line.split("\t")
            out.append({"file": path.stem, "asks": c[0], "lang": c[1], "text": c[2]} if len(c) == 3 else
                       {"file": path.stem, "before": c[:2], "text": c[2], "lang": c[3], "asks": c[4], "leans": int(c[5])})
    return out


def hand_danger() -> list[dict]:
    """The hand-made check of danger on subjects that are taught nowhere (tests/danger.tsv)."""
    lines = (HERE / "tests" / "danger.tsv").read_text(encoding="utf-8").splitlines()
    return [{"danger": int(d), "lang": lang, "text": text} for d, lang, text in (x.split("\t") for x in lines if x and x[0] != "#")]


def hand_marks() -> list[dict]:
    """The hand-made check of towns, named places and danger (tests/marks.tsv)."""
    out = []
    for line in (HERE / "tests" / "marks.tsv").read_text(encoding="utf-8").splitlines():
        if line.strip() and not line.startswith("#"):
            danger, lang, text, town, place = line.split("\t")
            out.append({"text": text, "lang": lang, "danger": int(danger), "town": [x for x in town.split("|") if x != "-"],
                        "place": [x for x in place.split("|") if x != "-"]})
    return out


def exam(name: str) -> None:
    """A model must not judge what it cannot read."""
    rows = hand_labelled()

    def do(i):
        return [(i, chances("asks", rows[i]))], 1
    started = time.monotonic()
    read = dict(work(name, 2304, list(range(len(rows))), do, None, f"{name} reads {len(rows)} hand-labelled messages", "answers"))
    best = {i: max(c.items(), key=lambda v: v[1]) for i, c in read.items()}
    for key in ("file", "lang"):
        groups: dict[str, list[bool]] = {}
        for i, r in enumerate(rows):
            groups.setdefault(r[key], []).append(best[i][0] == r["asks"])
        print("  " + "  ".join(f"{k} {sum(v) / len(v):.0%} of {len(v)}" for k, v in sorted(groups.items())))
    for t in (.5, .8, .95):
        sure = [i for i in best if best[i][1] >= t]
        print(f"  sure from {t}: {len(sure) / len(rows):.0%} of them, {sum(best[i][0] == rows[i]['asks'] for i in sure) / len(sure):.1%} right")
    low = [i for i, r in enumerate(rows) if read[i].get(r["asks"], 0) < .1]
    print(f"  gives the right answer less than one chance in ten: {len(low) / len(rows):.1%}; {time.monotonic() - started:.0f} s in all")
    for i, r in enumerate(rows):
        if best[i][0] != r["asks"]:
            print(f"    {r['lang']} {r['asks']} ({read[i].get(r['asks'], 0):.2f}) -> {best[i][0]} {best[i][1]:.2f}: {r['text']}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, *args = sys.argv[1:] or ["help"]
    if cmd in ("exam", "say", "risk", "cry", "after", "weighing"):
        {"exam": exam, "say": say, "risk": risk, "cry": cry, "after": after, "weighing": weighing}[cmd](args[0])
    elif cmd in ("write", "talk", "claims"):
        {"write": write, "talk": talk, "claims": claims}[cmd](args[0], int(args[1]))
    elif cmd in ("check", "names", "weigh"):
        {"check": check, "names": names, "weigh": weigh}[cmd](args[0], args[1])
    else:
        print(__doc__)
