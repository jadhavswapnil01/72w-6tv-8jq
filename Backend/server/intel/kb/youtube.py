"""YouTube for the knowledge base (plan section 12.2 steps 2 to 4).

Discovery spends the Data API's separate search bucket (100 calls a day) on city and place queries in English and
the local language; video details and comments cost 1 unit each from the 10,000-unit pool. Analysis sends the
public video URL to Gemini (free tier: up to 8 hours of YouTube video a day), which watches and listens and returns
facts with the second they appear at, so the app can say "watch at 3:42". Comments catch what changed since.
"""
from __future__ import annotations

import logging
import math
import os
import re
from datetime import datetime, timedelta, timezone
from typing import Optional

from sqlalchemy import func, select
from sqlalchemy.dialects.postgresql import insert
from sqlalchemy.ext.asyncio import AsyncSession

from ..cities import norm
from ..common import cache
from ..common.http import client
from ..llm import LLMError, run_json
from ..llm.run import quota_hit
from ..llm.quota import pacific_day
from ..llm.run import text_part, video_url_part
from ..models import City, Fact, KbSource, KbVideo, Place
from . import facts as facts_mod
from .skeleton import _source

logger = logging.getLogger(__name__)
API = "https://www.googleapis.com/youtube/v3"
SEARCH_PER_DAY = int(os.getenv("YOUTUBE_SEARCH_PER_DAY", "90"))          # the search bucket is 100 a day
VIDEO_SECONDS_PER_DAY = int(os.getenv("YOUTUBE_VIDEO_SECONDS_PER_DAY", str(int(7.5 * 3600))))   # Gemini: 8 h
LOCAL_WORDS = {"ta": "சுற்றுலா", "kn": "ಪ್ರವಾಸ", "ml": "യാത്ര", "hi": "घूमने की जगह", "te": "పర్యటన",
               "mr": "पर्यटन", "bn": "ভ্রমণ", "gu": "પ્રવાસ"}


def key() -> str:
    return (os.getenv("YOUTUBE_API_KEY") or "").strip()


def _iso_duration(d: str) -> int:
    m = re.match(r"P(?:(\d+)D)?T?(?:(\d+)H)?(?:(\d+)M)?(?:(\d+)S)?", d or "")
    if not m:
        return 0
    days, h, mi, se = (int(x or 0) for x in m.groups())
    return days * 86400 + h * 3600 + mi * 60 + se


async def _budget(name: str, by: int, limit: int) -> bool:
    used = await cache.incr_window(f"intel:yt:{name}:{pacific_day()}", 26 * 3600, max(1, by))
    return used <= limit           # 0 (Redis down) passes: the APIs' own limits still apply


async def _get(path: str, params: dict) -> Optional[dict]:
    if not key():
        return None
    try:
        resp = await client().get(f"{API}/{path}", params={**params, "key": key()}, timeout=20)
        if resp.status_code == 200:
            return resp.json()
        logger.info("youtube %s -> %s %s", path, resp.status_code, resp.text[:160])
    except Exception as exc:  # noqa: BLE001
        logger.info("youtube %s failed: %s", path, exc)
    return None


async def search(q: str, lang: str = "en", duration: Optional[str] = None, months: int = 24,
                 n: int = 25) -> list[str]:
    params = {"part": "snippet", "q": q, "type": "video", "maxResults": n, "regionCode": "IN",
              "relevanceLanguage": lang, "order": "relevance",
              "publishedAfter": (datetime.now(timezone.utc) - timedelta(days=30 * months)).strftime(
                  "%Y-%m-%dT%H:%M:%SZ")}
    if duration:
        params["videoDuration"] = duration

    async def fetch():
        if not await _budget("search", 1, SEARCH_PER_DAY):
            return None
        data = await _get("search", params)
        return [i["id"]["videoId"] for i in (data or {}).get("items") or [] if i.get("id", {}).get("videoId")] \
            if data else None

    return await cache.cached(cache.key("yts", params), 20 * 86400, fetch, keep=lambda v: v is not None) or []


async def details(ids: list[str]) -> list[dict]:
    out = []
    for i in range(0, len(ids), 50):
        data = await _get("videos", {"part": "snippet,contentDetails,statistics", "id": ",".join(ids[i:i + 50]),
                                     "maxResults": 50})
        for v in (data or {}).get("items") or []:
            sn, st = v.get("snippet") or {}, v.get("statistics") or {}
            out.append({
                "video_id": v["id"], "title": sn.get("title") or "", "channel": sn.get("channelTitle"),
                "channel_id": sn.get("channelId"), "description": (sn.get("description") or "")[:800],
                "published_at": sn.get("publishedAt"),
                "lang": (sn.get("defaultAudioLanguage") or sn.get("defaultLanguage") or "")[:8] or None,
                "duration_s": _iso_duration((v.get("contentDetails") or {}).get("duration")),
                "views": int(st.get("viewCount") or 0), "likes": int(st.get("likeCount") or 0),
                "comments": int(st.get("commentCount") or 0),
                "embeddable": ((v.get("status") or {}).get("embeddable", True)),
            })
    return out


def queries(city: City, places: list[Place]) -> list[tuple[str, str, Optional[str]]]:
    """(query, language, duration) in the order the search budget is spent."""
    year = datetime.now().year
    n = city.name
    q = [(f"{n} travel guide", "en", "medium"), (f"{n} things to do", "en", None), (f"{n} tourist places", "en", None),
         (f"{n} tourist scams tips", "en", None), (f"{n} food street food", "en", None),
         (f"{n} trip budget {year}", "en", "medium"), (f"{n} vlog {year}", "en", "long"),
         (f"{n} shorts travel", "en", "short")]
    local = (city.meta or {}).get("local_names") or {}
    for lang in (city.languages or [])[:2]:
        if lang in LOCAL_WORDS:
            names = local.get(lang) or [n]
            q.append((f"{names[0] if isinstance(names, list) else names} {LOCAL_WORDS[lang]}", lang, None))
    for p in places[:10]:
        q.append((f"{p.name} {n}", "en", None))
    return q


def _published(raw: Optional[str]) -> Optional[datetime]:
    try:
        return datetime.fromisoformat(raw.replace("Z", "+00:00")) if raw else None
    except ValueError:
        return None


def score(v: dict, city: City, coverage: dict[str, int], place_names: dict[str, str]) -> float:
    """Expected new information: popular enough, recent, the right length, about things we know little about."""
    title = f"{v['title']} {v.get('description', '')[:200]}".lower()
    if norm(city.name) not in norm(title) and not any(norm(a) in norm(title) for a in city.aliases or []
                                                         if len(a) > 3):
        if not any(k in norm(title) for k in place_names):
            return 0.0
    s = min(1.0, math.log10(v["views"] + 10) / 6)
    pub = _published(v.get("published_at"))
    if pub:
        months = max(0.0, (datetime.now(timezone.utc) - pub).days / 30)
        s *= 0.5 ** (months / 18)
    d = v["duration_s"]
    s *= 1.0 if 240 <= d <= 1500 else (0.8 if d <= 2700 else 0.4) if d > 180 else 0.7
    mentioned = [k for k in place_names if k in norm(title)]
    if mentioned:
        thin = min(coverage.get(place_names[k], 0) for k in mentioned)
        s *= 1.6 if thin < 5 else (1.2 if thin < 12 else 0.8)
    if any(w in title for w in ("scam", "tips", "mistakes", "avoid", "guide", "budget", "things to know")):
        s *= 1.25
    return round(s, 4)


async def discover(s: AsyncSession, city: City, max_queries: int = 12) -> dict:
    places = list((await s.execute(select(Place).where(Place.city_id == city.id, Place.category.notin_(
        ["atm", "toilets", "fuel", "pharmacy", "clinic", "hospital", "police", "information", "transport"]))
        .order_by(Place.popularity.desc()).limit(60))).scalars().all())
    coverage = dict((await s.execute(select(Fact.place_id, func.count()).where(
        Fact.city_id == city.id, Fact.status == "active").group_by(Fact.place_id))).all())
    names = {norm(p.name): p.id for p in places if len(norm(p.name)) >= 5}
    done = set((city.meta or {}).get("yt_queries_done") or [])
    ids: list[str] = []
    ran = 0
    for q, lang, dur in queries(city, places):
        tag = f"{q}|{lang}|{dur}"
        if tag in done:
            continue
        if ran >= max_queries:
            break
        ids += await search(q, lang, dur)
        done.add(tag)
        ran += 1
    city.meta = {**(city.meta or {}), "yt_queries_done": sorted(done)[-200:]}
    if not ids:
        return {"queries": ran, "found": 0}
    known = set((await s.execute(select(KbVideo.video_id).where(KbVideo.city_id == city.id))).scalars().all())
    fresh = [i for i in dict.fromkeys(ids) if i not in known]
    vids = await details(fresh)
    per_channel: dict[str, int] = dict((await s.execute(select(KbVideo.channel_id, func.count()).where(
        KbVideo.city_id == city.id).group_by(KbVideo.channel_id))).all())
    added = 0
    for v in sorted(vids, key=lambda v: -v["views"]):
        sc = score(v, city, coverage, names)
        ch = v.get("channel_id") or "?"
        status = "found"
        if sc <= 0 or v["duration_s"] > 3 * 3600 or v["duration_s"] < 20:
            status = "skipped"
        elif per_channel.get(ch, 0) >= 3:
            status, sc = "skipped", sc * 0.3
        per_channel[ch] = per_channel.get(ch, 0) + 1
        await s.execute(insert(KbVideo).values(
            city_id=city.id, video_id=v["video_id"], title=v["title"][:500], channel=v.get("channel"),
            channel_id=v.get("channel_id"), published_at=_published(v.get("published_at")),
            duration_s=v["duration_s"], views=v["views"], likes=v["likes"], lang=v.get("lang"),
            is_short=v["duration_s"] <= 180, score=sc, status=status,
            meta={"description": v.get("description", "")[:500], "comments": v.get("comments", 0)},
        ).on_conflict_do_nothing(constraint="uq_kb_video"))
        added += 1
    await s.commit()
    return {"queries": ran, "found": len(vids), "added": added}


def _mmss(at: Optional[str]) -> Optional[int]:
    if not at:
        return None
    parts = [int(x) for x in re.findall(r"\d+", at)][:3]
    if not parts:
        return None
    sec = 0
    for p in parts:
        sec = sec * 60 + p
    return sec


async def analyse(s: AsyncSession, city: City, video: KbVideo) -> dict:
    """One video into facts (Gemini watches the public URL)."""
    if not await _budget("seconds", int(video.duration_s or 0), VIDEO_SECONDS_PER_DAY):
        return {"skipped": "daily video budget used"}
    places = list((await s.execute(select(Place).where(Place.city_id == city.id))).scalars().all())
    index = facts_mod.PlaceIndex(places)
    names = [p.name for p in sorted(places, key=lambda p: -p.popularity) if p.category not in (
        "atm", "toilets", "fuel", "pharmacy", "clinic")]
    url = f"https://www.youtube.com/watch?v={video.video_id}"
    fps = 0.5 if (video.duration_s or 0) > 600 else None
    prompt = (f"Video: \"{video.title}\" by {video.channel or 'unknown'}, published "
              f"{video.published_at:%B %Y}." if video.published_at else f"Video: \"{video.title}\".")
    prompt += (" Watch and listen. Read signboards, price boards and ticket counters on screen. Give each fact the "
               "time (m:ss) where it is said or shown. Prices and timings seen in the video are as of the video date.")
    video.status = "queued"
    await s.commit()
    try:
        res = await run_json("kb_video_facts", [video_url_part(url, fps=fps), text_part(prompt)],
                             facts_mod.FactBatch, system=facts_mod.system_prompt(city, names, "video"),
                             priority="batch")
    except LLMError as exc:
        if quota_hit(exc):
            # Models busy or out of quota for today: the video waits for the next run.
            video.status = "found"
            await s.commit()
            return {"skipped": str(exc)[:160]}
        video.status, video.error = "failed", str(exc)[:300]
        await s.commit()
        return {"error": str(exc)[:160]}
    sid = await _source(s, city.id, "youtube", video.video_id, url=url, title=video.title[:300],
                        author=video.channel, published_at=video.published_at, licence="YouTube (link back)",
                        quality=0.62, meta={"duration_s": video.duration_s, "views": video.views})
    src = await s.get(KbSource, sid)
    stats = {"facts": 0, "created": 0, "merged": 0, "replaced": 0, "conflict": 0, "unplaced": 0}
    for item in res.data.facts:
        place = index.find(item.place)
        if item.place and place is None:
            stats["unplaced"] += 1
            continue
        sec = _mmss(item.at)
        cite = {"source_id": sid, "url": f"https://youtu.be/{video.video_id}" + (f"?t={sec}" if sec else ""),
                "at": item.at, "label": video.title[:120], "kind": "youtube"}
        r = await facts_mod.upsert(s, city, place, item, src, cite, facts_mod._as_of(item.as_of, video.published_at))
        stats[r] += 1
        stats["facts"] += 1
    video.status, video.facts_added, video.processed_at = "done", stats["facts"], datetime.now(timezone.utc)
    video.meta = {**(video.meta or {}), "model": res.model}
    await s.commit()
    if (video.meta or {}).get("comments", 0) >= 5:
        stats["comments"] = await comments(s, city, video, index, names)
    return stats


async def comments(s: AsyncSession, city: City, video: KbVideo, index, names: list[str]) -> int:
    """The top comments of an analysed video: corrections and updates ("now Rs 100", "closed on Mondays")."""
    data = await _get("commentThreads", {"part": "snippet", "videoId": video.video_id, "maxResults": 50,
                                         "order": "relevance", "textFormat": "plainText"})
    texts = []
    for it in (data or {}).get("items") or []:
        c = ((it.get("snippet") or {}).get("topLevelComment") or {}).get("snippet") or {}
        t = re.sub(r"\s+", " ", c.get("textDisplay") or "").strip()
        if 25 <= len(t) <= 600:
            texts.append(f"({c.get('publishedAt', '')[:10]}, {c.get('likeCount', 0)} likes) {t}")
    if len(texts) < 3:
        return 0
    try:
        res = await run_json("kb_comments_facts", "Comments under a video about " + city.name + ":\n" +
                             "\n".join(texts[:40]), facts_mod.FactBatch,
                             system=facts_mod.system_prompt(city, names, "viewer comments (only corrections, "
                                                                         "updates, prices, warnings and tips; "
                                                                         "confidence at most 0.6)"))
    except LLMError:
        return 0
    sid = await _source(s, city.id, "youtube_comment", f"c:{video.video_id}",
                        url=f"https://www.youtube.com/watch?v={video.video_id}", title=f"Comments: {video.title[:200]}",
                        licence="YouTube (link back)", quality=0.45)
    src = await s.get(KbSource, sid)
    n = 0
    for item in res.data.facts:
        place = index.find(item.place)
        if item.place and place is None:
            continue
        item.confidence = min(item.confidence, 0.6)
        await facts_mod.upsert(s, city, place, item, src, {"source_id": sid, "url": src.url, "label": "comments",
                                                           "kind": "youtube_comment"},
                               facts_mod._as_of(item.as_of, datetime.now(timezone.utc)))
        n += 1
    await s.commit()
    return n


async def process_queue(s: AsyncSession, city: City, limit: int = 4) -> list[dict]:
    rows = (await s.execute(select(KbVideo).where(KbVideo.city_id == city.id, KbVideo.status == "found")
                            .order_by(KbVideo.score.desc()).limit(limit))).scalars().all()
    out = []
    for v in rows:
        out.append({"video": v.video_id, **(await analyse(s, city, v))})
        if out[-1].get("skipped"):
            break
    return out
