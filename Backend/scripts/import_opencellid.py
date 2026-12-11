"""Imports OpenCelliD cell towers into `cell_towers` (cell-based location, spec §5).

    docker exec -w /app dtid_backend python -m scripts.import_opencellid --mcc 404 405 406

Reads OPENCELLID_TOKEN from the environment or Backend/.env.local; downloads the full database into
Backend/data/opencellid/ (a file younger than 25 days is reused; the per-MCC downloads answer 404 for our
token) and keeps only the asked MCCs. A tower the crowd has measured (`source='crowd'`, samples >= 5) is never
overwritten.
"""
from __future__ import annotations

import argparse
import csv
import gzip
import os
import time
from pathlib import Path
from typing import Iterable, Iterator

RADIO = {"LTE": "lte", "NR": "nr", "UMTS": "wcdma", "GSM": "gsm"}  # CDMA has no mapping: skipped
MIN_ACCURACY_M = 300.0
FRESH_DAYS = 25
DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "opencellid"


def parse_rows(lines: Iterable[str]) -> Iterator[dict]:
    """Rows of an OpenCelliD csv (header first) as {key, lat, lon, accuracy_m, samples, radio}."""
    reader = csv.reader(lines)
    for row in reader:
        if not row or row[0] == "radio" or len(row) < 10:
            continue
        radio = RADIO.get(row[0].upper())
        if radio is None:
            continue
        try:
            mcc, net, area, cell = row[1], int(row[2]), row[3], row[4]
            lon, lat, rng, samples = float(row[6]), float(row[7]), float(row[8]), int(row[9])
        except ValueError:
            continue
        yield {
            "key": f"{radio}:{mcc}:{net}:{area}:{cell}",
            "lat": lat,
            "lon": lon,
            "accuracy_m": max(MIN_ACCURACY_M, rng),
            "samples": samples,
            "radio": radio,
        }


def ensure_schema(session) -> None:
    """The two imported columns, added idempotently (the server also does this at start-up)."""
    from sqlalchemy import text

    have = {r[0] for r in session.execute(text("SHOW COLUMNS FROM cell_towers"))}
    for name, ddl in (("radio", "VARCHAR(8) NULL"), ("range_m", "DOUBLE NULL")):
        if name not in have:
            session.execute(text(f"ALTER TABLE cell_towers ADD COLUMN {name} {ddl}"))
    session.commit()


def _open_lines(path: Path) -> Iterator[str]:
    opener = gzip.open if path.suffix == ".gz" else open
    with opener(path, "rt", encoding="utf-8", newline="") as f:
        yield from f


def import_files(paths: Iterable[Path], session, batch: int = 2000, mccs: Iterable[int] | None = None) -> int:
    """Upserts every tower of `paths` (only those of `mccs`, when given); returns how many rows were written."""
    wanted = {str(m) for m in mccs} if mccs else None
    from sqlalchemy import text

    sql = text(
        "INSERT INTO cell_towers (`key`, lat, lon, accuracy_m, samples, source, updated_at, radio, range_m) "
        "VALUES (:key, :lat, :lon, :accuracy_m, :samples, 'opencellid', :now, :radio, :range_m) "
        "ON DUPLICATE KEY UPDATE "
        "lat = IF(source = 'crowd' AND samples >= 5, lat, VALUES(lat)), "
        "lon = IF(source = 'crowd' AND samples >= 5, lon, VALUES(lon)), "
        "accuracy_m = IF(source = 'crowd' AND samples >= 5, accuracy_m, VALUES(accuracy_m)), "
        "samples = IF(source = 'crowd' AND samples >= 5, samples, VALUES(samples)), "
        "source = IF(source = 'crowd' AND samples >= 5, source, VALUES(source)), "
        "updated_at = IF(source = 'crowd' AND samples >= 5, updated_at, VALUES(updated_at)), "
        "radio = VALUES(radio), range_m = VALUES(range_m)"
    )
    now = int(time.time() * 1000)
    written, pending = 0, []
    for path in paths:
        for r in parse_rows(_open_lines(Path(path))):
            if wanted is not None and r["key"].split(":")[1] not in wanted:
                continue
            pending.append({**r, "now": now, "range_m": r["accuracy_m"]})
            if len(pending) >= batch:
                session.execute(sql, pending)
                session.commit()
                written += len(pending)
                pending = []
    if pending:
        session.execute(sql, pending)
        session.commit()
        written += len(pending)
    return written


def _token() -> str:
    token = os.environ.get("OPENCELLID_TOKEN")
    if token:
        return token
    env = Path(__file__).resolve().parent.parent / ".env.local"
    if env.exists():
        for line in env.read_text(encoding="utf-8").splitlines():
            if line.startswith("OPENCELLID_TOKEN="):
                return line.split("=", 1)[1].strip().strip("\"'")
    raise SystemExit("OPENCELLID_TOKEN is not set (environment or Backend/.env.local)")


def download() -> Path:
    import requests

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    target = DATA_DIR / "cell_towers.csv.gz"
    if target.exists() and time.time() - target.stat().st_mtime < FRESH_DAYS * 86400:
        return target
    url = "https://opencellid.org/ocid/downloads"
    tmp = target.with_suffix(".part")
    # OpenCelliD allows 2 downloads per file per day and counts every request, so there is no retry here.
    response = requests.get(
        url, params={"token": _token(), "type": "full", "file": "cell_towers.csv.gz"}, stream=True, timeout=300
    )
    response.raise_for_status()
    with open(tmp, "wb") as f:
        for chunk in response.iter_content(1 << 20):
            f.write(chunk)
    with open(tmp, "rb") as f:
        magic = f.read(2)
    if magic != b"\x1f\x8b":  # an error answers 200 with a small JSON body
        message = tmp.read_bytes()[:200].decode("utf-8", "replace")
        tmp.unlink()
        raise SystemExit(f"OpenCelliD did not send the database: {message}")
    tmp.replace(target)
    return target


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--mcc", nargs="+", type=int, required=True)
    args = parser.parse_args()
    from server.db import get_db_session

    file = download()
    with get_db_session() as session:
        ensure_schema(session)
        print(f"imported {import_files([file], session, mccs=args.mcc)} towers for MCC {args.mcc}")


if __name__ == "__main__":
    main()
