"""Tables of the intelligence layer (plan section 18).

Geometry is WGS84 (SRID 4326). Shapes are whatever the world gives: a road (LineString buffered when a zone is
made), an area (Polygon), a point with a radius. Zones carry a monotonic `seq` so phones sync only what changed.
"""
from __future__ import annotations

from datetime import datetime

from geoalchemy2 import Geometry
from pgvector.sqlalchemy import Vector
from sqlalchemy import (ARRAY, BigInteger, Boolean, Column, Date, DateTime, Float, ForeignKey, Index, Integer,
                        LargeBinary, SmallInteger, String, Text, UniqueConstraint, func)
from sqlalchemy.dialects.postgresql import JSONB, TSVECTOR
from sqlalchemy.orm import declarative_base, deferred

IntelBase = declarative_base()

EMBED_DIM = 768   # EmbeddingGemma (server and phone use the same model, so packs need no re-embedding)


def _now():
    return func.now()


class City(IntelBase):
    """Every unique destination tourists picked, once (plan section 5). No user ids are stored here."""
    __tablename__ = "cities"

    id = Column(Integer, primary_key=True)
    key = Column(String(120), nullable=False, unique=True)      # osm:R123 | gplace:ChIJ.. | name:ooty|tn|in
    name = Column(String(120), nullable=False)
    state = Column(String(120))
    country = Column(String(2), nullable=False, default="IN")
    aliases = Column(ARRAY(String), nullable=False, default=list)
    kind = Column(String(24), nullable=False, default="city")    # city | town | destination_area
    lat = Column(Float, nullable=False)
    lng = Column(Float, nullable=False)
    bbox = Column(ARRAY(Float))                                   # south, west, north, east
    boundary = Column(Geometry("GEOMETRY", srid=4326, spatial_index=True))
    timezone = Column(String(40), nullable=False, default="Asia/Kolkata")
    languages = Column(ARRAY(String), nullable=False, default=list)   # ISO 639-1, local first
    google_place_id = Column(String(255))
    osm_id = Column(String(40))
    wikidata_qid = Column(String(20))
    wikivoyage_title = Column(String(200))
    population = Column(Integer)
    elevation_m = Column(Float)
    pilot = Column(Boolean, nullable=False, default=False)
    trip_count = Column(Integer, nullable=False, default=0)       # anonymous count of trips that include it
    next_trip_start = Column(Date)
    first_seen = Column(DateTime(timezone=True), server_default=_now())
    last_seen = Column(DateTime(timezone=True), server_default=_now())
    kb_status = Column(String(24), nullable=False, default="none")   # none | skeleton | building | ready
    kb_version = Column(Integer, nullable=False, default=0)
    kb_refreshed_at = Column(DateTime(timezone=True))
    coverage_score = Column(Float, nullable=False, default=0.0)
    signals_refreshed_at = Column(DateTime(timezone=True))
    risk_refreshed_at = Column(DateTime(timezone=True))
    meta = Column(JSONB, nullable=False, default=dict)


class RawItem(IntelBase):
    """Anything fetched from a source before it is understood: a news article, a CAP alert, a quake."""
    __tablename__ = "raw_items"
    __table_args__ = (UniqueConstraint("source", "source_key", name="uq_raw_source_key"),
                      Index("ix_raw_status_fetched", "status", "fetched_at"))

    id = Column(BigInteger, primary_key=True)
    source = Column(String(40), nullable=False)          # gdelt | google_news | sachet | usgs | weather | report
    source_key = Column(String(64), nullable=False)      # hash of the canonical id or url
    url = Column(Text)
    title = Column(Text)
    text = Column(Text)
    lang = Column(String(8))
    outlet = Column(String(200))
    published_at = Column(DateTime(timezone=True))
    fetched_at = Column(DateTime(timezone=True), server_default=_now())
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="SET NULL"), index=True)
    status = Column(String(16), nullable=False, default="new")   # new | skipped | extracted | failed
    relevance = Column(Float)
    geom = Column(Geometry("GEOMETRY", srid=4326))       # official feeds that come with a shape
    meta = Column(JSONB, nullable=False, default=dict)


class Signal(IntelBase):
    """One claim about one place and time, extracted from one item (an article can give several)."""
    __tablename__ = "signals"

    id = Column(BigInteger, primary_key=True)
    raw_item_id = Column(BigInteger, ForeignKey("raw_items.id", ondelete="CASCADE"), index=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    category = Column(String(32), nullable=False)
    subtype = Column(String(48))
    summary = Column(Text)
    severity = Column(Float, nullable=False, default=0.3)        # 0..1
    confidence = Column(Float, nullable=False, default=0.3)      # how sure the extraction is that this happened
    place_text = Column(Text)
    place_kind = Column(String(16))                               # road | area | point | route | city | unknown
    geom = Column(Geometry("GEOMETRY", srid=4326, spatial_index=True))
    geo_source = Column(String(24))                               # feed | google | nominatim | overpass | manual
    geo_precision_m = Column(Float)
    time_start = Column(DateTime(timezone=True))
    time_end = Column(DateTime(timezone=True))
    recurrence = Column(JSONB)                                     # {"days":[...], "start":"18:00", "end":"23:00"}
    tourist_relevance = Column(Float, nullable=False, default=0.5)
    event_id = Column(BigInteger, ForeignKey("events.id", ondelete="SET NULL"), index=True)
    extraction = Column(JSONB, nullable=False, default=dict)
    created_at = Column(DateTime(timezone=True), server_default=_now())


class Event(IntelBase):
    """Signals about the same thing, merged; corroboration raises confidence. Zones are made from events."""
    __tablename__ = "events"
    __table_args__ = (Index("ix_events_city_status", "city_id", "status"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"))
    category = Column(String(32), nullable=False)
    subtype = Column(String(48))
    title = Column(Text, nullable=False)
    summary = Column(Text)
    geom = Column(Geometry("GEOMETRY", srid=4326, spatial_index=True))
    place_text = Column(Text)
    place_kind = Column(String(16))
    severity = Column(Float, nullable=False, default=0.3)
    confidence = Column(Float, nullable=False, default=0.3)
    status = Column(String(16), nullable=False, default="checking")   # checking | confirmed | refuted | over
    time_start = Column(DateTime(timezone=True))
    time_end = Column(DateTime(timezone=True))
    recurrence = Column(JSONB)
    half_life_h = Column(Float, nullable=False, default=24.0)
    last_signal_at = Column(DateTime(timezone=True))
    n_signals = Column(Integer, nullable=False, default=0)
    n_sources = Column(Integer, nullable=False, default=0)
    sources = Column(JSONB, nullable=False, default=list)       # [{"outlet","url","title","published_at","kind"}]
    evidence = Column(JSONB, nullable=False, default=list)      # investigation steps, authority actions
    tourist_relevance = Column(Float, nullable=False, default=0.5)
    created_at = Column(DateTime(timezone=True), server_default=_now())
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class Zone(IntelBase):
    """What phones draw and check. One row per zone; `seq` changes on every change (delta sync)."""
    __tablename__ = "zones"
    __table_args__ = (Index("ix_zones_city_active", "city_id", "deleted", "valid_until"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    event_id = Column(BigInteger, ForeignKey("events.id", ondelete="SET NULL"), index=True)
    kind = Column(String(16), nullable=False)          # explicit | diffuse | checking | official | authority | town | past | note
    level = Column(String(10), nullable=False)          # caution | avoid | danger
    category = Column(String(32), nullable=False)
    title = Column(Text, nullable=False)
    summary = Column(Text)
    advice = Column(Text)
    geom = Column(Geometry("GEOMETRY", srid=4326, spatial_index=True), nullable=False)
    shape = Column(String(12), nullable=False, default="polygon")   # polygon | corridor | circle
    center_lat = Column(Float, nullable=False)
    center_lng = Column(Float, nullable=False)
    radius_m = Column(Float, nullable=False)            # smallest circle around the shape (OS geofences, old apps)
    score = Column(Float, nullable=False, default=0.0)   # risk at its peak in the next 48 h (0..1)
    confidence = Column(Float, nullable=False, default=0.5)
    schedule = Column(JSONB, nullable=False, default=list)   # [{"from": iso, "to": iso, "level": "avoid"}], 48 h
    recurrence = Column(JSONB)                                # weekly pattern for diffuse zones
    valid_from = Column(DateTime(timezone=True))
    valid_until = Column(DateTime(timezone=True))
    reasons = Column(JSONB, nullable=False, default=list)    # ["3 reports of chain snatching after 9 pm", ...]
    who = Column(JSONB)                                       # whom it concerns most: ["women", "night"] (signals/worth.py WHO)
    sources = Column(JSONB, nullable=False, default=list)
    h3_cells = Column(ARRAY(String))                          # diffuse zones: the cells they were built from
    fingerprint = Column(String(40))                          # hash of what phones see; unchanged = no new seq
    legacy_geofence_id = Column(Integer)                      # the v1 row this zone mirrors, if any
    version = Column(Integer, nullable=False, default=1)
    seq = Column(BigInteger, nullable=False, index=True)
    deleted = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime(timezone=True), server_default=_now())
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class Baseline(IntelBase):
    """Long-run expected rate of a category in an H3 cell (from years of history), per city."""
    __tablename__ = "baselines"
    __table_args__ = (UniqueConstraint("city_id", "category", "h3", name="uq_baseline_cell"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    category = Column(String(32), nullable=False)
    h3 = Column(String(16), nullable=False)
    value = Column(Float, nullable=False)          # events per year, smoothed
    n_events = Column(Integer, nullable=False, default=0)
    version = Column(Integer, nullable=False, default=1)
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class TimeProfile(IntelBase):
    """When a category happens: 168 hour-of-week weights and 12 month weights (mean 1.0). city_id NULL = India."""
    __tablename__ = "time_profiles"
    __table_args__ = (UniqueConstraint("city_id", "category", name="uq_time_profile"),)

    id = Column(Integer, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"))
    category = Column(String(32), nullable=False)
    hour_of_week = Column(ARRAY(Float), nullable=False)
    month = Column(ARRAY(Float), nullable=False)
    n = Column(Integer, nullable=False, default=0)
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


# ----------------------------------------------------------------------------------------------- knowledge base

class KbSource(IntelBase):
    """Where knowledge came from. Licence and attribution travel with every fact."""
    __tablename__ = "kb_sources"
    __table_args__ = (UniqueConstraint("city_id", "kind", "ref", name="uq_kb_source"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    kind = Column(String(24), nullable=False)       # wikivoyage | wikipedia | wikidata | osm | google | youtube | web
    ref = Column(String(255), nullable=False)       # page title, QID, video id, place id, url hash
    url = Column(Text)
    title = Column(Text)
    author = Column(String(255))
    published_at = Column(DateTime(timezone=True))
    fetched_at = Column(DateTime(timezone=True), server_default=_now())
    licence = Column(String(60))
    quality = Column(Float, nullable=False, default=0.6)    # prior reliability of this kind of source
    meta = Column(JSONB, nullable=False, default=dict)


class Place(IntelBase):
    """A thing worth knowing in a city: sight, viewpoint, trek, market, eatery, station, hospital, police."""
    __tablename__ = "places"
    __table_args__ = (Index("ix_places_city_cat", "city_id", "category"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"))
    name = Column(String(255), nullable=False)
    aliases = Column(ARRAY(String), nullable=False, default=list)
    category = Column(String(32), nullable=False)    # sight | nature | viewpoint | trek | museum | religious | ...
    lat = Column(Float)
    lng = Column(Float)
    geom = Column(Geometry("GEOMETRY", srid=4326, spatial_index=True))
    google_place_id = Column(String(255))
    osm_id = Column(String(40))
    wikidata_qid = Column(String(20))
    summary = Column(Text)
    details = Column(JSONB, nullable=False, default=dict)   # hours, fees, duration, best_time, accessibility...
    popularity = Column(Float, nullable=False, default=0.0)
    rating = Column(Float)
    image_url = Column(Text)
    source_ids = Column(ARRAY(BigInteger), nullable=False, default=list)
    status = Column(String(16), nullable=False, default="active")
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class Fact(IntelBase):
    """One small, checkable statement with sources, dates and confidence (never free text without a source)."""
    __tablename__ = "facts"
    __table_args__ = (Index("ix_facts_city_topic", "city_id", "topic"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"))
    place_id = Column(BigInteger, ForeignKey("places.id", ondelete="CASCADE"), index=True)
    topic = Column(String(32), nullable=False)       # see kb.topics.TOPICS
    key = Column(String(160), nullable=False)        # normalised subject for merging ("entry_fee.adult_indian")
    text = Column(Text, nullable=False)              # the statement as shown
    value = Column(JSONB)                            # structured value when there is one (prices, times)
    observed_at = Column(DateTime(timezone=True))    # when the source said it
    valid_until = Column(DateTime(timezone=True))
    confidence = Column(Float, nullable=False, default=0.5)
    n_sources = Column(Integer, nullable=False, default=1)
    source_ids = Column(ARRAY(BigInteger), nullable=False, default=list)
    citations = Column(JSONB, nullable=False, default=list)   # [{"source_id", "url", "at": "3:42", "quote"}]
    status = Column(String(16), nullable=False, default="active")   # active | conflicting | outdated | rejected
    created_at = Column(DateTime(timezone=True), server_default=_now())
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class GuideSection(IntelBase):
    """Readable guide text rendered from facts (each paragraph lists its fact ids)."""
    __tablename__ = "guide_sections"
    __table_args__ = (UniqueConstraint("city_id", "slug", name="uq_guide_section"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"))
    slug = Column(String(64), nullable=False)
    title = Column(String(200), nullable=False)
    icon = Column(String(40))
    order = Column(SmallInteger, nullable=False, default=50)
    body = Column(Text, nullable=False)              # markdown
    # 3 to 5 key points shown first, each {icon, text}; the body is the "Read more".
    points = Column(JSONB)
    fact_ids = Column(ARRAY(BigInteger), nullable=False, default=list)
    version = Column(Integer, nullable=False, default=1)
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class KbChunk(IntelBase):
    """Search unit: a guide paragraph, a place card or a fact group, with an embedding and a text index."""
    __tablename__ = "kb_chunks"
    __table_args__ = (Index("ix_kb_chunks_tsv", "tsv", postgresql_using="gin"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    place_id = Column(BigInteger, ForeignKey("places.id", ondelete="CASCADE"))
    kind = Column(String(16), nullable=False)        # guide | place | facts
    ref = Column(String(120), nullable=False)        # stable id inside the city (section slug + n, place id)
    title = Column(Text)
    text = Column(Text, nullable=False)
    embedding = Column(Vector(EMBED_DIM))
    tsv = Column(TSVECTOR)
    fact_ids = Column(ARRAY(BigInteger), nullable=False, default=list)
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class KbVideo(IntelBase):
    """A YouTube video considered for a city's knowledge base and what came of it."""
    __tablename__ = "kb_videos"
    __table_args__ = (UniqueConstraint("city_id", "video_id", name="uq_kb_video"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    video_id = Column(String(20), nullable=False)
    title = Column(Text)
    channel = Column(String(255))
    channel_id = Column(String(40))
    published_at = Column(DateTime(timezone=True))
    duration_s = Column(Integer)
    views = Column(BigInteger)
    likes = Column(BigInteger)
    lang = Column(String(8))
    is_short = Column(Boolean, nullable=False, default=False)
    score = Column(Float, nullable=False, default=0.0)    # usefulness estimate used to pick what to watch
    status = Column(String(16), nullable=False, default="found")   # found | queued | done | failed | skipped
    facts_added = Column(Integer, nullable=False, default=0)
    error = Column(Text)
    processed_at = Column(DateTime(timezone=True))
    meta = Column(JSONB, nullable=False, default=dict)


class ChatTurn(IntelBase):
    """One message of a Saarthi chat (the server keeps history across restarts and workers)."""
    __tablename__ = "chat_turns"
    __table_args__ = (Index("ix_chat_turns_conv", "conversation_id", "id"),)

    id = Column(BigInteger, primary_key=True)
    conversation_id = Column(String(64), nullable=False)
    user_id = Column(String(64), nullable=False, index=True)
    role = Column(String(12), nullable=False)          # user | assistant
    text = Column(Text, nullable=False, default="")
    blocks = Column(JSONB, nullable=False, default=list)
    tools = Column(ARRAY(String), nullable=False, default=list)
    model = Column(String(60))
    created_at = Column(DateTime(timezone=True), server_default=_now())


class ChatMark(IntelBase):
    """What a question and its answer are about, as numbers (intel/chat/recall.py). It goes with the answer it belongs to."""
    __tablename__ = "chat_marks"

    turn_id = Column(BigInteger, ForeignKey("chat_turns.id", ondelete="CASCADE"), primary_key=True)
    embedding = Column(Vector(EMBED_DIM), nullable=False)


class UserMemory(IntelBase):
    """Something a traveller told Saarthi to keep (diet, pace, budget...). They see, edit and delete each item."""
    __tablename__ = "user_memory"
    __table_args__ = (UniqueConstraint("user_id", "key", name="uq_user_memory"),)

    id = Column(BigInteger, primary_key=True)
    user_id = Column(String(64), nullable=False, index=True)
    key = Column(String(60), nullable=False)
    value = Column(Text, nullable=False)
    source = Column(String(16), nullable=False, default="chat")   # chat | user
    updated_at = Column(DateTime(timezone=True), server_default=_now(), onupdate=_now())


class ChatCache(IntelBase):
    """An answer to a general city question, kept so the same question asked again is answered at once
    (matched by meaning: same city and language, embeddings close, still fresh)."""
    __tablename__ = "chat_cache"

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), index=True)
    language = Column(String(12), nullable=False, default="en")
    question = Column(Text, nullable=False)
    words = Column(ARRAY(String), nullable=False, default=list)     # content words, to catch a changed place name
    embedding = Column(Vector(EMBED_DIM), nullable=False)
    answer = Column(Text, nullable=False)
    blocks = Column(JSONB, nullable=False, default=list)
    suggestions = Column(JSONB, nullable=False, default=list)
    tools = Column(ARRAY(String), nullable=False, default=list)
    hits = Column(Integer, nullable=False, default=0)
    created_at = Column(DateTime(timezone=True), server_default=_now())
    expires_at = Column(DateTime(timezone=True), nullable=False, index=True)


class Trace(IntelBase):
    """The flow of one smart answer: what was asked, what was known, each step, what was shown (trace.py). Names and numbers
    are hidden before it is stored; it goes after 30 days."""
    __tablename__ = "traces"
    __table_args__ = (Index("ix_traces_user", "user_id", "at"),)

    id = Column(String(24), primary_key=True)
    user_id = Column(String(64), nullable=False)                     # the same hash as in chat rows
    feature = Column(String(24), nullable=False)                     # chat | near | import | question | score
    at = Column(DateTime(timezone=True), nullable=False)
    took_s = Column(Float, nullable=False, default=0)
    input = Column(JSONB)
    state = Column(JSONB)
    steps = Column(JSONB, nullable=False, default=list)              # [{name, at, data}]
    models = Column(JSONB, nullable=False, default=list)             # [{for, model, at, took, how}]
    output = Column(JSONB)
    model = Column(String(60))                                       # the one whose answer was shown
    version = Column(String(16), nullable=False)                     # of the server
    app_version = Column(String(24))
    kept_until = Column(DateTime(timezone=True), nullable=False, index=True)


class Feedback(IntelBase):
    """A thumb under something smart (feedback.py): up or down, the reason that was tapped, a line in their own words, and a
    copy of the flow behind it. Names and numbers are hidden before it is stored; it goes after a year."""
    __tablename__ = "feedback"
    __table_args__ = (Index("ix_feedback_place", "place", "at"),)

    user_id = Column(String(64), primary_key=True)                   # the same hash as in chat rows
    id = Column(String(48), primary_key=True)                        # made by the phone
    place = Column(String(16), nullable=False)                       # answer | near | zone | score | guide | ...
    up = Column(Boolean, nullable=False)
    reason = Column(String(40))
    text = Column(Text)
    about = Column(String(80))
    flow_id = Column(String(24), index=True)
    flow = Column(JSONB(none_as_null=True))
    state = Column(String(12), nullable=False, default="open")       # open | fixed (developer section)
    version = Column(String(16), nullable=False)
    app_version = Column(String(24))
    at = Column(DateTime(timezone=True), nullable=False)
    kept_until = Column(DateTime(timezone=True), nullable=False, index=True)


class Job(IntelBase):
    """A scheduled job: when it is due next, and what the developer changed. What it does and its usual times stand in the
    code (clock.py)."""
    __tablename__ = "jobs"

    name = Column(String(40), primary_key=True)
    enabled = Column(Boolean, nullable=False, default=True)
    every_s = Column(Integer)                                        # own times instead of the code's: every so many seconds,
    at = Column(String(160))                                         # or at these hours in India
    next_at = Column(DateTime(timezone=True), nullable=False)
    changed_at = Column(DateTime(timezone=True))


class JobRun(IntelBase):
    """How one run of a job went (clock.py); it goes after 14 days."""
    __tablename__ = "job_runs"
    __table_args__ = (Index("ix_job_runs_job", "job", "at"),)

    id = Column(String(36), primary_key=True)                        # the number of its task in Celery
    job = Column(String(40), nullable=False)
    why = Column(String(8), nullable=False)                          # time | asked
    state = Column(String(8), nullable=False, index=True)            # asked | waiting | running | done | failed | dropped | lost
    at = Column(DateTime(timezone=True), nullable=False)
    started_at = Column(DateTime(timezone=True))
    ended_at = Column(DateTime(timezone=True))
    took_s = Column(Float)
    note = Column(Text)


class KbStep(IntelBase):
    """One step of work on a town's guide: what was done, how long it took, what it cost and what it brought. It goes after
    60 days."""
    __tablename__ = "kb_steps"
    __table_args__ = (Index("ix_kb_steps_city", "city_id", "at"),)

    id = Column(BigInteger, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), nullable=False)
    at = Column(DateTime(timezone=True), nullable=False)
    state = Column(String(8), nullable=False, default="running")     # asked | running | done | failed
    why = Column(String(60))                                         # why this town now; "asked": by the developer
    section = Column(String(64))                                     # only this section was written again
    took_s = Column(Float)
    # [{"stage", "at": seconds from the start, "took_s", "got": {..}, "models": {name: [calls, tokens in, tokens out]}}]
    stages = Column(JSONB, nullable=False, default=list)
    gained = Column(JSONB, nullable=False, default=dict)             # {"facts": 12, "sections": 2}
    error = Column(Text)


class SwitchChoice(IntelBase):
    """Who has a thing that is not finished (server/switches.py), where somebody chose it."""
    __tablename__ = "switches"

    name = Column(String(40), primary_key=True)
    who = Column(String(12), nullable=False)                         # nobody | developers | everyone
    at = Column(DateTime(timezone=True), nullable=False)


class Kept(IntelBase):
    """What must outlive a restart and an emptied cache (common/kept.py): a question of Saarthi's that waits for its answer, a
    trip that is being read. What it says is encrypted; it goes when its time is over."""
    __tablename__ = "kept"
    __table_args__ = (UniqueConstraint("user_id", "once"), Index("ix_kept_user", "user_id", "kind", "at"),
                      Index("ix_kept_due", "kind", "state", "due_at"))

    id = Column(String(24), primary_key=True)
    user_id = Column(String(64), nullable=False)                     # the same hash as in chat rows
    kind = Column(String(12), nullable=False)                        # decision | import | mark | photos
    state = Column(String(12), nullable=False)                       # asked | kept | done | undone | failed; running; known
    once = Column(String(120))                                       # the same thing is asked only once
    at = Column(DateTime(timezone=True), nullable=False)
    due_at = Column(DateTime(timezone=True))                         # when somebody has to look at it again
    tries = Column(SmallInteger, nullable=False, default=1)
    body = Column(LargeBinary, nullable=False)                       # what it says
    files = deferred(Column(LargeBinary))                            # what a trip is read from; gone once it is read
    expires_at = Column(DateTime(timezone=True), nullable=False, index=True)


class Observation(IntelBase):
    """Something seen, said or tapped (intel/me/observe.py): put down once, never changed. What it says is encrypted; positions and
    movement go after 30 days, the rest after 90."""
    __tablename__ = "observations"
    __table_args__ = (UniqueConstraint("user_id", "at", "kind", "source"), Index("ix_observations_learned", "learned_at"))

    id = Column(BigInteger, primary_key=True)
    user_id = Column(String(64), nullable=False)                     # the same hash as in chat rows
    at = Column(DateTime(timezone=True), nullable=False)             # when it was so, by the phone's clock
    kind = Column(String(12), nullable=False)                        # position | activity | said | ...
    source = Column(String(12), nullable=False)                      # gps | cell | sensor | you | ...
    body = Column(LargeBinary, nullable=False)
    learned_at = Column(DateTime(timezone=True), nullable=False)     # when the server heard of it
    expires_at = Column(DateTime(timezone=True), nullable=False, index=True)


class Claim(IntelBase):
    """What observations come to: a stay at a place, a way between two. Of the last day and a half they are worked out afresh each
    time (intel/me/keep.py); what is older stands here, until the traveller deletes it."""
    __tablename__ = "claims"
    __table_args__ = (UniqueConstraint("user_id", "what", "start"),)

    id = Column(BigInteger, primary_key=True)
    user_id = Column(String(64), nullable=False)
    what = Column(String(12), nullable=False)                        # stay | way
    start = Column(DateTime(timezone=True), nullable=False)
    end = Column(DateTime(timezone=True), nullable=False)
    sure = Column(Float, nullable=False)
    body = Column(LargeBinary, nullable=False)                       # encrypted: the place, or how and how far


class MePause(IntelBase):
    """Who has told Saarthi to stop taking note of their days."""
    __tablename__ = "me_pauses"

    user_id = Column(String(64), primary_key=True)
    since = Column(DateTime(timezone=True), nullable=False)


class TasteRow(IntelBase):
    """What somebody did that says what they like, and what they set themselves (intel/me/likes.py)."""
    __tablename__ = "tastes"

    user_id = Column(String(64), primary_key=True)                   # the same hash as in chat rows
    at = Column(DateTime(timezone=True), nullable=False)
    paused = Column(Boolean, nullable=False, default=False)          # what is known counts, nothing new is learned
    own = Column(Integer, nullable=False, default=0)                 # how many signs of their own there are
    body = Column(LargeBinary, nullable=False)                       # encrypted


class PersonaKind(IntelBase):
    """A kind of traveller found in what many people like (intel/me/kinds.py): numbers of a group, of nobody in it."""
    __tablename__ = "persona_kinds"

    id = Column(Integer, primary_key=True)
    at = Column(DateTime(timezone=True), nullable=False)
    name = Column(String(120), nullable=False)
    state = Column(String(10), nullable=False, default="proposed")   # proposed | used | refused; only "used" is
    people = Column(Integer, nullable=False)
    start = Column(JSONB, nullable=False)                            # {taste: where somebody of this kind begins}


class Trip(IntelBase):
    """A trip that is over (intel/trips/store.py). What is on and what is to come stays in the traveller's own profile."""
    __tablename__ = "trips"
    __table_args__ = (UniqueConstraint("user_id", "trip"),)

    id = Column(BigInteger, primary_key=True)
    user_id = Column(String(64), nullable=False)
    trip = Column(String(24), nullable=False)
    closed_at = Column(DateTime(timezone=True), nullable=False)
    body = Column(LargeBinary, nullable=False)                       # encrypted: its name and everything on it


class TripMoney(IntelBase):
    """What a trip costs and who paid (intel/trips/money.py). Also of a trip that is over: that is when people settle."""
    __tablename__ = "trip_money"
    __table_args__ = (UniqueConstraint("user_id", "trip"),)

    id = Column(BigInteger, primary_key=True)
    user_id = Column(String(64), nullable=False)
    trip = Column(String(24), nullable=False)
    at = Column(DateTime(timezone=True), nullable=False)
    body = Column(LargeBinary, nullable=False)                       # encrypted


class MeQuestion(IntelBase):
    """A question that was asked in a notification, answered or put away (intel/me/questions.py), once per thing and day."""
    __tablename__ = "me_questions"
    __table_args__ = (UniqueConstraint("user_id", "kind", "item", "day"),)

    id = Column(BigInteger, primary_key=True)
    user_id = Column(String(64), nullable=False)
    kind = Column(String(12), nullable=False)
    item = Column(String(64), nullable=False, default="")            # its id on the plan
    day = Column(Date, nullable=False)                               # in India
    state = Column(String(10), nullable=False)                       # asked | answered | passed
    at = Column(DateTime(timezone=True), nullable=False)
    pushed = Column(Boolean, nullable=False, default=False)
    answer = Column(String(16))
    times = Column(SmallInteger, nullable=False, default=1)
    body = Column(LargeBinary)                                       # encrypted: how to undo what the answer changed


class BestPlan(IntelBase):
    """A ready plan for a town (intel/plans/best.py): which places belong together and why. Its times are worked out for the day asked."""
    __tablename__ = "best_plans"
    __table_args__ = (UniqueConstraint("city_id", "key"),)

    id = Column(Integer, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), nullable=False)
    key = Column(String(40), nullable=False)                         # best | side:<place id> | for:temples
    title = Column(String(120), nullable=False)
    state = Column(String(10), nullable=False, default="live")       # live | hidden | old (its places no longer make a plan)
    by_hand = Column(Boolean, nullable=False, default=False)         # changed by the developer: it is not made anew
    made_at = Column(DateTime(timezone=True), nullable=False)
    body = Column(JSONB, nullable=False, default=dict)


class PlanSource(IntelBase):
    """A page or a poster with offers for a day out (intel/plans/{research,read}.py): its facts and its link, never its words."""
    __tablename__ = "plan_sources"
    __table_args__ = (UniqueConstraint("city_id", "key"),)

    id = Column(Integer, primary_key=True)
    city_id = Column(Integer, ForeignKey("cities.id", ondelete="CASCADE"), nullable=False)
    key = Column(String(64), nullable=False)                         # hash of the address, or of the picture
    url = Column(Text)
    site = Column(String(120), nullable=False)
    title = Column(String(200), nullable=False, default="")
    kind = Column(String(12), nullable=False, default="operator")    # government | operator | stay | market | poster
    state = Column(String(10), nullable=False, default="found")      # found | live | draft | hidden | empty | refused | failed
    found_at = Column(DateTime(timezone=True), nullable=False)
    read_at = Column(DateTime(timezone=True))
    seen_on = Column(Date)                                           # the day its prices hold for
    offers = Column(JSONB, nullable=False, default=list)             # plans/schema.py Offer
    contact = Column(JSONB)                                          # plans/schema.py Contact
    why = Column(String(160))                                        # why it waits as a draft, or was left


class PlanReport(IntelBase):
    """Somebody says an offer is wrong: the number, the price. Two of them, and it goes."""
    __tablename__ = "plan_reports"

    source_id = Column(Integer, ForeignKey("plan_sources.id", ondelete="CASCADE"), primary_key=True)
    user_id = Column(String(64), primary_key=True)
    what = Column(String(12), nullable=False)                        # number | price | gone
    at = Column(DateTime(timezone=True), nullable=False)


# Statements create_all cannot express; all idempotent.
POST_CREATE_SQL = [
    "CREATE INDEX IF NOT EXISTS ix_kb_chunks_embedding ON kb_chunks USING hnsw (embedding vector_cosine_ops)",
    "CREATE INDEX IF NOT EXISTS ix_kb_chunks_place ON kb_chunks (place_id) WHERE kind = 'place'",
    "CREATE INDEX IF NOT EXISTS ix_chat_cache_embedding ON chat_cache USING hnsw (embedding vector_cosine_ops)",
    "CREATE INDEX IF NOT EXISTS ix_places_name_trgm ON places USING gin (lower(name) gin_trgm_ops)",
    "CREATE INDEX IF NOT EXISTS ix_cities_name_trgm ON cities USING gin (lower(name) gin_trgm_ops)",
    "CREATE INDEX IF NOT EXISTS ix_facts_key ON facts (city_id, place_id, key)",
    "ALTER TABLE guide_sections ADD COLUMN IF NOT EXISTS points JSONB",
    # Asked first: the bare statement would wait for every reader of the areas at each start.
    "DO $$ BEGIN IF NOT EXISTS (SELECT 1 FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = 'zones' "
    "AND column_name = 'who') THEN ALTER TABLE zones ADD COLUMN who JSONB; END IF; END $$",
]
