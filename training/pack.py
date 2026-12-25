"""From a taught model to the folder the server takes: training/out/pack/<job>/{model.onnx, tokenizer.json, labels.json,
card.json}.

    training/out/env/Scripts/python training/pack.py reader mmbert-small
    training/out/env/Scripts/python training/pack.py checker checker
    training/out/env/Scripts/python training/pack.py news news
    training/out/env/Scripts/python training/pack.py bundle       (own-models.tar of what is packed, for the server)

Exports to ONNX, makes it small in several ways and keeps the smallest one that still answers like the original and sees as many
dangers, times it on two threads (the server's share) and writes down what it is, what it learned from and how good it is. own-models.tar goes to
the release `bundle` of the private storage repository; Actions > provision > "models" brings it to the server, which uses
it from the next message on.
"""
from __future__ import annotations

import hashlib
import json
import shutil
import sys
import tarfile
import time
from datetime import date
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path[:0] = [str(HERE), str(HERE.parent / "Backend")]
import alone  # noqa: E402,F401
import labels as L  # noqa: E402
import write  # noqa: E402

import numpy as np  # noqa: E402
import onnx  # noqa: E402
import onnxruntime as ort  # noqa: E402
import torch  # noqa: E402
from onnxruntime.quantization import QuantType, quantize_dynamic  # noqa: E402
from transformers import AutoConfig, AutoModel, AutoModelForTokenClassification, AutoTokenizer  # noqa: E402

OUT = HERE / "out"
DANGER = 0.95                          # from here on the server answers as in an emergency (intel/chat/route.py)
LICENCES = {
    "mmbert-small": "jhu-clsp/mmBERT-small (MIT)", "mmbert-base": "jhu-clsp/mmBERT-base (MIT)",
    "muril": "google/muril-base-cased (Apache-2.0)", "checker-guard": "Tamarillo/groundedness-guard-small (Apache-2.0)"}
LEARNED_FROM = {
    "reader": "our own examples; sentences written by Gemma 4 E4B (Apache-2.0) and read a second time; patterns with the town "
              "table (Wikidata, CC0); MASSIVE (CC BY 4.0); CLINC150 (CC BY 3.0). Nothing from travellers.",
    "checker": "invented situations, answers written by Gemma 4 E4B (Apache-2.0) with false twins, weighed a second time; "
               "started from a model taught with RAGTruth (MIT), PsiloQA (CC BY 4.0) and others. Nothing from travellers.",
    "news": "invented stories written by Gemma 4 E4B (Apache-2.0) and read a second time. No real news, nothing from travellers."}


class ReaderOut(torch.nn.Module):
    """The Reader with its outputs in a fixed order."""

    def __init__(self, reader, names):
        super().__init__()
        self.reader, self.names = reader, names

    def forward(self, input_ids, attention_mask, message):
        out = self.reader(input_ids, attention_mask, message)
        return tuple(out[n] for n in self.names)


class CheckerOut(torch.nn.Module):
    def __init__(self, model):
        super().__init__()
        self.model = model

    def forward(self, input_ids, attention_mask):
        return self.model(input_ids=input_ids, attention_mask=attention_mask).logits


def session(path: Path, threads: int = 2) -> ort.InferenceSession:
    o = ort.SessionOptions()
    o.intra_op_num_threads, o.inter_op_num_threads = threads, 1
    return ort.InferenceSession(str(path), o, providers=["CPUExecutionProvider"])


def in_blocks(table: Path, path: Path, coarse, block: int = 32) -> Path:
    """[table]: the model whose word table is small already. Four bits for the weights [coarse] says yes to (0 the first, 1 the last),
    eight for the rest. In blocks: one large number spoils only its own."""
    from onnxruntime.quantization import matmul_nbits_quantizer as nb, quant_utils
    weights = [n.name for n in onnx.load(table, load_external_data=False).graph.node if n.op_type == "MatMul"]
    now = quant_utils.load_model_with_shape_infer(table)
    for bits, some in ((4, [n for i, n in enumerate(weights) if coarse(i / len(weights))]),
                       (8, [n for i, n in enumerate(weights) if not coarse(i / len(weights))])):
        if some:
            q = nb.MatMulNBitsQuantizer(now, nodes_to_exclude=[n for n in weights if n not in some], algo_config=nb.DefaultWeightOnlyQuantConfig(
                block_size=block, is_symmetric=bits == 8, accuracy_level=4, op_types_to_quantize=("MatMul",), bits=bits))
            q.process()
            now = q.model.model
    onnx.save(now, path)
    return path


def reader_parts(name: str):
    import teach
    folder = OUT / "reader" / name
    tok = AutoTokenizer.from_pretrained(folder)
    model = teach.Reader(AutoModel.from_config(AutoConfig.from_pretrained(folder), attn_implementation="sdpa"))
    model.load_state_dict(torch.load(folder / "model.pt", map_location="cpu", weights_only=True))
    scores = json.loads((folder / "scores.json").read_text(encoding="utf-8"))
    rows, alarms = write.hand_labelled(), write.hand_danger()

    def feed(r: dict) -> dict:
        x = teach.encode(tok, r)
        return {"input_ids": np.array([x["ids"]], np.int64), "attention_mask": np.ones((1, len(x["ids"])), np.int64),
                "message": np.array([x["message"]], np.int64)}
    feeds = [feed(r) for r in rows]
    names = [*L.SINGLE, *L.MANY, "marks"]

    def alarm(run) -> tuple[int, int]:
        """Dangers it sees and calm messages it takes for one: making it small may cost the first without a trace in the rest."""
        z = [run(feed(r))[names.index("flags")][0][L.FLAGS.index("danger")] for r in alarms]
        loud = [1 / (1 + np.exp(-x)) >= DANGER for x in z]
        return sum(a and r["danger"] for a, r in zip(loud, alarms)), sum(a and not r["danger"] for a, r in zip(loud, alarms))

    def judge(run) -> tuple[float, np.ndarray]:
        z = np.stack([run(f)[0][0] for f in feeds])
        z[[i for i, r in enumerate(rows) if "before" in r], L.ASKS.index("follow")] = -99
        return float(np.mean([L.ASKS[i] == r["asks"] for i, r in zip(z.argmax(1), rows)])), z
    meta = {"asks": L.ASKS, "length": L.LENGTH, "kind": L.KINDS, **L.MANY, "marks": L.BIO, "outputs": names,
            "temperature": scores["temperature"]}
    return ReaderOut(model.eval(), names).eval(), tok, folder, feeds, judge, alarm, meta, scores


def checker_parts(name: str):
    import teach_checker as t
    folder = OUT / "checker" / name
    tok = AutoTokenizer.from_pretrained(folder)
    model = AutoModelForTokenClassification.from_pretrained(folder, attn_implementation="sdpa")
    scores = json.loads((folder / "scores.json").read_text(encoding="utf-8"))
    items, _ = t.hand_items(tok)
    feeds = [{"input_ids": np.array([x["ids"]], np.int64), "attention_mask": np.ones((1, len(x["ids"])), np.int64)} for x in items]

    def judge(run) -> tuple[float, np.ndarray]:
        ps = []
        for x, f in zip(items, feeds):
            z = run(f)[0][0]
            p = 1 / (1 + np.exp(z[:, 0] - z[:, 1]))
            where = np.array(x["where"])
            ps.append([float(p[where == j].mean()) if (where == j).any() else 0.0 for j in range(len(x["points"]))])
        found, doubted = t.balance(ps, items, scores["at"])
        return found - doubted, np.array([v for p in ps for v in p])
    return CheckerOut(model.eval()).eval(), tok, folder, feeds, judge, lambda run: (0, 0), {"from": scores["at"]}, scores


class NewsOut(torch.nn.Module):
    def __init__(self, model, names):
        super().__init__()
        self.model, self.names = model, names

    def forward(self, input_ids, attention_mask):
        out = self.model(input_ids, attention_mask)
        return tuple(out[n] for n in self.names)


def news_parts(name: str):
    """Judged by what the app would do with each story of the server's test."""
    import news as t
    folder = OUT / "news" / name
    model, tok = t.load(name)
    scores = json.loads((folder / "scores.json").read_text(encoding="utf-8"))
    rows, now = json.loads(t.STORIES.read_text(encoding="utf-8")), t.datetime.now(t.timezone.utc)
    evs = t.reading.sample(rows, now)
    feeds = [dict(tok(t.judge.as_text(ev.category, ev.place_text, ev.summary, t.reading._heads(ev)), truncation=True, max_length=t.MOST, return_tensors="np")) for ev in evs]
    feeds = [{k: f[k].astype(np.int64) for k in ("input_ids", "attention_mask")} for f in feeds]
    names = list(t.HEADS)

    def judge(run) -> tuple[float, np.ndarray]:
        right, all_ = [], []
        for ev, r, f in zip(evs, rows, feeds):
            z = [x[0] for x in run(f)]
            p = {h: np.exp(x - x.max()) / np.exp(x - x.max()).sum() for h, x in zip(names, z)}
            right.append(t.worth.decide(ev, t.judge.weigh(ev, p, now).reading, now, r.get("others", 0)).outcome in r["right"])
            all_ += [v for x in p.values() for v in x]
        return float(np.mean(right)), np.array(all_)
    return NewsOut(model.eval(), names).eval(), tok, folder, feeds, judge, lambda run: (0, 0), {**t.HEADS, "outputs": names, "sure": scores["sure"], "pad": tok.pad_token_id}, scores


def main(job: str, name: str) -> None:
    model, tok, folder, feeds, judge, alarm, meta, scores = {"reader": reader_parts, "checker": checker_parts, "news": news_parts}[job](name)
    work = OUT / "export" / f"{job}-{name}"
    shutil.rmtree(work, ignore_errors=True)
    work.mkdir(parents=True)
    names = list(feeds[0])
    batch, length = torch.export.Dim("batch", min=1, max=64), torch.export.Dim("length", min=2, max=2048)
    two = tuple(torch.from_numpy(np.repeat(feeds[0][n], 2, 0)) for n in names)
    outputs = meta.get("outputs") or ["logits"]
    with torch.no_grad():
        torch.onnx.export(model, two, work / "full.onnx", input_names=names, output_names=outputs, dynamo=True,
                          dynamic_shapes=tuple({0: batch, 1: length} for _ in names), external_data=False, opset_version=18)

    def original(f):
        with torch.no_grad():
            out = model(*(torch.from_numpy(f[n]) for n in names))
        return [x.numpy() for x in (out if isinstance(out, tuple) else (out,))]
    base, z0 = judge(original)
    seen0, wrong0 = alarm(original)
    print(f"original: {base:.3f}, danger seen {seen0}, wrongly {wrong0}")
    ways = {
        "full": None,
        "small-table": dict(op_types_to_quantize=["Gather"], weight_type=QuantType.QInt8),
        # 7 bits: right also on processors without the 8-bit instruction (VNNI), which the server may be.
        "blocks-8": lambda at: False, "blocks-8-and-4": lambda at: at >= .34,
        "small-all": dict(op_types_to_quantize=["Gather", "MatMul", "Gemm"], weight_type=QuantType.QInt8, reduce_range=True,
                          per_channel=True)}
    best = None
    for way, options in ways.items():
        path = work / f"{way}.onnx"
        if callable(options):
            in_blocks(work / "small-table.onnx", path, options)
        elif options:
            quantize_dynamic(str(work / "full.onnx"), str(path), **options)
        s = session(path)
        got, z = judge(lambda f: s.run(None, f))
        seen, wrong = alarm(lambda f: s.run(None, f))
        s.run(None, feeds[0])
        took = []
        for f in feeds[:60]:
            t = time.perf_counter()
            s.run(None, f)
            took.append((time.perf_counter() - t) * 1000)
        mb = path.stat().st_size / 1e6
        print(f"  {way:<12} {mb:6.0f} MB  {got:.3f}  {np.median(took):5.1f} ms (longest {max(took):.0f}) on two threads; "
              f"differs by {np.abs(z - z0).mean():.3f}; danger seen {seen}, wrongly {wrong}")
        if options and got >= base - 0.006 and seen >= seen0 and wrong <= wrong0 and (best is None or mb < best[1]):
            best = (path, mb, got, float(np.median(took)))
    if best is None:
        raise SystemExit("every small version answers worse than the original: nothing packed")
    pack = OUT / "pack" / job
    shutil.rmtree(pack, ignore_errors=True)
    pack.mkdir(parents=True)
    shutil.copyfile(best[0], pack / "model.onnx")
    shutil.copyfile(folder / "tokenizer.json", pack / "tokenizer.json")
    (pack / "labels.json").write_text(json.dumps(meta, indent=1), encoding="utf-8")
    files = {f: hashlib.sha256((pack / f).read_bytes()).hexdigest() for f in ("model.onnx", "tokenizer.json", "labels.json")}
    base_name = scores.get("base", "")
    (pack / "card.json").write_text(json.dumps({
        "job": job, "version": files["model.onnx"][:12], "made": date.today().isoformat(), "base": LICENCES.get(base_name, base_name),
        "learned_from": LEARNED_FROM[job], "sentences": scores.get("taught"), "files": files, "mb": round(best[1]),
        "ms_two_threads": round(best[3], 1), "scores": {k: scores[k] for k in ("hand", "hand_found", "hand_doubted", "at", "leans",
                                                                               "first_look", "reader", "follow", "danger") if k in scores}},
        indent=1), encoding="utf-8")
    print(f"packed {best[0].stem}: training/out/pack/{job}, version {files['model.onnx'][:12]}")


def better(job: str, scores: dict) -> bool:
    """Better on the hand-labelled messages than what the server does without it: our small deciding part (94.4 % and, on the
    harder ones, 86.3 %) or the ready-made Checker (31 of 48 false claims found, 15 of 63 right ones doubted)."""
    if job == "reader":
        first, hard = (scores["hand"][k]["right"] for k in ("first_look", "reader"))
        return first + hard > .944 + .863
    if job == "news":                                              # what it is sure of must be right as often as the Google model is
        return scores["hand"]["sure"] >= 75 and scores["hand"]["sure_right"] >= .97 * scores["hand"]["sure"]
    return scores["hand_found"] > 31 / 48 and scores["hand_doubted"] < 15 / 63


def bundle() -> None:
    out = OUT / "pack" / "own-models.tar"
    out.unlink(missing_ok=True)
    packs = {}
    for job in ("reader", "checker", "news"):
        card = OUT / "pack" / job / "card.json"
        if card.is_file():
            packs[job] = json.loads(card.read_text(encoding="utf-8"))
            if not better(job, packs[job]["scores"]):
                raise SystemExit(f"{job} {packs[job]['version']} answers no better than what the server has: no archive made")
    phone = OUT / "pack" / "reader-phone" / "card.json"             # measured against the full one when it was made (phone.py)
    if phone.is_file():
        packs["reader-phone"] = json.loads(phone.read_text(encoding="utf-8"))
    if not packs:
        raise SystemExit("nothing is packed yet")
    with tarfile.open(out, "w") as t:
        for job, card in packs.items():
            t.add(OUT / "pack" / job, arcname=job)
            print(f"{job} {card['version']}: {card['mb']} MB")
    print(f"{out.relative_to(HERE.parent)}: {out.stat().st_size / 1e6:.0f} MB")


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    bundle() if sys.argv[1] == "bundle" else main(sys.argv[1], sys.argv[2])
