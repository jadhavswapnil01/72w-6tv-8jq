"""Teach the Checker: which prices, times, distances, days and "open" of an answer are told as facts that the facts do not
give. Advice, plans and totals are to be left alone.

    training/out/env/Scripts/python training/teach_checker.py [--epochs 4] [--as name] [--base checker-guard]

Starts from Groundedness Guard small and learns from write.py's answers with their false twins (claims, weigh), and from the
same answers with numbers changed here. The hand-written claims (tests/claims.tsv) are looked at once, at the end.
Writes training/out/checker/<name>/.
"""
from __future__ import annotations

import argparse
import json
import random
import re
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "Backend")]
import alone  # noqa: E402,F401
import power  # noqa: E402
import write  # noqa: E402
from server.intel.small import grounded  # noqa: E402

import numpy as np  # noqa: E402
import torch  # noqa: E402
from torch import nn  # noqa: E402
from transformers import AutoModelForTokenClassification, AutoTokenizer  # noqa: E402
from transformers.utils import logging as hf_logging  # noqa: E402

hf_logging.set_verbosity_error()
OUT = HERE / "out"
MAX_TOKENS = grounded.OWN_TOKENS
ELSEWHERE = 0.05                                  # how much the words count that are neither number nor changed
WARM = 1 / 12                                     # of all rounds, in which it learns faster and faster
ROOM = 6144                                       # word pieces in one step, so that long facts fit the graphics card


# ---- what is taught --------------------------------------------------------------------------------------
def _other_value(m: re.Match, facts: str, rng: random.Random) -> str | None:
    """Another number in the same dress: a price a bit off, a time moved, now and then one that belongs to something else."""
    text, n = m.group(), m["n"]
    unit = (m["unit"] or "").lower()
    if ":" in n or unit.replace(".", "") in ("am", "pm", "baje", "बजे"):
        h, _, rest = n.partition(":")
        minute = (int(h) * 60 + int(rest or 0) + rng.choice([-1, 1]) * rng.choice([30, 45, 60, 75, 90, 120, 180])) % 720
        new = f"{minute // 60 or 12}" + (f":{minute % 60:02d}" if minute % 60 or rest else "")
        if unit.replace(".", "") in ("am", "pm") and rng.random() < .15:
            return text.replace(m["unit"], "am" if unit.startswith("p") else "pm")
        return text.replace(n, new, 1)
    v = float(n.replace(",", ""))
    others = [x["n"] for x in grounded._NUMBER.finditer(facts) if bool(x["money"] or "rupee" in (x["unit"] or "").lower()) and
              x["n"].replace(",", "") != n.replace(",", "")] if m["money"] else []
    if others and rng.random() < .35:
        return text.replace(n, rng.choice(others), 1)
    new = v * rng.choice([.4, .5, .6, .75, 1.25, 1.4, 1.5, 1.8, 2, 2.5, 3])
    new = round(new / 10) * 10 if new >= 60 else round(new, 1 if "." in n else 0)
    if new == v or new <= 0:
        return None
    out = f"{new:,.0f}" if float(new).is_integer() else f"{new:.1f}"
    return text.replace(n, out, 1)


def with_words(answer: str, points: list[tuple[int, int, int]]) -> list[tuple[int, int, int]]:
    """And the days and "open" or "closed" beside them, which are right: else it learns to doubt every "closed"."""
    return sorted([*points, *((s, e, 0) for s, e in grounded.checkable(answer) if not grounded._NUMBER.match(answer, s)
                              and not any(s < b and a < e for a, b, _ in points))])


_FREE = {"en": "free", "hing": "free", "tanglish": "free", "hi": "मुफ़्त", "mr": "मोफत", "gu": "મફત", "pa": "ਮੁਫ਼ਤ", "bn": "বিনামূল্যে", "ta": "இலவசம்", "te": "ఉచితం",
         "kn": "ಉಚಿತ", "ml": "സൗജന്യം", "ur": "مفت"}
_DAYS = {w: (lang, i) for lang, words in grounded.DAYS.items() for i, w in enumerate(words.split())}
_STATES = {w: (lang, state) for state, by in ((True, grounded.OPEN), (False, grounded.CLOSED)) for lang, words in by.items() for w in words.split()}
_WHOLE = {("gu", True): "ખુલ્લું", ("gu", False): "બંધ", ("pa", True): "ਖੁੱਲ੍ਹਾ", ("pa", False): "ਬੰਦ"}      # their endings do not fit the other word
_REST = re.compile(r"[^\s.,;:!?।()]*")
_RUPEES = re.compile(r"\s*(?:रुप|રૂપિ|ਰੁਪ|টাকা|ரூபா|రూపా|ರೂಪಾ|രൂപ|روپ|rup|rs\b)", re.I)
_SENTENCE = re.compile(r"[^.!?।\n]+")


def _day_of(word: str) -> tuple[str, int] | None:
    word = word.lower()
    if word in _DAYS:
        return _DAYS[word]
    if word.isascii():                              # "mondays", "somvaar"
        i = next((i for i, w in enumerate(("mon", "tue", "wed", "thu", "fri", "sat", "sun")) if word.startswith(w) and "day" in word), None)
        return ("en", i) if i is not None else next((("hing", i) for i, w in enumerate(
            ("som", "mangal", "budh", "guru", "shukra", "shani", "ravi")) if word.startswith(w)), None)
    return None


def word_twins(r: dict, given: list[tuple[int, int]], rng: random.Random) -> list[tuple[int, int, str]]:
    """What else a right answer can be made to say wrongly: another day, "open" for "closed", "free" for a price. (start, end, new words)"""
    answer, facts, out = r["answer"], r["facts"].lower(), []
    named = {i for i, d in enumerate(grounded.DAYS["en"].split()) if d in f"{facts} {r['question'].lower()}"}
    for m in grounded._DAY.finditer(answer):
        lang, i = _day_of(m.group()) or (None, None)
        others = [n for n in range(7) if n not in named]
        if i in named and others and grounded.DAYS["en"].split()[i] in facts:
            new = grounded.DAYS[lang].split()[rng.choice(others)]
            if lang == "en":
                new = new.capitalize() + ("s" if m.group().lower().endswith("s") else "")
            out.append((*m.span(), new))
    if re.search(r"open|clos|timings|\d:\d\d", facts):
        for m in re.finditer(grounded._any_of(grounded.OPEN, grounded.CLOSED), answer, re.I):
            lang, is_open = _STATES.get(m.group().lower(), (None, None))
            by = grounded.CLOSED if is_open else grounded.OPEN
            if lang == "mr" or lang == "hi" and r["lang"] == "mr":
                by = {"hi": "उघडे"} if not is_open else {"hi": "बंद", "mr": "बंद"}
            if (lang, not is_open) in _WHOLE:
                out.append((m.start(), _REST.match(answer, m.end()).end(), _WHOLE[lang, not is_open]))
            elif by.get(lang):
                out.append((*m.span(), rng.choice(by[lang].split())))
    if "free" not in facts and r["lang"] in _FREE:
        out += [(s, e, _FREE[r["lang"]]) for s, e in given if (m := grounded._NUMBER.match(answer, s)) and m["money"]
                and not _RUPEES.match(answer, e) and rng.random() < .3]
    return out


def examples(seed: int = 1) -> list[dict]:
    """{"job", "lang", "facts", "question", "answer", "points": [(start, end, made up?)]}, -1 for what is not judged."""
    rng, out = random.Random(seed), []
    for path in sorted((OUT / "data").glob("claims-*.jsonl")):
        weighed = {}
        for other in (OUT / "data").glob(f"weighed-{path.stem[7:]}-by-*.jsonl"):
            weighed |= {w["id"]: w for w in map(json.loads, other.read_text(encoding="utf-8").splitlines())}
        for r in map(json.loads, path.read_text(encoding="utf-8").splitlines()):
            w = weighed.get(r["id"])
            if not w:
                continue
            base = {k: r[k] for k in ("job", "lang", "facts", "question")}
            counts = grounded._counts_said(f"{r['question']}\n{r['answer']}")
            told = list(grounded._NUMBER.finditer(f"{r['facts']}\n{r['question']}"))
            amounts = {v for m in told for v in grounded._values(m) if 5 <= v < 1e5 and ":" not in m["n"]}
            points = []
            for s, e, p in w["answer"]:
                m = grounded._NUMBER.match(r["answer"], s)
                total = m and m["money"] and any(grounded._reckoned(v, amounts, counts) for v in grounded._values(m))
                if total or p["A"] + p["B"] >= .8:
                    points.append((s, e, 0, p["A"]))
                elif p["C"] >= .8:
                    points.append((s, e, 1, 0))
            if any(made_up for *_, made_up, _ in points):
                continue                                # the writer itself made something up: nothing to learn from
            out.append(base | {"answer": r["answer"], "points": with_words(r["answer"], [(s, e, k) for s, e, k, _ in points])})
            if w["false"] and w["false"][2]["C"] >= .6:
                s, e, _ = w["false"]
                shift = len(r["false"]) - len(r["answer"])
                rest = [(a, b, 0) for a, b, *_ in points if b <= s] + [
                    (a + shift, b + shift, 0) for a, b, *_ in points if a + shift >= e]
                rest = [(a, b, k) for a, b, k in rest if 0 <= a < b <= len(r["false"])]
                out.append(base | {"answer": r["false"], "points": with_words(r["false"], [*rest, (s, e, 1)])})
            given = [p for p in points if p[3] >= .8]   # a number that stands in the facts, put wrong
            for s, e, *_ in rng.sample(given, min(2, len(given))):
                m = grounded._NUMBER.match(r["answer"], s)
                new = m and _other_value(m, r["facts"], rng)
                if new:
                    answer = r["answer"][:s] + new + r["answer"][m.end():]
                    shift = len(answer) - len(r["answer"])
                    out.append(base | {"answer": answer, "points": with_words(answer, [
                        *((a, b, 0) if b <= s else (a + shift, b + shift, 0) for a, b, *_ in points if (a, b) != (s, e)),
                        (s, s + len(new), 1)])})
            twins = word_twins(r, [(s, e) for s, e, *_ in given], rng)
            for s, e, new in rng.sample(twins, min(2, len(twins))):
                answer = r["answer"][:s] + new + r["answer"][e:]
                a, b = next(((m.start(), m.end()) for m in _SENTENCE.finditer(answer) if m.start() <= s < m.end()), (s, s))
                # "closed on Fridays" for "closed on Mondays": the day is wrong, and nobody can say whether "closed" is.
                out.append(base | {"answer": answer, "points": [(x, y, k if k or not a <= x < b or grounded._NUMBER.match(answer, x) else -1) for x, y, k in
                           with_words(answer, [*((x, y, 0) if y <= s else (x + len(new) - e + s, y + len(new) - e + s, 0) for x, y, *_ in points
                                                 if (x, y) != (s, e)), (s, s + len(new), 1)])]})
    return out


# ---- teaching --------------------------------------------------------------------------------------------
def encode(tok, x: dict) -> dict:
    e = tok(grounded.source(x["facts"], x["question"], x["answer"]), x["answer"], truncation="only_first", max_length=MAX_TOKENS,
            return_offsets_mapping=True)
    part, y, w = e.sequence_ids(0), [], []
    where = []
    for i, (s, t) in enumerate(e["offset_mapping"]):
        hit = next((j for j, (a, b, _) in enumerate(x["points"]) if part[i] == 1 and s < b and t > a), None)
        where.append(-1 if hit is None else hit)
        k = 0 if hit is None else x["points"][hit][2]
        y.append(max(k, 0))
        w.append(0.0 if part[i] != 1 or k < 0 else ELSEWHERE if hit is None else 1.0)
    return {"ids": e["input_ids"], "y": y, "w": w, "where": where, "points": [k for *_, k in x["points"]]}


def batches(items, size, pad, rng=None):
    groups: list[list[int]] = []
    for i in sorted(range(len(items)), key=lambda i: len(items[i]["ids"])):
        if groups and len(groups[-1]) < size and (len(groups[-1]) + 1) * len(items[i]["ids"]) <= ROOM:
            groups[-1].append(i)
        else:
            groups.append([i])
    if rng:
        rng.shuffle(groups)
    for g in groups:
        part = [items[i] for i in g]
        width = max(len(p["ids"]) for p in part)

        def padded(key, fill, kind=torch.long):
            return torch.tensor([p[key] + [fill] * (width - len(p[key])) for p in part], dtype=kind)
        yield g, {"input_ids": padded("ids", pad), "attention_mask": torch.tensor(
            [[1] * len(p["ids"]) + [0] * (width - len(p["ids"])) for p in part]), "y": padded("y", 0), "w": padded("w", 0.0, torch.float32)}


@torch.no_grad()
def chances(model, items, pad, device) -> list[list[float]]:
    """For every point of every answer: how likely it is made up (the mean over its word pieces)."""
    model.eval()
    out: list = [None] * len(items)
    for g, b in batches(items, 64, pad):
        with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
            z = model(input_ids=b["input_ids"].to(device), attention_mask=b["attention_mask"].to(device)).logits.float()
        p = z.softmax(-1)[..., 1].cpu().numpy()
        for row, i in enumerate(g):
            where = np.array(items[i]["where"])
            out[i] = [float(p[row, :len(where)][where == j].mean()) if (where == j).any() else 0.0 for j in range(len(items[i]["points"]))]
    return out


def balance(p: list[list[float]], items: list[dict], at: float) -> tuple[float, float]:
    """(share of the made-up ones found, share of the others doubted)."""
    flat = [(x >= at, k) for ps, i in zip(p, items) for x, k in zip(ps, i["points"]) if k >= 0]
    bad, good = [x for x, k in flat if k], [x for x, k in flat if not k]
    return float(np.mean(bad)) if bad else 0.0, float(np.mean(good)) if good else 0.0


def asked(items: list[dict], cases: list[dict]) -> list[dict]:
    """The same answers with only those points the server would ask about: it knows sums, estimates and the hours on record itself."""
    out = []
    for i, x in zip(items, cases):
        spans, _ = grounded.to_ask(x["facts"], x["question"], x["answer"])
        out.append({"points": [k if any(s < b and a < e for s, e in spans) else -1 for a, b, k in x["points"]]})
    return out


def hand_items(tok) -> tuple[list[dict], list[dict]]:
    """The hand-written claims: the marked words of the false ones, every number, day and "open" of the right ones."""
    facts, cases = write.hand_claims()
    out = []
    for c in cases:
        if c["wrong"] != "-":
            s = c["answer"].lower().index(c["wrong"].lower())
            points = [(s, s + len(c["wrong"]), 1)]
        else:
            points = [(s, e, 0) for s, e in grounded.checkable(c["answer"])]
        out.append(c | {"facts": facts[c["facts"]], "points": points})
    return [encode(tok, c) for c in out], out


def main(base: str, epochs: int, name: str, size: int, rate: float, rows: int) -> None:
    random.seed(7)
    torch.manual_seed(7)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    torch.set_float32_matmul_precision("high")
    tok = AutoTokenizer.from_pretrained(OUT / "models" / base)
    model = AutoModelForTokenClassification.from_pretrained(OUT / "models" / base, attn_implementation="sdpa").to(device)
    all_ = examples()
    jobs = sorted({x["job"] for x in all_})
    random.Random(3).shuffle(jobs)
    kept = set(jobs[: max(1, len(jobs) // 12)])                   # whole situations that are not taught
    train, val = [x for x in all_ if x["job"] not in kept], [x for x in all_ if x["job"] in kept]
    random.Random(4).shuffle(train)
    train = train[:rows] if rows else train
    items, check = [encode(tok, x) for x in train], [encode(tok, x) for x in val]
    hand, cases = hand_items(tok)
    n = [sum(k == 1 for i in items for k in i["points"]), sum(k == 0 for i in items for k in i["points"])]
    print(f"{name}: {len(items)} answers to teach ({n[0]} made-up numbers and words, {n[1]} others), {len(check)} to check with", flush=True)
    before = chances(model, hand, tok.pad_token_id, device)
    print("  before teaching, on the hand-written claims: " + ", ".join("from %.1f: %.0f%% found, %.0f%% doubted" % (
        t, *(100 * x for x in balance(before, hand, t))) for t in (.5, .9)), flush=True)
    model.get_input_embeddings().requires_grad_(False)            # most of its numbers, for words we hardly show it
    learns = [p for p in model.parameters() if p.requires_grad]
    opt = torch.optim.AdamW(learns, lr=rate, weight_decay=0.01, fused=device.type == "cuda")
    rng, best = random.Random(5), (-9.0, None)
    for epoch in range(epochs):
        model.train()
        started, total, k, seen = time.monotonic(), torch.zeros((), device=device), 0, 0
        for g, b in batches(items, size, tok.pad_token_id, rng):
            power.wait()
            b = {key: (v.pin_memory() if device.type == "cuda" else v).to(device, non_blocking=True) for key, v in b.items()}
            with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
                z = model(input_ids=b["input_ids"], attention_mask=b["attention_mask"]).logits
            each = nn.functional.cross_entropy(z.float().flatten(0, 1), b["y"].flatten(), reduction="none") * b["w"].flatten()
            loss = each.sum() / b["w"].sum().clamp(min=1)
            loss.backward()
            nn.utils.clip_grad_norm_(learns, 1.0)
            seen += len(g)
            done = (epoch + seen / len(items)) / epochs
            for group in opt.param_groups:
                group["lr"] = rate * min(done / WARM, (1 - done) / (1 - WARM) + 0.01)
            opt.step()
            opt.zero_grad(set_to_none=True)
            total, k = total + loss.detach(), k + 1
        p = chances(model, check, tok.pad_token_id, device)
        found, doubted = balance(p, check, .5)
        print(f"  round {epoch + 1}: loss {total / k:.3f}, {time.monotonic() - started:.0f} s; on the checking set {found:.0%} found, "
              f"{doubted:.1%} of the others doubted", flush=True)
        if found - 3 * doubted > best[0]:
            best = (found - 3 * doubted, {key: v.detach().cpu().clone() for key, v in model.state_dict().items()})
    model.load_state_dict(best[1])
    p = chances(model, check, tok.pad_token_id, device)
    at = next((t for t in np.arange(.3, .99, .02) if balance(p, asked(check, val), t)[1] <= .02), .98)      # two in a hundred doubted wrongly
    q = chances(model, hand, tok.pad_token_id, device)
    print(f"  doubts count from {at:.2f}; the hand-written claims, never taught:")
    for t in (.5, float(at), .9):
        found, doubted = balance(q, hand, t)
        print(f"    from {t:.2f}: {found:.0%} of the false ones found, {doubted:.0%} of the right numbers doubted")
    for c, ps, i in zip(cases, q, hand):
        for x, k in zip(ps, i["points"]):
            if (x >= at) != bool(k):
                print(f"      {'missed ' if k else 'doubted'} {x:.2f} {c['lang']}: {c['answer']}")
    out = OUT / "checker" / name
    model.save_pretrained(out)
    tok.save_pretrained(out)
    found, doubted = balance(q, hand, float(at))
    (out / "scores.json").write_text(json.dumps({"base": base, "taught": len(items), "at": float(at), "hand_found": found,
                                                 "hand_doubted": doubted}, indent=1), encoding="utf-8")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    a = argparse.ArgumentParser()
    a.add_argument("--base", default="checker-guard")
    a.add_argument("--epochs", type=int, default=4)
    a.add_argument("--as", dest="name", default="checker")
    a.add_argument("--batch", type=int, default=32)
    a.add_argument("--rate", type=float, default=3e-5)
    a.add_argument("--rows", type=int, default=0)
    a = a.parse_args()
    main(a.base, a.epochs, a.name, a.batch, a.rate, a.rows)
