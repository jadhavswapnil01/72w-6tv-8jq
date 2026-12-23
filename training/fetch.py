"""Download the models and tools the teaching needs, each pinned to one version and checked by its SHA-256.

    python -I training/fetch.py llama writer-gemma mmbert-small      (names below; no names = list them)

Everything lands under training/out/, which git ignores. A file that is already there and whole is not fetched again.
"""
import hashlib
import http.client
import sys
import time
import urllib.error
import urllib.request
import zipfile
from pathlib import Path

OUT = Path(__file__).resolve().parent / "out"

LLAMA = "https://github.com/ggml-org/llama.cpp/releases/download/b13640/"
ZIPS = {
    # llama.cpp for a Windows computer with an NVIDIA card (CUDA 13.5): the server that runs the writer of sentences.
    "llama": {
        "llama-b13640-bin-win-cuda-13.5-x64.zip": "ef62ea9abadfbd10b7a87f36138f81edf46ab731d3bc5ed58f79e1cc5d8ef386",
        "cudart-llama-bin-win-cuda-13.5-x64.zip": "c2bf4cc202bfbaaa7a0b75f5082457c3811326947bb216059b72839d844e9cba",
    },
}

# name: (repository, revision, {file: sha256 or "" for small files that come with the pinned revision})
MODELS = {
    "writer-gemma": ("unsloth/gemma-4-E4B-it-GGUF", "bfc15c382204943c3a8fff0c750b94ae2364d7a3", {
        "gemma-4-E4B-it-Q4_K_M.gguf": "85a896a047553e842f25297ee5b031d64ff30147d9c4af17b1e4b394cd1fab87"}),
    "writer-qwen": ("unsloth/Qwen3.5-4B-GGUF", "e87f176479d0855a907a41277aca2f8ee7a09523", {
        "Qwen3.5-4B-Q4_K_M.gguf": "00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4"}),
    "mmbert-small": ("jhu-clsp/mmBERT-small", "abc32620dd4f6ab06f5fbe905dc25f310618e09f", {
        "config.json": "", "special_tokens_map.json": "", "tokenizer_config.json": "",
        "tokenizer.json": "197d4cc5406ee12cc50c8b5511f2393cc32d9db321545979ce041c1199178356",
        "pytorch_model.bin": "be7c9ce2af947fb5bb17a3bc919552f898c5ef4164bf0a7190cf25a0f98f85b6"}),
    "mmbert-base": ("jhu-clsp/mmBERT-base", "c5955035435e2bf121cde7f3c8863ef52ff35d82", {
        "config.json": "", "special_tokens_map.json": "", "tokenizer_config.json": "",
        "tokenizer.json": "197d4cc5406ee12cc50c8b5511f2393cc32d9db321545979ce041c1199178356",
        "pytorch_model.bin": "8ea64ec1ea4eb8fca0fc14b69a2ae571de6bfbc25fd214bb932dd4aba6a3a04e"}),
    "muril": ("google/muril-base-cased", "afd9f36c7923d54e97903922ff1b260d091d202f", {
        "config.json": "", "special_tokens_map.json": "", "tokenizer_config.json": "", "vocab.txt": "",
        "pytorch_model.bin": "e65e3b7aaa3ce16d23fc4218783efd0417880655f8f398e6cb1a111a0de0c95f"}),
    "reranker-small": ("Horizon-Labs/multilingual-reranker-small", "71cee4be46041e0d204350b57189e5903fe735e1", {
        "config.json": "", "special_tokens_map.json": "", "tokenizer_config.json": "",
        "tokenizer.json": "7925f638b5444897efe3b4608eed56c1652f0ed39c2662c8302de1bc264c6088",
        "onnx/model_quantized.onnx": "f913154682468bfe92d6a7e02ed4e994e548c112fddc74452b573b17c949046e"}),
    "checker-guard": ("Tamarillo/groundedness-guard-small", "ca67a6f24250fd4eb35930d991139ce012978f70", {
        "config.json": "", "special_tokens_map.json": "", "tokenizer_config.json": "",
        "tokenizer.json": "ba4907b8b4792f0aa5bb4108976e98cafc6b52bbc60128982b28027d5add2e5a",
        "model.safetensors": "acfc8f3d332e998f8db4ad3891049eba96e21d9bab06a8a1a74b0af8d4645fab"}),
    # Ready-made deciders ("which of these?"), to compare with our own Reader.
    "decider-d3": ("ggml-org/vllm-d3-edge-GGUF", "e59a4bd76e00c243e08f01182f55fd1893142d95", {
        "vllm-d3-edge-Q8_0.gguf": "bdffd3a44a2535d8672d3ca7cf110c61bf1fe95788a3d249f18b3310cc0f85cd"}),
    "decider-gliner": ("fastino/GLiNER2.5-multi-Decide", "36e46e4c94b7307e8bd59b23b6dfa36519a23269", {
        "config.json": "", "encoder_config/config.json": "", "tokenizer_config.json": "", "tokenizer.json": "c62446df87ae18ec98b133f8f84fc449a07cc89bbf8ef192a4cb5f9c53777a7a", "model.safetensors": "9efe0f88c99f2aa794452e9559dc60e98d60d9fa2bf1b60cf2710411b6da5b4e"}),
}

# Public sentences with what they ask: MASSIVE (Amazon, CC BY 4.0) in eight of our languages, CLINC150 (CC BY 3.0).
DATASETS = {
    "massive": ("mteb/amazon_massive_intent", "940fd47a81eaa7f2cc7b129674d945d618ac38c2", {
        f"train/{lang}.json.gz": sha for lang, sha in {
            "en": "65e77f0f2596931671074e3d031a481bc798e5800daa2c886ce7aa26cc16cf22",
            "hi": "12fc80cca23c13b9b950af39db31b00b7f067d9d0f2e351432e59b6bac430dbd",
            "bn": "5441744e2fb42f41077e403812fa91045364a2fb229bae176b80b2ca4fb3c518",
            "kn": "9b527991ea282ef36313d35ca29d738ae4bb6951b860fe5291638939da7980e3",
            "ml": "932bfe554a4ee53faa3492d80b5ea44c129ecb5d5ba0635225cf427c50cf7013",
            "ta": "2dbafea576ec0ed882967b4354504e65fbcdb884227901421c1d88a34ea29707",
            "te": "0a68ebd18962cece38ba5d96d6454dfbf2397aa6ebf469b09ea316c39b02cd3a",
            "ur": "82686ec0eeefcd6ef2e9065f3e330cdc3861227ae43cd1769e22d2a39f7a9777"}.items()}),
    "clinc": ("clinc/clinc_oos", "155b9c710419136e17307b80d0a13e68cd46b4ec", {
        "plus/train-00000-of-00001.parquet": "30188119cf9f86fc9db27e1c22442d091cb5cb0913c9496f945fe11e7a02a28f"}),
}


def digest(path: Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        while block := f.read(1 << 20):
            h.update(block)
    return h.hexdigest()


def get(url: str, path: Path, sha: str) -> None:
    """One file. A connection that breaks is taken up again where it ended, also at the next start."""
    if path.is_file() and (not sha or digest(path).startswith(sha)):
        print(f"  have {path.name}")
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    part = path.with_suffix(path.suffix + ".part")
    for attempt in range(8):
        done = part.stat().st_size if part.is_file() else 0
        req = urllib.request.Request(url, headers={"User-Agent": "model-fetch/1.0",
                                                   **({"Range": f"bytes={done}-"} if done else {})})
        try:
            with urllib.request.urlopen(req, timeout=120) as r:
                goes_on = bool(done) and r.status == 206
                whole = (done if goes_on else 0) + int(r.headers.get("Content-Length") or 0)
                with part.open("ab" if goes_on else "wb") as f:
                    while block := r.read(1 << 20):
                        f.write(block)
            if part.stat().st_size >= whole:
                break
            why = f"ended at {part.stat().st_size / 1e6:.0f} of {whole / 1e6:.0f} MB"
        except urllib.error.HTTPError as e:
            if e.code == 416 and done:                    # nothing left to ask for: it was whole
                break
            why = str(e)
        except (OSError, http.client.HTTPException) as e:
            why = str(e) or type(e).__name__
        print(f"  {path.name}: {why}; going on ({attempt + 1})", flush=True)
        time.sleep(min(60, 4 * (attempt + 1)) if url.startswith("https") else 0)
    else:
        raise SystemExit(f"{path.name} did not arrive; what is there stays, run it again to go on")
    if sha and not digest(part).startswith(sha):
        part.unlink()
        raise SystemExit(f"{path.name}: the checksum does not match; nothing kept")
    part.replace(path)
    print(f"  got  {path.name} ({path.stat().st_size / 1e6:.0f} MB)", flush=True)


def main(names: list[str]) -> None:
    if not names:
        print("names:", ", ".join([*ZIPS, *MODELS, *DATASETS]))
        return
    for name in names:
        print(name, flush=True)
        if name in ZIPS:
            folder = OUT / "tools" / name
            for file, sha in ZIPS[name].items():
                archive = OUT / "downloads" / file
                get(LLAMA + file, archive, sha)
                with zipfile.ZipFile(archive) as z:
                    z.extractall(folder)
        elif name in DATASETS:
            repo, rev, files = DATASETS[name]
            for file, sha in files.items():
                get(f"https://huggingface.co/datasets/{repo}/resolve/{rev}/{file}", OUT / "data" / name / file, sha)
        else:
            repo, rev, files = MODELS[name]
            for file, sha in files.items():
                get(f"https://huggingface.co/{repo}/resolve/{rev}/{file}", OUT / "models" / name / file, sha)


if __name__ == "__main__":
    main(sys.argv[1:])
