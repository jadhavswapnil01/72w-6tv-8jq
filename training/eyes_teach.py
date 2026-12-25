"""Which words tell the kinds of travel photos apart best for the small picture model that fits on every phone (plan 10.5).

    python training/eyes_teach.py get      free photos to learn from, none of the 310 marked ones, into out/eyes/learn
    python training/eyes_teach.py teach    one phrase a kind, many phrases a kind (eyes/phrases.json) and a taught layer, all tried on the marked photos
    python training/eyes_teach.py write    the phrases and a start for each kind into the app: words and a few numbers, no weights

They come from Open Images (photos CC BY, labels checked by people; eyes/learn.json says which label is which kind). A photo is only learned
from when the large picture model agrees with its label, and never when it looks like one of the marked ones."""
import csv
import hashlib
import json
import random
import sys
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import eyes_compare as e

LEARN = e.OUT / "learn"
OPEN = e.OUT / "open"
EACH = 46


def _table(name: str) -> Path:
    file = OPEN / name.rsplit("/", 1)[-1]
    if not file.exists():
        OPEN.mkdir(parents=True, exist_ok=True)
        with urllib.request.urlopen(urllib.request.Request("https://storage.googleapis.com/openimages/" + name, headers=e.UA), timeout=300) as r:
            file.write_bytes(r.read())
    return file


def get() -> None:
    """From Open Images, whose labels people have checked; the small copies its table names."""
    import httpx
    wanted = json.loads((e.HERE / "eyes" / "learn.json").read_text(encoding="utf-8"))
    with _table("v7/oidv7-class-descriptions.csv").open(encoding="utf-8") as f:
        code = {name: mid for mid, name in csv.reader(f)}
    of = {code[label]: (kind, label) for kind, labels in wanted.items() for label in labels}
    pool: dict[str, dict[str, list[str]]] = {k: {x: [] for x in v} for k, v in wanted.items()}
    with _table("v7/oidv7-val-annotations-human-imagelabels.csv").open(encoding="utf-8") as f:
        for r in csv.DictReader(f):
            if r["LabelName"] in of and float(r["Confidence"]) == 1:
                kind, label = of[r["LabelName"]]
                pool[kind][label].append(r["ImageID"])
    with _table("2018_04/validation/validation-images-with-rotation.csv").open(encoding="utf-8") as f:
        about = {r["ImageID"]: r for r in csv.DictReader(f)}
    LEARN.mkdir(parents=True, exist_ok=True)
    listed = LEARN / "listed.json"
    have = json.loads(listed.read_text(encoding="utf-8")) if listed.exists() else {}
    line = httpx.Client(headers=e.UA, timeout=30, follow_redirects=True)
    for kind, labels in pool.items():
        rng, n = random.Random(kind), sum(v["kind"] == kind for v in have.values())
        rows = [rng.sample(v, min(len(v), 90)) for v in labels.values()]
        todo = [x for row in zip(*[v + [None] * (90 - len(v)) for v in rows]) for x in row if x and x not in have and about.get(x, {}).get("Thumbnail300KURL", "").endswith("_z.jpg")]

        def load(x: str) -> bool:
            try:
                got = line.get(about[x]["Thumbnail300KURL"][:-5] + "n.jpg")
                got.raise_for_status()
            except httpx.HTTPError:
                return False
            if len(got.content) < 4000:          # "no longer available"
                return False
            (LEARN / e.name_of(x)).write_bytes(got.content)
            return True

        with ThreadPoolExecutor(5) as five:
            while todo and n < EACH:
                now, todo = todo[:EACH - n], todo[EACH - n:]
                for x, ok in zip(now, five.map(load, now)):
                    if ok:
                        have[x] = {"kind": kind, "by": about[x]["AuthorProfileURL"]}
                        n += 1
        listed.write_text(json.dumps(have, ensure_ascii=False, indent=0), encoding="utf-8")
        print(kind, n, {k: len(v) for k, v in labels.items()}, flush=True)


# ---- the small model as the phone runs it: the whole photo drawn into a square, the packed file, the processor ------------------

SMALL = ("onnx-community/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M-ONNX", "9463a9c508a344c837ffefe9d724f3827bf2dc79", "onnx/model_int8.onnx")


def _session():
    import onnxruntime as ort
    from huggingface_hub import hf_hub_download
    o = ort.SessionOptions()
    o.intra_op_num_threads = 4
    return ort.InferenceSession(hf_hub_download(SMALL[0], SMALL[2], revision=SMALL[1]), o, providers=["CPUExecutionProvider"])


def see(paths: list[Path], kept: Path):
    import numpy as np
    import torch
    from PIL import Image
    if kept.exists() and (z := np.load(kept)).shape[0] == len(paths):
        return z
    mean, spread = (np.array(v, np.float32)[None, :, None, None] for v in ([0.48145466, 0.4578275, 0.40821073], [0.26862954, 0.26130258, 0.27577711]))
    s, out = _session(), []
    for p in paths:
        im = Image.open(p).convert("RGB")
        x = torch.from_numpy(np.asarray(im).copy()).permute(2, 0, 1)[None].float()
        x = (torch.nn.functional.interpolate(x, (224, 224), mode="bilinear", align_corners=False).numpy() / 255 - mean) / spread
        out.append(s.run(["image_embeds"], {"pixel_values": x.astype(np.float32), "input_ids": np.array([[49406, 49407]]), "attention_mask": np.ones((1, 2), np.int64)})[0][0])
    v = np.stack(out)
    v /= np.linalg.norm(v, axis=1, keepdims=True)
    np.save(kept, v)
    return v


def words(phrases: list[str]):
    """(the numbers of the words, their vectors)"""
    import numpy as np
    from transformers import AutoTokenizer
    tok, s = AutoTokenizer.from_pretrained("wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M"), _session()
    ids = [tok(p)["input_ids"] for p in phrases]
    blank = np.zeros((1, 3, 224, 224), np.float32)
    v = np.stack([s.run(["text_embeds"], {"pixel_values": blank, "input_ids": np.array([i]), "attention_mask": np.ones((1, len(i)), np.int64)})[0][0] for i in ids])
    return ids, v / np.linalg.norm(v, axis=1, keepdims=True)


def agreed(kinds: list[str]) -> tuple[list[str], list[int]]:
    """The photos to learn from: where the large model has the category's kind among its first three, and nothing that is as good as a test photo."""
    import numpy as np
    have = json.loads((LEARN / "listed.json").read_text(encoding="utf-8"))
    order = [t for t, v in have.items() if v["kind"] in kinds]
    _, _, teacher = e.CLIPS["siglip2-b32-256"]
    kept = LEARN / "teacher.npz"
    if kept.exists() and len((z := np.load(kept))["sim"]) == len(order):
        sim = z["sim"]
    else:
        import torch
        from PIL import Image
        from transformers import AutoModel, AutoProcessor
        repo = "google/siglip2-base-patch32-256"
        rev = e._full(teacher, repo)
        model, proc = AutoModel.from_pretrained(repo, revision=rev).cuda().eval(), AutoProcessor.from_pretrained(repo, revision=rev)
        unit = lambda x: torch.nn.functional.normalize((x if torch.is_tensor(x) else x.pooler_output).float(), dim=-1).cpu().numpy()
        with torch.inference_mode():
            w = unit(model.get_text_features(**proc(text=[p for v in e.SAID.values() for p in v], return_tensors="pt", truncation=True, padding="max_length", max_length=64).to("cuda")))
            seen = [unit(model.get_image_features(**proc(images=[Image.open(LEARN / e.name_of(t)).convert("RGB") for t in order[i:i + 16]], return_tensors="pt").to("cuda")))
                    for i in range(0, len(order), 16)]
        sim = e.kinds_of(np.concatenate(seen), w)
        np.savez(kept, sim=sim)
    first = sim.argsort(1)[:, ::-1][:, :3]
    out, y = [], []
    for i, t in enumerate(order):
        k = kinds.index(have[t]["kind"])
        if k in first[i]:
            out.append(t)
            y.append(k)
    print(f"{len(out)} of {len(order)} photos to learn from")
    return out, y


def _fit(z, y, steps: int = 60):
    """How steep, and a small start for each kind: (steepness, starts, how surprised it still is)."""
    import torch
    z, y = torch.as_tensor(z, dtype=torch.float32), torch.as_tensor(y)
    a, b = torch.tensor(3.6, requires_grad=True), torch.zeros(z.shape[1], requires_grad=True)
    opt = torch.optim.LBFGS([a, b], max_iter=steps, line_search_fn="strong_wolfe")

    def loss():
        opt.zero_grad()
        n = torch.nn.functional.cross_entropy(z * a.exp() + b, y) + 0.002 * (b ** 2).mean()
        n.backward()
        return n

    opt.step(loss)
    return float(a.exp()), b.detach().numpy(), float(loss())


def _layer(x, y, n: int, hold: float):
    """One number for each of the 512 and each kind; [hold] keeps them small."""
    import torch
    x, y = torch.as_tensor(x * 10, dtype=torch.float32), torch.as_tensor(y)
    w, b = torch.zeros(x.shape[1], n, requires_grad=True), torch.zeros(n, requires_grad=True)
    opt = torch.optim.LBFGS([w, b], max_iter=400, line_search_fn="strong_wolfe")

    def loss():
        opt.zero_grad()
        v = torch.nn.functional.cross_entropy(x @ w + b, y) + hold * (w ** 2).sum() / 100
        v.backward()
        return v

    opt.step(loss)
    w, b = w.detach().numpy() * 10, b.detach().numpy()
    return lambda z: z @ w + b


def _said(name: str, p, order, marks, kinds) -> None:
    import numpy as np
    rows = [i for i, t in enumerate(order) if marks.get(t)]
    first = p.argmax(1)
    right = np.mean([kinds[first[i]] in marks[order[i]] for i in rows])
    three = np.mean([any(kinds[k] in marks[order[i]] for k in p[i].argsort()[::-1][:3]) for i in rows])
    role = np.mean([e.ROLE[kinds[first[i]]] in {e.ROLE[m] for m in marks[order[i]]} for i in rows])
    paper = {i for i in rows if e.ROLE[marks[order[i]][0]] == "never"}
    said = {i for i in rows if e.ROLE[kinds[first[i]]] == "never"}
    print(f"{name:34} kind {right:.1%}  top 3 {three:.1%}  role {role:.1%}  papers {len(paper & said)}/{len(paper)}, wrongly {len(said - paper)}", flush=True)


def teach() -> None:
    import numpy as np
    pool = json.loads((e.HERE / "eyes" / "phrases.json").read_text(encoding="utf-8"))
    kinds, (order, marks) = list(pool), e.marked()
    titles, y = agreed(kinds)
    y = np.array(y)
    test, x = see([e.PICS / e.name_of(t) for t in order], e.OUT / "phone.npy"), see([LEARN / e.name_of(t) for t in titles], LEARN / "phone.npy")
    far = (x @ test.T).max(1) < 0.97
    print(f"{(~far).sum()} look like a test photo and stay out;", {k: int(((y == i) & far).sum()) for i, k in enumerate(kinds)})
    x, y = x[far], y[far]
    soft = lambda z: np.exp(z - z.max(1, keepdims=True)) / np.exp(z - z.max(1, keepdims=True)).sum(1, keepdims=True)

    _, v0 = words([p for v in e.SAID.values() for p in v])
    a, b, n = _fit(e.kinds_of(x, v0), y)
    _said("first phrases", soft(e.kinds_of(test, v0)), order, marks, kinds)
    _said("first phrases, starts", soft(e.kinds_of(test, v0) * a + b), order, marks, kinds)

    # Looking for the best phrases among them fits the teaching photos better and other photos worse (89 against 92 % right).
    ids, w = words([p for ps in pool.values() for p in ps])
    ends = np.cumsum([0] + [len(ps) for ps in pool.values()])
    best = lambda z: np.stack([(z @ w[i:j].T).max(1) for i, j in zip(ends, ends[1:])], 1)
    a, b, _ = _fit(best(x), y)
    _said("all phrases, starts", soft(best(test) * a + b), order, marks, kinds)
    (LEARN / "chosen.json").write_text(json.dumps({"steep": a, "starts": dict(zip(kinds, map(float, b))),
                                                   "said": {k: dict(zip(ps, ids[ends[i]:ends[i + 1]])) for i, (k, ps) in enumerate(pool.items())}}, ensure_ascii=False, indent=1), encoding="utf-8")
    for hold in (0.3, 0.1, 0.03):
        _said(f"taught layer, held by {hold}", soft(_layer(x, y, len(kinds), hold)(test)), order, marks, kinds)


def write() -> None:
    """The chosen phrases for the app, as the model writes them."""
    got = json.loads((LEARN / "chosen.json").read_text(encoding="utf-8"))
    mark = hashlib.sha1(json.dumps(got["said"], sort_keys=True).encode()).hexdigest()[:8]
    lines = ["// lib/features/flex/small_words.dart", "//", "// Written by training/eyes_teach.py write. Plain words for every kind of photo, as the small model spells them; how well they tell",
             "// the kinds apart was measured on free photos (docs, design 23.6). The phone turns them into numbers itself.", "import 'photo_facts.dart';", "", f"const smallMark = '{mark}';", "",
             "/// How much a little closer means, and a small start for each kind.", f"const smallSteep = {got['steep']:.1f};", "const smallStarts = <Kind, double>{"]
    lines += [f"  Kind.{k}: {v:.2f}," for k, v in got["starts"].items()] + ["};", "", "const smallWords = <Kind, List<List<int>>>{"]
    for k, said in got["said"].items():
        lines += [f"  Kind.{k}: ["] + [f"    {ids}, // {p}" for p, ids in said.items()] + ["  ],"]
    (e.HERE.parent / "Frontend" / "tourist_safety" / "lib" / "features" / "flex" / "small_words.dart").write_text("\n".join(lines + ["};", ""]), encoding="utf-8", newline="\n")


if __name__ == "__main__":
    {"get": get, "teach": teach, "write": write}[sys.argv[1]](*sys.argv[2:])
