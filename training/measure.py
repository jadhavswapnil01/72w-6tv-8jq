"""How good the small models are today, on sentences they were never taught.

  python training/measure.py                 everything
  python training/measure.py look checker    only these: look, kind, guide, same, checker, claims

It uses the server's own code (Backend/server/intel/small) and the model files in SMALL_MODELS_DIR (training/out/models
unless set; they are fetched there, about 510 MB). Needs only: pip install onnxruntime tokenizers numpy httpx pydantic
sqlalchemy geoalchemy2 pgvector redis h3 shapely (the server's requirements). What we teach ourselves has to beat these
numbers before it is used.
"""
from __future__ import annotations

import asyncio
import collections
import csv
import json
import os
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
os.environ.setdefault("SMALL_MODELS_DIR", str(HERE / "out" / "models"))
sys.path.insert(0, str(ROOT / "Backend"))

import numpy as np  # noqa: E402

from server.intel.small import grounded, heads, meaning, shelf  # noqa: E402

TESTS = HERE / "tests"
CERTAIN = (0.5, 0.7, 0.8, 0.9)


def table(rows: list[tuple]) -> None:
    wide = [max(len(str(r[i])) for r in rows) for i in range(len(rows[0]))]
    for r in rows:
        print("  " + "  ".join(str(v).ljust(w) for v, w in zip(r, wide)))


def certainty(right: np.ndarray, sure: np.ndarray) -> str:
    return ", ".join(f"from {t}: {np.mean(sure >= t):.0%} of them, {right[sure >= t].mean():.1%} right" for t in CERTAIN)


def messages(path: Path) -> list[dict]:
    """Hand-labelled messages. They are for testing only and must never be taught."""
    rows = [x.split("\t") for x in path.read_text(encoding="utf-8").splitlines() if x.strip() and not x.startswith("#")]
    return [{"asks": a, "language": lang, "text": t} for a, lang, t in rows]


def look() -> dict:
    """What a message asks for, on both sets of hand-labelled messages."""
    return {p.stem: _look(p) for p in (ROOT / "Backend" / "test" / "small" / "first_look.tsv", TESTS / "reader.tsv")}


def _look(path: Path) -> dict:
    rows, head = messages(path), heads.learn("first_look")
    p = head.chances(meaning.numbers([r["text"] for r in rows], "sort"))
    names = sorted({h.split()[0] for h in head.labels})
    by = np.stack([p[:, [h.split()[0] == n for h in head.labels]].sum(1) for n in names], 1)
    said = np.array(names)[by.argmax(1)]
    right, sure = said == np.array([r["asks"] for r in rows]), by.max(1)
    print(f"\nWhat a message asks for ({path.stem}): {right.mean():.1%} of {len(rows)} right; {certainty(right, sure)}")
    for key in ("language", "asks"):
        groups = collections.defaultdict(list)
        for r, ok in zip(rows, right):
            groups[r[key]].append(ok)
        table([(k, f"{np.mean(v):.0%}", len(v)) for k, v in sorted(groups.items())])
    for r, s, ok, c in zip(rows, said, right, sure):
        if not ok:
            print(f"  wrong: {r['text']}  ({r['asks']}, said {s} {c:.2f})")
    return {"right": float(right.mean()), "sure": float((sure >= .8).mean()), "right_when_sure": float(right[sure >= .8].mean())}


def kind() -> dict:
    """What people look for close by, in ten parts: each part read by a head that learned from the other nine."""
    ex = heads.examples("near_kind")
    x, y = meaning.numbers([e.text for e in ex], "sort"), np.array([e.label for e in ex])
    order = np.random.default_rng(0).permutation(len(y))
    said, sure = np.empty(len(y), object), np.zeros(len(y))
    for i in range(10):
        test = order[i::10]
        rest = np.setdiff1d(order, test)
        head = heads.Head.fit(x[rest], list(y[rest]), steps=200)
        p = head.chances(x[test])
        said[test], sure[test] = np.array(head.labels, object)[p.argmax(1)], p.max(1)
    right = said == y
    print(f"\nKind of place near: {right.mean():.1%} of {len(y)} right; {certainty(right, sure)}")
    return {"right": float(right.mean())}


def guide() -> dict:
    """The passage that answers a question asked in any language, by meaning alone (the server adds words and names)."""
    d = json.loads((TESTS / "guide_search.json").read_text(encoding="utf-8"))
    at = [p["title"] for p in d["passages"]]
    a = meaning.numbers([p["text"] for p in d["passages"]], "passage", at)
    q = meaning.numbers([x["question"] for x in d["questions"]], "ask")
    place = [list(np.argsort(-row)).index(at.index(x["finds"])) for row, x in zip(q @ a.T, d["questions"])]
    out = {f"in_{n}": float(np.mean([p < n for p in place])) for n in (1, 3, 5)}
    print(f"\nGuide search: first {out['in_1']:.0%}, among three {out['in_3']:.0%}, among five {out['in_5']:.0%} of {len(place)}")
    return out


def same() -> dict:
    """Two questions that may share an answer, and two that must not."""
    rows = [r for r in csv.reader(open(TESTS / "same_question.tsv", encoding="utf-8"), delimiter="\t") if not r[0].startswith("#")]
    v = meaning.numbers([t for r in rows for t in r[1:]], "ask")
    close, alike = (v[0::2] * v[1::2]).sum(1), np.array([r[0] == "same" for r in rows])
    print("\nSame question: " + ", ".join(
        f"from {t}: {np.mean(close[alike] >= t):.0%} found, {np.mean(close[~alike] >= t):.0%} wrongly joined" for t in (.9, .92, .95)))
    return {"found_at_95": float(np.mean(close[alike] >= .95)), "wrong_at_95": float(np.mean(close[~alike] >= .95))}


def checker() -> dict:
    """Planted mistakes that must be found, right answers that must be left alone."""
    d = json.loads((TESTS / "planted.json").read_text(encoding="utf-8"))
    found = missed = alarm = quiet = 0
    for a in d["answers"]:
        wrong = asyncio.run(grounded.wrong(d["facts"][a["facts"]], a["question"], a["answer"]))
        found, missed = found + (not a["right"] and bool(wrong)), missed + (not a["right"] and not wrong)
        alarm, quiet = alarm + (a["right"] and bool(wrong)), quiet + (a["right"] and not wrong)
        if a["right"] == bool(wrong):
            print(f"  {'false alarm' if a['right'] else 'missed'}: {wrong or ''} {a['answer'][:110]}")
    print(f"\nChecker: {found} of {found + missed} planted mistakes found, {alarm} false alarms in {alarm + quiet} right answers")
    return {"found": found / (found + missed), "alarms": alarm / (alarm + quiet)}


def claims() -> dict:
    """Answers held against their facts, in eleven languages: false claims that must be found; advice, plans, estimates and
    totals that must be left alone."""
    facts, cases = {}, []
    for line in (TESTS / "claims.tsv").read_text(encoding="utf-8").splitlines():
        if line.startswith("@"):
            name, text = line[1:].split("\t")
            facts[name] = text
        elif line.strip() and not line.startswith("#"):
            cases.append(line.split("\t"))
    by = collections.defaultdict(lambda: [0, 0, 0, 0])              # false found, false, right doubted, right
    shown = []
    for name, lang, question, answer, wrong in cases:
        got = asyncio.run(grounded.wrong(facts[name], question, answer))
        for key in ("all", lang):
            if wrong == "-":
                by[key][2] += bool(got)
                by[key][3] += 1
            else:
                by[key][0] += any(wrong.lower() in g.lower() or g.lower() in wrong.lower() for g in got)
                by[key][1] += 1
        if bool(got) != (wrong != "-"):
            shown.append(f"  {'doubted' if got else 'missed '}: {lang} {answer}  {got or wrong}")
    a = by["all"]
    print("\n".join(shown))
    print(f"\nClaims: {a[0]} of {a[1]} false ones found, {a[2]} of {a[3]} right ones doubted")
    print("  " + "  ".join(f"{k} {v[0]}/{v[1]} {v[2]}/{v[3]}" for k, v in sorted(by.items()) if k != "all"))
    return {"found": a[0] / a[1], "alarms": a[2] / a[3]}


JOBS = {"look": look, "kind": kind, "guide": guide, "same": same, "checker": checker, "claims": claims}

if __name__ == "__main__":
    wanted = sys.argv[1:] or list(JOBS)
    if bad := [w for w in wanted if w not in JOBS]:
        sys.exit(f"unknown: {bad}\n{__doc__}")
    for w in shelf.ALL:
        shelf.fetch(w)
    t = time.monotonic()
    out = {w: JOBS[w]() for w in wanted}
    (HERE / "out").mkdir(exist_ok=True)
    (HERE / "out" / "today.json").write_text(json.dumps(out, indent=1))
    print(f"\n{time.monotonic() - t:.0f} s; numbers in training/out/today.json")
