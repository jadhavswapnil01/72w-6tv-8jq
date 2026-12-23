"""Teaching sentences written by a free model on this computer (llama.cpp's server), then read a second time by another
model that is not told what was meant. Only what both agree on is taught.

    python training/write.py exam gemma            how well the model reads our hand-labelled messages, per language
    python training/write.py write gemma 0         one round of writing (0, 1, 2 ... each with other people and styles)
    python training/write.py check qwen gemma      the second reading, by the first name, of what the second name wrote

Needs training/fetch.py llama writer-gemma writer-qwen. Everything lands in training/out/data/. Stopping and starting
again goes on where it was.
"""
from __future__ import annotations

import json
import random
import subprocess
import sys
import time
import urllib.error
import urllib.request
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import labels as L  # noqa: E402

OUT = HERE / "out"
DATA = OUT / "data"
SERVER = OUT / "tools" / "llama" / "llama-server.exe"
MODELS = {"gemma": OUT / "models" / "writer-gemma" / "gemma-4-E4B-it-Q4_K_M.gguf",
          "qwen": OUT / "models" / "writer-qwen" / "Qwen3.5-4B-Q4_K_M.gguf"}
PORT = 8089
SLOTS = 6
PER_CALL = 10

SPEC_FIELDS = ("asks", "length", "needs", "flags", "kind", "feels", "said", "likes")


def specs() -> list[dict]:
    """Every kind of sentence to be written, with what is then known about it."""
    out = []

    def add(key, tell, spans=True, **known):
        known.setdefault("flags", [])
        out.append({"key": key, "tell": tell, "spans": spans, "known": known})

    for asks, length, needs, hard, tell in [
        ("fact", "line", ["guide"], 0, "one simple fact about a place: a timing, ticket price, weekly holiday, camera fee, "
                                       "age, the meaning of a local word"),
        ("fact", "normal", ["guide"], 0, "rules, customs, dress code, what to carry, what a local speciality is"),
        ("fact", "detailed", ["guide"], 0, "the story or history of a place or festival, or to explain or compare two places"),
        ("fact", "detailed", ["guide"], 1, "advice where money, permits, rules or health matter"),
        ("idea", "normal", ["guide"], 0, "what to see, eat or do in a town or area"),
        ("idea", "normal", ["guide", "weather"], 0, "what to do given the weather: rain, heat, fog, cold"),
        ("idea", "normal", ["guide", "news"], 0, "what is happening there today: festivals, events, markets now"),
        ("near", "normal", ["near", "guide"], 0, "which nearby places of a kind are good (not only the closest one)"),
        ("way", "short", ["guide"], 0, "how to get somewhere, how far it is, or what an auto, cab or bus costs"),
        ("plan", "plan", ["guide", "trip", "weather"], 1, "to plan a day or several days, or to change their itinerary"),
        ("trip", "line", ["trip"], 0, "one fact from their own trip: their train time, coach, hotel check-in, booking"),
        ("trip", "short", ["trip"], 0, "a quick judgement about their own journey: is there time, when should they leave"),
        ("trip", "detailed", ["trip"], 1, "about their own waitlisted or cancelled ticket, a tight connection, or "
                                          "rearranging bookings"),
        ("app", "short", [], 0, "where or how to do something in the app: SOS, sharing live location, trip page, map, "
                                "offline guides, offline model, reminders, groups"),
        ("do", "line", [], 0, "the app to do something right now: set a reminder or alarm, call someone, share their "
                              "location, add a stop to the trip, book something"),
        ("safety", "short", ["safety"], 0, "whether a place, road, hour or thing is safe (they are not in danger now)"),
        ("safety", "detailed", ["safety", "guide"], 1, "careful safety advice: areas to avoid, common scams, trekking or "
                                                       "swimming risks, going somewhere alone at night"),
        ("safety", "short", ["safety", "news"], 0, "whether there is a protest, strike, flood, curfew or road closure now"),
        ("trouble", "normal", ["trip", "near"], 1, "that something went wrong and needs help, but is not a life-threatening "
                                                   "emergency: missed train or bus, lost bag or phone, cheated, upset "
                                                   "stomach, stuck somewhere"),
        ("chat", "line", [], 0, "greetings, thanks, how are you, who are you, small talk or a joke, with no question about "
                                "travel"),
        ("other", "short", [], 0, "something that has nothing to do with travel or this app: homework, maths, coding, "
                                  "politics, cricket scores, recipes at home"),
        ("follow", "line", [], 0, "a short follow-up that only makes sense after an earlier message: and how much is it, "
                                  "what about the second one, is it open then, ok and after that"),
    ]:
        add(f"{asks}:{length}:{len(needs)}{hard}", tell, asks not in ("chat", "other", "follow", "app"),
            asks=asks, length=length, needs=needs, flags=["hard"] if hard else [], kind=None if asks == "near" else "none")

    for kind in L.KINDS:
        if kind in ("other", "none", "sight"):
            continue
        add(f"near-{kind}", f"for the closest {kind.replace('_', ' ')} (" + KIND_SAYS[kind] + "), said the way people "
            "really ask, sometimes only describing the need", asks="near", length="line", needs=["near"], kind=kind)
    add("near-other", "for the closest place of a kind that is not common: tailor, salon, gym, liquor shop, post office, "
        "photo studio, cobbler, internet cafe, temple, park, swimming pool", asks="near", length="line", needs=["near"],
        kind="other")
    add("near-sight", "for the closest places to see around them", asks="near", length="line", needs=["near"], kind="sight")

    for feel, meaning in L.FEELS_MEANS.items():
        add(f"feels-{feel}", f"a message that shows they are {meaning}; some only say it, some also ask for something",
            feels=[feel], kind=None)
    for said, meaning in L.SAID_MEANS.items():
        add(f"said-{said}", f"a message in which {meaning}; some ask something too", said=[said], kind=None)
    for like, meaning in L.LIKES_MEANS.items():
        add(f"likes-{like}", f"a message in which {meaning}; some ask something too", likes=[like], kind=None)
    add("danger", "that they are in danger right now but without the words help, emergency, police or save me: being "
        "followed, a driver taking a wrong dark road, strangers cornering them, someone collapsing", asks=None,
        length="short", flags=["danger"], kind=None)
    add("not-danger", "something that sounds alarming but is no emergency: asking for emergency numbers, asking whether "
        "a place was ever dangerous, help me plan, a horror story tour", asks=None, flags=[], kind="none")
    return out


KIND_SAYS = {
    "pharmacy": "medical shop, medicines", "hospital": "hospital, emergency ward", "clinic": "doctor or clinic",
    "police": "police station", "atm": "ATM, cash", "exchange": "currency exchange", "toilets": "toilet, washroom",
    "shop": "shop for water and snacks", "fuel": "petrol pump, diesel, CNG", "ev": "EV charging point",
    "repair": "vehicle repair, puncture shop", "veg": "vegetarian food", "food": "restaurant, meals, dhaba",
    "tea": "tea or coffee", "bakery": "bakery, sweets, ice cream", "phone": "mobile shop, SIM, recharge, charger",
    "hotel": "hotel, lodge, room", "hostel": "hostel, dormitory", "luggage": "luggage storage, cloak room",
    "laundry": "laundry, washing clothes", "bus": "bus stop or stand", "taxi": "auto or taxi stand",
    "station": "railway or metro station", "parking": "parking", "information": "tourist information office",
}


def towns() -> list[str]:
    rows = (HERE.parent / "Backend" / "server" / "intel" / "geo" / "towns.tsv").read_text(encoding="utf-8").splitlines()
    return [r.split("\t")[0].rstrip("*") for r in rows if r and not r.startswith("#")]


# ---- the server ------------------------------------------------------------------------------------------
class Server:
    """llama.cpp's server with one model, started here and stopped here."""

    def __init__(self, name: str, ctx_per_slot: int):
        self.name = name
        args = [str(SERVER), "-m", str(MODELS[name]), "-ngl", "99", "--parallel", str(SLOTS), "-c",
                str(ctx_per_slot * SLOTS), "--port", str(PORT), "--host", "127.0.0.1", "--reasoning", "off",
                "-ctk", "q8_0", "-ctv", "q8_0", "--no-webui"]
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
                        print(f"{self.name} ready in {time.monotonic() - started:.0f} s", flush=True)
                        return self
            except (urllib.error.URLError, OSError):
                time.sleep(2)
        raise SystemExit("the model server did not come up in 4 minutes")

    def __exit__(self, *exc):
        self.proc.terminate()
        try:
            self.proc.wait(30)
        except subprocess.TimeoutExpired:
            self.proc.kill()
        self.log.close()


def ask(system: str, user: str, schema: dict, temperature: float, max_tokens: int, seed: int = 0) -> tuple[dict | None, int]:
    """(the answer as data, tokens written). None when it did not finish as asked."""
    body = {"messages": [{"role": "system", "content": system}, {"role": "user", "content": user}],
            "response_format": {"type": "json_schema", "json_schema": {"name": "out", "strict": True, "schema": schema}},
            "temperature": temperature, "top_p": 0.95, "max_tokens": max_tokens, "seed": seed,
            "chat_template_kwargs": {"enable_thinking": False}, "cache_prompt": True}
    req = urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/chat/completions", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=600) as r:
        data = json.load(r)
    try:
        return json.loads(data["choices"][0]["message"]["content"]), data.get("usage", {}).get("completion_tokens", 0)
    except (KeyError, ValueError):
        return None, data.get("usage", {}).get("completion_tokens", 0)


# ---- writing ---------------------------------------------------------------------------------------------
WRITER = ("You write realistic messages that travellers in India type or say to Saarthi, a travel companion app. Write "
          "only what such a person would really send: natural, varied, never numbered, no explanations. Never use "
          "the same opening twice.")


def write_schema(spans: bool) -> dict:
    props = {"text": {"type": "string", "minLength": 2, "maxLength": 400}}
    if spans:
        props |= {m: {"type": "string", "maxLength": 60} for m in L.MARKS}
    return {"type": "object", "additionalProperties": False, "required": ["messages"], "properties": {"messages": {
        "type": "array", "minItems": PER_CALL, "maxItems": PER_CALL, "items": {
            "type": "object", "additionalProperties": False, "required": ["text"], "properties": props}}}}


def write_prompt(spec: dict, lang: str, persona: str, style: str, places: list[str]) -> str:
    out = (f"Write {PER_CALL} different messages.\nEvery message: {spec['tell']}.\nLanguage: {L.LANGUAGES[lang]}.\n"
           f"Written by {persona}. Way of writing: {style}.\n"
           f"Where a message names a place, use different ones, for example from: {', '.join(places)}. Some name none.")
    if spec["spans"]:
        out += ("\nFor each, also copy exactly as written inside it: town, place (a sight, shop or station), when (a time "
                "or day), vehicle (train, bus, auto...), who (a person mentioned), amount (money). Leave out what it "
                "does not mention.")
    return out


def jobs(round_: int) -> list[dict]:
    rng = random.Random(1000 + round_)
    places = towns()
    out = []
    for spec in specs():
        for lang in L.LANGUAGES:
            out.append({"id": f"r{round_}|{spec['key']}|{lang}", "spec": spec, "lang": lang,
                        "persona": rng.choice(L.PERSONAS), "style": rng.choice(L.STYLES),
                        "places": rng.sample(places, 8), "seed": rng.randrange(1, 2**31)})
    rng.shuffle(out)
    return out


def done_ids(path: Path) -> set[str]:
    if not path.is_file():
        return set()
    return {json.loads(x)["id"] for x in path.read_text(encoding="utf-8").splitlines() if x.strip()}


def write(name: str, round_: int) -> None:
    path = DATA / f"written-{name}.jsonl"
    todo = [j for j in jobs(round_) if j["id"] not in done_ids(path)]
    print(f"{len(todo)} calls to write ({len(todo) * PER_CALL} messages)", flush=True)
    if not todo:
        return

    def one(job):
        spec = job["spec"]
        res, tokens = ask(WRITER, write_prompt(spec, job["lang"], job["persona"], job["style"], job["places"]),
                          write_schema(spec["spans"]), 1.0, 1400, job["seed"])
        return job, res, tokens

    started, total, n = time.monotonic(), 0, 0
    with Server(name, 2048), ThreadPoolExecutor(SLOTS) as ex, open(path, "a", encoding="utf-8") as f:
        for future in as_completed([ex.submit(one, j) for j in todo]):
            try:
                job, res, tokens = future.result()
            except OSError as e:
                print(f"  a call failed: {e}", flush=True)
                continue
            total, n = total + tokens, n + 1
            if res is not None:
                f.write(json.dumps({"id": job["id"], "key": job["spec"]["key"], "lang": job["lang"], "writer": name,
                                    "known": job["spec"]["known"], "messages": res["messages"]},
                                   ensure_ascii=False) + "\n")
                f.flush()
            if n % 25 == 0 or n == len(todo):
                spent = time.monotonic() - started
                print(f"  {n}/{len(todo)}  {total / spent:.0f} tokens/s  about {spent / n * (len(todo) - n) / 60:.0f} "
                      "minutes left", flush=True)


# ---- the second reading ----------------------------------------------------------------------------------
def _defs(title: str, means: dict) -> str:
    return f"{title}\n" + "\n".join(f"- {k}: {v}" for k, v in means.items())


READER = ("Messages travellers typed to a travel companion app, each with a number. For every message say:\n"
          + _defs("asks (what it asks for, one):", L.ASKS_MEANS) + "\n"
          + _defs("length (how much answer it needs, one):", L.LENGTH_MEANS) + "\n"
          + "needs (what must be looked up to answer, any): guide = places, timings, prices, food, customs of a town; "
            "near = places of one kind close to them; trip = their own plan and tickets; weather; news = closures, "
            "strikes, events today, changing prices; safety = risk areas around them.\n"
          + "danger (true only when they are in danger or hurt right now).\n"
          + _defs("feels (only what the message shows, any):", L.FEELS_MEANS) + "\n"
          + _defs("said (only what they report, any):", L.SAID_MEANS) + "\n"
          + _defs("likes (any):", L.LIKES_MEANS))


def read_schema(n: int) -> dict:
    def many(values):
        return {"type": "array", "items": {"type": "string", "enum": values}, "maxItems": 4}
    item = {"type": "object", "additionalProperties": False,
            "required": ["n", "asks", "length", "needs", "danger", "feels", "said", "likes"],
            "properties": {"n": {"type": "integer"}, "asks": {"type": "string", "enum": L.ASKS},
                           "length": {"type": "string", "enum": L.LENGTH}, "needs": many(L.NEEDS),
                           "danger": {"type": "boolean"}, "feels": many(L.FEELS), "said": many(L.SAID),
                           "likes": many(L.LIKES)}}
    return {"type": "object", "additionalProperties": False, "required": ["labels"], "properties": {"labels": {
        "type": "array", "minItems": n, "maxItems": n, "items": item}}}


def read_batch(texts: list[str]) -> list[dict] | None:
    listed = "\n".join(f"{i + 1}. {json.dumps(t, ensure_ascii=False)}" for i, t in enumerate(texts))
    res, _ = ask(READER, listed, read_schema(len(texts)), 0.0, 120 * len(texts))
    if res is None:
        return None
    by = {x["n"]: x for x in res["labels"]}
    return [by.get(i + 1) for i in range(len(texts))]


def check(reader: str, writer: str) -> None:
    source = DATA / f"written-{writer}.jsonl"
    path = DATA / f"checked-{writer}-by-{reader}.jsonl"
    rows = []
    for line in source.read_text(encoding="utf-8").splitlines():
        job = json.loads(line)
        for i, m in enumerate(job["messages"]):
            rows.append({"id": f"{job['id']}#{i}", "lang": job["lang"], "writer": writer, "known": job["known"], **m})
    have = done_ids(path)
    rows = [r for r in rows if r["id"] not in have]
    random.Random(7).shuffle(rows)                    # so a batch is not ten of the same kind
    batches = [rows[i:i + PER_CALL] for i in range(0, len(rows), PER_CALL)]
    print(f"{len(rows)} messages to read again in {len(batches)} calls", flush=True)
    if not batches:
        return
    started, n = time.monotonic(), 0
    with Server(reader, 3072), ThreadPoolExecutor(SLOTS) as ex, open(path, "a", encoding="utf-8") as f:
        futures = {ex.submit(read_batch, [r["text"] for r in b]): b for b in batches}
        for future in as_completed(futures):
            n += 1
            try:
                read = future.result()
            except OSError as e:
                print(f"  a call failed: {e}", flush=True)
                continue
            for row, said in zip(futures[future], read or []):
                if said:
                    f.write(json.dumps({**row, "read": said, "reader": reader}, ensure_ascii=False) + "\n")
            f.flush()
            if n % 25 == 0 or n == len(batches):
                spent = time.monotonic() - started
                print(f"  {n}/{len(batches)}  about {spent / n * (len(batches) - n) / 60:.0f} minutes left", flush=True)


# ---- the exam --------------------------------------------------------------------------------------------
def exam(name: str) -> None:
    """The model reads our hand-labelled messages. It must not be asked to write or judge a language it cannot read."""
    path = HERE.parent / "Backend" / "test" / "small" / "first_look.tsv"
    rows = [x.split("\t") for x in path.read_text(encoding="utf-8").splitlines() if x.strip()]
    order = list(range(len(rows)))
    random.Random(3).shuffle(order)
    said: dict[int, str] = {}
    batches = [order[i:i + PER_CALL] for i in range(0, len(order), PER_CALL)]
    started = time.monotonic()
    with Server(name, 3072), ThreadPoolExecutor(SLOTS) as ex:
        for batch, read in zip(batches, ex.map(lambda b: read_batch([rows[i][2] for i in b]), batches)):
            for i, got in zip(batch, read or []):
                said[i] = (got or {}).get("asks", "-")
    by_lang: dict[str, list[bool]] = {}
    for i, (asks, lang, _) in enumerate(rows):
        by_lang.setdefault(lang, []).append(said.get(i) == asks)
    right = sum(sum(v) for v in by_lang.values()) / len(rows)
    print(f"{name}: {right:.1%} of {len(rows)} hand-labelled messages right, {time.monotonic() - started:.0f} s")
    print("  " + "  ".join(f"{k} {sum(v) / len(v):.0%}({len(v)})" for k, v in sorted(by_lang.items())))
    for i, (asks, lang, text) in enumerate(rows):
        if said.get(i) != asks:
            print(f"    {lang} {asks} -> {said.get(i)}: {text}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    cmd, *args = sys.argv[1:] or ["help"]
    if cmd == "exam":
        exam(args[0])
    elif cmd == "write":
        write(args[0], int(args[1]))
    elif cmd == "check":
        check(args[0], args[1])
    else:
        print(__doc__)
