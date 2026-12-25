"""The Reader for the phone: the same model with only the word pieces our languages need, and its numbers made small.

    training/out/env/Scripts/python training/phone.py small4

Writes training/out/pack/reader-phone/{model.onnx, card.json}. The one file also carries its labels and its words, which the
phone needs to cut a message into pieces (lib/features/ai/reader/pieces.dart does the same): the pieces, and which two become
which one, in the order in which that happens.
Nothing is taught here. It is measured against the full Reader on the hand-labelled messages, which it has never seen.
"""
from __future__ import annotations

import hashlib
import heapq
import json
import shutil
import sys
import time
from datetime import date
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "Backend")]
import alone  # noqa: E402,F401
import labels as L  # noqa: E402
import pack  # noqa: E402
import write  # noqa: E402

import numpy as np  # noqa: E402
import onnx  # noqa: E402
import torch  # noqa: E402
from onnxruntime.quantization import QuantType, quantize_dynamic  # noqa: E402

OUT = HERE / "out"
SCRIPTS = [(0x900, 0xDFF), (0x600, 0x6FF), (0x750, 0x77F)]        # the Indian ones, and that of Urdu
SPACE = "▁"
LIKE = 0.98                            # so often it has to answer like the full one
DANGER = 0.85                          # from here on the phone speaks of danger (lib/features/ai/reader/phone_reader.dart)
COMMON = 40_000                        # the pieces stand in the order of how often the world writes them


class Pieces:
    """Cuts words as the Reader's own tokenizer does. What the phone does, line by line."""

    def __init__(self, vocab: dict[str, int], merges: list[tuple[str, str]]):
        self.vocab, self.rank = vocab, {m: i for i, m in enumerate(merges)}

    def word(self, word: str, seen: set | None = None) -> list[str]:
        parts = list(word)
        if seen is not None:
            seen.update(parts)
        after = list(range(1, len(parts))) + [-1]
        before = [-1] + list(range(len(parts) - 1))
        heap = [(self.rank[p], i) for i in range(len(parts) - 1) if (p := (parts[i], parts[i + 1])) in self.rank]
        heapq.heapify(heap)
        while heap:
            r, i = heapq.heappop(heap)
            j = after[i] if parts[i] else -1
            if j < 0 or self.rank.get((parts[i], parts[j])) != r:
                continue                                            # one of the two has become part of another
            parts[i] += parts[j]
            parts[j] = ""
            if seen is not None:
                seen.add(parts[i])
            after[i] = after[j]
            if after[j] >= 0:
                before[after[j]] = i
            for a, b in ((before[i], i), (i, after[i])):
                if a >= 0 and b >= 0 and (p := (parts[a], parts[b])) in self.rank:
                    heapq.heappush(heap, (self.rank[p], a))
        return [p for p in parts if p]

    def ids(self, text: str) -> list[int]:
        out = []
        for word in split(text):
            for p in self.word(word):
                if p in self.vocab:
                    out.append(self.vocab[p])
                else:
                    out += [self.vocab[f"<0x{b:02X}>"] for b in p.encode()]
        return out


def split(text: str) -> list[str]:
    text = text.replace(" ", SPACE)
    text = text if text.startswith(SPACE) else SPACE + text
    cuts = [i for i, c in enumerate(text) if c == SPACE] + [len(text)]
    return [text[a:b] for a, b in zip(cuts, cuts[1:])]


def ours(piece: str) -> bool:
    """In a script that is written in India, or plain signs."""
    return all(ord(c) < 128 or c in "▁₹–—’‘“”।…°" or any(a <= ord(c) <= b for a, b in SCRIPTS) for c in piece)


def said() -> list[str]:
    """What people write, as far as we have it: the sentences the Reader was taught with. Never the hand-labelled ones."""
    import data
    out = sorted(write.towns())
    for r in [*data.from_examples(), *data.from_written(), *data.from_public()]:
        out += [r["text"], *(x for x in r.get("before") or [] if isinstance(x, str))]
    return out


def choose(full: Pieces) -> list[str]:
    """The pieces that stay, in their old order: signs, letters, what our sentences use, and every step that leads there."""
    keep = {p for p in full.vocab if p in ("<pad>", "<eos>", "<bos>", "<unk>") or p.startswith("<0x") and len(p) == 6}
    keep |= {p for p, i in full.vocab.items() if ours(p) and (i < COMMON or len(p.strip(SPACE)) <= 2)}
    words = {w for text in said() for w in split(text)}
    words |= {w[0] + w[1].upper() + w[2:] for w in words if len(w) > 1 and w[1].islower()}
    print(f"  {len(words)} different words read")
    for w in words:
        if ours(w):
            full.word(w, keep)
    for p in [p for p in keep if p in full.vocab and not p.startswith("<")]:
        full.word(p, keep)
    return sorted((p for p in keep if p in full.vocab), key=full.vocab.get)


def main(name: str) -> None:
    model, tok, folder, _, _, _, meta, scores = pack.reader_parts(name)
    spec = json.loads((folder / "tokenizer.json").read_text(encoding="utf-8"))["model"]
    merges = [tuple(m) if isinstance(m, list) else tuple(m.split(" ", 1)) for m in spec["merges"]]
    full = Pieces(spec["vocab"], merges)
    rows, alarms = write.hand_labelled(), write.hand_danger()
    texts = [r["text"] for r in rows + alarms]
    same = sum(full.ids(t) == tok(t, add_special_tokens=False)["input_ids"] for t in texts)
    print(f"cut like the original: {same} of {len(texts)} messages")
    kept = choose(full)
    there = {p: i for i, p in enumerate(kept)}
    joined = [(a, b) for a, b in merges if a in there and b in there and a + b in there]
    small = Pieces(there, joined)
    old = [spec["vocab"][p] for p in kept]
    print(f"{len(kept)} pieces of {len(spec['vocab'])}, {len(joined)} joins")

    def feed(cut: Pieces, r: dict) -> dict:
        special = cut.vocab
        ids, mine = [special["<bos>"], *cut.ids(r["text"]), special["<eos>"]], None
        mine = [0] + [1] * (len(ids) - 2) + [0]
        if r.get("before"):
            import teach
            more = [*cut.ids(teach.before_text(r["before"]))[: max(0, 160 - len(ids) - 1)], special["<eos>"]]
            ids, mine = ids + more, mine + [0] * len(more)
        return {"input_ids": np.array([ids], np.int64), "attention_mask": np.ones((1, len(ids)), np.int64),
                "message": np.array([mine], np.int64)}
    asks, flag = L.ASKS, L.FLAGS.index("danger")
    names = meta["outputs"]

    def answers(run, cut: Pieces) -> tuple[np.ndarray, np.ndarray]:
        z = np.stack([run(feed(cut, r))[0][0] for r in rows])
        z[[i for i, r in enumerate(rows) if "before" in r], asks.index("follow")] = -99
        d = np.array([1 / (1 + np.exp(-run(feed(cut, r))[names.index("flags")][0][flag])) for r in alarms])
        return z / meta["temperature"], d

    def tell(way: str, z, d, mb=0.0, ms=0.0) -> tuple[float, int, int, list[int]]:
        p = np.exp(z - z.max(1, keepdims=True))
        p /= p.sum(1, keepdims=True)
        right = np.array([asks[i] == r["asks"] for i, r in zip(z.argmax(1), rows)])
        sure = p.max(1) >= .8
        agree = float((z.argmax(1) == z0.argmax(1)).mean())
        seen, wrong = (sum(bool(x >= pack.DANGER and r["danger"] == k) for x, r in zip(d, alarms)) for k in (True, False))
        lower = [sum(bool(x >= DANGER and r["danger"] == k) for x, r in zip(d, alarms)) for k in (True, False)]
        print(f"  {way:<14} {mb:5.0f} MB {ms:5.1f} ms  right {right.mean():.3f}, sure {sure.mean():.2f} and then right {right[sure].mean():.3f}; "
              f"like the full one {agree:.3f}; danger seen {seen}, wrongly {wrong} (from {DANGER}: {lower[0]}, {lower[1]})", flush=True)
        return agree, seen, wrong, lower

    def torch_run(f):
        with torch.no_grad():
            return [x.numpy() for x in model(*(torch.from_numpy(f[n]) for n in ("input_ids", "attention_mask", "message")))]
    z0, d0 = answers(torch_run, full)
    _, seen0, wrong0, _ = tell("full", z0, d0)
    table = model.reader.encoder.get_input_embeddings()
    new = torch.nn.Embedding(len(kept), table.weight.shape[1])
    new.weight.data = table.weight.data[old].clone()
    model.reader.encoder.set_input_embeddings(new)
    tell("fewer pieces", *answers(torch_run, small))

    work = OUT / "export" / "reader-phone"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    length = torch.export.Dim("length", min=2, max=512)
    f0 = feed(small, rows[0])
    inputs = ("input_ids", "attention_mask", "message")
    with torch.no_grad():
        torch.onnx.export(model, tuple(torch.from_numpy(f0[n]) for n in inputs), work / "full.onnx", input_names=list(inputs), output_names=names,
                          dynamo=True, dynamic_shapes=tuple({1: length} for _ in inputs), external_data=False, opset_version=21)
    from onnxruntime.quantization import matmul_nbits_quantizer as nb, quant_utils
    quantize_dynamic(str(work / "full.onnx"), str(work / "table.onnx"), op_types_to_quantize=["Gather"], weight_type=QuantType.QInt8)
    weights = [n.name for n in onnx.load(work / "table.onnx", load_external_data=False).graph.node if n.op_type == "MatMul"]

    def in_blocks(way: str, coarse, block: int = 32) -> tuple[str, Path]:
        """Four bits for the weights [coarse] says yes to, eight for the rest. In blocks: one large number spoils only its own."""
        now = quant_utils.load_model_with_shape_infer(work / "table.onnx")
        for bits, some in ((4, [n for i, n in enumerate(weights) if coarse(i / len(weights))]),
                           (8, [n for i, n in enumerate(weights) if not coarse(i / len(weights))])):
            if some:
                q = nb.MatMulNBitsQuantizer(now, nodes_to_exclude=[n for n in weights if n not in some], algo_config=nb.DefaultWeightOnlyQuantConfig(
                    block_size=block, is_symmetric=bits == 8, accuracy_level=4, op_types_to_quantize=("MatMul",), bits=bits))
                q.process()
                now = q.model.model
        path = work / f"{way.replace(' ', '-')}.onnx"
        onnx.save(now, path)
        return way, path
    ways = dict([in_blocks("8 bits", lambda at: False), in_blocks("last half 4", lambda at: at >= .5), in_blocks("last two thirds 4", lambda at: at >= .34),
                 in_blocks("4 bits", lambda at: True)])      # the first layers bear it worse than the last
    best = None
    for way, path in ways.items():
        s = pack.session(path)
        z, d = answers(lambda f: s.run(None, f), small)
        took = []
        for r in rows[:60]:
            f, t = feed(small, r), time.perf_counter()
            s.run(None, f)
            took.append((time.perf_counter() - t) * 1000)
        mb, ms = path.stat().st_size / 1e6, float(np.median(took))
        agree, _, _, (seen, wrong) = tell(way, z, d, mb, ms)
        if agree >= LIKE and seen >= seen0 and wrong <= wrong0 and (best is None or mb < best[1]):
            best = (path, mb, ms, agree, way)
    if best is None:
        raise SystemExit("none of them answers like the full one: nothing packed")
    out = OUT / "pack" / "reader-phone"
    shutil.rmtree(out, ignore_errors=True)
    out.mkdir(parents=True)
    whole = onnx.load(best[0])
    for key, value in (("words", {"pieces": kept, "joins": [i for a, b in joined for i in (there[a], there[b], there[a + b])]}), ("labels", meta)):
        whole.metadata_props.add(key=key, value=json.dumps(value, separators=(",", ":")))      # plain ASCII: it goes through JNI
    onnx.save(whole, out / "model.onnx")
    files = {"model.onnx": hashlib.sha256((out / "model.onnx").read_bytes()).hexdigest()}
    (out / "card.json").write_text(json.dumps({"job": "reader-phone", "version": files["model.onnx"][:12], "made": date.today().isoformat(),
                                               "base": pack.LICENCES.get(scores.get("base", ""), scores.get("base", "")), "from": name,
                                               "learned_from": pack.LEARNED_FROM["reader"], "files": files, "mb": round((out / "model.onnx").stat().st_size / 1e6), "way": best[4],
                                               "like_the_full_one": round(best[3], 3)}, indent=1), encoding="utf-8")
    print(f"packed {best[4]}: {sum(f.stat().st_size for f in out.iterdir()) / 1e6:.0f} MB in {out.relative_to(HERE.parent)}")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main(sys.argv[1] if len(sys.argv) > 1 else "small4")
