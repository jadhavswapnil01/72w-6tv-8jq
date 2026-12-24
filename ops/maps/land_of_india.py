"""Makes the small drawing of the country that the app carries for pictures of a trip (assets/flex/country.json): land, lakes, rivers
and long roads of India and around it. No border of any country or state is in it.

    python ops/maps/land_of_india.py <folder with ne_10m_*.geojson> Frontend/tourist_safety/assets/flex/country.json

From Natural Earth (https://www.naturalearthdata.com, public domain), files of https://github.com/nvkelso/natural-earth-vector."""
import json
import sys
from pathlib import Path

from shapely import make_valid
from shapely.geometry import box, shape
from shapely.ops import linemerge, unary_union

AROUND = box(66.0, 5.0, 99.5, 37.5)
BEYOND = box(25.0, -20.0, 140.0, 64.0)                  # only rough land: a tall picture of a trip in the north sees far
STEP = 1000                                             # a thousandth of a degree, about a hundred metres


def read(folder: Path, theme: str, within=AROUND):
    for f in json.loads((folder / f"ne_10m_{theme}.geojson").read_text(encoding="utf-8"))["features"]:
        if f["geometry"] and (g := shape(f["geometry"])).intersects(within):
            yield f["properties"], make_valid(g).intersection(within)


def parts(g) -> list:
    return [] if g.is_empty else [p for x in g.geoms for p in parts(x)] if hasattr(g, "geoms") else [g]


def packed(points) -> str:
    """Google's polyline form with three digits, lat before lng."""
    out, la, lo = [], 0, 0
    for x, y in points:
        a, o = round(y * STEP), round(x * STEP)
        for d in (a - la, o - lo):
            v = ~(d << 1) if d < 0 else d << 1
            while v >= 0x20:
                out.append(chr((0x20 | (v & 0x1F)) + 63))
                v >>= 5
            out.append(chr(v + 63))
        la, lo = a, o
    return "".join(out)


def areas(theme: str, folder: Path, finer: float, least: float, within=AROUND) -> list[list[str]]:
    whole = unary_union([g for _, g in read(folder, theme, within)]).simplify(finer)
    return [[packed(p.exterior.coords), *(packed(h.coords) for h in p.interiors if box(*h.bounds).area > least)]
            for p in parts(whole) if p.geom_type == "Polygon" and p.area > least]


def lines(theme: str, folder: Path, finer: float, ranks: dict[int, int]) -> list[list]:
    out = []
    for level in sorted(set(ranks.values())):
        got = [g for p, g in read(folder, theme) if ranks.get(int(p.get("scalerank") or 99)) == level]
        flat = [x for g in got for x in parts(g) if x.geom_type == "LineString"]
        out += [[level, packed(x.simplify(finer).coords)] for x in parts(linemerge(flat)) if x.length > 0.08]
    return out


def main(folder: Path, target: Path) -> None:
    made = {
        # The two overlap a little, so that no line shows where they meet.
        "land": areas("land", folder, 0.05, 0.12, BEYOND.difference(AROUND.buffer(-0.2))) + areas("land", folder, 0.004, 0.0006),
        "lakes": areas("lakes", folder, 0.003, 0.0012),
        "rivers": lines("rivers_lake_centerlines", folder, 0.004, {**dict.fromkeys(range(0, 5), 1), **dict.fromkeys(range(5, 8), 2), 8: 3, 9: 3}),
        "roads": lines("roads", folder, 0.004, {3: 1, 4: 2, 5: 3}),
    }
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(json.dumps(made, separators=(",", ":")), encoding="utf-8")
    print({k: len(v) for k, v in made.items()}, target.stat().st_size, "bytes")


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2]))
