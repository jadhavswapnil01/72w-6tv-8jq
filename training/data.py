"""The Reader's teaching and checking sets: our example sentences, patterns filled with the town table, two public intent
sets, and what was written on this computer and read a second time (write.py).

    training/out/env/Scripts/python training/data.py      writes training/out/data/reader/{train,val}.jsonl

A sentence too close to one of the hand-labelled test messages is dropped: those are for measuring only. The checking set is
made of whole calls to the writer that were not taught, never of patterns or examples: how sure the Reader may be is learned
from it, and sentences like the taught ones would make it too sure.
"""
from __future__ import annotations

import collections
import gzip
import json
import random
import re
import sys
from functools import lru_cache
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "Backend")]
import labels as L  # noqa: E402
import patterns  # noqa: E402
import write  # noqa: E402
from server.intel.geo import towns  # noqa: E402

DATA = HERE / "out" / "data"
CAP_PUBLIC = 120                                  # per label and language, so travel stays the bulk
CHECKED = 12                                      # one call to the writer in so many is kept for checking
AGREES = 0.5                                      # the chance the second reader must give to what was meant
CERTAIN = 0.9                                     # from here on its own reading counts where nothing was meant
SCRIPT = {**patterns.SCRIPTS, "or": (0x0B00, 0x0B7F), "ur": (0x0600, 0x06FF)}      # any other language: Latin letters


def grams(text: str) -> set[str]:
    t = " ".join(re.findall(r"\w+", text.lower()))
    return {t[i:i + 4] for i in range(max(1, len(t) - 3))}


def close(a: set[str], others: list[set[str]]) -> bool:
    return any(len(a & b) / max(1, len(a | b)) > 0.6 for b in others)


def in_its_script(text: str, lang: str) -> bool:
    """Small writers sometimes answer in another script than they were asked for."""
    letters = [c for c in text if c.isalpha()]
    lo, hi = SCRIPT.get(lang, (0x0041, 0x024F))
    return bool(letters) and sum(lo <= ord(c) <= hi for c in letters) >= 0.5 * len(letters)


def from_examples() -> list[dict]:
    out = []
    for text, known in write.examples() + write.risks() + write.risks("cries.txt"):
        row = {"text": text, "src": "examples", "asks": known["asks"], "length": known["length"], "needs": known["needs"],
               "hard": int("hard" in known["flags"]), "danger": int("danger" in known["flags"]), "group": f"risk:{text}", "leans": int(known["asks"] == "follow")}
        if known["kind"]:
            row["kind"] = known["kind"]
        out.append(row)
    return out


def town_spans(text: str) -> list[tuple[int, int]]:
    """Every town of the table in the text; in an Indian script with the ending that is glued to it."""
    latin, _, _ = towns._table()
    out = []
    for at, town in towns.named(text):
        words = list(re.finditer(r"[^\s,.;:!?।()\"“”]+", text[at:]))
        n = 1
        if text[at].isascii():
            n = next((k for k in (4, 3, 2) if len(words) >= k and " ".join(w.group() for w in words[:k]).lower() in latin), 1)
        if words:
            out.append((at, at + words[n - 1].end()))
    return out


@lru_cache(maxsize=1)
def _sights() -> dict[str, list[str]]:
    """The names of sights with two words and more by their first word, longest first. One word alone may mean something else."""
    out: dict[str, set[str]] = {}
    for s in patterns.sights():
        for lang, name in s.items():
            name = name.lower()
            if lang != "kind" and " " in name and len(name) >= 8 and _names().get(name, 1) > 0.5:      # not "bus stand"
                out.setdefault(name.split()[0], set()).add(name)
    return {k: sorted(v, key=len, reverse=True) for k, v in out.items()}


def sight_spans(text: str) -> list[tuple[int, int]]:
    low, out = text.lower(), []
    if len(low) != len(text):
        return []
    for w in re.finditer(r"[^\s,.;:!?।()\"“”]+", low):
        for name in _sights().get(w.group(), ()):
            if low.startswith(name, w.start()) and not (name.isascii() and low[w.start() + len(name):][:1].isalnum()):
                if not out or out[-1][1] <= w.start():
                    out.append((w.start(), w.start() + len(name)))
                break
    return out


@lru_cache(maxsize=1)
def _names() -> dict[str, float]:
    """How likely the words that were copied as a place are the name of one (write.names)."""
    path = write.DATA / "names-gemma.jsonl"
    return {r["place"]: r["name"] for r in map(json.loads, path.read_text(encoding="utf-8").splitlines())} if path.exists() else {}


def without_list(message: dict) -> str:
    """The text without the list of the copied words that the writer now and then sets behind it: "... any blockades? Parli,
    market, afternoon, bus"."""
    text = message["text"].strip()
    copied = {(message.get(m) or "").strip().lower() for m in L.MARKS} - {""}
    for end in reversed(list(re.finditer(r"(?<=[.?!।])\s+", text))):
        items = [x.strip(" .?!।").lower() for x in text[end.end():].split(",")]
        if len(items) >= 2 and sum(i in copied for i in items) >= max(2, len(items) - 1):
            return text[:end.start()]
    return text


def marks_of(message: dict, text: str) -> tuple[list, bool]:
    """(where the copied words and the towns of the table stand in the text, whether that is all there is to mark).

    The writer also copies what its message does not say: a town it was offered, "bus" for बस. In the same letters such a
    word is simply not there; in others, or when a part of it is there, the message may well say it in its own way, and then
    nothing is known about its other words."""
    low, found, all_ = text.lower(), [[s, e, "place"] for s, e in sight_spans(text)], True
    for m in L.MARKS:
        word = (message.get(m) or "").strip()
        if m == "place" and word and (name := _names().get(word.lower(), 0.5)) < 0.8:
            if name > 0.2:                           # it may be a name: nothing is known about the other words
                all_ = False
            continue                                 # "the station": a kind of place
        at = low.find(word.lower()) if word else -1
        if at >= 0:
            if not any(s < at + len(word) and at < e for s, e, _ in found):
                found.append([at, at + len(word), m])
        elif word and m != "town":
            same_letters = word.isascii() == text.isascii()
            if not same_letters or any(w in low for w in re.findall(r"\w{4,}", word.lower())):
                all_ = False
    found += [[s, e, "town"] for s, e in town_spans(text) if not any(a < e and s < b for a, b, _ in found)]
    return sorted(found), all_


def taught(made: dict, read: dict) -> dict | None:
    """What one written sentence teaches, or None when the second reader, who was not told what was meant, disagrees.
    made: what the writer was asked for ("known") and wrote; read: the chances the reader gives (write.check)."""
    known, asks = made["known"], read.get("asks") or {}
    row = {"text": without_list(made), "src": made["job"].split("|")[0].rstrip("0123456789"), "lang": made["lang"],
           "job": made["job"], "leans": int("leans" in (known.get("flags") or []) or known.get("asks") == "follow")}
    if made.get("before"):
        row["before"] = made["before"]
    if row["src"] in ("risk", "after"):              # the same thought in every language: on one side only, see split
        row["group"] = f"risk:{made['says']}" if row["src"] == "risk" else f"after:{row['job'].split('|')[1]}"
    if row["src"] == "after":
        row["leans"] = int((read.get("alone") or {}).get("no", 1) >= 0.5)
    elif row["src"] == "talk":                       # many of these can well stand alone
        del row["leans"]
    if not in_its_script(row["text"], row["lang"]):
        return None
    risk, yes = row["src"] == "risk", read.get("danger", {}).get("yes", 0)
    if known.get("asks"):
        # Our own examples in another language keep their meaning unless the translation lost it altogether.
        if asks.get(known["asks"], 0) < (0.02 if "says" in made else AGREES) and not (risk and "danger" in known["flags"]):
            return None
        row |= {"asks": known["asks"], "length": known["length"], "needs": known["needs"], "hard": int("hard" in known["flags"])}
    elif asks and max(asks.values()) >= CERTAIN:
        row["asks"] = max(asks, key=asks.get)
    if "asks" in row and "says" not in made:
        row["chances"] = {k: v for k, v in asks.items() if v >= 0.02}       # how clear it is, to be taught along
    if known.get("kind"):
        row["kind"] = known["kind"]
    if "danger" in (known.get("flags") or []):
        if yes < (0.1 if risk else AGREES):
            return None
        row |= {"danger": 1, "length": "short"}
    elif risk:
        if yes >= CERTAIN:
            return None
        row["danger"] = 0
    elif read.get("danger", {}).get("no", 1 if known.get("asks") else 0) >= CERTAIN:
        row["danger"] = 0
    for head in ("feels", "said", "likes"):
        if known.get(head):
            if read.get(head, {}).get(known[head][0], 0) < AGREES:
                return None
            row[head] = known[head]
    if row["src"] == "write":
        row["marks"], all_ = marks_of(made, row["text"])
        if not all_:
            row["marks_open"] = 1                       # its other words may be marks too
    return row


def from_written() -> list[dict]:
    out, asked = [], 0
    for path in sorted(DATA.glob("made-*.jsonl")):
        reads = {}
        for other in DATA.glob(f"read-{path.stem[5:]}-by-*.jsonl"):
            reads |= {r["id"]: r["read"] for r in map(json.loads, other.read_text(encoding="utf-8").splitlines())}
        written = [json.loads(x) for x in path.read_text(encoding="utf-8").splitlines()]
        times = collections.Counter(m["id"] for m in written)
        for made in written:
            if made["id"] in reads and times[made["id"]] == 1:        # written twice: which of them was read is not known
                asked += 1
                if (row := taught(made, reads[made["id"]])) is not None:
                    out.append(row)
                    if row["src"] == "after" and (reads[made["id"]].get("alone") or {}).get("no", 0) >= 0.9:
                        # And the same words when nothing was said before: they point to something that is not here.
                        out.append({k: row[k] for k in ("text", "src", "lang", "job", "group")} | {
                            "asks": "follow", "length": "line", "needs": [], "kind": "none", "hard": 0, "danger": 0, "leans": 1})
    print(f"written here: {len(out)} of {asked} kept; the rest was read otherwise or is in another script")
    return out


MASSIVE = {                                       # only labels that mean the same as ours
    "alarm_set": "do", "alarm_remove": "do", "calendar_set": "do", "calendar_remove": "do", "general_greet": "chat",
    "general_joke": "chat", "transport_query": "way", "transport_traffic": "way", "transport_ticket": "do",
    "transport_taxi": "do", "weather_query": "fact", "qa_currency": "fact", "recommendation_events": "idea",
    **{k: "other" for k in ("qa_stock", "qa_maths", "qa_factoid", "cooking_query", "cooking_recipe", "music_likeness",
                            "music_query", "music_settings", "play_music", "play_radio", "play_game", "play_podcasts",
                            "play_audiobook", "iot_cleaning", "iot_coffee", "iot_hue_lightchange", "iot_hue_lightoff",
                            "iot_hue_lighton", "email_query", "email_sendemail", "social_post", "social_query",
                            "audio_volume_up", "audio_volume_down")},
}
CLINC = {
    "travel_suggestion": "idea", "exchange_rate": "fact", "international_visa": "fact", "carry_on": "fact", "vaccines": "fact",
    "plug_type": "fact", "translate": "fact", "lost_luggage": "trouble", "flight_status": "trip", "book_flight": "do",
    "book_hotel": "do", "car_rental": "do", "restaurant_reservation": "do", "travel_alert": "safety", "directions": "way",
    "distance": "way", "weather": "fact", "reminder": "do", "alarm": "do", "share_location": "do", "make_call": "do",
    "timer": "do", "greeting": "chat", "goodbye": "chat", "thank_you": "chat", "are_you_a_bot": "chat",
    "what_is_your_name": "chat", "who_made_you": "chat", "how_old_are_you": "chat", "tell_joke": "chat",
    "what_can_i_ask_you": "chat",                 # as in route.SMALL_TALK
    **{k: "other" for k in ("balance", "transfer", "pay_bill", "credit_score", "recipe", "calories", "meaning_of_life",
                            "todo_list", "play_music", "definition", "spelling", "calculator", "tire_pressure",
                            "oil_change_how", "apr", "insurance", "direct_deposit", "pto_request")},
}


def public(src: str, label: str, asks: str, text: str, lang: str) -> dict:
    row = {"text": text.strip(), "src": src, "lang": lang, "asks": asks}
    if label in ("weather_query", "weather"):
        row["needs"] = ["weather"]
    if asks in ("chat", "other", "do"):
        row |= {"needs": [], "kind": "none", "danger": 0, "hard": 0, "leans": 0}
        if asks != "other":
            row["length"] = "line"
    return row


def from_public() -> list[dict]:
    out, have = [], collections.Counter()
    rng = random.Random(5)
    for path in sorted((DATA / "massive" / "train").glob("*.json.gz")):
        lang = path.name.split(".")[0]
        rows = [json.loads(x) for x in gzip.decompress(path.read_bytes()).decode("utf-8").splitlines() if x.strip()]
        rng.shuffle(rows)
        for r in rows:
            label = r.get("label_text") or r.get("label")
            asks = MASSIVE.get(label)
            if asks and have[(asks, lang)] < CAP_PUBLIC:
                have[(asks, lang)] += 1
                out.append(public("massive", label, asks, r["text"], lang))
    clinc = DATA / "clinc" / "plus" / "train-00000-of-00001.parquet"
    if clinc.is_file():
        import pyarrow.parquet as pq
        table = pq.read_table(clinc)
        names = json.loads(table.schema.metadata[b"huggingface"])["info"]["features"]["intent"]["names"]
        if unknown := sorted(set(CLINC) - set(names)):
            print(f"  not in CLINC150, so without effect: {unknown}")
        rows = list(zip(table.column("text").to_pylist(), table.column("intent").to_pylist()))
        rng.shuffle(rows)
        for text, i in rows:
            asks = CLINC.get(names[i])
            if asks and have[(asks, "clinc")] < 4 * CAP_PUBLIC:
                have[(asks, "clinc")] += 1
                out.append(public("clinc", names[i], asks, text, "en"))
    return out


def set_aside(train: list[dict], val: list[dict]) -> list[dict]:
    """Real sentences nobody could label for sure: what was written here but read otherwise, and public ones with labels that
    are not ours. The Readers taught before say what they think of them (teach.py --after)."""
    def key(r: dict) -> tuple:
        return " ".join(r["text"].lower().split()), tuple(r.get("before") or ())

    have, checked = {key(r) for r in train + val}, {r["job"] for r in val if "job" in r}
    out = []
    for path in sorted(DATA.glob("made-*.jsonl")):
        for made in map(json.loads, path.read_text(encoding="utf-8").splitlines()):
            text = without_list(made)
            if made["job"] not in checked and in_its_script(text, made["lang"]):
                out.append({"text": text, "src": "aside", "lang": made["lang"], **({"before": made["before"]} if made.get("before") else {})})
    for path in sorted((DATA / "massive" / "train").glob("*.json.gz")):
        rows = [json.loads(x) for x in gzip.decompress(path.read_bytes()).decode("utf-8").splitlines() if x.strip()]
        random.Random(6).shuffle(rows)
        out += [{"text": r["text"].strip(), "src": "aside", "lang": path.name.split(".")[0]} for r in rows[:1500]]
    fresh = [r for r in out if key(r) not in have]
    return fit_to_teach(fresh, [r["text"] for r in (*write.hand_labelled(), *write.hand_marks(), *write.hand_danger())])


def fit_to_teach(rows: list[dict], tests: list[str]) -> list[dict]:
    """Each sentence once (with the same words before it), and none that is close to a test message."""
    known = [grams(t) for t in tests]
    seen, out = set(), []
    for r in rows:
        key = (" ".join(r["text"].lower().split()), tuple(r.get("before") or ()))
        # After another message the same few words ("and the ticket?") are everybody's: only the exchange can be copied.
        if len(key[0]) >= 2 and key not in seen and ("before" in r or not close(grams(r["text"]), known)):
            out.append(r)
        seen.add(key)
    return out


def split(rows: list[dict]) -> tuple[list[dict], list[dict]]:
    """(to teach, to check with): the sentences of one call are alike, so a call goes to one side as a whole, and so does
    every message about danger and every conversation, with all its languages. Our examples in other languages are all
    taught: the same example would otherwise stand on both sides."""
    def group(r: dict) -> str:
        return r["group"] if r.get("group", "").startswith(("risk:", "after:")) and r["group"] in several else (
            r["job"] if "job" in r and r["src"] != "say" else "")

    several = {r["group"] for r in rows if r["src"] in ("risk", "after")}
    kept = set()
    for one in (several, {r["job"] for r in rows if "job" in r and r["src"] not in ("say", "risk", "after")}):
        some = sorted(one)
        random.Random(11).shuffle(some)
        kept |= set(some[:-(-len(some) // CHECKED)])
    train = [r for r in rows if group(r) not in kept]
    random.Random(12).shuffle(train)
    return train, [r for r in rows if group(r) in kept]


def main() -> None:
    rows = from_examples() + patterns.rows() + from_public() + from_written()
    fit = fit_to_teach(rows, [r["text"] for r in (*write.hand_labelled(), *write.hand_marks(), *write.hand_danger())])
    train, val = split(fit)
    folder = DATA / "reader"
    folder.mkdir(parents=True, exist_ok=True)
    for name, part in (("train", train), ("val", val)):
        (folder / f"{name}.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in part),
                                             encoding="utf-8")
    print(f"train {len(train)}, val {len(val)}; {len(rows) - len(fit)} dropped (twice there, or close to a test message)")
    if not val:
        print("  NOTHING TO CHECK WITH: no message was written and read twice yet (write.py), so do not teach")
    for field in ("src", "asks", "lang"):
        print(f"  {field}: {dict(collections.Counter(r.get(field, '-') for r in train).most_common())}")
    print("  known for: " + ", ".join(f"{f} {sum(f in r for r in train)}" for f in (
        "length", "kind", "needs", "hard", "danger", "leans", "feels", "said", "likes", "marks", "before")))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
