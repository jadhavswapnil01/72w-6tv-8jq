"""Teach the Reader: one small encoder with an output for each thing it reads in a message (labels.py). A sentence may
know only some of them; the others are left out of its loss.

    python -I training/teach.py mmbert-small [epochs]       needs training/data.py to have run

Writes training/out/reader/<base>/: model.pt, tokenizer files, scores.json.
"""
from __future__ import annotations

import collections
import json
import math
import random
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import labels as L  # noqa: E402

import numpy as np  # noqa: E402
import torch  # noqa: E402
from torch import nn  # noqa: E402
from transformers import AutoModel, AutoTokenizer  # noqa: E402

OUT = HERE / "out"
MAX_TOKENS = 128
BATCH = 48
WEIGHT = {"asks": 1.0, "length": 0.5, "kind": 0.6, "needs": 0.7, "flags": 0.5, "feels": 0.5, "said": 0.5,
          "likes": 0.3, "marks": 0.6}
MANY = {"needs": L.NEEDS, "flags": L.FLAGS, "feels": L.FEELS, "said": L.SAID, "likes": L.LIKES}


def read(path: Path) -> list[dict]:
    return [json.loads(x) for x in path.read_text(encoding="utf-8").splitlines() if x.strip()]


def encode(tok, rows: list[dict]) -> list[dict]:
    out = []
    for r in rows:
        e = tok(r["text"], truncation=True, max_length=MAX_TOKENS, return_offsets_mapping=True)
        item = {"ids": e["input_ids"]}
        for head, values in L.SINGLE.items():
            item[head] = values.index(r[head]) if r.get(head) in values else -100
        for head, values in MANY.items():
            if head == "flags":
                vec = [float(r.get(f, 0) or 0) for f in L.FLAGS]
                known = [float(r.get(f) is not None) for f in L.FLAGS]
            else:
                vec = [float(v in r.get(head, [])) for v in values]
                known = [float(head in r)] * len(values)
            item[head], item[head + "_known"] = vec, known
        marks = [-100] * len(item["ids"])
        if "marks" in r:
            for i, (s, t) in enumerate(e["offset_mapping"]):
                if s == t:                                        # special tokens
                    continue
                marks[i] = 0
                for a, b, m in r["marks"]:
                    if s < b and t > a:
                        inside = i > 0 and marks[i - 1] in (L.BIO.index(f"B-{m}"), L.BIO.index(f"I-{m}"))
                        marks[i] = L.BIO.index(f"{'I' if inside else 'B'}-{m}")
                        break
        item["marks"] = marks
        out.append(item)
    return out


def batches(items: list[dict], size: int, pad: int, shuffle: bool, rng=None):
    order = list(range(len(items)))
    if shuffle:
        rng.shuffle(order)
        chunk = size * 40                                         # sorted by length within a stretch: less padding
        order = [i for s in range(0, len(order), chunk)
                 for i in sorted(order[s:s + chunk], key=lambda i: len(items[i]["ids"]))]
    groups = [order[s:s + size] for s in range(0, len(order), size)]
    if shuffle:
        rng.shuffle(groups)
    for group in groups:
        part = [items[i] for i in group]
        width = max(len(p["ids"]) for p in part)
        b = {"input_ids": torch.tensor([p["ids"] + [pad] * (width - len(p["ids"])) for p in part]),
             "attention_mask": torch.tensor([[1] * len(p["ids"]) + [0] * (width - len(p["ids"])) for p in part]),
             "marks": torch.tensor([p["marks"] + [-100] * (width - len(p["ids"])) for p in part])}
        for head in L.SINGLE:
            b[head] = torch.tensor([p[head] for p in part])
        for head in MANY:
            b[head] = torch.tensor([p[head] for p in part])
            b[head + "_known"] = torch.tensor([p[head + "_known"] for p in part])
        yield b


class Reader(nn.Module):
    """The encoder, the mean of its token vectors, and one linear output per thing read."""

    def __init__(self, encoder: nn.Module):
        super().__init__()
        self.encoder = encoder
        size = encoder.config.hidden_size
        self.drop = nn.Dropout(0.1)
        self.sentence = nn.ModuleDict({h: nn.Linear(size, len(v)) for h, v in {**L.SINGLE, **MANY}.items()})
        self.marks = nn.Linear(size, len(L.BIO))

    def forward(self, input_ids, attention_mask):
        hidden = self.encoder(input_ids=input_ids, attention_mask=attention_mask).last_hidden_state
        mask = attention_mask.unsqueeze(-1).to(hidden.dtype)
        pooled = self.drop((hidden * mask).sum(1) / mask.sum(1).clamp(min=1.0))
        out = {h: head(pooled) for h, head in self.sentence.items()}
        out["marks"] = self.marks(self.drop(hidden))
        return out


def loss_of(out: dict, b: dict, weights: dict) -> torch.Tensor:
    total = 0.0
    for head in L.SINGLE:
        if (b[head] != -100).any():
            total = total + WEIGHT[head] * nn.functional.cross_entropy(out[head].float(), b[head],
                                                                      weight=weights.get(head), ignore_index=-100)
    for head in MANY:
        known = b[head + "_known"]
        if known.sum() > 0:
            each = nn.functional.binary_cross_entropy_with_logits(out[head].float(), b[head], reduction="none")
            total = total + WEIGHT[head] * (each * known).sum() / known.sum()
    if (b["marks"] != -100).any():
        total = total + WEIGHT["marks"] * nn.functional.cross_entropy(out["marks"].float().flatten(0, 1),
                                                                     b["marks"].flatten(), ignore_index=-100)
    return total


@torch.no_grad()
def logits_of(model, items, pad, device) -> dict[str, np.ndarray]:
    model.eval()
    parts = collections.defaultdict(list)
    for b in batches(items, 128, pad, False):
        with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
            out = model(b["input_ids"].to(device), b["attention_mask"].to(device))
        for h, v in out.items():
            parts[h] += list(v.float().cpu().numpy())
    return parts


def softmax(z):
    z = z - z.max(-1, keepdims=True)
    p = np.exp(z)
    return p / p.sum(-1, keepdims=True)


def score(logits: dict, items: list[dict], temperature: float = 1.0) -> dict:
    """Per head: how often right (single), how exact and complete (many), how many marked words right (marks)."""
    out = {}
    for head in L.SINGLE:
        keep = [i for i, p in enumerate(items) if p[head] != -100]
        if keep:
            z = np.stack([logits[head][i] for i in keep])
            right = z.argmax(1) == np.array([items[i][head] for i in keep])
            out[head] = float(right.mean())
            if head == "asks":
                sure = softmax(z / temperature).max(1)
                out["asks_at_0.8"] = [float((sure >= .8).mean()), float(right[sure >= .8].mean()) if (sure >= .8).any() else 0]
                out["asks_at_0.9"] = [float((sure >= .9).mean()), float(right[sure >= .9].mean()) if (sure >= .9).any() else 0]
    for head, values in MANY.items():
        keep = [i for i, p in enumerate(items) if any(p[head + "_known"])]
        if keep:
            guess = np.stack([logits[head][i] for i in keep]) > 0
            truth = np.array([items[i][head] for i in keep]) > 0.5
            known = np.array([items[i][head + "_known"] for i in keep]) > 0.5
            tp = (guess & truth & known).sum()
            fp = (guess & ~truth & known).sum()
            fn = (~guess & truth & known).sum()
            out[head] = float(2 * tp / max(1, 2 * tp + fp + fn))           # F1 over known places
    tp = fp = fn = 0
    for i, p in enumerate(items):
        truth = np.array(p["marks"])
        if (truth == -100).all():
            continue
        guess = logits["marks"][i][: len(truth)].argmax(1)
        keep = truth != -100
        tp += ((guess == truth) & (truth > 0) & keep).sum()
        fp += ((guess != truth) & (guess > 0) & keep).sum()
        fn += ((guess != truth) & (truth > 0) & keep).sum()
    if tp + fp + fn:
        out["marks"] = float(2 * tp / max(1, 2 * tp + fp + fn))
    return out


def temperature_of(logits: dict, items: list[dict]) -> float:
    """One number that makes "0.8 sure" mean right eight times in ten, found on the validation sentences."""
    keep = [i for i, p in enumerate(items) if p["asks"] != -100]
    z = torch.tensor(np.stack([logits["asks"][i] for i in keep]))
    y = torch.tensor([items[i]["asks"] for i in keep])
    best = min((float(nn.functional.cross_entropy(z / t, y)), t) for t in np.arange(0.6, 4.01, 0.05))
    return float(best[1])


def hand_tests() -> list[dict]:
    """The hand-labelled messages: never taught."""
    rows = []
    for path in (HERE.parent / "Backend" / "test" / "small" / "first_look.tsv", HERE / "tests" / "reader.tsv"):
        if not path.is_file():
            continue
        for line in path.read_text(encoding="utf-8").splitlines():
            if not line.strip() or line.startswith("#"):
                continue
            asks, lang, text = line.split("\t")
            rows.append({"asks": asks, "lang": lang, "text": text, "file": path.name})
    return rows


def main(base: str, epochs: int = 4, seed: int = 13) -> None:
    random.seed(seed)
    torch.manual_seed(seed)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    folder = OUT / "models" / base
    tok = AutoTokenizer.from_pretrained(folder)
    train_rows, val_rows = read(OUT / "data" / "reader" / "train.jsonl"), read(OUT / "data" / "reader" / "val.jsonl")
    train, val, hand = encode(tok, train_rows), encode(tok, val_rows), encode(tok, hand_tests())
    model = Reader(AutoModel.from_pretrained(folder, attn_implementation="sdpa")).to(device)
    print(f"{base}: {sum(p.numel() for p in model.parameters()) / 1e6:.0f}M parameters, {len(train)} to teach, "
          f"{len(val)} to check, {len(hand)} hand-labelled; on {device}", flush=True)

    weights = {}
    for head, values in L.SINGLE.items():
        count = np.bincount([p[head] for p in train if p[head] != -100], minlength=len(values)).astype(float)
        w = np.sqrt(count.sum() / np.maximum(count, 1) / len(values))
        weights[head] = torch.tensor(np.clip(w, 0.5, 4.0), dtype=torch.float32, device=device)

    head_params = [p for n, p in model.named_parameters() if not n.startswith("encoder.")]
    opt = torch.optim.AdamW([{"params": model.encoder.parameters(), "lr": 4e-5},
                             {"params": head_params, "lr": 3e-4}], weight_decay=0.01)
    steps = math.ceil(len(train) / BATCH) * epochs
    warm = max(1, steps // 15)
    sched = torch.optim.lr_scheduler.LambdaLR(
        opt, lambda s: s / warm if s < warm else max(0.0, (steps - s) / (steps - warm)))
    rng = random.Random(seed)
    for epoch in range(epochs):
        model.train()
        started, total, n = time.monotonic(), 0.0, 0
        for b in batches(train, BATCH, tok.pad_token_id, True, rng):
            b = {k: v.to(device) for k, v in b.items()}
            with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
                out = model(b["input_ids"], b["attention_mask"])
            loss = loss_of(out, b, weights)
            loss.backward()
            torch.nn.utils.clip_grad_norm_(model.parameters(), 1.0)
            opt.step()
            sched.step()
            opt.zero_grad(set_to_none=True)
            total, n = total + loss.item(), n + 1
        v = score(logits_of(model, val, tok.pad_token_id, device), val)
        h = score(logits_of(model, hand, tok.pad_token_id, device), hand)
        print(f"epoch {epoch + 1}: loss {total / n:.3f} in {time.monotonic() - started:.0f} s; check asks "
              f"{v.get('asks', 0):.1%} needs {v.get('needs', 0):.1%} kind {v.get('kind', 0):.1%} marks "
              f"{v.get('marks', 0):.1%}; hand-labelled asks {h.get('asks', 0):.1%}", flush=True)

    val_logits = logits_of(model, val, tok.pad_token_id, device)
    hand_logits = logits_of(model, hand, tok.pad_token_id, device)
    t = temperature_of(val_logits, val)
    scores = {"temperature": t, "val": score(val_logits, val, t), "hand": score(hand_logits, hand, t)}
    asks = softmax(np.stack(hand_logits["asks"]) / t)
    said, sure = asks.argmax(1), asks.max(1)
    by = collections.defaultdict(list)
    rows = hand_tests()
    for r, s, c in zip(rows, said, sure):
        by[r["lang"]].append(L.ASKS[s] == r["asks"])
        if L.ASKS[s] != r["asks"]:
            print(f"  wrong: {r['text']}  ({r['asks']}, said {L.ASKS[s]} {c:.2f})")
    scores["hand_by_language"] = {k: [float(np.mean(v)), len(v)] for k, v in sorted(by.items())}
    print(json.dumps(scores, indent=1))
    out = OUT / "reader" / base
    out.mkdir(parents=True, exist_ok=True)
    torch.save(model.state_dict(), out / "model.pt")
    tok.save_pretrained(out)
    model.encoder.config.save_pretrained(out)
    (out / "scores.json").write_text(json.dumps(scores, indent=1), encoding="utf-8")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 4)
