"""How well ready-made free deciders ("which of these is it?") read our messages, beside our own look (measure.py look).

    python training/deciders.py d3 gliner gliner-named      (fetch.py decider-d3 decider-gliner first; needs no graphics card)

They are given the same labels and meanings as the model that judged our teaching sentences, and nothing else: that is
what such a model is for. gliner needs its library beside the environment:
    pip install --no-deps --target training/out/libs/gliner2 gliner2==2.2.0 requests urllib3 idna certifi charset-normalizer
"""
import json
import os
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
import labels as L  # noqa: E402

OUT = HERE / "out"
SETS = [HERE.parent / "Backend" / "test" / "small" / "first_look.tsv", HERE / "tests" / "reader.tsv"]
PORT = 8090
QUESTION = "What does this message of a traveller in India to their travel app ask for?"
# For a model that goes by the label's name more than by its description.
NAMES = {"question about a place, price or rule": "fact", "suggestions what to see, eat or do": "idea",
         "find the closest shop or service": "near", "how to get there": "way", "plan a day or a journey": "plan",
         "my own train, hotel or ticket": "trip", "help with using the app": "app", "order: remind, call, send or book": "do",
         "is it safe": "safety", "something went wrong": "trouble", "greeting, thanks or small talk": "chat",
         "not about travel": "other", "refers to something said before": "follow"}


def messages(path: Path) -> list[list[str]]:
    """What is asked, the language, the message."""
    return [x.split("\t") for x in path.read_text(encoding="utf-8").splitlines() if x.strip() and not x.startswith("#")]


class D3:
    """vllm-sr/d3-edge (0.6B, Apache-2.0) in llama.cpp, asked over its own endpoint."""

    def __enter__(self):
        exe = OUT / "tools" / "llama" / "llama-server.exe"
        model = OUT / "models" / "decider-d3" / "vllm-d3-edge-Q8_0.gguf"
        self.log = (OUT / "decider-d3.log").open("w")
        self.proc = subprocess.Popen(
            [str(exe), "-m", str(model), "-ngl", "0", "-t", "6", "-c", "8192", "--parallel", "4", "--host", "127.0.0.1",
             "--port", str(PORT)], stdout=self.log, stderr=subprocess.STDOUT, env={**os.environ, "CUDA_VISIBLE_DEVICES": "-1"})
        for _ in range(120):
            try:
                urllib.request.urlopen(f"http://127.0.0.1:{PORT}/health", timeout=2).read()
                return self
            except OSError:
                if self.proc.poll() is not None:
                    raise SystemExit(f"the server ended; see {self.log.name}")
                time.sleep(.5)
        raise SystemExit("the server did not get ready")

    def __exit__(self, *_):
        self.proc.terminate()
        self.proc.wait(20)
        self.log.close()

    def ask(self, text: str) -> tuple[str, float]:
        body = {"state": text, "questions": {"asks": {"type": "choice", "instructions": QUESTION, "criteria": L.ASKS_MEANS}}}
        req = urllib.request.Request(f"http://127.0.0.1:{PORT}/v1/systemone", json.dumps(body).encode(),
                                     {"Content-Type": "application/json"})
        with urllib.request.urlopen(req, timeout=120) as r:
            said = json.load(r)["answers"]["asks"]
        return said["choice"], said["probabilities"][said["choice"]]


class Gliner:
    """fastino/GLiNER2.5-multi-Decide (287M, Apache-2.0), read from the disk only."""

    def __enter__(self):
        os.environ.update(HF_HUB_OFFLINE="1", TRANSFORMERS_OFFLINE="1", CUDA_VISIBLE_DEVICES="-1")
        sys.path.insert(0, str(OUT / "libs" / "gliner2"))
        import torch
        from gliner2 import AutoExtractor
        torch.set_num_threads(6)
        self.model = AutoExtractor.from_pretrained(str(OUT / "models" / "decider-gliner"))
        return self

    def __exit__(self, *_):
        pass

    labels: dict | list = L.ASKS_MEANS

    def ask(self, text: str) -> tuple[str, float]:
        said = self.model.classify_text(text, {"asks": {"labels": self.labels}}, include_confidence=True)["asks"]
        return NAMES.get(said["label"], said["label"]), said["confidence"]


class GlinerNamed(Gliner):
    labels = list(NAMES)


def share(ok: list) -> str:
    return f"{sum(ok) / len(ok):.0%} of {len(ok)}" if ok else "none"


if __name__ == "__main__":
    for name in sys.argv[1:] or ["d3", "gliner"]:
        with {"d3": D3, "gliner": Gliner, "gliner-named": GlinerNamed}[name]() as model:
            for path in SETS:
                rows, took = [], []
                for asks, lang, text in messages(path):
                    start = time.perf_counter()
                    said, chance = model.ask(text)
                    took.append(time.perf_counter() - start)
                    rows.append((said == asks, lang, asks, chance))
                sure = [r[0] for r in rows if r[3] >= .8]
                print(f"{name} on {path.stem}: right {share([r[0] for r in rows])}; sure (0.8) {share(sure)}; "
                      f"English {share([r[0] for r in rows if r[1] == 'en'])}, others {share([r[0] for r in rows if r[1] != 'en'])}; "
                      f"{sorted(took)[len(took) // 2] * 1000:.0f} ms a message", flush=True)
                print("   " + ", ".join(f"{a} {share([r[0] for r in rows if r[2] == a])}" for a in L.ASKS), flush=True)
