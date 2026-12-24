"""Teach the Reader: one small encoder with an output for each thing it reads in a message (labels.py). A sentence may know
only some of them; the others are left out of its loss.

    training/out/env/Scripts/python training/teach.py mmbert-small [--epochs 5] [--as name] [--rows 2000]
                                                      [--after small3,muril3]   learns what these think, on average, as well

Needs training/data.py to have run. The round that does best on the checking set is kept; the hand-labelled messages are
looked at once, at the end. Writes training/out/reader/<name>/: model.pt, the tokenizer, scores.json.
"""
from __future__ import annotations

import argparse
import collections
import json
import random
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "Backend")]
import alone  # noqa: E402,F401
import labels as L  # noqa: E402
import power  # noqa: E402
import write  # noqa: E402
from server.intel.small.reader import _spans  # noqa: E402

import numpy as np  # noqa: E402
import torch  # noqa: E402
from torch import nn  # noqa: E402
from transformers import AutoConfig, AutoModel, AutoTokenizer  # noqa: E402
from transformers.utils import logging as hf_logging  # noqa: E402

hf_logging.set_verbosity_error()
OUT = HERE / "out"
MAX_TOKENS = 160                                  # the message and what was said before it
WEIGHT = {"asks": 1.0, "length": 0.4, "kind": 0.6, "needs": 0.6, "flags": 0.6, "feels": 0.4, "said": 0.4, "likes": 0.3, "marks": 0.4}
MISSED = {"danger": 4.0}                          # one danger that is not seen counts as much as so many false ones
FROM_JUDGE = 0.25                                 # how much of the second reader's doubt is taught along with the label
FROM_TEACHERS = 0.5                               # how much counts what the Readers taught before think, where there is a label
WARM = 1 / 12                                     # of all rounds, in which it learns faster and faster
ROOM = 3072                                       # words and fill in one batch
OTHER_TOPIC = 0.3                                 # of the messages that stand alone, so many follow an unrelated exchange


def before_text(before) -> str:
    """What was said before, as the Reader gets it (the server builds the same: intel/small/reader.py)."""
    return f"{before[0][:200]}\n{before[1][:160]}"


def read(path: Path) -> list[dict]:
    return [json.loads(x) for x in path.read_text(encoding="utf-8").splitlines() if x.strip()]


def encode(tok, r: dict, before=None) -> dict:
    before = before or r.get("before")
    e = (tok(r["text"], before_text(before), truncation="only_second", max_length=MAX_TOKENS, return_offsets_mapping=True)
         if before else tok(r["text"], truncation=True, max_length=MAX_TOKENS, return_offsets_mapping=True))
    part = e.sequence_ids(0) if hasattr(e, "sequence_ids") else [0] * len(e["input_ids"])
    item = {"ids": e["input_ids"], "message": [int(p == 0) for p in part]}
    for head, values in L.SINGLE.items():
        item[head] = values.index(r[head]) if r.get(head) in values else -100
    chances = r.get("chances") or {}
    item["soft"] = [chances.get(k, 0.0) for k in L.ASKS] if chances and item["asks"] >= 0 else None
    item["teachers"] = r.get("teachers")
    for head, values in L.MANY.items():
        if head == "flags":
            item[head] = [float(r.get(f) or 0) for f in values]
            item[head + "_known"] = [float(r.get(f) is not None) for f in values]
        else:
            item[head] = [float(v in (r.get(head) or [])) for v in values]
            item[head + "_known"] = [float(r.get(head) is not None)] * len(values)
    marks = [-100] * len(item["ids"])
    if "marks" in r:
        for i, (s, t) in enumerate(e["offset_mapping"]):
            if part[i] != 0 or s == t:
                continue
            marks[i] = -100 if r.get("marks_open") else 0
            for a, b, m in r["marks"]:
                if s < b and t > a:
                    inside = i > 0 and marks[i - 1] in (L.BIO.index(f"B-{m}"), L.BIO.index(f"I-{m}"))
                    marks[i] = L.BIO.index(f"{'I' if inside else 'B'}-{m}")
                    break
    item["marks"] = marks
    return item


def groups_of(order: list[int], items: list[dict], size: int):
    """At most [size] sentences at once, fewer of the long ones: what does not fit the graphics card is swapped out, slowly."""
    group, width = [], 0
    for i in order:
        n = len(items[i]["ids"])
        if group and (len(group) == size or (len(group) + 1) * max(width, n) > ROOM):
            yield group
            group, width = [], 0
        group.append(i)
        width = max(width, n)
    if group:
        yield group


def batches(items: list[dict], size: int, pad: int, rng: random.Random | None = None):
    order = list(range(len(items)))
    if rng:
        rng.shuffle(order)
        chunk = size * 40                                         # sorted by length within a stretch: less padding
        order = [i for s in range(0, len(order), chunk) for i in sorted(order[s:s + chunk], key=lambda i: len(items[i]["ids"]))]
    groups = list(groups_of(order, items, size))
    if rng:
        rng.shuffle(groups)
    for group in groups:
        part = [items[i] for i in group]
        width = max(len(p["ids"]) for p in part)

        def padded(key, fill):
            return torch.tensor([p[key] + [fill] * (width - len(p[key])) for p in part])
        b = {"input_ids": padded("ids", pad), "message": padded("message", 0), "marks": padded("marks", -100),
             "attention_mask": torch.tensor([[1] * len(p["ids"]) + [0] * (width - len(p["ids"])) for p in part])}
        for head in L.SINGLE:
            b[head] = torch.tensor([p[head] for p in part])
        b["soft"] = torch.tensor([p["soft"] or [0.0] * len(L.ASKS) for p in part])
        for head in L.MANY:
            b[head] = torch.tensor([p[head] for p in part])
            b[head + "_known"] = torch.tensor([p[head + "_known"] for p in part])
        if any(p["teachers"] is not None for p in part):
            b["taught"] = torch.tensor([float(p["teachers"] is not None) for p in part])
            b["teachers"] = torch.tensor(np.stack([p["teachers"] if p["teachers"] is not None else np.zeros(HEADS_WIDE, np.float32) for p in part]))
        # What there is to learn in it, found here: asking the graphics card for it would stop it a dozen times a step.
        b["has"] = ({h for h in L.SINGLE if any(p[h] >= 0 for p in part)} | {h for h in L.MANY if any(any(p[h + "_known"]) for p in part)}
                    | {"marks" for p in part if any(m != -100 for m in p["marks"])})
        yield b


PLACES, HEADS_WIDE = {}, 0                        # where each output stands in a row of what the teachers think
for _head, _values in {**L.SINGLE, **L.MANY}.items():
    PLACES[_head] = slice(HEADS_WIDE, HEADS_WIDE + len(_values))
    HEADS_WIDE += len(_values)


def think(names: list[str], rows: list[dict], device) -> np.ndarray:
    """What the Readers taught before think of each row, as chances, on average."""
    total = np.zeros((len(rows), HEADS_WIDE), np.float32)
    for name in names:
        folder, started = OUT / "reader" / name, time.monotonic()
        tok = AutoTokenizer.from_pretrained(folder)
        model = Reader(AutoModel.from_config(AutoConfig.from_pretrained(folder), attn_implementation="sdpa")).to(device)
        model.load_state_dict(torch.load(folder / "model.pt", map_location=device, weights_only=True))
        t = json.loads((folder / "scores.json").read_text(encoding="utf-8"))["temperature"]
        order = sorted(range(len(rows)), key=lambda i: len(rows[i]["text"]) + len("".join(rows[i].get("before") or ())))
        for s in range(0, len(order), 4096):
            some = order[s:s + 4096]
            got = answers_of(model, [encode(tok, rows[i]) for i in some], tok.pad_token_id, device)
            for head, at in PLACES.items():
                z = np.stack(got[head])
                total[some, at] += softmax(z / (t if head == "asks" else 1.0)) if head in L.SINGLE else 1 / (1 + np.exp(-z))
        del model
        print(f"  {name} has read {len(rows)} messages in {time.monotonic() - started:.0f} s", flush=True)
    return total / len(names)


def onto(b: dict, device) -> dict:
    return {k: v if k == "has" else (v.pin_memory() if device.type == "cuda" else v).to(device, non_blocking=True) for k, v in b.items()}


class Reader(nn.Module):
    """The encoder, the mean over the words of the message (which have seen what was said before), one output per thing."""

    def __init__(self, encoder: nn.Module):
        super().__init__()
        self.encoder = encoder
        size = encoder.config.hidden_size
        self.drop = nn.Dropout(0.1)
        self.sentence = nn.ModuleDict({h: nn.Linear(size, len(v)) for h, v in {**L.SINGLE, **L.MANY}.items()})
        self.marks = nn.Linear(size, len(L.BIO))

    def forward(self, input_ids, attention_mask, message):
        hidden = self.encoder(input_ids=input_ids, attention_mask=attention_mask).last_hidden_state
        mask = message.unsqueeze(-1).to(hidden.dtype)
        pooled = self.drop((hidden * mask).sum(1) / mask.sum(1).clamp(min=1.0))
        out = {h: head(pooled) for h, head in self.sentence.items()}
        out["marks"] = self.marks(self.drop(hidden))
        return out


def from_teachers(out: dict, b: dict) -> torch.Tensor:
    """How far the answers are from what the teachers think. Where there is no label they are all there is to learn from."""
    total = 0.0
    for head, at in PLACES.items():
        z, target = out[head].float(), b["teachers"][:, at]
        if head in L.SINGLE:
            each = -(target * nn.functional.log_softmax(z, 1)).sum(1)
        else:
            each = nn.functional.binary_cross_entropy_with_logits(z, target, reduction="none").mean(1)
        total = total + WEIGHT[head] * (each * b["taught"]).sum() / b["taught"].sum()
    return total


def loss_of(out: dict, b: dict, weights: dict) -> torch.Tensor:
    if "teachers" in b:
        return FROM_TEACHERS * from_teachers(out, b) + (1 - FROM_TEACHERS) * loss_of(out, {k: v for k, v in b.items() if k != "teachers"}, weights)
    total = torch.zeros((), device=out["asks"].device)
    for head in L.SINGLE:
        if head not in b["has"]:
            continue
        z, y = out[head].float(), b[head].clamp(min=0)
        counts = weights[head][y] * (b[head] >= 0)
        target = nn.functional.one_hot(y, z.shape[1]).float()
        if head == "asks":
            sure = b["soft"].sum(1, keepdim=True).clamp(max=1.0) * FROM_JUDGE
            target = (1 - sure) * target + FROM_JUDGE * b["soft"]
        each = -(target * nn.functional.log_softmax(z, 1)).sum(1) * counts
        total = total + WEIGHT[head] * each.sum() / counts.sum()
    for head in L.MANY:
        if head in b["has"]:
            known = b[head + "_known"]
            each = nn.functional.binary_cross_entropy_with_logits(out[head].float(), b[head], reduction="none",
                                                                  pos_weight=weights.get(head))
            total = total + WEIGHT[head] * (each * known).sum() / known.sum()
    if "marks" in b["has"]:
        total = total + WEIGHT["marks"] * nn.functional.cross_entropy(out["marks"].float().flatten(0, 1), b["marks"].flatten(),
                                                                     ignore_index=-100)
    return total


@torch.no_grad()
def answers_of(model, items: list[dict], pad: int, device) -> dict[str, list[np.ndarray]]:
    model.eval()
    parts = collections.defaultdict(list)
    for b in batches(items, 64, pad):
        with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
            out = model(*(b[k].to(device) for k in ("input_ids", "attention_mask", "message")))
        for h, v in out.items():
            parts[h] += list(v.float().cpu().numpy())
    return parts


def softmax(z):
    p = np.exp(z - z.max(-1, keepdims=True))
    return p / p.sum(-1, keepdims=True)


def score(logits: dict, items: list[dict]) -> dict:
    """Share right (one of each), F1 (any number of them, marked words), over what is known."""
    out = {}
    for head in L.SINGLE:
        keep = [i for i, p in enumerate(items) if p[head] >= 0]
        if keep:
            out[head] = float(np.mean([logits[head][i].argmax() == items[i][head] for i in keep]))
    for head, values in L.MANY.items():
        got = np.stack(logits[head]) > 0
        true, known = (np.array([p[k] for p in items]) > .5 for k in (head, head + "_known"))
        for j, name in enumerate(values) if head == "flags" else [(slice(None), head)]:
            t, g, k = true[:, j], got[:, j], known[:, j]
            tp, wrong = (g & t & k).sum(), ((g != t) & k).sum()
            if (t & k).any():
                out[name] = float(2 * tp / max(1, 2 * tp + wrong))
    tp = wrong = 0
    for z, p in zip(logits["marks"], items):
        t = np.array(p["marks"])
        g, k = z[:len(t)].argmax(1), t != -100
        tp, wrong = tp + ((g == t) & (t > 0) & k).sum(), wrong + ((g != t) & k).sum()
    if tp + wrong:
        out["marks"] = float(2 * tp / max(1, 2 * tp + wrong))
    return out


def certainty(logits: dict, items: list[dict]) -> float:
    """The one number that makes "0.8 sure" mean right eight times in ten, found on the checking set."""
    keep = [i for i, p in enumerate(items) if p["asks"] >= 0]
    z, y = torch.tensor(np.stack([logits["asks"][i] for i in keep])), torch.tensor([items[i]["asks"] for i in keep])
    return float(min((float(nn.functional.cross_entropy(z / t, y)), t) for t in np.arange(0.5, 4.01, 0.05))[1])


def hand_report(asks: np.ndarray, rows: list[dict], show: bool = True) -> dict:
    """asks: the chances of every label for each hand-labelled message."""
    asks = asks.copy()
    asks[[i for i, r in enumerate(rows) if "before" in r], L.ASKS.index("follow")] = 0      # an exchange is given: never "alone"
    asks /= asks.sum(1, keepdims=True)
    said, sure = asks.argmax(1), asks.max(1)
    right = np.array([L.ASKS[s] == r["asks"] for s, r in zip(said, rows)])
    out = {}
    for key in ("file", "lang"):
        for name in sorted({r[key] for r in rows}):
            mine = np.array([r[key] == name for r in rows])
            out[name] = {"messages": int(mine.sum()), "right": round(float(right[mine].mean()), 3)}
            if key == "file":
                for t in (.7, .8, .9):
                    c = mine & (sure >= t)
                    out[name][f"sure_{t}"] = [round(float(c.sum() / mine.sum()), 3), round(float(right[c].mean()), 3) if c.any() else None]
    if show:
        for name, v in out.items():
            if "sure_0.8" in v:
                print(f"  {name}: {v['right']:.1%} of {v['messages']} right; " + ", ".join(
                    f"from {t}: {v[f'sure_{t}'][0]:.0%} of them, {(v[f'sure_{t}'][1] or 0):.1%} right" for t in (.7, .8, .9)))
        print("  " + "  ".join(f"{k} {v['right']:.0%} of {v['messages']}" for k, v in out.items() if "sure_0.8" not in v))
        for r, s, c, ok in zip(rows, said, sure, right):
            if not ok:
                print(f"    {r['file']} {r['lang']} {r['asks']} -> {L.ASKS[s]} {c:.2f}: {r['text']}")
    return out


def marks_report(model, tok, device, others: list[tuple[dict, np.ndarray]], show: bool = True) -> dict:
    """Towns, named places and danger on tests/marks.tsv. others: the other hand-labelled messages with their flags, which
    tell how often danger is seen where there is none."""
    rows = write.hand_marks()
    items = [encode(tok, r | {"marks": []}) for r in rows]
    got = answers_of(model, items, tok.pad_token_id, device)
    out, faults = {}, []
    for kind in ("town", "place"):
        found = want = false = 0
        for r, item, z in zip(rows, items, got["marks"]):
            e = tok(r["text"], truncation=True, max_length=MAX_TOKENS, return_offsets_mapping=True)
            mine = [i for i, m in enumerate(item["message"]) if m]
            spans = _spans(r["text"], z[mine], [e["offset_mapping"][i] for i in mine], L.BIO).get(kind, [])
            hit = [w for w in r[kind] if any(w in s or s in w for s in spans)]
            extra = [s for s in spans if not any(w in s or s in w for w in r[kind])]
            want, found, false = want + len(r[kind]), found + len(hit), false + len(extra)
            if len(hit) < len(r[kind]) or extra:
                faults.append(f"{kind} {r['lang']}: {r['text']}: {spans}")
        out[kind] = {"named": want, "found": found, "false": false}
    p = 1 / (1 + np.exp(-np.stack(got["flags"])[:, L.FLAGS.index("danger")]))
    real = np.array([r["danger"] for r in rows]) == 1
    calm = [(float(1 / (1 + np.exp(-z[L.FLAGS.index("danger")]))), r) for r, z in others]
    for t in (.5, .8, .95):
        out[f"danger_{t}"] = {"of": int(real.sum()), "seen": int((p[real] >= t).sum()), "false": int((p[~real] >= t).sum()),
                              "calm": int((~real).sum()), "elsewhere": sum(c >= t for c, _ in calm)}
    if show:
        for k, v in out.items():
            print(f"  {k}: {v}")
        for f in faults:
            print("    " + f)
        for r, x in zip(rows, p):
            if (x >= .8) != bool(r["danger"]):
                print(f"    danger {x:.2f} {r['lang']}: {r['text']}")
        for x, r in sorted(calm, key=lambda c: -c[0]):
            if x >= .8:
                print(f"    danger {x:.2f} elsewhere, {r['asks']} {r['lang']}: {r['text']}")
    return out


def danger_report(model, tok, device, show: bool = True) -> dict:
    """Danger in plain words on subjects taught nowhere (tests/danger.tsv)."""
    rows = write.hand_danger()
    got = answers_of(model, [encode(tok, r) for r in rows], tok.pad_token_id, device)
    p = 1 / (1 + np.exp(-np.stack(got["flags"])[:, L.FLAGS.index("danger")]))
    real = np.array([r["danger"] for r in rows]) == 1
    out = {f"from_{t}": {"seen": int((p[real] >= t).sum()), "of": int(real.sum()), "false": int((p[~real] >= t).sum()),
                         "calm": int((~real).sum())} for t in (.5, .8, .95)}
    out["told apart"] = round(float(np.mean([a > b for a in p[real] for b in p[~real]])), 3)
    if show:
        print(f"  danger in plain words: {out}")
        for r, x in zip(rows, p):
            if (x >= .5) != bool(r["danger"]):
                print(f"    danger {x:.2f} {r['lang']}: {r['text']}")
    return out


def main(base: str, epochs: int, name: str, rows: int, size: int, rate: float, words: bool = False, seed: int = 13,
         after: list[str] | None = None) -> None:
    random.seed(seed)
    torch.manual_seed(seed)
    device = torch.device("cuda" if torch.cuda.is_available() else "cpu")
    torch.set_float32_matmul_precision("high")
    tok = AutoTokenizer.from_pretrained(OUT / "models" / base)
    pad = tok.pad_token_id
    train_rows, val_rows = (read(OUT / "data" / "reader" / f"{n}.jsonl") for n in ("train", "val"))
    if rows:
        train_rows, val_rows = train_rows[:rows], val_rows[:max(200, rows // 10)]
    if after:
        import data
        aside = data.set_aside(train_rows, val_rows)[:rows or None]
        for r, chances in zip(train_rows + aside, think(after, train_rows + aside, device)):
            r["teachers"] = chances
        print(f"  {len(aside)} messages without a label are taught along", flush=True)
        train_rows = train_rows + aside
    hand_rows = write.hand_labelled()
    val, hand = [encode(tok, r) for r in val_rows], [encode(tok, r) for r in hand_rows]
    exchanges = collections.defaultdict(list)                     # unrelated talk to put before messages that stand alone
    for r in train_rows:
        if "before" in r:
            exchanges[r["lang"]].append(r["before"])
    model = Reader(AutoModel.from_pretrained(OUT / "models" / base, attn_implementation="sdpa")).to(device)
    print(f"{name}: {sum(p.numel() for p in model.parameters()) / 1e6:.0f}M numbers, {len(train_rows)} to teach, {len(val)} to "
          f"check with, on {torch.cuda.get_device_name(0) if device.type == 'cuda' else 'the processor'}", flush=True)
    weights = {}
    for head, values in L.SINGLE.items():
        count = np.bincount([values.index(r[head]) for r in train_rows if r.get(head) in values], minlength=len(values)).astype(float)
        weights[head] = torch.tensor(np.clip(np.sqrt(count.mean() / np.maximum(count, 1)), 0.5, 3.0), dtype=torch.float32, device=device)
    weights["flags"] = torch.tensor([MISSED.get(f, 1.0) for f in L.FLAGS], device=device)
    if not words:                                                 # two thirds of all numbers, for words we mostly never show it
        model.encoder.get_input_embeddings().requires_grad_(False)
    body = [p for p in model.encoder.parameters() if p.requires_grad]
    heads = [p for n, p in model.named_parameters() if not n.startswith("encoder.")]
    opt = torch.optim.AdamW([{"params": body, "lr": rate}, {"params": heads, "lr": 20 * rate}], weight_decay=0.01,
                            fused=device.type == "cuda")
    rates = [g["lr"] for g in opt.param_groups]
    rng, best = random.Random(seed), (-1.0, None)
    alone = [encode(tok, r) for r in train_rows]
    for epoch in range(epochs):
        started, items = time.monotonic(), []
        for r, item in zip(train_rows, alone):                    # other unrelated exchanges in every round
            others = exchanges.get(r.get("lang"), []) if "before" not in r and r.get("asks") != "follow" and r.get("leans") == 0 else []
            items.append(encode(tok, r, rng.choice(others)) if others and rng.random() < OTHER_TOPIC else item)
        model.train()
        total, n, seen = torch.zeros((), device=device), 0, 0
        for b in batches(items, size, pad, rng):
            power.wait()
            b = onto(b, device)
            with torch.autocast(device.type, torch.bfloat16, enabled=device.type == "cuda"):
                out = model(b["input_ids"], b["attention_mask"], b["message"])
            loss = loss_of(out, b, weights)
            loss.backward()
            nn.utils.clip_grad_norm_(body + heads, 1.0)
            seen += len(b["asks"])
            done = (epoch + seen / len(items)) / epochs           # quick at first, then slower and slower
            for g, r in zip(opt.param_groups, rates):
                g["lr"] = r * min(done / WARM, (1 - done) / (1 - WARM) + 0.01)
            opt.step()
            opt.zero_grad(set_to_none=True)
            total, n = total + loss.detach(), n + 1
        total = total.item()
        v = score(answers_of(model, val, pad, device), val)
        worth = v.get("asks", 0) + 0.2 * (v.get("needs", 0) + v.get("kind", 0) + v.get("danger", 0)) + 0.1 * v.get("length", 0)
        print(f"  round {epoch + 1}: loss {total / n:.3f}, {time.monotonic() - started:.0f} s; on the checking set "
              + " ".join(f"{k} {x:.1%}" for k, x in v.items()), flush=True)
        if worth > best[0]:
            best = (worth, {k: x.detach().cpu().clone() for k, x in model.state_dict().items()})
    model.load_state_dict(best[1])
    val_out = answers_of(model, val, pad, device)
    t = certainty(val_out, val)
    print(f"  certainty is divided by {t:.2f}; the hand-labelled messages, never taught:")
    hand_out = answers_of(model, hand, pad, device)
    scores = {"base": base, "after": after or [], "taught": len(train_rows), "rounds": epochs, "rate": rate, "words": words, "temperature": t, "check": score(val_out, val),
              "hand": hand_report(softmax(np.stack(hand_out["asks"]) / t), hand_rows),
              "leans": score(hand_out, [h | {"flags": [0, 0, float(r.get("leans", r["asks"] == "follow"))], "flags_known": [0, 0, 1.0]}
                                        for h, r in zip(hand, hand_rows)]).get("leans")}
    print(f"  cannot be understood alone: found with F1 {scores['leans']:.1%}")
    scores["marks"] = marks_report(model, tok, device, list(zip(hand_rows, hand_out["flags"])))
    scores["danger"] = danger_report(model, tok, device)
    out = OUT / "reader" / name
    out.mkdir(parents=True, exist_ok=True)
    torch.save(model.state_dict(), out / "model.pt")
    tok.save_pretrained(out)
    model.encoder.config.save_pretrained(out)
    (out / "scores.json").write_text(json.dumps(scores, indent=1), encoding="utf-8")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    a = argparse.ArgumentParser()
    a.add_argument("base")
    a.add_argument("--epochs", type=int, default=5)
    a.add_argument("--as", dest="name", default="")
    a.add_argument("--rows", type=int, default=0, help="only so many sentences, to try it")
    a.add_argument("--batch", type=int, default=64)
    a.add_argument("--rate", type=float, default=5e-5)
    a.add_argument("--words", action="store_true", help="teach the word table too: slower, twice the memory")
    a.add_argument("--seed", type=int, default=13)
    a.add_argument("--after", default="", help="names of Readers taught before, with commas")
    a = a.parse_args()
    main(a.base, a.epochs, a.name or a.base, a.rows, a.batch, a.rate, a.words, a.seed, [n for n in a.after.split(",") if n])
