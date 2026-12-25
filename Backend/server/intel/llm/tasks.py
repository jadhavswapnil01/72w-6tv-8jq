"""Task registry: every model decision in Saarthi, its model chain (cheapest first), limits and cache.

Free-tier roles (plan section 4.1): Gemma 4 does the volume (30 a minute, 14,400 a day, but only 16,000 tokens a
minute), Flash-Lite takes images, video and long inputs (500 a day), Flash the hardest few (20 a day).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from typing import Optional

SMALL = ["gemma-4-26b-a4b-it", "gemma-4-31b-it"]
LITE = ["gemini-3.5-flash-lite", "gemini-3.1-flash-lite", "gemini-2.5-flash-lite"]
# By how often they answer when Google is busy. In the judged runs of 23 December 2026: 57 and 34 answers for the first
# two; 3.6 wrote 7 and refused 28 times ("high demand"), 3.8 refused 11 times and hung 12 times for up to 40 s.
FLASH = ["gemini-4-hydrogen", "gemini-3-flash-preview", "gemini-3.6-flash", "gemini-3.8-flash"]


@dataclass(frozen=True)
class TaskSpec:
    models: list[str]
    max_tokens: int = 1024
    temperature: float = 0.2
    priority: str = "batch"             # batch | interactive (interactive may use the whole free window)
    thinking: str = "off"               # off | low | medium | high
    day_share: float = 1.0              # of a scarce model's day (Flash: 20 calls a key); the rest is left to others
    cache_ttl: int = 0                  # seconds; exact-input cache
    escalate_below: Optional[float] = None   # confidence under which the next model checks once
    daily_limit: int = 0                # calls a day for this task (0 = only the model quotas)
    timeout_s: float = 45.0
    # Interactive: a model that shows no sign of life for [hedge_s] gets the next one beside it (nine of ten whole answers are written
    # within 2.2 s, the first look within 1.2, measured on the server on 26 December 2026); when nobody has written a
    # word after [words_s], one of the [sure] models, quick and seldom full, is asked too.
    hedge_s: float = 0
    words_s: float = 0
    sure: tuple[str, ...] = tuple(LITE[:2])
    media_resolution: Optional[str] = None
    safety_off: bool = False            # news about crime and violence must not be blocked as "harmful"
    version: str = "1"
    notes: str = ""
    extra: dict = field(default_factory=dict)


TASKS: dict[str, TaskSpec] = {
    # ---- signals and zones -------------------------------------------------------------------------------
    "extract_signals": TaskSpec(SMALL + LITE[:2], max_tokens=6000, cache_ttl=7 * 86400, escalate_below=None,
                                safety_off=True, timeout_s=90, version="4",
                                notes="batched: 8-15 news items in, signals out"),
    # The order as measured on 24 December 2026 (test/worth_stories.json): Flash-Lite judged every story, Gemma hardly answered.
    "event_worth": TaskSpec(LITE[:2] + SMALL[1:], max_tokens=4000, temperature=0.0, cache_ttl=7 * 86400, safety_off=True,
                            timeout_s=90, version="2", notes="ten news events in, what each one is out (signals/reading.py)"),
    "official_alert": TaskSpec(SMALL + LITE[:1], max_tokens=1200, cache_ttl=3 * 86400, safety_off=True),
    "resolve_place": TaskSpec(SMALL, max_tokens=500, cache_ttl=30 * 86400),
    # Measured on 24 December 2026 on 120 pairs (test/same_stories.json): 3.5 has 111 right and joins 5 wrongly, 3.1 104 and 4, the
    # words of the stories alone 67 and 11; Gemma did not answer once.
    "same_event": TaskSpec(LITE[:2], max_tokens=1500, temperature=0.0, cache_ttl=7 * 86400, safety_off=True, timeout_s=60, version="3", notes="eight new stories in, the earlier one each belongs to (signals/close_calls.py)"),
    "zone_copy": TaskSpec(SMALL, max_tokens=700, cache_ttl=86400, safety_off=True),
    "verdict": TaskSpec(FLASH + LITE, max_tokens=1500, thinking="high", priority="batch", daily_limit=12,
                        safety_off=True, timeout_s=90),
    "price_norms": TaskSpec(SMALL + LITE[:1], max_tokens=1200, temperature=0.1, priority="interactive",
                            cache_ttl=30 * 86400, timeout_s=25),
    "incident_score": TaskSpec(SMALL + LITE[:1], max_tokens=300, temperature=0.1, priority="interactive",
                               cache_ttl=7 * 86400, safety_off=True, timeout_s=20),
    "report_check": TaskSpec(LITE + SMALL, max_tokens=800, safety_off=True, priority="interactive"),
    # The research agent (plan section 9): Gemma judges most checks; Flash ("verdict") the severe ones.
    "investigate_verdict": TaskSpec(["gemma-4-31b-it", "gemma-4-26b-a4b-it"] + LITE[:1], max_tokens=4000,
                                    thinking="high", daily_limit=200, safety_off=True, timeout_s=120),
    # Google Search grounding is free only on Gemini 2.x (1,500 a day), and 2.5 Flash-Lite allows 20 calls a day.
    "grounded_check": TaskSpec(["gemini-2.5-flash-lite"], max_tokens=1200, daily_limit=12, safety_off=True,
                               timeout_s=60, notes="search-grounded answer for a severe unclear event"),

    # ---- knowledge base ----------------------------------------------------------------------------------
    "kb_text_facts": TaskSpec(SMALL + LITE[:2], max_tokens=7000, cache_ttl=30 * 86400, timeout_s=120,
                              version="2", notes="wiki / web text to facts"),
    "kb_video_facts": TaskSpec(LITE + FLASH[:2], max_tokens=8000, cache_ttl=60 * 86400, timeout_s=240,
                               media_resolution="MEDIA_RESOLUTION_LOW", daily_limit=150, version="2",
                               notes="YouTube URL in, facts with timestamps out"),
    "kb_comments_facts": TaskSpec(SMALL + LITE[:1], max_tokens=3000, cache_ttl=30 * 86400, timeout_s=90),
    "kb_conflict": TaskSpec(SMALL + LITE[:1], max_tokens=600, cache_ttl=7 * 86400),
    "kb_guide": TaskSpec(SMALL + LITE[:2], max_tokens=4000, temperature=0.4, cache_ttl=7 * 86400, timeout_s=120,
                         version="3"),
    "kb_place_card": TaskSpec(SMALL + LITE[:1], max_tokens=900, temperature=0.3, cache_ttl=7 * 86400,
                              version="2"),
    # What somebody wrote about themselves on "What Saarthi thinks you like" (me/likes.py).
    "taste_said": TaskSpec(LITE[:2] + SMALL, max_tokens=700, temperature=0.0, timeout_s=8, priority="interactive"),
    # What people go to a sight for (kb/serves.py), forty sights to a question.
    # On 245 sights marked by hand 3.1 is right in 83 % of what it says and finds 74 %, 3.5 in 75 % and 75 %, words alone 92 % and 55 %.
    "kb_serves": TaskSpec([LITE[1], LITE[0]] + SMALL, max_tokens=3500, temperature=0.0, cache_ttl=30 * 86400, timeout_s=90),
    # Offers for a day out on a page of the web, and on a poster somebody photographed (plans/read.py).
    "plan_offers": TaskSpec(LITE[:2] + SMALL[1:], max_tokens=6000, temperature=0.0, cache_ttl=20 * 86400, timeout_s=90),
    # Which photos of a trip tell it, and in which order, from words about them (flex/director.py). Somebody waits, but gladly: the
    # better writer is asked first (12 to 17 s), and most of its day stays with the chat.
    "flex_plan": TaskSpec(FLASH[:1] + LITE[:2] + SMALL[1:], max_tokens=2500, temperature=0.6, priority="interactive", cache_ttl=0, day_share=0.4, timeout_s=28),
    "plan_poster": TaskSpec(LITE[:2] + FLASH[:1], max_tokens=4000, temperature=0.0, priority="interactive", timeout_s=60),
    "kb_essentials": TaskSpec(SMALL + LITE[:1], max_tokens=2200, temperature=0.3, cache_ttl=7 * 86400,
                              timeout_s=90),
    "kb_arrival": TaskSpec(SMALL + LITE[:1], max_tokens=1600, temperature=0.3, cache_ttl=7 * 86400,
                           timeout_s=90, version="1"),
    # A guided tour of one place: long, careful writing from sources; Flash-Lite first, Gemma when it is busy.
    "kb_tour": TaskSpec(LITE[:2] + SMALL, max_tokens=5000, temperature=0.5, cache_ttl=30 * 86400, timeout_s=90,
                        daily_limit=120, version="1"),
    "kb_answer": TaskSpec(SMALL + LITE, max_tokens=1200, temperature=0.3, priority="interactive",
                          cache_ttl=6 * 3600, timeout_s=40),

    # ---- chat ----------------------------------------------------------------------------------------------
    # Three lanes, chosen by a first look at the message (chat/route.py). Free models only: Flash writes the answers that
    # need thought while its day lasts (20 calls a key and model), Flash-Lite (500) the rest, Gemma when both are busy.
    "chat_look": TaskSpec(["gemini-3.1-flash-lite", "gemini-3.5-flash-lite", "gemma-4-26b-a4b-it"], max_tokens=300,
                          temperature=0.0, priority="interactive", timeout_s=6, hedge_s=1.8),
    "chat_quick": TaskSpec(LITE[:2] + ["gemma-4-31b-it", "gemma-4-26b-a4b-it"], max_tokens=1500, temperature=0.5,
                           priority="interactive", timeout_s=25, hedge_s=2.5, words_s=6),
    "chat_smart": TaskSpec(FLASH + LITE[:2] + ["gemma-4-31b-it", "gemma-4-26b-a4b-it"], max_tokens=2500,
                           temperature=0.5, priority="interactive", thinking="low", day_share=0.7, timeout_s=40, hedge_s=2.5,
                           words_s=11),
    "chat_best": TaskSpec(FLASH + LITE[:2] + ["gemma-4-31b-it"], max_tokens=4500, temperature=0.5,
                          priority="interactive", thinking="medium", timeout_s=60, hedge_s=3.5, words_s=20),
    "chat_vision": TaskSpec(LITE + SMALL, max_tokens=1200, priority="interactive", timeout_s=40,
                            media_resolution="MEDIA_RESOLUTION_MEDIUM"),
    # A number plate in a photo (ride check): a few short fields, the cheapest model that sees.
    "ride_plate": TaskSpec(LITE + SMALL, max_tokens=300, temperature=0.0, priority="interactive", timeout_s=25,
                           daily_limit=300),
    "chat_title": TaskSpec(SMALL, max_tokens=60, temperature=0.3, priority="interactive", cache_ttl=86400),
    "chat_memory": TaskSpec(SMALL, max_tokens=400, priority="batch", cache_ttl=0),
    # The running gist of a long chat (what was decided, places and plans talked about), rewritten every few turns.
    "chat_gist": TaskSpec(SMALL + LITE[:1], max_tokens=500, temperature=0.2, priority="batch", cache_ttl=0),
    # Marks Saarthi's answers in the hand-run evaluation (chat/evaluate.py).
    "answer_judge": TaskSpec(["gemini-3.1-flash-lite", "gemini-3.5-flash-lite"], max_tokens=1500, temperature=0.0,
                             priority="interactive", thinking="low", timeout_s=40),
    "translate": TaskSpec(SMALL + LITE[:1], max_tokens=1500, priority="interactive", cache_ttl=30 * 86400),

    # ---- trips -----------------------------------------------------------------------------------------------
    # Tickets (PDF, screenshots), itinerary photos, notes and voice read together: Flash-Lite takes PDFs, images
    # and audio, Flash is the last resort; text alone (a pasted SMS or plan) goes to Gemma first.
    "trip_import": TaskSpec(LITE + FLASH[:1], max_tokens=7000, temperature=0.1, priority="interactive",
                            timeout_s=120, daily_limit=200, version="1"),
    "trip_import_text": TaskSpec(SMALL + LITE[:1], max_tokens=7000, temperature=0.1, priority="interactive",
                                 timeout_s=90, version="1"),
    "trip_tips": TaskSpec(SMALL + LITE[:1], max_tokens=2200, temperature=0.3, priority="interactive",
                          cache_ttl=86400, timeout_s=60, version="1"),
    "trip_edit": TaskSpec(SMALL + LITE[:1], max_tokens=3000, temperature=0.1, priority="interactive",
                          timeout_s=60, version="1"),
    "summarize_news": TaskSpec(SMALL + LITE[:1], max_tokens=700, priority="interactive", cache_ttl=1800,
                               safety_off=True),
}
