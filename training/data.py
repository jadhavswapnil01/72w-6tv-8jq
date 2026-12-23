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
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import labels as L  # noqa: E402
import patterns  # noqa: E402
import write  # noqa: E402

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
    for text, known in write.examples():
        row = {"text": text, "src": "examples", "asks": known["asks"], "length": known["length"], "needs": known["needs"],
               "hard": int("hard" in known["flags"]), "danger": 0, "leans": int(known["asks"] == "follow")}
        if known["kind"]:
            row["kind"] = known["kind"]
        out.append(row)
    return out


def marks_of(message: dict) -> list | None:
    """Where the copied words stand in the text; None when one of them is not there word for word."""
    text, found = message["text"], []
    for m in L.MARKS:
        word = (message.get(m) or "").strip()
        if not word:
            continue
        at = text.lower().find(word.lower())
        if at < 0:
            return None
        if not any(s < at + len(word) and at < e for s, e, _ in found):
            found.append([at, at + len(word), m])
    return sorted(found)


def taught(made: dict, read: dict) -> dict | None:
    """What one written sentence teaches, or None when the second reader, who was not told what was meant, disagrees.
    made: what the writer was asked for ("known") and wrote; read: the chances the reader gives (write.check)."""
    known, asks = made["known"], read.get("asks") or {}
    row = {"text": made["text"].strip(), "src": made["job"].split("|")[0].rstrip("0123456789"), "lang": made["lang"],
           "job": made["job"], "leans": int("leans" in (known.get("flags") or []) or known.get("asks") == "follow")}
    if made.get("before"):
        row["before"] = made["before"]
    if not in_its_script(row["text"], row["lang"]):
        return None
    if known.get("asks"):
        # Our own examples in another language keep their meaning unless the translation lost it altogether.
        if asks.get(known["asks"], 0) < (0.02 if "says" in made else AGREES):
            return None
        row |= {"asks": known["asks"], "length": known["length"], "needs": known["needs"], "hard": int("hard" in known["flags"])}
    elif asks and max(asks.values()) >= CERTAIN:
        row["asks"] = max(asks, key=asks.get)
    if "asks" in row and "says" not in made:
        row["chances"] = {k: v for k, v in asks.items() if v >= 0.02}       # how clear it is, to be taught along
    if known.get("kind"):
        row["kind"] = known["kind"]
    if "danger" in (known.get("flags") or []):
        if read.get("danger", {}).get("yes", 0) < AGREES:
            return None
        row |= {"danger": 1, "length": "short"}
    elif read.get("danger", {}).get("no", 1 if known.get("asks") else 0) >= CERTAIN:
        row["danger"] = 0
    for head in ("feels", "said", "likes"):
        if known.get(head):
            if read.get(head, {}).get(known[head][0], 0) < AGREES:
                return None
            row[head] = known[head]
    marks = marks_of(made)
    if marks:
        row["marks"] = marks
    return row


def from_written() -> list[dict]:
    out, asked = [], 0
    for path in sorted(DATA.glob("made-*.jsonl")):
        reads = {}
        for other in DATA.glob(f"read-{path.stem[5:]}-by-*.jsonl"):
            reads |= {r["id"]: r["read"] for r in map(json.loads, other.read_text(encoding="utf-8").splitlines())}
        for made in map(json.loads, path.read_text(encoding="utf-8").splitlines()):
            if made["id"] in reads:
                asked += 1
                if (row := taught(made, reads[made["id"]])) is not None:
                    out.append(row)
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
    """(to teach, to check with): the sentences of one call are alike, so a call goes to one side as a whole. Our examples in
    other languages are all taught: the same example would otherwise stand on both sides."""
    jobs = sorted({r["job"] for r in rows if "job" in r and r["src"] != "say"})
    random.Random(11).shuffle(jobs)
    kept = set(jobs[:-(-len(jobs) // CHECKED)])
    train = [r for r in rows if r.get("job") not in kept]
    random.Random(12).shuffle(train)
    return train, [r for r in rows if r.get("job") in kept]


def main() -> None:
    rows = from_examples() + patterns.rows() + from_public() + from_written()
    fit = fit_to_teach(rows, [r["text"] for r in write.hand_labelled()])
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
