"""Names of India's sights, stations, beaches, markets ... in fourteen languages, from Wikidata (CC0), for teaching the
Reader which words are the name of a place.

    python training/towns/fetch_sights.py           writes training/out/data/sights.tsv
"""
import json
import re
import sys
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

LANG = ["en", "hi", "mr", "ta", "te", "kn", "ml", "bn", "gu", "pa", "or", "ur"]
# kind of place: (its number on Wikidata, from how many Wikipedias it has to be known)
KINDS = {"temple": ("Q44539 Q842402 Q5393308", 3), "mosque": ("Q32815", 3), "church": ("Q16970 Q2977 Q163687", 3),
         "monastery": ("Q44613", 3), "palace": ("Q16560", 2), "fort": ("Q1785071 Q57821 Q23413", 2),
         "tomb": ("Q162875 Q381885", 3), "monument": ("Q4989906", 3), "old site": ("Q839954", 4),
         "museum": ("Q33506 Q207694", 3), "beach": ("Q40080", 2), "waterfall": ("Q34038", 2), "lake": ("Q23397 Q131681", 3),
         "dam": ("Q12323", 4), "national park": ("Q46169", 3), "park": ("Q22698 Q1107656 Q167346", 2), "zoo": ("Q43501", 2),
         "cave": ("Q35509", 2), "hill": ("Q54050 Q8502", 5), "pass": ("Q133056", 3), "station": ("Q55488", 6),
         "metro": ("Q928830", 3), "airport": ("Q1248784", 6), "lighthouse": ("Q39715", 2), "bridge": ("Q12280", 3),
         "market": ("Q330284 Q11315", 2), "attraction": ("Q570116", 2), "hospital": ("Q16917", 3)}


def ask(query: str) -> list[dict]:
    r = urllib.request.Request("https://query.wikidata.org/sparql", data=urllib.parse.urlencode({"query": query}).encode(),
                               headers={"User-Agent": "towns-table/1.0", "Accept": "application/sparql-results+json"})
    for wait in (5, 20, 0):
        try:
            return json.load(urllib.request.urlopen(r, timeout=60))["results"]["bindings"]
        except (OSError, ValueError) as e:
            if not wait:
                print("   gave up:", str(e)[:80], flush=True)
                return []
            time.sleep(wait)
    return []


def of_kind(item: tuple[str, tuple[str, int]]) -> list[tuple[str, int, str]]:
    kind, (numbers, known) = item
    found = ask(f"SELECT ?i ?n WHERE {{ VALUES ?k {{ {' '.join('wd:' + q for q in numbers.split())} }} ?i wdt:P31 ?k; "
                f"wdt:P17 wd:Q668; wikibase:sitelinks ?n. FILTER(?n >= {known}) }}")
    print(f"  {kind}: {len(found)}", flush=True)
    return [(x["i"]["value"].rsplit("/", 1)[1], int(x["n"]["value"]), kind) for x in found]


def names_of(ids: list[str]) -> list[dict]:
    return ask(f"SELECT ?i ?l WHERE {{ VALUES ?i {{ {' '.join('wd:' + q for q in ids)} }} ?i rdfs:label ?l. "
               f"FILTER(LANG(?l) IN ({', '.join(repr(g) for g in LANG)})) }}")


def main() -> None:
    with ThreadPoolExecutor(3) as pool:
        places: dict[str, tuple[int, str]] = {}
        for found in pool.map(of_kind, KINDS.items()):
            for q, n, kind in found:
                places.setdefault(q, (n, kind))
        ids = sorted(places, key=lambda q: -places[q][0])
        names: dict[str, dict[str, str]] = {}
        for found in pool.map(names_of, [ids[i:i + 250] for i in range(0, len(ids), 250)]):
            for x in found:
                names.setdefault(x["i"]["value"].rsplit("/", 1)[1], {})[x["l"]["xml:lang"]] = x["l"]["value"]
    lines, seen = [], set()
    for q in ids:
        own = {g: re.sub(r"\s*[(,].*$", "", n).strip() for g, n in names.get(q, {}).items()}       # "Red Fort, Delhi"
        own = {g: n for g, n in own.items() if 3 <= len(n) <= 40 and "\t" not in n}
        if "en" in own and own["en"].isascii() and own["en"].lower() not in seen:
            seen.add(own["en"].lower())
            lines.append("\t".join([places[q][1], *(own.get(g, "") for g in LANG)]))
    out = Path(__file__).resolve().parent.parent / "out" / "data" / "sights.tsv"
    out.write_text("# Sights, stations, markets ... of India and their names, best known first, from Wikidata (CC0): towns/fetch_sights.py\n"
                   "# kind\t" + "\t".join(LANG) + "\n" + "\n".join(lines) + "\n", encoding="utf-8", newline="\n")
    print(len(lines), "places;", " ".join(f"{g} {sum(bool(x.split(chr(9))[i + 1]) for x in lines)}" for i, g in enumerate(LANG)))


if __name__ == "__main__":
    sys.stdout.reconfigure(encoding="utf-8")
    main()
