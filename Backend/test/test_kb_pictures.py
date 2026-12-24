"""Free pictures of sights: only ones that may be shown, small on our own server, always with whoever took them."""
import io
import os
from datetime import datetime, timedelta, timezone
from types import SimpleNamespace as N

import pytest
from PIL import Image
from sqlalchemy import delete, select

from server.intel.chat import blocks, day_plan
from server.intel.kb import build, export, pictures
from server.intel.kb.skeleton import merge_wikivoyage
from server.intel.kb.wikitext import listings


def meta(artist='<a href="//commons.wikimedia.org/wiki/User:Asha_K" title="User:Asha K">Asha K</a>', licence="CC BY-SA 4.0",
         url="https://creativecommons.org/licenses/by-sa/4.0", date="2016-06-26 19:05:41", **more):
    said = {"Artist": artist, "LicenseShortName": licence, "LicenseUrl": url, "DateTimeOriginal": date, **more}
    return {k: {"value": v} for k, v in said.items() if v is not None}


def test_whoever_took_it_and_the_licence_in_plain_words():
    assert pictures.credit(meta()) == {"by": "Asha K", "licence": "CC BY-SA 4.0", "licence_url": "https://creativecommons.org/licenses/by-sa/4.0"}
    assert pictures.credit(meta(artist="<bdi>Ravi &amp; Co</bdi>\n (<a href='x'>talk</a>)"))["by"] == "Ravi & Co"
    assert pictures.credit(meta(artist="Unknown authorUnknown author"))["by"] == "Unknown author"
    assert pictures.credit(meta(artist=None, licence="Public domain", url=None)) == {"by": "Wikimedia Commons", "licence": "Public domain", "licence_url": None}
    assert len(pictures.credit(meta(artist="A very long name " * 20))["by"]) <= 80


@pytest.mark.parametrize("why,m", [
    ("the whole licence text would have to stand beside it", meta(licence="GFDL", url="http://www.gnu.org/copyleft/fdl.html")),
    ("nobody says what is allowed", meta(licence=None)), ("a picture from another time", meta(date="1961")),
    ("a picture from another time", meta(date="Taken circa 1880"))])
def test_what_is_not_shown(why, m):
    assert pictures.credit(m) is None, why


def photo(w, h, *, grey=False, form="JPEG", turned=None):
    im = Image.new("RGB", (w, h), (120, 120, 120) if grey else (30, 90, 160))
    im.paste((40, 40, 40) if grey else (190, 120, 40), (0, h // 2, w, h))
    out = io.BytesIO()
    exif = Image.Exif()
    if turned:
        exif[274] = turned
    im.save(out, form, exif=exif)
    return out.getvalue()


def test_a_picture_is_kept_in_two_small_sizes():
    large, small, ratio = pictures.make(photo(2400, 1600))
    a, b = Image.open(io.BytesIO(large)), Image.open(io.BytesIO(small))
    assert (a.format, a.size, b.format, b.size) == ("WEBP", (960, 640), "WEBP", (480, 360)) and ratio == 1.5
    tall = pictures.make(photo(1000, 1600))
    assert Image.open(io.BytesIO(tall[0])).size == (600, 960) and Image.open(io.BytesIO(tall[1])).size == (480, 360)
    lying = pictures.make(photo(1200, 800, turned=6))                     # the camera was held upright
    assert Image.open(io.BytesIO(lying[0])).size == (640, 960)
    assert not Image.open(io.BytesIO(lying[0])).getexif()


@pytest.mark.parametrize("raw", [photo(2000, 1400, grey=True), photo(300, 460), photo(3000, 250), b"<html>Not found</html>", b""])
def test_grey_tiny_and_broken_ones_are_none(raw):
    assert pictures.make(raw) is None


@pytest.mark.asyncio
async def test_the_best_known_sights_get_theirs_once_and_a_refusal_ends_the_round(monkeypatch, tmp_path):
    from server.intel import db
    from server.intel.cities import upsert
    from server.intel.models import City, Place

    asked, loaded, refuse = [], [], []

    async def entities(numbers):
        return {q: {"title": None, "lat": 1.0, "lng": 1.0, "file": {"Q1": "Wada.jpg", "Q2": "Old.jpg", "Q3": None, "Q4": "Hill.jpg"}[q]} for q in numbers}

    async def describe(files):
        asked.extend(files)
        return {f: {"url": f"https://upload.example/{f}", "page": f"https://commons.wikimedia.org/wiki/File:{f}",
                    "meta": meta(date="1910") if f == "Old.jpg" else meta()} for f in files}

    async def load(url):
        if refuse:
            raise pictures.Refused(3600)
        loaded.append(url)
        return photo(1600, 1200)

    async def no_rest():
        return False

    rested = []

    async def rest(seconds):
        rested.append(seconds)

    monkeypatch.setattr(pictures, "DIR", str(tmp_path))
    monkeypatch.setattr(pictures, "PAUSE_S", 0)
    monkeypatch.setattr(pictures.wiki, "entities", entities)
    for name, fake in (("_describe", describe), ("_load", load), ("_resting", no_rest), ("_rest", rest)):
        monkeypatch.setattr(pictures, name, fake)
    async with db.session() as s:
        try:
            town = await upsert(s, {"key": "test:pictures", "name": "Pune", "lat": 18.52, "lng": 73.85}, None)
            await s.flush()
            tid = town.id
            row = lambda name, q, fame, **k: Place(city_id=tid, name=name, category=k.pop("category", "heritage"), lat=18.5, lng=73.8, wikidata_qid=q, popularity=fame, details={}, **k)
            s.add_all([row("Wada", "Q1", 0.9), row("Old one", "Q2", 0.8), row("No picture", "Q3", 0.7), row("Hospital", "Q4", 0.95, category="hospital"),
                       row("Left the guide", "Q4", 0.6, status="gone"), row("The hill", "Q4", 0.5), row("The same hill", "Q4", 0.4), row("No number", None, 0.99)])
            await s.commit()

            out = await pictures.find(s, town)
            assert out == {"found": 2, "none": 1, "left": 0}
            s.expire_all()
            rows = {p.name: p for p in (await s.execute(select(Place).where(Place.city_id == tid))).scalars()}
            got = pictures.shown(rows["Wada"])
            assert got == {"url": got["url"], "small": got["url"].replace(".webp", "-s.webp"), "by": "Asha K", "licence": "CC BY-SA 4.0",
                           "link": "https://commons.wikimedia.org/wiki/File:Wada.jpg", "ratio": 1.33}
            assert got["url"].startswith("/v2/guide/pictures/")
            for u in (got["url"], got["small"]):
                assert pictures.path(u.rsplit("/", 1)[-1]).is_file()
            assert pictures.shown(rows["The hill"]) and not any(pictures.shown(rows[n]) for n in ("Old one", "No picture", "Hospital", "The same hill", "No number"))
            assert asked == ["Wada.jpg", "Old.jpg", "Hill.jpg"] and len(loaded) == 2

            pack = await export.pack_data(s, await s.get(City, tid))                         # the guide a phone downloads
            assert {p["name"]: p["picture"] for p in pack["places"] if p["picture"]} == {n: pictures.shown(rows[n]) for n in ("Wada", "The hill")}
            assert any("Wikimedia Commons" in line for line in pack["attribution"])

            town = await s.get(City, tid)
            assert await pictures.find(s, town) == {"found": 0, "none": 0, "left": 0} and len(asked) == 3      # nothing is asked twice

            old = (datetime.now(timezone.utc) - timedelta(days=pictures.KEEP_DAYS + 1)).isoformat()
            wada = await s.get(Place, rows["Wada"].id)
            wada.details = {**wada.details, "picture": {**wada.details["picture"], "at": old}}
            await s.commit()
            refuse.append(True)
            assert await pictures.find(s, town) == {"found": 0, "none": 0, "left": 1} and rested == [3600]
            assert pictures.shown(await s.get(Place, wada.id))["by"] == "Asha K"                               # the old one stays
        finally:
            await s.rollback()
            await s.execute(delete(City).where(City.key == "test:pictures"))
            await s.commit()


@pytest.mark.parametrize("name", ["../../etc/passwd", "0123456789abcdef.png", "0123456789abcdef-x.webp", "0123456789ABCDEF.webp", "a.webp", ""])
def test_only_our_own_names_are_served(name, tmp_path, monkeypatch):
    monkeypatch.setattr(pictures, "DIR", str(tmp_path))
    assert pictures.path(name) is None


def test_a_listing_and_the_map_name_pictures_too():
    text = "==See==\n* {{see\n| name=Hemakuta Hill temples | lat=15.33 | long=76.45 | image=Group of Temples on the Hemakuta hill.JPG\n| content=Old.}}\n"
    hill = merge_wikivoyage([], list(listings(text)), N(name="Hampi", aliases=[]))[0]
    assert hill["details"]["wikivoyage"]["image"] == "Group of Temples on the Hemakuta hill.JPG"
    p = N(wikidata_qid="Q1", details={**hill["details"], "wikimedia_commons": "File:Aroor_Church.jpg"})
    assert pictures._files(p, {"Q1": {"file": "Own.jpg"}}) == ["Own.jpg", "Group of Temples on the Hemakuta hill.JPG", "Aroor Church.jpg"]
    assert pictures._file("https://commons.wikimedia.org/wiki/File:Banaras_railwaystation%209.jpg") == "Banaras railwaystation 9.jpg"
    assert [pictures._file(x) for x in ("Category:Kerala Museum", "https://lh3.example/p/A.jpg", "Sound.ogg", "Plan.svg", None)] == [None] * 5


def test_when_a_town_gets_its_pictures():
    ago = lambda days: (datetime.now(timezone.utc) - timedelta(days=days)).isoformat()
    town = lambda **m: N(kb_status="ready", meta={"kb_skeleton_at": ago(3), "kb_text_facts_at": ago(2), "kb_essentials": {}, "kb_rules": build.RULES,
                                                  "kb_discover_at": ago(1), **m})
    assert "pictures" in build.stages_due(town())
    assert "pictures" not in build.stages_due(town(kb_pictures_at=ago(1)))
    assert "pictures" in build.stages_due(town(kb_pictures_at=ago(5)))                          # the map was read again since
    assert "pictures" in build.stages_due(town(kb_pictures_at=ago(1.1), kb_pictures_left=4))      # Commons asked for a day's rest
    assert "pictures" not in build.stages_due(town(kb_pictures_at=ago(0.5), kb_pictures_left=4))


OURS = {"url": "/v2/guide/pictures/0123456789abcdef.webp", "small": "/v2/guide/pictures/0123456789abcdef-s.webp", "by": "Asha K", "licence": "CC BY-SA 4.0",
        "link": "https://commons.wikimedia.org/wiki/File:Wada.jpg", "ratio": 1.33}


def test_the_cards_of_the_chat_carry_it():
    p = N(id=5, name="Wada", category="heritage", lat=18.5, lng=73.8, summary="A fort", details={"picture": {
        "id": "0123456789abcdef", "by": "Asha K", "licence": "CC BY-SA 4.0", "page": OURS["link"], "ratio": 1.33}})
    assert blocks.place_card(p)["picture"] == OURS == blocks.tour_card(p, None)["picture"]
    assert "picture" not in blocks.place_card(N(**{**vars(p), "details": {}}))


def test_a_changed_day_card_brings_back_only_pictures_of_ours():
    row = {"key": "p5", "start": "09:00", "end": "10:00", "name": "Wada"}
    card = lambda **more: {"type": "day_timeline", "date": "2026-12-25", "stops": [{**row, **more}]}
    assert day_plan.clean(card(picture=OURS))["stops"][0]["picture"] == OURS
    for wrong in ({**OURS, "small": "https://elsewhere.example/x.webp"}, {**OURS, "url": "/v2/guide/pictures/../../x"}, "x", {"by": "Asha K"}):
        assert "picture" not in day_plan.clean(card(picture=wrong))["stops"][0]
    assert "link" not in day_plan.clean(card(picture={**OURS, "link": "javascript:alert(1)"}))["stops"][0]["picture"]


@pytest.mark.asyncio
async def test_the_address_is_open_and_kept_for_good(tmp_path, monkeypatch):
    from fastapi import HTTPException

    from server.routers import tour_v2
    monkeypatch.setattr(pictures, "DIR", str(tmp_path))
    name = pictures._keep(b"large", b"small")
    got = await tour_v2.picture(f"{name}-s.webp")
    assert got.media_type == "image/webp" and "immutable" in got.headers["cache-control"] and open(got.path, "rb").read() == b"small"
    with pytest.raises(HTTPException) as no:
        await tour_v2.picture("ffffffffffffffff.webp")
    assert no.value.status_code == 404


@pytest.mark.asyncio
async def test_files_no_place_shows_any_more_go(tmp_path, monkeypatch):
    from server.intel import db
    from server.intel.cities import upsert
    from server.intel.models import City, Place
    monkeypatch.setattr(pictures, "DIR", str(tmp_path))
    shown, over, new = (pictures._keep(b, b"small") for b in (b"shown", b"over", b"new"))
    (tmp_path / "notes.txt").write_text("not a picture")
    long_ago = datetime.now().timestamp() - 3 * 86400
    for f in tmp_path.iterdir():
        if not f.name.startswith(new):
            os.utime(f, (long_ago, long_ago))
    async with db.session() as s:
        try:
            town = await upsert(s, {"key": "test:pictures", "name": "Testnagar", "lat": 10.0, "lng": 70.0}, None)
            await s.flush()
            s.add(Place(city_id=town.id, name="City Palace", category="heritage", lat=10.0, lng=70.0, details={"picture": {"id": shown}}))
            await s.commit()
            assert await pictures.tidy() == 2
            assert {f.name for f in tmp_path.iterdir()} == {f"{n}{end}.webp" for n in (shown, new) for end in ("", "-s")} | {"notes.txt"}
        finally:
            await s.rollback()
            await s.execute(delete(City).where(City.key == "test:pictures"))
            await s.commit()


def test_a_place_without_one_has_none():
    assert pictures.shown(N(details=None)) is None and pictures.shown(N(details={"picture": {"none": True, "at": "x"}})) is None


@pytest.mark.asyncio
async def test_a_place_on_the_map_finds_its_sight():
    """By its name around that point, or by its number; never a sight of the same name in another street, nor one without a picture."""
    from server.intel import db
    from server.intel.cities import upsert
    from server.intel.models import City, Place

    def one(name, lat, lng, fame=0.5, picture=True, **k):
        kept = {"id": f"{abs(hash(name)):016x}"[:16], "by": "Asha K", "licence": "CC0", "page": "https://commons.wikimedia.org/wiki/File:A.jpg", "ratio": 1.5}
        return Place(city_id=tid, name=name, category=k.pop("category", "heritage"), lat=lat, lng=lng, popularity=fame, details={"picture": kept} if picture else {}, **k)

    async with db.session() as s:
        try:
            town = await upsert(s, {"key": "test:pictures", "name": "Testnagar", "lat": 10.0, "lng": 70.0}, None)
            await s.flush()
            tid = town.id
            s.add_all([one("City Palace", 10.0, 70.0), one("Bagore ki Haveli", 10.004, 70.0, aliases=["Bagore Haveli Museum"]),
                       one("Hanuman Temple", 10.01, 70.0), one("Lake Garden", 10.02, 70.0, picture=False), one("Old Fort", 10.03, 70.0, status="gone"),
                       one("Clock Tower", 10.0, 70.004, google_place_id="g-tower")])
            await s.commit()
            byname = {p.name: p for p in (await s.execute(select(Place).where(Place.city_id == tid))).scalars()}

            async def found(name, lat, lng, **k):
                p = await pictures.sight(s, name, lat, lng, **k)
                return p and p.name

            assert await found("City Palace, Testnagar", 10.001, 70.0) == "City Palace"
            assert await found("Bagore Haveli Museum", 10.0035, 70.0) == "Bagore ki Haveli"
            assert await found("City Palace", 10.2, 70.0) is None                                   # another town's
            assert await found("Hanuman Temple", 10.017, 70.0) is None                              # another street's
            assert await found("Jagdish Temple", 10.0, 70.0) is None
            assert await found("Lake Garden", 10.02, 70.0) is None and await found("Old Fort", 10.03, 70.0) is None
            assert await found("Whatever", 0.0, 0.0, place_id=byname["City Palace"].id) == "City Palace"
            assert await found("City Palace", 10.0, 70.0, place_id=byname["Lake Garden"].id) == "City Palace"
            assert await found("Ghanta Ghar", 10.0, 70.004) is None                                 # called otherwise on Google's map:
            assert await found("Ghanta Ghar", 10.0, 70.004, google_id="g-tower") == "Clock Tower"   # its number there tells
        finally:
            await s.rollback()
            await s.execute(delete(City).where(City.key == "test:pictures"))
            await s.commit()
