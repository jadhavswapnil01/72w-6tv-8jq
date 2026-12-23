"""The Reader's teaching and checking sets, from four places: our example sentences, patterns filled with the town
table, two public intent sets, and the sentences written and read twice on this computer (write.py).

    python -I training/data.py          writes training/out/data/reader/{train,val}.jsonl and says what is in them

A sentence too close to one of the hand-labelled test messages is dropped: those are for measuring only.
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
ROOT = HERE.parent
sys.path.insert(0, str(HERE))
import labels as L  # noqa: E402
import patterns  # noqa: E402

DATA = HERE / "out" / "data"
EXAMPLES = ROOT / "Backend" / "server" / "intel" / "small" / "examples"
TESTS = [ROOT / "Backend" / "test" / "small" / "first_look.tsv", HERE / "tests" / "reader.tsv"]
CAP_PUBLIC = 120                                  # per label and language, so travel stays the bulk


def grams(text: str) -> set[str]:
    t = " ".join(re.findall(r"\w+", text.lower()))
    return {t[i:i + 4] for i in range(max(1, len(t) - 3))}


def close(a: set[str], others: list[set[str]]) -> bool:
    return any(len(a & b) / max(1, len(a | b)) > 0.6 for b in others)


def test_texts() -> list[str]:
    out = []
    for path in TESTS:
        if path.is_file():
            out += [x.split("\t")[-1] for x in path.read_text(encoding="utf-8").splitlines()
                    if x.strip() and not x.startswith("#")]
    return out


def headed(name: str):
    label = ""
    for line in (EXAMPLES / f"{name}.txt").read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("="):
            label = line[1:].split()
        elif line and not line.startswith("#"):
            yield label, line


def from_examples() -> list[dict]:
    out = []
    for head, text in headed("first_look"):
        asks, length, needs, *hard = head
        row = {"text": text, "src": "examples", "asks": asks, "length": length,
               "needs": [n for n in needs.split(",") if n != "-"], "hard": int(bool(hard)), "danger": 0}
        if "near" not in row["needs"]:
            row["kind"] = "none"
        out.append(row)
    for head, text in headed("near_kind"):
        out.append({"text": text, "src": "examples", "asks": "near", "length": "line", "needs": ["near"],
                    "kind": head[0], "hard": 0, "danger": 0})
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


def from_written() -> list[dict]:
    out, dropped = [], 0
    for path in sorted(DATA.glob("checked-*.jsonl")):
        for line in path.read_text(encoding="utf-8").splitlines():
            r = json.loads(line)
            known, read = r["known"], r["read"]
            if known.get("asks") and read["asks"] != known["asks"]:
                dropped += 1
                continue
            row = {"text": r["text"].strip(), "src": "written", "lang": r["lang"], "asks": read["asks"]}
            if not known.get("length") or read["length"] == known["length"]:
                row["length"] = known.get("length") or read["length"]
            if "needs" in known and set(read["needs"]) == set(known["needs"]):
                row["needs"] = known["needs"]
            elif "needs" not in known:
                row["needs"] = read["needs"]
            if "hard" in (known.get("flags") or []):
                row["hard"] = 1
            elif known.get("asks") and known.get("length") and "near" not in (r["id"].split("|")[1][:4],):
                row["hard"] = 0
            danger = "danger" in (known.get("flags") or [])
            if danger == read["danger"]:
                row["danger"] = int(danger)
            elif danger:
                dropped += 1
                continue
            if known.get("kind"):
                row["kind"] = known["kind"]
            elif "near" not in (row.get("needs") or ["near"]):
                row["kind"] = "none"
            ok = True
            for head in ("feels", "said", "likes"):
                wanted = known.get(head)
                if wanted:
                    if not set(wanted) <= set(read[head]):
                        ok = False
                    row[head] = sorted(set(read[head]))
                elif not read[head]:
                    row[head] = []
            if not ok:
                dropped += 1
                continue
            marks = marks_of(r)
            if marks is not None and any(m in r for m in L.MARKS):
                row["marks"] = marks
            out.append(row)
    print(f"written sentences: {len(out)} kept, {dropped} where the second reading disagreed")
    return out


MASSIVE = {                                       # only labels that mean the same as ours
    "alarm_set": "do", "alarm_remove": "do", "calendar_set": "do", "calendar_remove": "do",
    "general_greet": "chat", "general_joke": "chat", "transport_query": "way", "transport_traffic": "way",
    "transport_ticket": "do", "transport_taxi": "do", "weather_query": "fact", "qa_currency": "fact",
    "recommendation_events": "idea",
    **{k: "other" for k in ("qa_stock", "qa_maths", "qa_factoid", "qa_definition", "cooking_query", "cooking_recipe",
                            "music_likeness", "music_query", "music_settings", "play_music", "play_radio",
                            "play_game", "play_podcasts", "play_audiobook", "iot_cleaning", "iot_coffee",
                            "iot_hue_lightchange", "iot_hue_lightoff", "iot_hue_lighton", "lists_createoradd",
                            "lists_query", "lists_remove", "email_query", "email_sendemail", "social_post",
                            "social_query", "audio_volume_up", "audio_volume_down")},
}
CLINC = {
    "travel_suggestion": "idea", "exchange_rate": "fact", "international_visa": "fact", "carry_on": "fact",
    "vaccines": "fact", "plug_type": "fact", "translate": "fact", "lost_luggage": "trouble", "flight_status": "trip",
    "book_flight": "do", "book_hotel": "do", "car_rental": "do", "restaurant_reservation": "do", "travel_alert": "safety",
    "directions": "way", "distance": "way", "traffic": "way", "weather": "fact", "reminder": "do", "alarm": "do",
    "share_location": "do", "make_call": "do", "timer": "do", "greeting": "chat", "goodbye": "chat",
    "thank_you": "chat", "are_you_a_bot": "chat", "what_is_your_name": "chat", "who_made_you": "chat",
    "how_old_are_you": "chat", "tell_joke": "chat", "what_can_i_ask_you": "app",
    **{k: "other" for k in ("oos", "balance", "transfer", "pay_bill", "credit_score", "recipe", "calories",
                            "meaning_of_life", "todo_list", "play_music", "definition", "spelling", "math",
                            "tire_pressure", "oil_change_how", "apr", "insurance", "direct_deposit", "pto_request")},
}


def public(src: str, asks: str, text: str, lang: str) -> dict:
    row = {"text": text.strip(), "src": src, "lang": lang, "asks": asks}
    if src == "massive" and asks == "fact" and "weather" in text.lower():
        row["needs"] = ["weather"]
    if asks in ("chat", "other", "do"):
        row |= {"needs": [], "kind": "none", "danger": 0, "hard": 0}
        if asks == "chat":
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
            asks = MASSIVE.get(r.get("label_text") or r.get("label"))
            if asks and have[(asks, lang)] < CAP_PUBLIC:
                have[(asks, lang)] += 1
                out.append(public("massive", asks, r["text"], lang))
    clinc = DATA / "clinc" / "plus" / "train-00000-of-00001.parquet"
    if clinc.is_file():
        import pyarrow.parquet as pq
        table = pq.read_table(clinc)
        names = json.loads(table.schema.metadata[b"huggingface"])["info"]["features"]["intent"]["names"]
        rows = list(zip(table.column("text").to_pylist(), table.column("intent").to_pylist()))
        rng.shuffle(rows)
        for text, i in rows:
            asks = CLINC.get(names[i])
            if asks and have[(asks, "clinc")] < 4 * CAP_PUBLIC:
                have[(asks, "clinc")] += 1
                out.append(public("clinc", asks, text, "en"))
    return out


def main() -> None:
    rows = from_examples() + patterns.rows() + from_public() + from_written()
    tests = [grams(t) for t in test_texts()]
    seen, kept, near_test = set(), [], 0
    for r in rows:
        key = " ".join(r["text"].lower().split())
        if key in seen or len(key) < 2:
            continue
        seen.add(key)
        if close(grams(r["text"]), tests):
            near_test += 1
            continue
        kept.append(r)
    rng = random.Random(11)
    rng.shuffle(kept)
    val = [r for r in kept if r["src"] in ("written", "patterns")][: max(500, len(kept) // 25)]
    chosen = {id(r) for r in val}
    train = [r for r in kept if id(r) not in chosen]
    folder = DATA / "reader"
    folder.mkdir(parents=True, exist_ok=True)
    for name, part in (("train", train), ("val", val)):
        (folder / f"{name}.jsonl").write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in part),
                                             encoding="utf-8")
    print(f"train {len(train)}, val {len(val)}; dropped {near_test} too close to a test message")
    for field in ("src", "asks"):
        print(f"  {field}: {dict(collections.Counter(r.get(field, '-') for r in train).most_common())}")
    for field in ("length", "kind", "needs", "feels", "said", "likes", "marks", "danger", "hard"):
        print(f"  with {field}: {sum(field in r for r in train)}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
