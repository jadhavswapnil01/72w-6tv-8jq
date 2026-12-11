"""Cell packs.

    docker exec -w /app dtid_backend python -m pytest test/test_cell_packs.py -q
"""
import hashlib

from server.cells.packs import build_pack, geohash, key64, parse_pack

PUNE = (18.5204, 73.8567)


def test_geohash_known_vector():
    assert geohash(57.64911, 10.40744, 11) == "u4pruydqqvj"


def test_key64_stable():
    key = "lte:404:22:65010:63461449"
    assert key64(key) == int.from_bytes(hashlib.sha256(key.encode()).digest()[:8], "big")


def test_round_trip():
    tile = geohash(*PUNE, 4)
    cells = [{"key": "lte:404:22:65010:63461449", "lat": PUNE[0], "lon": PUNE[1], "accuracy_m": 1200}]
    locs = [{"name": "Shivajinagar", "district": "Pune", "lat": 18.53, "lon": 73.85, "population": 5000}]
    tac = [{"key": "tac:lte:404:22:65010", "lat": 18.52, "lon": 73.86, "accuracy_m": 8000}]
    out = parse_pack(build_pack(tile, cells, locs, tac, version=3))
    assert out["tile"] == tile and out["version"] == 3
    assert [(c["key64"], c["radius_m"]) for c in out["cells"]] == [(key64(cells[0]["key"]), 1200), (key64(tac[0]["key"]), 8000)]
    assert out["cells"][0]["lat"] == 18.5204
    assert out["localities"] == [{"lat": 18.53, "lon": 73.85, "population": 5000, "name": "Shivajinagar", "district": "Pune"}]


def test_tile_filter():
    tile = geohash(*PUNE, 4)
    inside = {"key": "a", "lat": PUNE[0], "lon": PUNE[1], "accuracy_m": 500}
    outside = {"key": "b", "lat": 28.61, "lon": 77.20, "accuracy_m": 500}  # Delhi
    assert len(parse_pack(build_pack(tile, [inside, outside], [], []))["cells"]) == 1
