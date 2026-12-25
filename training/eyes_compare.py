"""Which small model really sees what is on a travel photo (plan 10.5).

    python training/eyes_compare.py get        free photos of Wikimedia Commons for every kind in eyes/wanted.json, into out/eyes/pics
    python training/eyes_compare.py sheets     numbered sheets of them, to mark by eye
    python training/eyes_compare.py score ...  the models named, on the marks in eyes/marks.json

The photos stay on the computer; git holds their titles and what was marked. No traveller's photo is among them."""
import hashlib
import json
import random
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
OUT, SET = HERE / "out" / "eyes", HERE / "eyes"
PICS = OUT / "pics"
UA = {"User-Agent": "small-eyes-comparison/1.0 (offline research, a few hundred thumbnails)"}
EACH = 14
API = "https://commons.wikimedia.org/w/api.php?"


def ask(url: str) -> bytes:
    for wait in (3, 20, 60, 0):
        try:
            with urllib.request.urlopen(urllib.request.Request(url, headers=UA), timeout=40) as r:
                return r.read()
        except urllib.error.HTTPError as exc:
            if exc.code not in (429, 503) or not wait:
                raise
            time.sleep(max(wait, int(exc.headers.get("Retry-After") or 0)))
    raise RuntimeError(url)


def name_of(title: str) -> str:
    return hashlib.sha1(title.encode()).hexdigest()[:12] + ".jpg"


def marked() -> tuple[list[str], dict[str, list[str]]]:
    """The photos in the order of the sheets, and what they show: marked by looking at each, the main thing first."""
    order, marks = json.loads((OUT / "order.json").read_text(encoding="utf-8")), json.loads((SET / "marks.json").read_text(encoding="utf-8"))
    return order, {t: m for t in order if (m := marks.get(name_of(t)[:-4]))}


def get() -> None:
    PICS.mkdir(parents=True, exist_ok=True)
    listed = OUT / "listed.json"
    have = json.loads(listed.read_text(encoding="utf-8")) if listed.exists() else {}
    for kind, cats in json.loads((SET / "wanted.json").read_text(encoding="utf-8")).items():
        if sum(v["kind"] == kind for v in have.values()) >= EACH:
            continue
        pool, rng = {}, random.Random(kind)
        for c in cats:
            q = {"action": "query", "format": "json", "generator": "categorymembers", "gcmtitle": "Category:" + c, "gcmtype": "file", "gcmlimit": 80,
                 "prop": "imageinfo", "iiprop": "url|size|mime|extmetadata", "iiurlwidth": 500, "iiextmetadatafilter": "LicenseShortName"}
            got = json.loads(ask(API + urllib.parse.urlencode(q))).get("query", {}).get("pages", {}).values()
            ok = [p for p in got if p.get("imageinfo") and p["imageinfo"][0]["mime"] in ("image/jpeg", "image/png") and p["imageinfo"][0]["width"] >= 500
                  and p["title"] not in have]
            pool[c] = rng.sample(ok, min(len(ok), 8))
            time.sleep(1)
        todo, n = [p for row in zip(*[v + [None] * (8 - len(v)) for v in pool.values()]) for p in row if p], sum(v["kind"] == kind for v in have.values())
        for p in todo:
            if n >= EACH:
                break
            i = p["imageinfo"][0]
            try:
                (PICS / name_of(p["title"])).write_bytes(ask(i["thumburl"]))
            except (urllib.error.URLError, OSError) as exc:
                print("  ", p["title"], type(exc).__name__)
                continue
            have[p["title"]] = {"kind": kind, "licence": i.get("extmetadata", {}).get("LicenseShortName", {}).get("value")}
            n += 1
            time.sleep(0.7)
        listed.write_text(json.dumps(have, ensure_ascii=False, indent=0), encoding="utf-8")
        print(kind, n, {c: len(v) for c, v in pool.items()}, flush=True)


def sheets(columns: int = 10, side: int = 190) -> None:
    from PIL import Image, ImageDraw, ImageFont, ImageOps
    have = json.loads((OUT / "listed.json").read_text(encoding="utf-8"))
    rows = sorted(have, key=lambda t: (have[t]["kind"], t))
    (OUT / "order.json").write_text(json.dumps(rows, ensure_ascii=False), encoding="utf-8")
    font = ImageFont.load_default(20)
    for s in range(0, len(rows), 60):
        part = rows[s:s + 60]
        sheet = Image.new("RGB", (columns * side, -(-len(part) // columns) * (side + 4)), "white")
        for i, t in enumerate(part):
            with Image.open(PICS / name_of(t)) as im:
                tile = ImageOps.pad(im.convert("RGB"), (side - 4, side - 4), color=(235, 235, 235))
            x, y = i % columns * side, i // columns * (side + 4)
            sheet.paste(tile, (x, y))
            d = ImageDraw.Draw(sheet)
            d.rectangle((x, y, x + 44, y + 24), fill="black")
            d.text((x + 3, y + 1), str(s + i), font=font, fill="yellow")
        sheet.save(OUT / f"sheet{s // 60}.jpg", quality=88)
    print(len(rows), "photos")


# ---- what a photo shows, asked of models that put pictures and words into one space ------------------------

SAID = {
    "view": ["a photo of mountains", "a wide view over hills and valleys", "a landscape with green fields", "a tea plantation"],
    "water": ["a photo of a lake", "a beach and the sea", "a river landscape", "a calm backwater with palm trees"],
    "waterfall": ["a photo of a waterfall"],
    "sunset": ["a photo of a sunset", "a sunrise with an orange sky"],
    "monument": ["a photo of a fort", "a photo of a palace", "a historic monument", "an old stone gate"],
    "temple": ["a photo of a Hindu temple", "a photo of a mosque", "a photo of a church", "a temple tower with carvings"],
    "street": ["a photo of a city street", "a narrow lane between houses", "a street with traffic and shops"],
    "market": ["a photo of a market with stalls", "a shop selling vegetables", "a bazaar"],
    "flower": ["a close photo of a flower", "flowers in a garden", "a park with flower beds"],
    "food": ["a photo of a plate of food", "an Indian meal", "a dish in a bowl", "street food", "bread"],
    "drink": ["a photo of a cup of tea", "a glass of coffee", "a drink in a glass"],
    "people": ["a portrait of a person", "a selfie", "a group of friends posing for a photo", "tourists posing"],
    "crowd": ["a photo of a large crowd", "a festival with many people"],
    "train": ["a photo of a train", "a railway station platform", "a steam locomotive"],
    "road": ["a photo of a car on a road", "an auto rickshaw", "a bus", "a motorcycle", "a winding mountain road"],
    "boat": ["a photo of a boat on the water", "a houseboat"],
    "animal": ["a photo of an animal", "a cow", "a monkey", "a bird", "an elephant", "a dog"],
    "room": ["a photo of a hotel room", "the inside of a restaurant", "the inside of a museum", "a hall with furniture"],
    "night": ["a city at night with lights", "a building lit up at night", "oil lamps at night", "fireworks"],
    "paper": ["a photo of a ticket", "a receipt", "a printed document", "a boarding pass", "an invoice"],
    "sign": ["a photo of a sign board with a name", "a road sign", "an information board", "a menu"],
    "screen": ["a screenshot of a phone", "a screenshot of a web page", "a screenshot of an app"],
    "craft": ["a photo of textiles", "jewellery", "pottery", "handicrafts in a shop", "bangles"],
}
# What the app asks for (Role in lib/features/flex/template.dart), and what it never takes by itself.
ROLE = {**dict.fromkeys(("view", "water", "waterfall", "sunset", "monument", "temple", "night"), "wide"), **dict.fromkeys(("people", "crowd"), "person"),
        **dict.fromkeys(("food", "drink"), "food"), **dict.fromkeys(("train", "road", "boat"), "road"), **dict.fromkeys(("flower", "craft", "animal"), "detail"),
        **dict.fromkeys(("paper", "screen"), "never"), "sign": "sign", "street": "street", "market": "street", "room": "room"}
CLIPS = {
    "siglip2-b32-256": ("hf", "google/siglip2-base-patch32-256", "94dffa8c"), "siglip2-b16-224": ("hf", "google/siglip2-base-patch16-224", "75de2d55"),
    "pe-core-t16-384": ("oc", "PE-Core-T-16-384", "meta"), "pe-core-s16-384": ("oc", "PE-Core-S-16-384", "meta"),
    "tinyclip-8m-16": ("hf", "wkcn/TinyCLIP-ViT-8M-16-Text-3M-YFCC15M", "a2a8c6ea"), "tinyclip-40m-32": ("hf", "wkcn/TinyCLIP-ViT-40M-32-Text-19M-LAION400M", "95ec8197"),
}


def _full(rev: str, repo: str) -> str:
    from huggingface_hub import HfApi
    return next(c.commit_id for c in HfApi().list_repo_commits(repo) if c.commit_id.startswith(rev))


def embed(name: str):
    """(photos, words) as unit vectors; the photos in the order of order.json. Kept on disk, once is enough."""
    import numpy as np
    import torch
    from PIL import Image
    order, kept = json.loads((OUT / "order.json").read_text(encoding="utf-8")), OUT / f"{name}.npz"
    phrases = [p for v in SAID.values() for p in v]
    if kept.exists():
        z = np.load(kept)
        if z["photos"].shape[0] == len(order) and z["words"].shape[0] == len(phrases):
            return z["photos"], z["words"], float(z["ms"])
    how, repo, rev = CLIPS[name]
    dev = "cuda" if torch.cuda.is_available() else "cpu"
    if how == "hf":
        from transformers import AutoModel, AutoProcessor
        rev = _full(rev, repo)
        model, proc = AutoModel.from_pretrained(repo, revision=rev).to(dev).eval(), AutoProcessor.from_pretrained(repo, revision=rev)
        see = lambda ims: model.get_image_features(**proc(images=ims, return_tensors="pt").to(dev))
        pad = {"padding": "max_length", "max_length": 64} if "siglip" in name else {"padding": True}
        read = lambda ts: model.get_text_features(**proc(text=ts, return_tensors="pt", truncation=True, **pad).to(dev))
    else:
        import open_clip
        model, _, prep = open_clip.create_model_and_transforms(repo, pretrained=rev)
        model, tok = model.to(dev).eval(), open_clip.get_tokenizer(repo)
        see = lambda ims: model.encode_image(torch.stack([prep(i) for i in ims]).to(dev))
        read = lambda ts: model.encode_text(tok(ts).to(dev))
    unit = lambda x: torch.nn.functional.normalize((x if torch.is_tensor(x) else x.pooler_output).float(), dim=-1).cpu().numpy()
    with torch.inference_mode():
        words, photos, spent = unit(read(phrases)), [], 0.0
        for s in range(0, len(order), 16):
            ims = [Image.open(PICS / name_of(t)).convert("RGB") for t in order[s:s + 16]]
            began = time.perf_counter()
            photos.append(unit(see(ims)))
            spent += time.perf_counter() - began
    photos, ms = np.concatenate(photos), spent / len(order) * 1000
    np.savez(kept, photos=photos, words=words, ms=ms)
    return photos, words, ms


def kinds_of(photos, words):
    """For every photo how much each kind fits: the best phrase of a kind counts."""
    import numpy as np
    sim, out, i = photos @ words.T, [], 0
    for v in SAID.values():
        out.append(sim[:, i:i + len(v)].max(1))
        i += len(v)
    return np.stack(out, 1)


def score(*names: str) -> None:
    import numpy as np
    order, marks = marked()
    kinds = list(SAID)
    rows = [i for i, t in enumerate(order) if marks.get(t)]
    print(f"{len(rows)} photos, {len(kinds)} kinds\n{'model':18} kind  top3  role  papers found / wrongly   ms a photo here")
    for name in names or CLIPS:
        photos, words, ms = embed(name)
        fit = kinds_of(photos, words)
        first = fit.argsort(1)[:, ::-1]
        right = [kinds[first[i, 0]] in marks[order[i]] for i in rows]
        three = [any(kinds[k] in marks[order[i]] for k in first[i, :3]) for i in rows]
        role = [ROLE[kinds[first[i, 0]]] in {ROLE[m] for m in marks[order[i]]} for i in rows]
        is_paper = [ROLE[marks[order[i]][0]] == "never" for i in rows]
        said = [ROLE[kinds[first[i, 0]]] == "never" for i in rows]
        print(f"{name:18} {np.mean(right):.0%}  {np.mean(three):.0%}  {np.mean(role):.0%}  "
              f"{sum(a and b for a, b in zip(is_paper, said))}/{sum(is_paper)} / {sum(b and not a for a, b in zip(is_paper, said))}   {ms:.0f}")
        wrong = {}
        for ok, i in zip(right, rows):
            if not ok:
                k = f"{marks[order[i]][0]}>{kinds[first[i, 0]]}"
                wrong[k] = wrong.get(k, 0) + 1
        print("    " + ", ".join(f"{k} {n}" for k, n in sorted(wrong.items(), key=lambda x: -x[1])[:12]))


# ---- the winner, packed for a phone -------------------------------------------------------------------------

PACKED = ("onnx-community/siglip2-base-patch32-256-ONNX", ["vision_model_q4f16", "vision_model_q4", "vision_model_int8", "vision_model_fp16"])


def packed(base: str = "siglip2-b32-256", threads: str = "4") -> None:
    """The picture part in its smaller versions, on the processor, with a photo made small the way the phone does it."""
    import numpy as np
    import onnxruntime as ort
    import torch
    from huggingface_hub import hf_hub_download
    from PIL import Image
    order, marks = marked()
    whole, words, _ = embed(base)
    kinds, rows = list(SAID), [i for i, t in enumerate(order) if marks.get(t)]

    def small(t):
        im = Image.open(PICS / name_of(t)).convert("RGB")
        im.thumbnail((640, 640))
        x = torch.from_numpy(np.asarray(im).copy()).permute(2, 0, 1)[None].float()
        x = torch.nn.functional.interpolate(x, (256, 256), mode="bilinear", align_corners=False, antialias=False)
        return (x / 127.5 - 1).numpy()

    ims = [small(t) for t in order]
    print(f"{'version':22} MB   kind  role  papers found / wrongly  like the whole one   ms on {threads} threads")
    for v in PACKED[1]:
        path = hf_hub_download(PACKED[0], f"onnx/{v}.onnx")
        o = ort.SessionOptions()
        o.intra_op_num_threads = int(threads)
        run = ort.InferenceSession(path, o, providers=["CPUExecutionProvider"])
        name, out = run.get_inputs()[0].name, [x.name for x in run.get_outputs()].index("pooler_output")
        got, began = [], time.perf_counter()
        for x in ims:
            got.append(run.run(None, {name: x})[out][0])
        ms = (time.perf_counter() - began) / len(ims) * 1000
        got = np.stack(got).astype(np.float32)
        got /= np.linalg.norm(got, axis=1, keepdims=True)
        first = kinds_of(got, words).argmax(1)
        right = np.mean([kinds[first[i]] in marks[order[i]] for i in rows])
        role = np.mean([ROLE[kinds[first[i]]] in {ROLE[m] for m in marks[order[i]]} for i in rows])
        p, said = [ROLE[marks[order[i]][0]] == "never" for i in rows], [ROLE[kinds[first[i]]] == "never" for i in rows]
        print(f"{v:22} {Path(path).stat().st_size / 1e6:.0f}   {right:.0%}  {role:.0%}  {sum(a and b for a, b in zip(p, said))}/{sum(p)} / "
              f"{sum(b and not a for a, b in zip(p, said))}   {np.mean((got * whole).sum(1)):.3f}   {ms:.0f}", flush=True)


# ---- small models one can ask about a picture --------------------------------------------------------------

TALKERS = {
    "smolvlm2-256m": ("ggml-org/SmolVLM2-256M-Video-Instruct-GGUF", "a48f519adb9e5a5f262e3a5004fb9a88fcfca54e", "SmolVLM2-256M-Video-Instruct-Q8_0.gguf", "mmproj-SmolVLM2-256M-Video-Instruct-Q8_0.gguf"),
    "smolvlm2-500m": ("ggml-org/SmolVLM2-500M-Video-Instruct-GGUF", "ccd7aae53bcb1997355c2f094959e72b3642ce17", "SmolVLM2-500M-Video-Instruct-Q8_0.gguf", "mmproj-SmolVLM2-500M-Video-Instruct-Q8_0.gguf"),
    "visionpsy2-490m": ("qvac/VisionPsy2-490M-GGUF", "6cf5815fe06c87445e4870523d0d27b4225416c9", "VisionPsy2-490M-q8_0.gguf", "mmproj-VisionPsy2-490M-q8.gguf"),
    "qwen3.5-0.8b": ("unsloth/Qwen3.5-0.8B-GGUF", "6ab461498e2023f6e3c1baea90a8f0fe38ab64d0", "Qwen3.5-0.8B-Q4_K_M.gguf", "mmproj-F16.gguf"),
    "minicpm-v-4.7-1b": ("openbmb/MiniCPM-V-4.7-1B-gguf", "e81247fa2eac0d99e43aeac55da199221959af15", "MiniCPM-V-4_7-1B-Q4_K_M.gguf", "mmproj-model-f16-4x.gguf"),
}
MEANS = {
    "view": "mountains, hills, fields", "water": "lake, river, sea, beach", "waterfall": "waterfall", "sunset": "sunrise or sunset", "monument": "fort, palace, old monument",
    "temple": "temple, mosque, church", "street": "street or lane", "market": "market or shop", "flower": "flowers or garden", "food": "food", "drink": "tea, coffee, a drink",
    "people": "one person or a few people posing", "crowd": "crowd or festival", "train": "train or station", "road": "car, bus, rickshaw, road", "boat": "boat", "animal": "animal or bird",
    "room": "inside a room, hotel, museum", "night": "lights at night", "paper": "ticket, bill, printed document", "sign": "sign board, name board, menu", "screen": "screenshot of a phone or computer",
    "craft": "cloth, jewellery, pottery",
}


def fetch(*names: str) -> None:
    from huggingface_hub import hf_hub_download
    for n in names or TALKERS:
        repo, rev, *files = TALKERS[n]
        print(n, [round(Path(hf_hub_download(repo, f, revision=rev, local_dir=OUT / "models" / n)).stat().st_size / 1e6) for f in files], "MB", flush=True)


def talk(*names: str) -> None:
    """Every photo, one question: which of these is it mainly? The answer can only be one of the words."""
    import base64
    import subprocess
    order, marks = marked()
    rows = [t for t in order if marks.get(t)]
    question = "What does this photo mainly show? Answer with one word of this list.\n" + "\n".join(f"{k}: {v}" for k, v in MEANS.items())
    form = {"type": "json_schema", "json_schema": {"name": "a", "schema": {"type": "object", "properties": {"shows": {"type": "string", "enum": list(MEANS)}}, "required": ["shows"]}}}
    for n in names or TALKERS:
        _, _, model, eyes = TALKERS[n]
        folder, port = OUT / "models" / n, 8137
        log = (OUT / f"{n}.log").open("w")
        proc = subprocess.Popen([str(HERE / "out" / "tools" / "llama" / "llama-server.exe"), "-m", str(folder / model), "--mmproj", str(folder / eyes), "--port", str(port), "-ngl", "99", "-c", "8192",
                                 "--parallel", "1", "--jinja", "--reasoning-budget", "0"], stdout=log, stderr=subprocess.STDOUT)
        try:
            for _ in range(120):
                try:
                    if urllib.request.urlopen(f"http://127.0.0.1:{port}/health", timeout=2).status == 200:
                        break
                except (urllib.error.URLError, OSError):
                    time.sleep(1)
            said, began = {}, time.perf_counter()
            for t in rows:
                pic = base64.b64encode((PICS / name_of(t)).read_bytes()).decode()
                body = {"messages": [{"role": "user", "content": [{"type": "image_url", "image_url": {"url": "data:image/jpeg;base64," + pic}}, {"type": "text", "text": question}]}],
                        "temperature": 0, "max_tokens": 24, "response_format": form, "chat_template_kwargs": {"enable_thinking": False}}
                req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions", json.dumps(body).encode(), {"Content-Type": "application/json"})
                try:
                    said[t] = json.loads(json.loads(urllib.request.urlopen(req, timeout=60).read())["choices"][0]["message"]["content"])["shows"]
                except (urllib.error.URLError, OSError, ValueError, KeyError) as exc:
                    said[t] = type(exc).__name__
            ms = (time.perf_counter() - began) / len(rows) * 1000
        finally:
            proc.terminate()
            proc.wait(20)
            log.close()
        (OUT / f"{n}.json").write_text(json.dumps(said, ensure_ascii=False, indent=0), encoding="utf-8")
        right = sum(said[t] in marks[t] for t in rows) / len(rows)
        role = sum(ROLE.get(said[t]) in {ROLE[m] for m in marks[t]} for t in rows) / len(rows)
        papers = [t for t in rows if ROLE[marks[t][0]] == "never"]
        print(f"{n:18} kind {right:.0%}  role {role:.0%}  papers {sum(ROLE.get(said[t]) == 'never' for t in papers)}/{len(papers)}, wrongly "
              f"{sum(ROLE.get(said[t]) == 'never' for t in rows if t not in papers)}  {ms:.0f} ms", flush=True)


if __name__ == "__main__":
    {"get": get, "sheets": sheets, "score": score, "packed": packed, "fetch": fetch, "talk": talk}[sys.argv[1]](*sys.argv[2:])
