"""A job in a queue that no worker reads never runs, and nothing says so. Read as text: no Celery needed here."""
import re
from pathlib import Path

BACKEND = Path(__file__).resolve().parents[2] / "Backend"
WORKER = (BACKEND / "server" / "worker.py").read_text(encoding="utf-8")


def read_by_the_worker(compose: str) -> set[str]:
    commands = re.findall(r"^\s*command: celery .* worker .*-Q ([\w,]+)", (BACKEND / compose).read_text(encoding="utf-8"), re.M)
    assert len(commands) == 1, compose
    return set(commands[0].split(","))


def named_queues() -> dict[str, str]:
    """Every queue a job can be sent to, and where it is named."""
    found = {q: "worker.py" for q in re.findall(r'"queue": "(\w+)"|task_default_queue="(\w+)"', WORKER) for q in q if q}
    clock = (BACKEND / "server" / "intel" / "clock.py").read_text(encoding="utf-8")
    jobs = (BACKEND / "server" / "tasks" / "intel_tasks.py").read_text(encoding="utf-8")
    found |= {q: "a job" for q in re.findall(r'\blane(?:: str)? ?= ?"(\w+)"', clock + jobs)}      # HERE: in the clock itself
    for f in (BACKEND / "server").rglob("*.py"):
        text = f.read_text(encoding="utf-8")
        if "celery" in text or "apply_async" in text:
            found.update({q: f.name for q in re.findall(r'\bqueue="(\w+)"', text) if q != "queue"})
    return found


def test_every_queue_a_job_is_sent_to_is_read_in_production_and_in_development():
    queues = named_queues()
    assert {"celery", "intel"} <= set(queues)
    for compose in ("docker-compose.prod.yml", "docker-compose.yml"):
        assert not {q: where for q, where in queues.items() if q not in read_by_the_worker(compose)}, compose


def test_whoever_runs_our_jobs_can_send_a_push():
    """The worker had no key until 3.3.1: SOS follow-ups, area alerts and the morning brief never reached a phone."""
    text = (BACKEND / "docker-compose.prod.yml").read_text(encoding="utf-8")
    services = re.split(r"^  (\w+):\n", text[text.index("\nservices:"):], flags=re.M)
    ours = {name: body for name, body in zip(services[1::2], services[2::2])
            if re.search(r"command: (uvicorn server\.|celery .* worker |python -m server\.)", body)}
    assert {"backend", "worker", "scheduler"} <= set(ours)
    assert [name for name, body in ours.items() if "/secrets/firebase-key.json:/app/firebase-key.json:ro" not in body] == []


def test_what_somebody_in_trouble_waits_for_never_waits_for_the_worker():
    """Three slots, and jobs of up to 50 minutes in them: an SOS was followed up when one of them was over."""
    jobs = (BACKEND / "server" / "tasks" / "intel_tasks.py").read_text(encoding="utf-8")
    declared = dict(re.findall(r'^@job\("(\w+)", (.*?)\)\nasync def ', jobs, re.M | re.S))
    assert len(declared) > 12
    assert all("lane=HERE" in declared[name] for name in ("desk", "checkin", "alerts"))
    for compose in ("docker-compose.prod.yml", "docker-compose.yml"):
        assert "command: python -m server.intel.clock\n" in (BACKEND / compose).read_text(encoding="utf-8"), compose
