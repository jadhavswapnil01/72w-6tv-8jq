"""Imports India's populated places from GeoNames into `localities` (cell packs, spec §5.4).

    docker exec -w /app dtid_backend python -m scripts.import_geonames

Feature class P with population >= 500, or any PPLA*/PPLC (administrative seats). Source:
https://download.geonames.org/export/dump/IN.zip (CC BY 4.0).
"""
from __future__ import annotations

import io
import zipfile
from pathlib import Path
from typing import Iterable, Iterator

URL = "https://download.geonames.org/export/dump/IN.zip"
DATA_DIR = Path(__file__).resolve().parent.parent / "data" / "geonames"


def parse_rows(lines: Iterable[str]) -> Iterator[dict]:
    """GeoNames dump rows (tab separated) worth keeping."""
    for line in lines:
        f = line.rstrip("\n").split("\t")
        if len(f) < 15 or f[6] != "P":
            continue
        code, population = f[7], int(f[14] or 0)
        if not (population >= 500 or code.startswith("PPLA") or code == "PPLC"):
            continue
        yield {"id": int(f[0]), "name": f[1], "lat": float(f[4]), "lon": float(f[5]), "admin1": f[10], "admin2": f[11],
               "population": population, "feature": code}


def main() -> None:
    import requests
    from sqlalchemy import text

    from server.db import get_db_session

    DATA_DIR.mkdir(parents=True, exist_ok=True)
    zip_path = DATA_DIR / "IN.zip"
    if not zip_path.exists():
        r = requests.get(URL, timeout=120)
        r.raise_for_status()
        zip_path.write_bytes(r.content)
    with zipfile.ZipFile(zip_path) as z, z.open("IN.txt") as raw:
        rows = list(parse_rows(io.TextIOWrapper(raw, encoding="utf-8")))
    sql = text(
        "INSERT INTO localities (id, name, lat, lon, admin1, admin2, population, feature) "
        "VALUES (:id, :name, :lat, :lon, :admin1, :admin2, :population, :feature) "
        "ON DUPLICATE KEY UPDATE name=VALUES(name), lat=VALUES(lat), lon=VALUES(lon), admin1=VALUES(admin1), "
        "admin2=VALUES(admin2), population=VALUES(population), feature=VALUES(feature)"
    )
    with get_db_session() as session:
        for i in range(0, len(rows), 2000):
            session.execute(sql, rows[i:i + 2000])
    print(f"imported {len(rows)} localities")


if __name__ == "__main__":
    main()
