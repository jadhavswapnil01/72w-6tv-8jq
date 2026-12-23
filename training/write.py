"""Teaching sentences made by free models on this computer (llama.cpp's server, on the graphics card).

    python training/write.py exam qwen             how well a model reads our hand-labelled messages, per language
    python training/write.py say gemma             our own examples said in every other language (the label is known)
    python training/write.py write gemma 0         new messages of every kind; round 0, 1, 2 ... with other people and styles
    python training/write.py talk gemma 0          two-message conversations, of which the second is taught
    python training/write.py check qwen gemma      a second reading, by the first name, of what the second one made; the
                                                   reader is not told what was meant (data.py keeps what both agree on)

Needs training/fetch.py llama writer-gemma writer-qwen. Everything lands in training/out/data/. Stopping and starting
again goes on where it was.
"""
from __future__ import annotations

import json
import math
import random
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

ROOT = HERE.parent
OUT = HERE / "out"
DATA = OUT / "data"
SERVER = OUT / "tools" / "llama" / "llama-server.exe"
# file, requests answered at the same time (what fits into 6 GB beside the model)
MODELS = {"gemma": (OUT / "models" / "writer-gemma" / "gemma-4-E4B-it-Q4_K_M.gguf", 16),
          "qwen": (OUT / "models" / "writer-qwen" / "Qwen3.5-4B-Q4_K_M.gguf", 16)}
PORT = 8089
PER_CALL = 10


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


# ---- the model server ------------------------------------------------------------------------------------
class Server:
    """llama.cpp's server with one model, started here and stopped here."""

    def __init__(self, name: str, room: int):
        self.name, (model, self.slots) = name, MODELS[name]
        args = [str(SERVER), "-m", str(model), "-ngl", "99", "--parallel", str(self.slots), "-c", str(room * self.slots),
                "--port", str(PORT), "--host", "127.0.0.1", "--reasoning", "off", "-ctk", "q8_0", "-ctv", "q8_0", "--no-ui"]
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
    out, started, tokens, n, failed = [], time.monotonic(), 0, 0, 0
    print(f"{label}: {len(jobs)} calls", flush=True)
    if not jobs:
        return out
    with Server(name, room) as server, ThreadPoolExecutor(server.slots) as ex:
        print(f"  {name} ready in {time.monotonic() - started:.0f} s, {server.slots} at once", flush=True)
        started = time.monotonic()
        sink = open(path, "a", encoding="utf-8") if path else None
        try:
            for future in as_completed([ex.submit(do, j) for j in jobs]):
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


def chances(head: str, row: dict) -> dict[str, float]:
    """How likely each label is, by the model that is running."""
    told, labels = question(head, bool(row.get("before")))
    body = {"messages": [{"role": "system", "content": told}, {"role": "user", "content": _shown(row)}], "max_tokens": 1,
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
    return {k: v / total for k, v in out.items()} if total else out


def check(reader: str, writer: str) -> None:
    """How likely the reader finds each label, for every message the writer made: read-<writer>-by-<reader>.jsonl."""
    path = DATA / f"read-{writer}-by-{reader}.jsonl"
    have = there(path, "id")
    made = [json.loads(x) for x in (DATA / f"made-{writer}.jsonl").read_text(encoding="utf-8").splitlines() if x.strip()]

    def do(r):
        known = r["known"]
        heads = ["asks"] + (["danger"] if known.get("flags") is not None and (known.get("asks") in (None, "trouble", "safety")) else [])
        heads += [h for h in ("feels", "said", "likes") if known.get(h)]
        read = {h: {k: round(v, 3) for k, v in chances(h, r).items() if v >= .005} for h in heads}
        return [{"id": r["id"], "read": read}], len(heads)
    work(reader, 2304, [r for r in made if r["id"] not in have], do, path, f"{reader} reads what {writer} wrote", "answers")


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
    if cmd in ("exam", "say"):
        {"exam": exam, "say": say}[cmd](args[0])
    elif cmd in ("write", "talk"):
        {"write": write, "talk": talk}[cmd](args[0], int(args[1]))
    elif cmd == "check":
        check(args[0], args[1])
    else:
        print(__doc__)
