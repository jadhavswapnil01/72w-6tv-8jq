# Saarthi intelligence upgrade: research and plan

Date: 2026-12-17. Status: plan only, nothing is implemented yet. Branch: `claude/tourist-app-backend-upgrade-u4511m`.

> For agentic workers: implement one phase at a time (section 22), one pull request per row of the PR table, with
> superpowers:executing-plans or superpowers:subagent-driven-development. Every PR follows CLAUDE.md: tests for risky
> changes, no emojis in the app UI, no secrets in git, current behaviour keeps working.

Contents

0. Read this first
1. What exists today (audit)
2. Principles that make it work in real life
3. Target architecture
4. The decision layer: models for every decision ("smartness engine")
5. City registry: every unique city, once
6. Signals and sources, live and historical
7. From a signal to an event
8. Dynamic geofences: shape, emergence and decay
9. Research agent for unconfirmed information
10. OS geofencing on the phone
11. Alerts engine (same model as zones)
12. City knowledge base (the MVP)
13. Saarthi chat, reimagined
14. Smartness in every feature
15. What to change in current features
16. New features
17. Google Cloud: what to use and how to spend the $300
18. Data model and APIs
19. Infrastructure changes
20. Trust, privacy, licences and fairness
21. Quality: how we know it works
22. Roadmap and pull requests
23. Plugins and connectors to add (free)
24. My section: what you need to do
25. Decisions waiting for you
26. Sources

---

## 0. Read this first

**What this is.** Your goals (dynamic geofences, research on unconfirmed reports, a next-level chatbot, alerts,
per-city knowledge bases from YouTube, Instagram and the web, OS geofencing, smartness in every feature), researched,
improved for real-world conditions, and turned into a phased plan with pull requests, tests, costs and your own steps.

**Five things that matter now**

1. **The chatbot's web search stops on 1 Jan 2027.** Google has closed the Custom Search JSON API to new customers
   and shuts it down on 1 January 2027; `tourist_safety_chatbot/tools/search.py` calls it. PR 0.1 replaces it this
   month.
2. **Automatic news zones are never created today, and when they are, they are in the wrong place.** The scheduled
   scraper has three bugs (section 1) so it never runs, and its code puts every news zone at the city centre plus a
   random shift of up to about 3 km. Turn it off now (PR 0.1); the new pipeline replaces it.
3. **The $300 credit will not last 90 days.** The VM alone (e2-standard-4 in Mumbai) is about $0.161 an hour, roughly
   $117 a month; with disk and the static IP about $4.3 a day. At that rate the credit is gone around
   **20 February 2027**, not mid-March. The credit also **cannot pay for Gemini API (AI Studio) usage**. So everything
   here runs on free tiers; the credit is kept for a few one-time jobs. Decide hosting after the trial by 1 February
   (section 24, step 2).
4. **Intelligence comes from a cascade of models, cheapest first:** rules, then tiny local classifiers, then Gemma 4
   through the Gemini API free tier (14,400 requests a day per model on this project), then Flash-Lite (500 a day),
   then Flash (20 a day). Each decision has a named task, a schema, a budget and a test set.
5. **The knowledge base is the MVP, and it is buildable for free:** open data (Wikivoyage, Wikidata, OpenStreetMap,
   ASI monument lists) for a skeleton in minutes, then YouTube long videos and Shorts analysed by Gemini **directly from
   the YouTube URL** (no transcript scraping; free up to 8 hours of video a day), plus comments for corrections.
   Instagram has no lawful bulk route; Shorts cover the same creators, the Instagram hashtag API gives captions within
   tight limits, and users can share reels into Saarthi.

**The big design decisions**

| Area | Decision | Why |
|---|---|---|
| Geofences | A continuous **risk field** on an H3 hexagon grid (baseline from years of history x hour-of-week x season x personal weight + live events that decay), turned into polygons; events with a real shape (a march route, a flooded road, a ward under prohibitory orders) keep that exact shape | Zones emerge and decay by themselves, follow roads and areas, and every zone can say why it exists |
| History | GDELT (global news events since 2015, free on BigQuery) for multi-year history, classified once with batched Gemma calls | 1 year is easy; 5 years is affordable this way |
| Unconfirmed reports | A budgeted **investigation agent**: internal signals, news, official feeds, traffic anomalies, and one-tap questions to opted-in Saarthi users nearby | Confirms or drops a report in minutes, with an evidence trail |
| Phone | Server sends polygons with a **48-hour schedule**; the phone decides offline whether a zone is active; up to 99 OS geofences wake the app, chosen dynamically | Works offline, saves battery, survives the app being killed |
| Knowledge base | Facts with sources, dates and confidence (not free text), consolidated across sources, rendered into guide pages, searchable by hybrid (keyword + vector) search, shipped to phones as ready-made packs | Accurate small details, citations, offline use |
| Chat | One agent with tools; answers stream text plus **UI blocks** (place cards, maps, editable itineraries, checklists, phrase cards, fare checks) and **app actions** that need your tap to confirm | Creating and doing things in chat, not only reading |
| Cost | Free tiers as the base; Google Maps India pricing (70,000 free calls a month per Essentials SKU); paid lanes only behind spend caps you approve | Survives after the credit ends |

**About two words in your request.** I read "jev type models" as Gemma, Google's small open models. If you meant
Meta's JEPA family: those are research models for video and world understanding and are not needed here. I read
"from mala to home screen" as "every screen, the Map to Home".

---

## 1. What exists today (audit)

Read on 2026-12-17 from `main` at `d790a97`.

**Backend** (FastAPI, Celery with Redis, MySQL for users, Postgres 15 without PostGIS for geofencing, Ganache, IPFS,
nginx, caddy; one e2-standard-4 VM in `asia-south1-b` with a 100 GB disk).

| Area | Today | Problems found |
|---|---|---|
| News zones (`server/geofencing/scraper.py`, `server/tasks/geofence_tasks.py`) | Every 30 min Celery beat should scrape Google News RSS `"<city> incident"`, keep 8 headlines with a keyword, score with two DistilBERT regressors (severity, radius) and Groq `llama-3.3-70b`, create a 48 h circle | (1) The Celery task calls the async `scrape_all_active_cities()` without awaiting it, so nothing runs. (2) `get_active_cities` and `scrape_city` use `with get_async_geofence_db()` on an async generator, which raises, so even a manual run finds no cities. (3) `scrape_all_active_cities` awaits each city then gathers integers. (4) When it does run, the zone is the geocoded **city centre plus a random +-0.03 degree shift (about 3 km)**: a zone in the wrong place is worse than none. (5) Dedupe by exact title only; 8 headlines; English only; circles only; fixed 48 h life; `cleanup_expired` does nothing |
| Manual and analysed zones (`server/routers/geofencing.py`) | Authority creates zones; `/analyze-news` creates a zone from text | Without coordinates `/analyze-news` puts the zone in **Pune**; geometry is a WKT string with no spatial index; circles only |
| Safety score (`server/utils/safety_calculator.py`, `routers/safety_scores.py`) | Health score from OpenWeather, WAQI, opentopodata plus zone penalties | Elevation calls the opentopodata **test dataset** (rate limited, coarse); separate keys for three providers; the API returns an emoji field (the app must never show it) |
| Chatbot (`tourist_safety_chatbot/`) | LangGraph graph; keyword-routed agents (safety, weather, culture, translation, navigation, itinerary, news); quota-aware Gemini/Gemma router (good) | Web search uses Custom Search JSON API (**shut down 1 Jan 2027**) and DuckDuckGo instant answers (thin); NewsAPI's free plan is for development only; conversation history kept in a process dict (lost on restart); routing by keywords; answers are text only |
| Knowledge base (`server/routers/knowledge_base.py`) | An authority uploads one JSON file per city; the phone downloads it and builds its own embeddings | Manual; no sources, dates or confidence; each phone spends minutes and battery embedding the same text |
| Trips (`server/routers/itinerary.py`) | Destinations live inside each user's encrypted profile | No list of cities across users exists, so the backend cannot know which cities to research |
| Alerts (`routers/alerts.py`, `authority_alerts.py`) | SOS, live share, authority alerts by city | No relevance ranking, dedupe or budget per user |

**App** (Flutter, Riverpod, native Kotlin `saarthi_core`).

| Area | Today | Gap for this plan |
|---|---|---|
| Map (`enhanced_map_view_screen.dart`, 3,831 lines) | Circles for zones, one route polyline | Needs polygons and corridors, time slider, zone sheet with reasons; extract the zone layer into its own widget first |
| Zones (`features/map/geofence_repository.dart`, native `ServerSync.kt` `ZoneSync`) | Fetches circles near the phone and trip places into SQLite | Needs geometry, schedule, version and delta sync |
| Guardian (`GuardianRuntime.kt`, `ScorePolicy.kt`) | Movement-aware score refresh, offline estimate with circle penalties | Needs point-in-polygon with schedules and OS geofences as a wake-up path |
| Assistant (`features/ai/assistant/*`) | Online `/chat/stream`, on-device models, tool steps and `ToolCard`s, city guides with on-device RAG | Needs block renderer, app actions with confirmation, memory screen, image input |

---

## 2. Principles that make it work in real life

1. **Free first, paid only behind a cap.** Every task names a cheaper fallback. Paid lanes (Search grounding, Maps
   grounding, Flash beyond free quota) exist only if you approve a monthly spend cap.
2. **Compute once, serve many.** A zone, a guide page or an answer is computed on the server once per city and reused
   by every traveller; phones get compact packs and decide offline.
3. **Filter before you think.** Cheap filters (keywords, language ID, embeddings, dedupe) remove 80 to 90 percent of
   items before any language model sees them. Models get batches of 10 to 20 items per call.
4. **Every zone, alert and answer can explain itself.** Reasons, sources, time, confidence. Language is calibrated:
   "reports of", "confirmed by police", "usually crowded after 6 pm".
5. **Honest uncertainty.** A report that is being checked shows as "checking", not as danger.
6. **Do not stigmatise places.** News covers some areas more than others. Counts are normalised by coverage, zones
   need specific recent events, and whole neighbourhoods are not painted red from old or vague stories (section 20).
7. **Offline and battery are features.** Schedules let the phone apply decay offline; OS geofences wake the app
   instead of polling; everything has a cached answer.
8. **Measured, not assumed.** Each model task has a golden set; zones are backtested; costs and quota use are
   tracked per task.
9. **Privacy by default.** Crowd signals are aggregated (at least 5 people), consent is per feature, and the user can
   see and edit what Saarthi has learned about them.

---

## 3. Target architecture

```mermaid
flowchart LR
  subgraph Sources
    N[News: Google News RSS, GDELT DOC]
    O[Official: SACHET CAP, Weather API alerts, USGS, NASA FIRMS, Flood API]
    U[Saarthi users: reports, SOS, mesh relays, check-ins, crowd answers]
    H[History: GDELT on BigQuery 2015 to now]
    K[Knowledge: Wikivoyage, Wikidata, OSM, ASI, Places, YouTube, Shorts, comments]
  end
  subgraph Server
    I[Ingest workers] --> X[Extract and classify: model cascade]
    X --> G[Geometry resolver: OSM India gazetteer in PostGIS]
    G --> C[Cluster and corroborate]
    C --> R[Risk engine: H3 field, schedules]
    C --> V[Investigation agent]
    V --> C
    R --> Z[(Zones v2)]
    R --> A[Alerts engine]
    X --> F[(Facts and entities)]
    F --> P[Guide pages, hybrid index, packs]
    Q[Chat agent with tools and UI blocks]
    Z --> Q
    P --> Q
  end
  subgraph App[Phone]
    M[Map: polygons, time slider]
    GU[Guardian: point in polygon offline, OS geofences]
    CH[Chat: blocks and actions]
    OF[Offline packs]
  end
  N --> I
  O --> I
  U --> I
  H --> I
  K --> I
  Z --> M
  Z --> GU
  A --> GU
  P --> OF
  Q --> CH
```

New backend code lives in `Backend/server/intel/` with one package per box: `llm`, `cities`, `ingest`, `extract`,
`geo`, `risk`, `verify`, `alerts`, `kb`, `agent`, `profile`. Celery gets four queues: `ingest` (network),
`llm` (rate limited by a Redis token bucket per model), `geo` (CPU), `kb` (long jobs). The old modules keep working
until their replacements are proven, then are removed.

---

## 4. The decision layer: models for every decision

Everything you called "smartness" is a set of small decisions: what is this text about, where did it happen, is it
the same event as that one, does this user care, which answer is right. Each decision becomes a **task** in one
registry, so it can be measured, cached, budgeted and moved to a cheaper model when one is good enough.

### 4.1 Model roster

| Tier | Model | Where it runs | Limits for this project (free) | Used for |
|---|---|---|---|---|
| 0 | Rules, regex, dictionaries | VM | none | keywords, numbers, dates, phone numbers, obvious spam |
| 1 | Small local models: fastText language ID, EmbeddingGemma (multilingual, about 300M) for embeddings, a logistic-regression head per classification task, an optional multilingual reranker (bge-reranker-v2-m3, int8) | VM CPU | none | language, "is this tourist-relevant", intent routing, dedupe, retrieval |
| 2 | **Gemma 4 26B A4B** and **Gemma 4 31B** through the Gemini API | Google | 30 per minute, 14,400 per day each, 16,000 tokens per minute | the workhorse: batched extraction and classification, most chat turns (small prompts: the tokens-per-minute limit binds first) |
| 2b | Gemma 4 E2B or E4B, GGUF through llama.cpp | VM CPU (E2B 4-bit is about 2.9 GB) | none, slow | overflow when quotas run out; never on the chat path |
| 3 | Gemini 3.5 or 3.1 Flash-Lite | Google | 15 per minute, 500 per day | images, video from YouTube URLs, harder extraction, long contexts |
| 4 | Gemini 3.8 Flash, Gemini 4 Hydrogen | Google | 5 per minute, 20 per day | the hardest few: final verdicts, complex trip plans |
| P | Paid lanes (only with your spend cap): Search grounding (5,000 free queries a month on the paid tier, then $14 per 1,000), Maps grounding (5,000 free prompts a month, then $14 per 1,000), Flash beyond free quota | Google | your cap | open-web questions, live place questions |
| S | Speech: on-device speech-to-text (already in the app), Gemini audio input, Sarvam or Bhashini for Indic speech; Cloud Text-to-Speech for audio guides | mixed | Sarvam gives Rs 100 free credit, Rs 0.49 per minute after | voice in and out |

Free-tier numbers are the ones already in `gemini_router.py` (your table of 2026-12-02). Google changes them often;
the router reads limits from config so a change is one settings update.

**Capacity this gives, free.** For Gemma the binding limit is tokens, not requests: 16,000 tokens a minute per
model, so about 32,000 a minute for the two (roughly 46 million a day).
- Extraction in batches (about 4,000 tokens per call for 20 items) fits about 8 calls a minute: over 200,000 news
  items a day. Background work is not the problem.
- **Chat is the tight part.** A turn with 2 to 3 calls of 3,000 to 5,000 tokens each means only about 2 to 4 chat
  turns a minute at peak across both Gemma models. Flash-Lite (250,000 tokens a minute, but 500 calls a day) absorbs
  peaks; small contexts and the semantic cache matter most.
- When many people chat at the same time (more than a few hundred active users), a paid lane (decision D2) becomes
  necessary. At Flash-Lite list prices that is roughly $3 to $5 per 1,000 chat turns.

### 4.2 Router 2.0 (extends `tourist_safety_chatbot/utils/gemini_router.py`)

- **Lanes.** `free` (today's AI Studio key), `paid` (optional second key with a spend cap), `vertex` (credit, batch
  only), `local` (llama.cpp and tier-1 models). Each lane has its own quotas and cooldowns, already modelled per model.
- **Task registry** (`server/intel/llm/tasks.py`): name, input and output Pydantic schemas, allowed tiers in order,
  max tokens, batch size, cache TTL, golden set path, and whether a wrong answer is costly (then a second opinion is
  taken at the next tier when confidence is below a threshold).
- **Structured output** everywhere (JSON schema); parse failures retry once at the same tier, then escalate.
- **Escalation on doubt.** Each output carries a `confidence`; low confidence or disagreement between two cheap
  calls escalates one tier. This is how small models give large-model accuracy at small-model cost.
- **Caches.** Exact cache (hash of task, model version, input) in Redis; semantic cache for chat (same city, cosine
  above 0.95, fresh enough) in Postgres.
- **Budgets.** Redis counters per task per day; when a task would starve chat, batch jobs pause first. A daily report
  (in `deploy status`) shows calls, tokens, cache hit rate and escalations per task.
- **Shadow mode.** A new model or prompt runs beside the current one on 5 percent of items and is compared before
  switching.

### 4.3 Every decision in the system and how it is made

| Decision | Technique | Tier |
|---|---|---|
| Language of a text | fastText lid.176 | 1 |
| Is this news item about safety or travel at all | keyword prefilter, then embedding classifier | 0 to 1 |
| Category, sub-type, severity, people affected, tourist relevance, time of day, start and end | batched structured extraction | 2, escalate to 3 |
| Where exactly (place names, roads, from and to, landmarks) | extraction, then gazetteer lookup (section 7) | 2 plus PostGIS |
| Same event as an existing one | embeddings plus time and distance rules | 1 |
| Source reliability, corroboration | Bayesian score (section 7.4) | 0 |
| Is a user report credible, abusive or a duplicate | rules plus multimodal check of photo and text | 1 to 3 |
| Should this user be alerted now | relevance model (section 11) | 0 to 1 |
| Chat intent and which tools to use | embedding nearest-neighbour on intents, then the agent model | 1 to 2 |
| Answer a travel question | retrieval plus generation grounded in facts | 2 to 4 |
| Which monument is in this photo | location narrows candidates from the knowledge base, model picks among them | 3 |
| Plan a day | OR-Tools solver for times and distances; the model only gathers preferences and explains | solver plus 2 |
| Price fairness | fare rules and known ranges from the knowledge base, Routes distance | 0 plus API |
| Claim extraction from videos and comments | video understanding from URL, structured output | 3 |
| Conflicting facts (two ticket prices) | recency x source credibility x agreement; escalate if close | 0, then 2 |
| Final verdict on an unconfirmed high-impact event | judge over the evidence list | 4 |

**Real-life improvements over the request**
- A large model is not needed for most decisions; a batched small model plus a verifier is cheaper and as accurate.
- Planning with exact times and distances is done by a solver; language models are bad at schedule arithmetic.
- Free quotas are per project, and splitting work across extra projects to multiply quotas would break Google's terms,
  so the plan does not rely on it.

---

## 5. City registry: every unique city, once

**Problem.** Destinations live inside each user's encrypted profile, so the server has no list of cities.

**Design**
- Table `cities` in Postgres: `id`, `canonical_name`, `aliases[]` (Bombay and Mumbai, Bangalore and Bengaluru,
  Gurgaon and Gurugram), `state`, `country`, `google_place_id`, `osm_relation_id`, `wikidata_qid`, `centroid`,
  `boundary` (OSM admin polygon, fallback a viewport box), `timezone`, `languages[]`, `kb_status`, `kb_version`,
  `coverage_score`, `risk_status`, `first_seen`, `active_trip_count`, `next_trip_start`.
- **Canonical key** = the OSM relation of the city or town (fallback Google place ID of the `locality`). Uniqueness is
  enforced on that key, so the same city typed three ways is one row. Small places (a fort outside town, a hill
  station) attach to their nearest city or become their own "destination area" if they are far (more than 25 km) from
  any city.
- **Fed by** `add_destination`, `update_destination`, `bulk_update`, `copy_trip` (they already decrypt the profile):
  each call upserts the city and adjusts an anonymous counter (no user ids in the registry). A one-time backfill job
  decrypts every profile once on the server and fills the registry.
- **Priority** for research: trips starting within 3 days first, then by number of travellers, then by how stale the
  knowledge base is. A city with no active trip for 60 days drops to monthly refresh; after 180 days to quarterly.
- The old `scraper_configs` table is replaced by this registry.

---

## 6. Signals and sources, live and historical

### 6.1 Live sources

| Source | What it gives | Cost and limits | Freshness | Reliability prior | Notes |
|---|---|---|---|---|---|
| Google News RSS search | Headlines and links per query and language (`hl=en-IN`, `hi`, `mr`, `ta`, `te`, `bn`, `kn`, `ml`, `gu`) | free, unofficial, be polite (one request every few seconds) | minutes | depends on outlet | queries per city and per busy locality: incident words plus place names |
| GDELT DOC 2.0 and GEO 2.0 APIs | Worldwide news (many languages machine-translated), themes, locations, tone; DOC searches the last 3 months | free | 15 minutes | outlet-based | best free near-real-time news firehose |
| NDMA SACHET (CAP XML over RSS) | Official alerts for India (IMD weather, floods, cyclones, etc.) with areas | free | minutes | 0.95 | feed listed at `sachet.ndma.gov.in/cap_public_website/rss/rss_india.xml` (verify); parse the CAP polygons and areas, not the summary text |
| Google Maps Weather API | Current, hourly, daily forecasts and, since Nov 2025, weather alerts | India Essentials: 70,000 free events a month, then $0.06 per 1,000 | live | 0.9 | replaces OpenWeather in the score; check alert coverage for India |
| Google Air Quality API, Elevation API | AQI and pollutants, elevation | India free caps per SKU | hourly | 0.9 | replaces WAQI and the opentopodata test dataset |
| USGS earthquake feed, NASA FIRMS fire hotspots | Earthquakes, active fires | free (FIRMS needs a free key) | minutes to hours | 0.9 | |
| Google Flood Forecasting API | River flood forecasts and inundation | free, CC BY 4.0, waitlist | daily | 0.9 | apply now (section 24) |
| Google Routes API traffic | Travel time now versus typical on a road segment | India Essentials: 70,000 free a month | live | 0.6 | a sudden jump confirms a blockage or march |
| Saarthi users | Reports (text, photo, voice), SOS, mesh relays, "I feel unsafe" taps, crowd answers, aggregated movement | free | seconds | per-reporter reputation | strongest local signal; privacy rules in section 20 |
| Authority dashboard | Confirmed or refuted events, manual zones | free | live | 0.95 | |
| Calendars | Public holidays and festivals (Google Calendar's Indian holiday calendar through the Calendar API), state festival lists in the knowledge base | free | yearly | 1.0 | drives seasonal and festival zones |

Not used, and why: X (Twitter) API costs too much for this; Reddit's free API now needs approval and only for
non-commercial use; the Custom Search JSON API is closing; NewsAPI's free plan is for development only.

### 6.2 History: one year easily, five years with one trick

- **GDELT 2.0 on BigQuery** (`gdelt-bq.gdeltv2.*`): every news event worldwide since February 2015, with locations,
  event codes (protests, assaults, riots), themes (crime, floods, tourism) and article URLs. Querying public data uses
  BigQuery's free 1 TB a month.
- **The trick: extract India once.** One query per data type copies only India rows and only the needed columns into
  our own small BigQuery table (partitioned by date) and then to Parquet in Cloud Storage. All later work reads the
  small copy, not the huge public tables. The events table for five years fits in the free terabyte; the GKG table
  (richer: titles, themes, precise locations) is larger, so take 12 months free and extend year by year, or spend
  about $15 to $20 of credit for five years in one go (BigQuery on-demand is about $6.25 per TB; confirm before
  running).
- **Classify the history** with the same extraction task as live news, batched 20 titles per Gemma call:
  100,000 articles is about 5,000 calls, a fraction of one day's free quota. (BigQuery can also call Gemini directly
  in SQL with `AI.GENERATE`, billed to Vertex AI and the credit; keep that as a fallback if quotas are needed for
  chat.)
- **What history produces:** per city and category, a smoothed baseline map, hour-of-week and month-of-year profiles,
  recurring events (waterlogging on the same roads every monsoon, the same procession routes every festival), and
  near-repeat parameters (section 8).
- **Caveat:** GDELT dates are publication days, not incident hours. Hour-of-day comes from article text when
  available, from Saarthi's own reports and SOS, and from priors (section 8.3).
- Optional extra history: NCRB "Crime in India" city tables as yearly priors; MoRTH accident black spots (state and
  district lists are public; coordinates are not confirmed public, so match by road and place name); ACLED for
  protests and riots if its licence fits.

---

## 7. From a signal to an event

### 7.1 Category taxonomy (v1)

| Category | Examples | Default geometry | Spread (sigma or buffer) | Life after it ends (half-life) | Time pattern |
|---|---|---|---|---|---|
| violent_crime | assault, stabbing, murder | point | 250 m | 14 days (near-repeat) | late evening, night |
| street_crime | snatching, pickpocketing, theft | point or market area | 200 m | 30 days | evening, crowded hours |
| harassment | eve-teasing, stalking | point or stretch | 300 m | 30 days | night, isolated stretches |
| scam | gem scam, fake guide, taxi overcharge | venue or area | 150 m | 180 days (a pattern) | opening hours of the place |
| protest | march, rally, bandh, dharna | route, venue or city | 30 to 50 m along a route | 3 hours after it ends | its own window |
| unrest | riot, curfew, prohibitory orders (section 163 BNSS, formerly 144 CrPC) | admin area | the area | until lifted | its own window |
| traffic | closure, diversion, VIP movement | road segment | 25 m | its end time | its own window |
| road_hazard | accident black spot, landslide, rockfall | road segment | 25 m | history-based | night, rain, monsoon |
| flood | waterlogging, river flood | road segment or locality | the area | 6 to 72 hours | rain and season |
| fire_collapse | fire, building collapse | building or venue | 150 m | 6 to 24 hours | |
| weather | heat, cold wave, fog, cyclone, heavy rain | district polygons from CAP | the area | alert validity | |
| air | high AQI | grid | the grid | hourly | winter mornings |
| nature | rip currents, wild animal sighting, cliff edges | coastline, path or forest | feature buffer | days to a season | dawn and dusk for animals |
| crowd | festival crowds, stampede-prone approaches | venue plus approach roads | 100 m | event window | event window |
| health | dengue, cholera outbreak | ward or city | the area | weeks | |
| night_isolation | unlit, empty stretches | derived (OSM `lit`, few open places) | the stretch | static | only 8 pm to 6 am, caution level only |

### 7.2 Extraction schema (one item)

```json
{
  "relevant": true, "category": "protest", "subtype": "march",
  "summary": "Farmers' march from Shivaji Nagar to the Collector office via FC Road",
  "severity": 0.35, "tourist_impact": "traffic and crowds",
  "location": {"type": "route", "from": "Shivaji Nagar", "to": "Collector Office", "via": ["FC Road"],
               "landmarks": [], "locality": "Shivaji Nagar", "city": "Pune"},
  "time": {"start": "2027-01-12T11:00+05:30", "end": "2027-01-12T14:00+05:30", "time_of_day": "late morning",
           "is_planned": true},
  "people": "about 5,000", "official_source_quoted": true, "confidence": 0.8, "language": "mr"
}
```

### 7.3 Geoparsing: an Indian gazetteer of our own

- Import the **OpenStreetMap India extract** (Geofabrik, updated daily) into PostGIS with an osm2pgsql flex style that
  keeps only what we need: named roads (with `ref`, `lit`), places (city, suburb, neighbourhood, locality), points of
  interest (stations, markets, temples, ghats, chowks, gates), admin boundaries, beaches, paths and forests. Expect a
  few GB; check free disk first.
- **Aliases table:** old and new names, abbreviations (CST, VT and Chhatrapati Shivaji Maharaj Terminus),
  transliterations (Devanagari and Latin), common misspellings. Gemma proposes aliases; a string-similarity check
  accepts them.
- **Resolution order:** exact alias within the city boundary, then fuzzy (trigram) within the city, then Google
  Geocoding (India Essentials free cap) for what is left. Google results are used for that event only and not stored
  beyond Google's caching rules; our OSM gazetteer is the permanent store.
- Words like "near", "opposite", "behind" keep the landmark point and widen the spread.

### 7.4 Clustering and corroboration

- **Same event** when category matches, geometries are within 1 to 3 km, times overlap, and summary embeddings are
  similar (cosine above 0.8). Wire copies of one story count once.
- **Confidence** = 1 - product over independent sources of (1 - reliability x specificity). Priors: official 0.95,
  major outlet 0.8, local outlet 0.65, video or social 0.4, a user report 0.3 to 0.8 by reputation (a Beta
  distribution of the reporter's past confirmed and refuted reports). An official denial is a strong negative.
  Confidence fades if a long event is not reconfirmed.
- **Bursts ("many signals from one place").** Every 5 minutes, counts per H3 cell (about 0.1 km2) per 30 minutes are
  compared with what history and the current number of Saarthi users there would predict (Poisson test, neighbours
  pooled). A burst creates a grey "checking" area, never a red zone, and starts the investigation agent.

---

## 8. Dynamic geofences: shape, emergence and decay

### 8.1 The model

For an H3 cell, a time and a user:

```
risk(cell, t, user) = sum over categories c of  w_user(c) * [
      B_c(cell) * H_c(hour_of_week(t)) * S_c(month(t), festival(t))          # what usually happens here and now
    + sum over live events e of c:  sev_e * conf_e * K_c(distance(cell, shape_e)) * D_c(t, e) ]   # what is happening

K_c(d) = 1 inside the event's shape, then exp(-d^2 / (2 * sigma_c^2)) outside
D_c(t, e) = 1 while the event is on; after it ends 0.5 ^ (time since end / half-life_c)
```

- **B (baseline):** smoothed counts from history, shrunk towards the city average where data is thin, and divided by
  how much each area is covered in the news (fairness, section 20).
- **Near-repeat (self-exciting process):** a crime raises nearby risk for a while and the rise decays over days and
  hundreds of metres; this is the Hawkes model used for burglary prediction (Mohler and colleagues, 2011). Its decay
  and distance are fitted per city and category once data allows; until then the defaults in 7.1 are used.
- **H (hour of week, 168 values) and S (month and festival multipliers):** see 8.3.
- **w_user(c):** personal weights (8.4).

### 8.2 Factors you listed, and how each enters

| Factor | How it enters |
|---|---|
| Previous data (1 to 5 years) | baseline B, near-repeat parameters, recurring seasonal events |
| Current data | live events with their own shape and decay |
| Time of day and day of week | H: profiles per category; night-only categories |
| Date and season | S: monsoon, winter fog, summer heat, peak tourist months |
| Festivals and big events | S plus explicit festival events with known routes and venues from the calendar and knowledge base; they appear on the date by themselves |
| Weather now | multiplies flood, road hazard, landslide and heat categories |
| The user | w_user: who is travelling, how, and how cautious they want to be |
| Many signals from one place | burst detection, then investigation |
| Official orders | explicit zones with the official area and validity |

### 8.3 Time profiles without fake precision

Hierarchical priors: a national profile per category (hand-set from criminology and road-safety literature),
adjusted per city as evidence arrives (Dirichlet smoothing: a city profile needs many timed events before it moves
far from the national one). Timed evidence comes from article text ("late on Saturday night"), Saarthi reports and SOS
timestamps. Seasonal multipliers come from 5 years of GDELT counts per month, divided by total news volume per month
so a busy news month does not look dangerous.

### 8.4 Personalisation

| Profile fact (with consent) | Effect |
|---|---|
| Travelling solo, or a woman travelling solo at night | harassment and night_isolation weight up |
| With children or older people | crowd, heat and road hazard up |
| Asthma or heart condition (medical profile) | air and heat up |
| Two-wheeler or self-drive | road hazard and traffic up |
| Mobility needs | crowd and terrain up |
| First time in India or in the state | scam up |
| Caution setting: relaxed, balanced, cautious | thresholds move by -0.1, 0, +0.1 |

The zone sheet says "Shown because you are travelling solo at night" when personal weights changed the result.

### 8.5 Shape: events keep their real shape

Two kinds of zone:
- **Explicit zones** keep the geometry of the event: a march is the road it walks, a flood is the flooded localities,
  a prohibitory order is the ward.
- **Diffuse zones** come from the risk field: cells above a level are merged into polygons.

**Geometry resolver** (examples):

| The text says | Shape | How |
|---|---|---|
| "March from Shivaji Nagar to the Collector office via FC Road, 11 am to 2 pm" | road corridor | gazetteer finds both ends and FC Road; route along the OSM road graph (pgRouting) forced through FC Road; buffer 30 m; 100 m circles at assembly and end points; window 10:30 to 14:30 |
| "Waterlogging on the Sion-Panvel highway near Chembur" | road segment | match the named way near the landmark; 500 m of it; buffer 25 m; until rain stops plus 6 hours |
| "Flooding in Kurla and Sion" | locality polygons | OSM suburb or neighbourhood polygons; else Voronoi cells of locality points clipped to the city |
| "Prohibitory orders in the old city" | area | admin or ward polygon |
| "Fire at Crawford Market" | venue | OSM building polygon plus 150 m |
| "Chain snatching near Andheri metro station" | point | the station, spread 200 m |
| "Leopard seen near the Sinhagad trail" | natural feature | the OSM path plus 200 m, dawn and dusk only |
| "Bharat bandh tomorrow" | city | whole city at "disruption" level with transport notes |
| "Rip currents at Calangute" | coastline | OSM beach polygon plus a sea-side buffer |

### 8.6 From the field to polygons

Every 15 minutes for active cities (and at once for a new event, recomputing only the affected cells):
1. Compute risk on H3 resolution 10 cells (about 0.015 km2) for live events and resolution 9 (about 0.1 km2) for
   baselines, with numpy. A city has 3,000 to 100,000 cells: well under a second.
2. Three levels: caution, avoid, danger, sent to older app builds as MEDIUM, HIGH and CRITICAL (LOW is kept for
   "checking" areas). Thresholds are calibrated on backtests so that "danger" means a measured chance of an
   incident.
3. Cells above a level are merged (h3 to polygon), smoothed (buffer out then in), simplified to 10 m, and tiny islands
   removed unless an explicit event made them.
4. Each zone gets: reasons (top contributing events and categories), sources, confidence, `valid_until`,
   `next_review_at`, and a **schedule for the next 48 hours** in 30-minute steps (level per step), computed from the
   time profiles, event ends and decay.
5. Zones are versioned; phones fetch only what changed since their version.

### 8.7 How the phone uses zones

- `GET /v2/zones/sync?bbox=...&since=<version>` returns changed zones as GeoJSON with encoded polygons plus
  schedules; the app stores them in SQLite, the guardian in its own store.
- The guardian checks "am I inside an active zone now" offline: bounding box prefilter, then ray casting, then the
  schedule for the current time. No server call is needed to know that a night-only zone switched on at 8 pm.
- The map shows polygons and corridors coloured by level, with a time slider (now, tonight, tomorrow morning) driven
  by the schedules, and a sheet: what, why, sources, confidence, "last confirmed 20 min ago", a safer way around, and
  "Report a change".

### 8.8 Real-life improvements over the request

- Fixed radii are replaced by real shapes, and circles are only used where the event really is a point.
- Zones decay by schedule even offline; no zone lives forever because a cleanup job failed.
- New cities get a history-based baseline within minutes (one BigQuery read of the India copy), long before their
  knowledge base is finished.
- Monsoon waterlogging roads and festival routes are learned from past years, so they appear before this year's
  first report.
- "Checking" areas make early signals useful without crying wolf.
- Backtesting (section 21) decides thresholds, not intuition.

---

## 9. Research agent for unconfirmed information

**When it starts:** a high-impact event with confidence between 0.3 and 0.7; a burst; conflicting sources; an
unverified authority entry; a user asking "is it safe to go to X now?".

**Steps** (budgeted: at most 8 tool calls and 3 minutes, unless it is critical):
1. Turn the claim into questions: what, where, since when, still going on? (Gemma)
2. Look inside: other Saarthi signals within the radius and time, SOS, mesh relays, reports, authority entries.
3. Look at news: GDELT DOC for the place and keywords in the last 24 hours, Google News RSS in English and the state
   language, SACHET.
4. Check traffic: Routes API travel time on the affected road now versus typical. A march or blockage shows up.
5. Ask people nearby (opt-in "Local helper"): a one-tap question ("Is there a protest on FC Road right now? Yes, No,
   Not sure") to at most 20 helpers within 2 km, answered within 10 minutes. Answers are weighted by each helper's
   track record; nobody sees who asked or who answered.
6. Optional paid step for high impact: grounded web search (within your cap).
7. Post to the authority dashboard's "Needs verification" queue.
8. Verdict by the judge model over the evidence list: confirmed, refuted, ongoing-unclear. Confidence is updated;
   a re-check is scheduled (10 minutes, 30, 2 hours) until resolved or expired.

**What the traveller sees:** "What we know" and "What we do not know yet", with times. The evidence log is kept for
the authority dashboard and for learning which sources were right.

**Safeguards:** a helper gets at most 3 questions a day; answers from one cluster of phones count as one; a question
is never about a person, only about a place.

---

## 10. OS geofencing on the phone

**What you heard is right:** Android's Geofencing API lets the app register areas with Google Play services, which
watches them with low-power location and wakes the app (through a `PendingIntent` to a `BroadcastReceiver`) when the
phone enters, stays in (dwell) or leaves one, even when the app is closed.

**Research findings that shape the design**
- At most **100 geofences per app per device user**. Only circles. Google recommends a radius of at least 100 m.
- In the background, alerts come about **every couple of minutes**, not instantly; `setNotificationResponsiveness`
  can make them lazier to save battery.
- Needs background location ("Allow all the time", Android 10 and later), which Android asks for separately, after
  foreground location.
- On Android 12 and later, a geofence or activity-transition event is one of the allowed reasons to **start a
  foreground service from the background**, but a service started from the background gets location only with the
  background location permission.
- Geofences are lost after a reboot, after Google Play services data is cleared, or when location is turned off;
  the app must register them again (the guardian's existing `BootReceiver` and watchdog can do this).
- iPhone (if the iOS build ships): 20 monitored regions per app.

**Design**
- **Pick the best 99:** score every zone near the phone and along the trip by level x closeness x whether it is active
  in the next hours x whether the user's plan goes there; register the top ones. Long corridors become 2 to 5 circles
  along the road; a polygon becomes its smallest enclosing circle.
- **The 100th geofence is a "refresh fence":** a circle of 3 to 5 km around where the set was chosen. Leaving it wakes
  the app to choose the next set. So the limit never matters, wherever the traveller goes.
- **On a trigger:** check the real polygon and the schedule offline (8.7). Only an active zone at caution level or
  above, for this user, gives a notification, at most once per zone per day, with what, why, and a safer way.
- **More than safety, same mechanism:** arrival at a city, station or airport (the arrival brief, section 16), dwell
  at a place in the knowledge base (an audio story or tips), entering a known scam hotspot (a quiet tip),
  location-based reminders from chat ("remind me at Nahargarh at sunset").
- **Guardian stays the primary watcher** when it runs; OS geofences are the safety net when the guardian is off,
  killed by the phone maker's battery manager, or in battery-saver mode.

**On-device checks after this ships** (run on the test phone; leave Wi-Fi, mobile data, Location and Bluetooth as
they are):
1. Settings > Permissions shows "Location: Allow all the time". Expected: the "Zone alerts when the app is closed"
   switch can be turned on; if not, the app explains how.
2. Add a test zone (authority dashboard, "Test zone", 150 m around where you are), close Saarthi from recents, walk
   out of the zone and back in. Expected: within about 2 to 5 minutes a notification "You are in a test zone" with a
   Why button.
3. Restart the phone, do not open Saarthi, walk in again. Expected: the same notification (geofences re-registered
   after boot).
4. Take a ride of more than 5 km. Expected: Settings > Diagnostics shows "Zone set refreshed" with the new time.

---

## 11. Alerts engine (same model as zones)

Alerts reuse events, zones and the corroboration score, so the same intelligence decides what is worth telling.

**What can become an alert:** a zone created or raised on the user's current position, route or plan for the next
hours; official warnings (CAP, Weather API); timely knowledge ("Amer Fort is closed today for a state event", "the
last metro leaves at 23:00"); group events (someone separated, someone sent SOS); personal (a check-in timer ran out).

**Relevance score** = severity x closeness in space and time to where the user is or will be x personal weight x
novelty (not told before) x confidence. Above the push threshold it is a notification; otherwise it goes to the
in-app inbox and the daily brief.

**Fatigue control:** at most 3 non-critical pushes a day (adapts to what each user opens or dismisses); quiet hours;
updates edit the same notification instead of adding new ones; critical alerts (official red warnings, SOS of a group
member, entering a danger zone) ignore budgets and quiet hours.

**Text that helps:** short, specific, with an action: "Avoid FC Road until 2 pm: march. Take JM Road instead." Written
by a template filled from the event, polished by the model only when the template is not enough; translated to the
user's language and cached.

**Learning:** "Not relevant" and "Wrong" buttons on every alert and zone; they adjust that user's weights (online
logistic regression) and feed the reporter and source reputations.

---

## 12. City knowledge base (the MVP)

Goal: for every city in the registry, a deep, current, cited knowledge base covering **every tourist place in
detail**, including the small things other apps miss: which gate has the shorter queue, where the touts stand, what
the auto should cost, what the dress code really is, which day a place is shut, which stall the locals queue at.

### 12.1 Sources and what is allowed

| Source | Access | What we take | Limits and terms |
|---|---|---|---|
| Wikivoyage, Wikipedia, Wikidata | full dumps and APIs | city skeleton, sights with coordinates and ids, history, getting around | CC BY-SA: attribute; text derived from Wikivoyage must stay CC BY-SA, so store facts and our own wording |
| OpenStreetMap (India extract) | local PostGIS | every attraction, gate, toilet, ATM, hospital, police station, opening hours where tagged | ODbL: show "Map data OpenStreetMap contributors" |
| ASI and state tourism sites | polite crawling of public pages | official ticket prices, timings, closures for protected monuments | official, high credibility |
| Google Places API (New) | per request | ratings, hours, photos, AI place and review summaries (English, India supported) | Google's terms forbid building our own database from Places content: store only place IDs (allowed indefinitely), fetch details live, show them with Google attribution on a Google map |
| YouTube Data API v3 | API key | discovery: search, video details, comments | 10,000 units a day; `search.list` has its own bucket of about 100 calls a day; `videos.list` and `commentThreads.list` cost 1 unit. `captions.download` needs edit rights on the video, so it does not work for other people's videos |
| Gemini video understanding | Gemini API | the content of public YouTube videos and Shorts, from the URL | free tier: up to 8 hours of YouTube video a day; up to 10 videos per request on newer models; public videos only |
| Instagram | Graph API hashtag search, with a Business or Creator account and Meta App Review | captions, links, counts for top and recent posts of a hashtag | 30 unique hashtags per rolling 7 days; no stories; scraping reels breaks Instagram's terms and gets accounts banned |
| Users | in app | corrections ("this is closed now"), tips, shared reels and videos | reputation-weighted |

**About transcripts:** the popular `youtube-transcript-api` library is blocked from cloud servers by YouTube and
needs paid residential proxies. Gemini reading the URL avoids that problem entirely and also sees what is on screen
(signboards, queues, prices on boards).

**About reels:** creators who post reels mostly post the same clips as YouTube Shorts, which we can analyse lawfully.
Instagram captions come from the hashtag API within its limits (rotate 30 hashtags a week across cities). And
**Share to Saarthi** (section 16) turns reels a traveller saved into places in their trip.

### 12.2 Pipeline per city (resumable, idempotent, with a budget)

1. **Skeleton (minutes):** OSM attractions, Wikidata ids, Wikivoyage sections, ASI facts, Places place IDs and
   popularity. Result: a usable guide on day one.
2. **Discovery (hours):** YouTube queries per city (guide, things to do, scams, food, budget, "<year> vlog", Hindi and
   the state language) and per top attraction ("<place> tips", "<place> guide", "<place> entry"). Filter: last 24
   months (older only for evergreen topics), 3 to 40 minutes for long videos, Shorts separately, at most 3 videos per
   channel, enough views for the channel's size. **Rank by expected new information:** a video about places or
   topics we know little about scores higher (active learning), so the budget goes where coverage is thin.
3. **Video analysis:** Gemini from the URL with a fixed extraction schema: facts with the second they appear at (for
   "watch at 3:42" links), place, attribute, value, price with currency and date seen, tips, warnings, scams, crowd
   times, dress codes, photography rules, accessibility, food and where, how to get there, hidden spots. Long videos
   use low media resolution (about 70 tokens a frame) and 1 frame every 2 to 5 seconds; audio is about 25 tokens a
   second, so a 15-minute video is roughly 35,000 tokens. (Users report that clipping offsets no longer clip the
   audio of a YouTube URL; avoid relying on clipping.)
4. **Comments:** the top comments of each analysed video, for corrections and updates ("closed since March", "now
   Rs 500").
5. **Consolidation:** claims about the same place and attribute are clustered; conflicts are settled by recency,
   source credibility (official above video above comment) and agreement; the result is a fact with a value or
   range, `observed_at`, sources, confidence and a freshness class. Disputed facts are marked and shown as ranges.
6. **Guide pages:** per city and per place, sections (overview, best time, how to reach, tickets and timings, what to
   see, tips, scams and warnings, food nearby, accessibility, etiquette, photography, combine with). Written by the
   model **only from fact ids** (each sentence cites facts), so it cannot invent. Other languages are produced on
   first request and cached.
7. **Index:** chunks of sections in Postgres with a GIN full-text index, trigram for names, pgvector HNSW for
   EmbeddingGemma vectors, plus filters (city, place, category, freshness). Search = both indexes fused by reciprocal
   rank, optionally reranked.
8. **Packs:** per city, a SQLite file with sections, facts, vectors and a small zone snapshot, built on the server
   with the **same embedding model the phone uses**, so the phone downloads a ready index instead of spending minutes
   building one. A parity test makes sure server and phone vectors match (cosine above 0.98 on a sample).
9. **Refresh:** freshness classes decide re-checks (prices and hours every 30 to 90 days, tips every 180 days,
   history never); monthly discovery for new videos; any "This is wrong" from a user re-opens the fact.

### 12.3 Coverage targets and quality

- Every attraction in the top 50 of the city (or every one with enough reviews) has at least 12 facts across at least
  6 attribute types from at least 3 independent sources.
- City sections: getting around, safety by area and time, scams, food, culture and etiquette, money and SIM, health,
  emergency numbers, seasons and festivals, day plans.
- A **coverage score** per city is shown in the authority dashboard; gaps drive the next discovery round.
- An evaluation set of 50 questions per pilot city (section 21) is answered after every rebuild.

### 12.4 Time and cost per city

About 60 long videos and 40 Shorts per city is about 2.3 million input tokens. On the free tier the limit is the
8 hours of video a day, so a city takes about 2 days of the video budget; several cities run in parallel only if we
accept slower builds. Paid on Vertex AI with Flash-Lite list prices it is around $1 per city; that would come out of
the credit (section 17.2 explains why the credit is tight). Text-side extraction and consolidation fit in Gemma's
free quota.

### 12.5 Real-life improvements over the request

- Facts with dates and sources instead of a blob of text: the app can say "Rs 600 for foreigners, seen 3 weeks ago in
  two videos and on the ASI site".
- Server-built packs: phones save battery and time; the knowledge base works offline.
- Active-learning video selection spends the video budget on gaps, not on the 40th "top 10 places" video.
- Comments catch changes that the video itself does not know.
- Discovery in Hindi and the state language finds local tips that English videos miss.

---

## 13. Saarthi chat, reimagined

### 13.1 What it feels like

- "Plan tomorrow in Jaipur, slow pace, vegetarian, back by 7" gives an **editable day timeline** (drag to reorder,
  swap a place), a map of the route with zones, costs, and "Add to my trip".
- "Is it safe to walk from Hawa Mahal to my hotel now?" gives the safest walking route on a small map, the zones it
  avoids with reasons, and "Share my walk with my group" (asks first).
- A photo of a menu gives a translated menu with veg marks and whether prices are normal for the area.
- A photo of a monument gives its name, a two-minute story, entry tips, and "Play as audio".
- "Make a card for my driver to take me to my hotel" gives a big-text card in the local script with the address and
  a Play button.
- "What should I pack for Ladakh next week?" gives a checklist saved to the trip, with altitude advice tied to the
  medical profile.
- "Remind me at Nahargarh at sunset" creates a place-and-time reminder (OS geofence plus sunset time).
- Voice in any common Indian language; answers in the same language, spoken if asked.

### 13.2 How it works

- **One agent loop** with function calling, replacing keyword routing. Default model: Gemma 4 26B A4B on the free
  tier (Google's own Gemini API sample passes tools to it; a spike test confirms multi-turn tool use first), with a
  provider-neutral JSON action format as fallback. Images and long contexts go to Flash-Lite; complex multi-day plans
  go to Flash when its 20 daily calls allow, else Gemma 4 31B with a compact context. Context is kept to about
  4,000 tokens (retrieve facts, not pages): Gemma's free limit is 16,000 tokens a minute per model, so context size
  decides how many people the free tier can serve at once (section 4.1).
- **Tools:**

| Group | Tools |
|---|---|
| Knowledge | `kb_search`, `place_details`, `nearby_places`, `opening_hours`, `ticket_prices`, `best_time` |
| Live | `weather`, `air_quality`, `zones_near`, `alerts_near`, `news_near`, `traffic_on_route` |
| Planning | `plan_day` (OR-Tools), `route_options` (Routes API, scored against zones), `estimate_costs`, `fare_check` |
| Research | `verify_claim` (investigation agent, short budget), `web_search` (free sources first, paid lane if allowed) |
| Media | `identify_landmark`, `read_text_in_image`, `translate`, `transcribe` |
| App actions | `add_to_trip`, `create_checklist`, `create_reminder`, `start_live_share`, `set_checkin_timer`, `open_map_with_layers`, `create_group`, `call_number`, `save_place` |
| Memory | `remember_preference`, `forget` |

- **UI blocks** (a whitelisted catalogue, like the A2UI idea behind Flutter's GenUI SDK, which is still alpha):
  `place_card`, `place_carousel`, `map_preview` (route, zones, pins), `day_timeline` (editable), `checklist`
  (editable), `comparison_table`, `cost_breakdown`, `weather_strip`, `phrase_card` (big text, local script, audio),
  `fare_check`, `safety_brief`, `quick_replies`, `confirm_action`, `source_list`. Each block has a JSON schema and a
  version; the app renders unknown versions as text. If GenUI leaves alpha later, the catalogue maps onto it.
- **Stream protocol (SSE):** `text_delta`, `tool_started`, `tool_finished`, `block`, `action_request`
  (always needs a tap unless it is harmless, like opening a map), `suggestions`, `done`. Edited blocks send a
  `block_event` back so the agent knows ("moved Albert Hall to 5 pm").
- **Safety of actions:** SOS is never started by the model; it can only show the SOS button. Sharing location, calling
  and creating groups need confirmation.
- **Memory:** preferences (diet, budget, pace, interests, mobility, language) learned from chat and behaviour, stored
  per user, shown in "What Saarthi knows about me" where each item can be edited or deleted.
- **Conversation store:** in the database, not in process memory, so restarts and several workers keep history.
- **Speed:** retrieval and the first tool calls run in parallel; a short KB-based first line streams while the plan is
  composed; a semantic cache answers repeated city questions instantly. Targets: first words within 1.5 seconds;
  KB search under 80 ms on the VM.
- **Offline:** the on-device model with the city pack (already built), now with server-made indexes.
- **Voice:** on-device speech-to-text first (free, private); Gemini audio input for languages the phone does not
  handle; Sarvam or Bhashini for Indic speech if quality needs it. Gemini's Live API (real-time voice) has run on
  preview models, and a third-party report says two of them were shut down in November 2026, so a real-time voice
  mode waits until a stable model exists.

### 13.3 Real-life improvements over the request

- The model proposes; the app confirms. Actions stay safe and trust grows.
- Exact times, distances and costs come from tools and solvers, not from the model's memory.
- Answers cite facts with dates, so "is this still true?" has an answer.
- The chat works within the free quotas by keeping contexts small and caching common answers.

---

## 14. Smartness in every feature

| Feature | What becomes smart | Signals | Technique | Phase |
|---|---|---|---|---|
| Home | A "Now" card that changes with the moment: arriving, exploring, evening, heading back; cards ordered by what matters now; morning brief and evening recap | time, place, trip phase, weather, zones, plans, what the user opens | rules plus a bandit (Thompson sampling) for card order | 4 |
| Map | Polygons and corridors, time slider, safest route, "why" sheets, places from the knowledge base as a layer | zones v2, KB, Routes | section 8 | 1 |
| Safety score | Explainable and personal, with a forecast for the next 6 hours ("drops to 58 after 9 pm here") | zones with schedules, weather, AQI, health profile | risk field at the user's point | 1 |
| Alerts | Ranked, de-duplicated, budgeted, in the user's language | section 11 | relevance model | 4 |
| Chat | Agent with tools, blocks and actions | section 13 | cascade | 3 |
| Trips | Auto-planning, conflict detection (closed that day, too far, rain, festival crowds), Plan B when something changes | KB facts, zones, weather, calendar | OR-Tools plus model | 3 to 4 |
| Groups | Smart meeting point (safe, open, easy to find), separation alert in crowds, everyone's ETA | live locations (consented), zones, crowd events | rules | 4 |
| SOS | Context attached automatically (nearest police and hospital, zone, language of the responder), voice note summarised for responders, accidental-trigger check | location, motion, KB | rules plus model | 4 |
| Mesh | Prioritise relaying by urgency and group; nothing new needed in the protocol | existing | existing | - |
| Medical | Health-aware weights (asthma and AQI, altitude, heat) | medical profile (consented) | section 8.4 | 1 |
| Notifications | Timing learned per user (when they read), quiet hours | opens and dismissals | simple model | 4 |
| Onboarding | Three questions (who travels, pace, interests) instead of long forms; the rest learned | answers, behaviour | rules | 3 |
| Offline AI | Server-built city packs; the right model suggested for the phone (already) | device stats | existing | 2 |
| Authority dashboard | Review queue for events and investigations, coverage score per city, one-tap confirm or refute | events, evidence | section 9 | 1 |

**How Saarthi learns what people prefer (with consent):** an on-device event log (screen opened, card tapped, place
saved, place visited by dwell, alert dismissed, chat feedback) is sent in batches to `POST /v2/events`, aggregated
nightly into interest weights per user (categories of places, pace, budget band, time of day) and into anonymous
city-level statistics (which places travellers actually visit, when). The user sees and edits the result.

---

## 15. What to change in current features

**Design rule for everything in this plan (owner's request):** strong and intelligent underneath, effortless on
screen. Show, then tell: each thing is an icon and a few words, numbers are tiles, a process is a few illustrated
steps, and long text is behind "Read more" or "View details". The server shapes its text for this: guide sections
carry 3 to 5 key points with icons before the prose, place cards give short values for the tiles, zone pages lead
with level, time and what to do, and the chat answers first in one line with cards below.

| Where | Change | Urgency |
|---|---|---|
| `tourist_safety_chatbot/tools/search.py` | Replace Custom Search JSON API (ends 1 Jan 2027). Free sources first: knowledge base, Google News RSS, GDELT DOC, Wikipedia and Wikivoyage APIs; general web search through Brave Search API (no free plan now, but every account gets $5 of credit a month, about 1,000 searches, card required) or Gemini Search grounding on a paid key, only if you approve (section 25) | before 1 Jan |
| `server/tasks/geofence_tasks.py`, `server/geofencing/scraper.py` | Disable the beat entry now; stop the random offset and city-centre zones; delete once zones v2 runs | now |
| `server/routers/geofencing.py` | `/analyze-news` must refuse to create a zone without a resolved location (no Pune default); v1 endpoints keep working and read from zones v2 by converting polygons to their enclosing circles, so older app builds still work | phase 1 |
| `server/geofencing/database.py` | PostGIS geometry columns and spatial indexes; zones v2 tables (section 18) | phase 0 to 1 |
| `server/geofencing/models.py`, `analyzer.py` | Keep the BERT regressors only as an offline fallback until v2 beats them on the golden set, then remove (frees about 530 MB of RAM and two 265 MB weight files) | phase 1 end |
| `server/utils/safety_calculator.py` | Google Weather, Air Quality and Elevation (India free caps) instead of OpenWeather, WAQI and the opentopodata test dataset; stop returning emoji fields (or keep them out of every app screen) | phase 1 |
| `tourist_safety_chatbot/core/*` | Agent loop with tools replaces keyword-routed agents; conversation history in the database | phase 3 |
| `tourist_safety_chatbot/tools/news.py` | NewsAPI's free plan is for development only; use GDELT DOC and Google News RSS | phase 1 |
| `server/routers/knowledge_base.py` | Keep upload for authorities as "manual facts" with source "authority"; add server-built packs and `/v2/kb/*` | phase 2 |
| `server/routers/itinerary.py` | Feed the city registry; per-destination safety from the risk field | phase 0 |
| App map screen | Extract the zone layer into its own widget, then add polygons, corridors, time slider, zone sheet | phase 1 |
| App `geofence_repository.dart`, native `ZoneSync` | Use `/v2/zones/sync` with versions; store geometry and schedules | phase 1 |
| Guardian `ScorePolicy` offline estimate | Point-in-polygon plus schedules instead of circle penalties | phase 1 |
| Assistant | Block renderer, action confirmations, image input, memory screen | phase 3 |
| Backend RAM | Ganache and IPFS run all the time for the digital ID and medical records; measure their memory (deploy > status) before adding PostGIS, workers and a local model | phase 0 |
| Guardian notification (always on) | Calm state now leads with the trip's next step ("Next: Bus to Coonoor · 10:15 am"), then the journey under way ("arrives 11:30 am"); the score's reasons move to tiles. The app hands the native service the next day and a half of timed steps, each with its window, so the line moves on with the app closed. During a tour it says "Guiding at X" and its middle button opens the tour. The stay tip at a sight with a written tour says "You are at X" with Guide me | done |
| Cell towers (audited, kept) | The serving-cell change is the guardian's free movement signal and the phone's own learned map works, so both stay. The server directory was empty (nothing imported it on the server, and the crowd needs three travellers per tower), so phones' cell packs had nothing in them. Now `server/cells/seed.py` fills it from OpenCelliD's free area API around pilot and trip cities (section 24, step 16b) | done |
| Offline assistant tools | The phone's own model reads the kept trip plan (times, way of travel, what is next), finds the nearest hospital, police, pharmacy or ATM in the city guide with Go and Call, guides at a sight by name or by where the traveller stands (from tours kept on the phone), opens app screens, calls an emergency contact, sets reminders and reads the safety score here. Each question is offered only the few tools it needs (five on a small model), and every action is a button the traveller taps | done |
| Risk history (section 6.2) | `server/intel/signals/history.py`: one BigQuery read of GDELT events since 2016 for every city that matters (about once a month, at most once in six days, dry-run sized first and capped at 200 GB billed). Counts are days with reports per locality, category and month. They fill the baselines and month profiles, and make diffuse zones where a locality is reported at least 1.8 times more than its news coverage predicts: capped at caution, only at the category's hours, never pushed, labelled "from past news" | done |
| Check-in timer ("Walk me home") | `server/checkin.py`, `/v2/checkin`: the traveller picks how long and which of their groups. Positions go into a private session nobody sees. At the time the phone's own alarm (and a server push as backup) asks "Are you safe?" with I'm safe and 10 more minutes, which work with the app closed. Five minutes without an answer: the chosen groups get an urgent push and see the traveller on the group map for three hours, marked "Check-in missed"; I'm safe tells them. A 30 second loop in the API (Celery every minute as backup) runs it. Home card with time left, an invitation after 7 pm, an entry on SOS, a screen at `/checkin`, and both chats can offer it | done |
| Ride check | `/ride` and `/v2/checkin` with a ride: a photo of the number plate is read by the small vision model (`ride_plate`, `/v2/checkin/plate`; the photo is not kept), or the plate is typed and normalised (Indian and BH series). Kind (auto, cab, bike taxi, bus), destination from tonight's stay and the next trip stops, and how long. The chosen groups get "on the way" with the plate at once; optionally they see the traveller on the group map ("On a ride") until "I arrived", which tells them. A missed arrival escalates like a check-in, naming the ride. Entry from SOS, the check-in form and both chats | done |
| Help hub | `/help`: call 112 first, helpline tiles that dial (100, 108, 181, 1363, 1930, 101, 1098, 1033, 1915), nearest hospital, police, pharmacy and ATM from the city guide on the phone (works offline) with call and directions, and step cards for a lost passport (e-FRRO, Annexure F), lost phone (Sanchar Saathi CEIR), lost cards, a scam (1930 within the hour), an injury, harassment and a road accident. Walk me home and Ride check from there. Reached from SOS, the emergency numbers sheet and both chats | done |

---

## 16. New features

Ordered by value to a traveller. Effort: S (days), M (a week or two), L (several weeks).

| # | Feature | Why travellers will not want to be without it | Backend | App | Effort | Phase |
|---|---|---|---|---|---|---|
| 1 | Arrival brief | Landing at a new city: a 60-second card and audio with prepaid taxi or metro, typical fares, scams at this station, SIM, weather, emergency numbers, tonight's zones | KB, zones, OS geofence trigger | card, audio | M | 4 |
| 2 | Share to Saarthi | Share any reel, Short, video, Maps link or post into Saarthi; it finds the place and adds it to the trip or wishlist | YouTube via Gemini; caption text and links for Instagram; Places lookup | Android share target | M | 3 |
| 3 | Fair price check | "Auto wants Rs 400 to the fort" gives fair, a bit high or too high, plus a phrase card to negotiate; photo of a menu or price board | fare rules and ranges in KB, Routes distance | fare_check block | M | 3 |
| 4 | Scam radar | Quiet tip when dwelling where a known scam happens ("Gem shop invitations near here are a common scam") | KB scams, OS geofence dwell | notification | S | 4 |
| 5 | Check-in timer ("Walk me home") | Set 20 minutes; if not stopped, group and emergency contacts get location and a note; escalates | alerts, existing live share | timer | S | 4 |
| 6 | Safest route | Walking and driving alternatives scored against zones and lighting at that hour | Routes alternatives plus zone field | map | M | 4 |
| 7 | Daily brief | Morning: weather, today's plan with timings, closures, festivals, zones on the route; evening: recap and tomorrow | all | notification and card | S | 4 |
| 8 | Plan B | Rain, closure or protest affects a plan item: a ready alternative nearby | trips, KB, zones | card | M | 4 |
| 9 | Saarthi Lens | Camera: name a monument and tell its story; translate signboards and menus; read a ticket | Flash-Lite vision with KB candidates | camera screen | M | 3 |
| 10 | Audio stories | Dwell at a place: a 2-minute story in the user's language | KB, Cloud Text-to-Speech (free monthly quota), cached files | player | M | 4 |
| 11 | Offline city pack | Guide, phrasebook, emergency numbers, zones with schedules, offline map | packs; offline map through MapLibre with Protomaps tiles of OpenStreetMap, because Google Maps SDK has no offline download | pack manager | L | 5 |
| 12 | Emergency hub | Nearest open hospital, pharmacy and police with call buttons; 112, tourist helpline 1363, women's helplines 1091 and 181; embassy for foreigners; lost passport steps (FIR, embassy, e-FRRO); lost phone (block the IMEI on Sanchar Saathi) | KB, Places live | screen | S | 3 |
| 13 | Permits and rules | Inner Line Permits (Arunachal, Nagaland, Mizoram, Manipur), protected-area permits for foreigners, dry states, drone and photography rules, dress codes | KB facts with official sources | cards | S | 3 |
| 14 | Ride check | Photo of the auto or cab number plate is read and shared with the group with the time and route | Flash-Lite vision | camera, share | S | 4 |
| 15 | Crowd and best time | "Go before 9 or after 4"; festival crowds; queue tips per gate | KB, calendar, anonymous visit stats | place page | M | 4 |
| 16 | Health on the move | Altitude sickness for Ladakh and Spiti, heat index, AQI with the user's conditions, water and food safety | KB, weather, AQ, medical profile | cards | S | 4 |
| 17 | Money and connectivity | UPI One World for foreign visitors, ATMs, tipping norms, SIM and eSIM steps, a trip budget | KB | cards | S | 4 |
| 18 | Ask locals | Questions answered by opted-in travellers and locals nearby, with reputation | same as crowd verification | screen | M | 5 |
| 19 | Group extras | Smart meeting point, separation alert in crowds, split expenses | groups | group page | M | 5 |
| 20 | Trip journal | Auto-made journal of places and photos, private by default | events | screen | M | 5 |
| 21 | Home-screen widget | Safety level, next plan item, SOS shortcut | existing data | Android widget | S | 5 |

---

## 17. Google Cloud: what to use and how to spend the $300

### 17.1 Services

| Service | Use in Saarthi | Free or price (check the live pricing page before relying on it) | Credit covers it |
|---|---|---|---|
| Compute Engine (existing VM) | everything that runs all day | e2-standard-4 in Mumbai about $0.161 an hour (about $117 a month) | yes |
| BigQuery | GDELT history; India copy; analytics of anonymous events | 1 TB of queries and 10 GB of storage a month free; public datasets free to read within that | yes |
| Cloud Storage | packs, audio stories, backups, model weights | small cost in Mumbai (the free 5 GB is only in some US regions) | yes |
| Maps Platform, India pricing | Places (New), Geocoding, Routes, Weather (with alerts), Air Quality, Elevation, Roads, Time Zone, Static Maps | per SKU per month: Essentials 70,000 free, Pro 35,000, Enterprise 7,000 | yes, during the trial |
| Gemini API (AI Studio key) | the model cascade | free tier as in section 4; the credit does not pay for it | no |
| Gemini Enterprise Agent Platform (formerly Vertex AI) | batch jobs only, if you agree to spend credit | Gemini API list prices for 3.1 Flash-Lite are about $0.25 input and $1.50 output per million tokens (third-party tables; check the Agent Platform price page); batch is usually discounted; confirm the credit applies with a $1 test | should, confirm |
| Cloud Text-to-Speech | audio stories and phrase cards in Indian languages | a monthly free character quota, then per character | yes |
| YouTube Data API v3 | discovery and comments | free, 10,000 units a day | n/a |
| Google Calendar API | public holiday calendars | free | n/a |
| Flood Forecasting API | flood forecasts | free, waitlist | n/a |
| Firebase (Spark) | push (FCM), Remote Config for model and threshold knobs, Crashlytics, App Check to protect the API | free | n/a |
| Cloud Monitoring and Logging, Budgets | alerts on spend and uptime | free tiers | yes |
| Secret Manager | optional, keys stay on the VM env file today | small free tier | yes |

Not needed: Vision API, Natural Language API and Translation (Gemini covers them), GPUs (blocked during the trial),
Cloud Run (the VM has room; Cloud Run jobs are a later option for bursty knowledge-base builds).

### 17.2 The credit runway, honestly

- Trial started 14 December 2026; credit valid 90 days, so until about 14 March 2027.
- The VM, disk and IP cost about $4.3 a day: $300 lasts about 68 days, so **the credit ends around 20 February**.
- Every $10 of other spending (Maps above free caps, BigQuery above 1 TB, Vertex AI) moves that date about 2 days
  earlier.
- So: design on free tiers; spend credit only on (a) the 5-year GKG copy if wanted (about $15 to $20), and
  (b) optionally the first 10 to 20 city knowledge bases on Vertex AI (about $1 each) if you want them faster than the
  free video budget allows.
- After the trial, the VM is the only real cost. Options are in section 25 (stay on GCP paid, a 1-year commitment for
  a discount, a smaller machine after measuring memory, or another host).
- Set a budget with alerts at 50, 75, 90 and 100 percent now (section 24, step 1).

---

## 18. Data model and APIs

### 18.1 New tables (Postgres with PostGIS, pgvector, h3)

| Table | Key columns |
|---|---|
| `cities` | section 5 |
| `gazetteer_names` | `name`, `normalized`, `lang`, `kind` (road, locality, landmark, venue), `geom`, `city_id`, `source` (osm, alias, google), trigram index |
| `raw_items` | `source`, `url`, `fetched_at`, `published_at`, `lang`, `title`, `text_hash`, `status` |
| `signals` | `raw_item_id` or `user_report_id`, extraction JSON, `category`, `geom`, `time_start`, `time_end`, `confidence` |
| `events` | clustered signals: `category`, `subtype`, `geom` (any shape), `sev`, `conf`, `time_start`, `time_end`, `status` (checking, confirmed, refuted, over), `sources[]`, `evidence[]` |
| `baselines` | `city_id`, `category`, `h3_index`, `value`, `version` |
| `time_profiles` | `city_id` or national, `category`, `hour_of_week[168]`, `month[12]` |
| `zones` | `id`, `version`, `city_id`, `kind` (explicit, diffuse, checking), `level`, `geom`, `schedule` JSON, `reasons` JSON, `sources[]`, `confidence`, `valid_until`, `next_review_at` |
| `investigations` | `event_id`, `steps` JSON, `verdict`, `cost` |
| `crowd_questions` / `crowd_answers` | question, area, expiry; answer, helper reputation snapshot |
| `places` | `city_id`, names, `google_place_id`, `osm_id`, `wikidata_qid`, `geom`, `category`, `popularity` |
| `facts`, `claims`, `sources` | section 12 |
| `guide_sections`, `kb_chunks` | text, `embedding vector`, `tsv`, fact ids |
| `user_memory` | preference, value, source, `updated_at` (in MySQL, next to the user, encrypted like the profile) |
| `app_events` | anonymous or consented event log, kept 90 days, aggregated nightly |

### 18.2 New endpoints (v1 keeps working)

- `GET /v2/zones/sync?bbox&since` and `GET /v2/zones/{id}` (detail with reasons, sources, timeline)
- `GET /v2/zones/fences?lat&lng` (built): the up to 99 circles the phone asks Android to watch while Saarthi is
  closed (zones in force in the next 12 hours, nearest and on today's and tomorrow's trip stops first; long road
  corridors as 2 to 5 circles) and the refresh circle (1.5 to 5 km) whose exit asks for the next set. Each fence
  carries the schedule, hourly pattern and real shape, so the phone decides offline whether to warn.
  `kinds=zones,arrival,places` adds, for travel tips, an arrival circle around the next trip cities (the arrival
  brief) and dwell circles around the best-known sights within 3 km (one short tip after a stay: a known scam
  first). Zones keep the room they need; sights give way first.
- `GET /v2/cities/{id}/arrival?lat&lng` (built): the arrival brief (first steps, typical prices, what to watch out
  for, good to know; also in the phone pack as `arrival`) with the weather now and the zones in the city in force
  in the next 12 hours.
- `GET /v2/now?lat&lng` (built): Home's "Right now", at most 3 items (icon, title, one line, route): the most
  relevant zone near the traveller or on today's stops, the weather turning in the next 8 hours (rain, heat,
  cold), and Plan B for today's stops that are closed that weekday (guide card, hours facts, OpenStreetMap
  opening_hours), inside an avoid or danger zone, or outdoors in the rain, each with an open alternative of the
  same kind within 6 km. The same items make the morning brief: one push between 7:15 and 9:30 in India on a trip
  day, unless `brief: false` in the watch (Settings > Safety > Morning brief).
- `/v2/trip` (built): the trip as legs (12 modes: flight, train, bus, cab, own car or bike, rental, auto, metro,
  ferry, walk, other; times, carrier, number, seat, PNR, status), stays and visits. `GET` the plan with its
  summary and suggestions (clashes, tight connections, nights without a stay, late arrivals, waitlisted tickets,
  places not on the map, closed days with a Plan B swap, zones, and guide tips that cite facts); `PUT {rev, plan}`
  keeps an edit (409 when another device or Saarthi changed it meanwhile); `POST /preview` diffs a plan item by
  item; `POST /resolve` puts a typed name or a station or airport code on the map; `POST /import` (files and text:
  PDF tickets, screenshots, photos, notes, voice) starts a reading job and `GET /import/{job}` returns its steps,
  then the merged plan, the changes, questions and suggestions. The legacy destinations list is projected from the
  plan, so the map, geofences and Home keep working. Saarthi proposes trip changes in chat as a `trip_change` card.
- Chat knows the whole app (built): `app_action open_screen` opens any of 22 screens (trip, ticket import, a city's
  guide or arrival brief, emergency profile, offline assistant, permissions...), `profile_change` proposes adding or
  removing emergency contacts and health notes as a preview card (Keep, Undo, or "Edit myself"), and each message
  carries a small `phone` context: guide cities on the phone (only when trip or location is shared), whether the
  offline assistant is installed, and how many emergency contacts there are.
- `/v2/decisions` (built): changes Saarthi wants to make on its own (today: swapping a stop that is closed or hit
  for its Plan B). Each is asked in a notification with two buttons; unanswered, the Home card asks; with no
  answer by the deadline (at most 2 hours, and 45 minutes before the stop) Saarthi does its default and sends
  "Done" with Undo. It acts alone only on reversible changes to the traveller's own plan, never on anything that
  contacts others or shares location. `GET` lists open questions and the last day's answers, `POST /{id}
  {answer}` answers, `POST /{id}/undo` reverts (409-free: a plan changed meanwhile is reported, not overwritten).
  The morning brief leaves out a Plan B that is already a question.
- `/v2/guide` (built): Saarthi as a guide at a museum, fort, temple, garden or viewpoint. `GET /tour/{place_id}`
  returns the place's tour: a hook, a welcome, 2 to 8 stops in visiting order (key points, one thing to look for,
  a story a guide would tell), etiquette, "did you know" lines and sources. It is written only from numbered
  sources (the knowledge base's facts, the place's Wikipedia article when the link really is about it, and web
  pages about its history and what to see) and a stop with nothing behind it is dropped. The first ask starts
  writing it in the background and answers 202 until it is ready; thin places answer 404 for three days. The
  knowledge-base step writes tours for each city's three most visited sights ahead of time, and the city pack
  carries them so the tour works offline. `GET /near?lat&lng` lists guide-worthy places around the traveller.
  The app's tour screen reads the stops aloud one after another (an audio guide), keeps which stops were seen, and
  "Ask the guide" sends questions (typed, spoken, or a photo: "What is this?") with only the place and the stop,
  no location. In chat, `start_tour` shows a tour card.
- `GET /v2/risk/point?lat&lng&at` (explained score and 6-hour forecast)
- `POST /v2/route/safety` (alternatives scored)
- `POST /v2/reports` (text, photo, voice), `POST /v2/crowd/{question_id}/answer`
- `GET /v2/cities`, `GET /v2/cities/{id}/kb/pack` (ETag, delta), `GET /v2/kb/search`, `GET /v2/places/{id}`
- `POST /v2/kb/prefetch` (built): which guides a phone should hold. The next itinerary stop comes on any network
  once the traveller is within 150 km or 3 days of it, the current city at the latest on arrival, later stops on
  Wi-Fi. The guardian service asks the same while the app is closed and leaves the guides for the app to take in.
  Guides are also merged into the existing `/knowledge-base` JSON, so app versions without this get them by name.
- `POST /v2/chat/stream` (built): server-sent events. Text arrives as `data: {"delta": ...}` like the old endpoint,
  so older app versions still read it; `event: tool` (progress), `event: block` (cards), `event: action` (buttons),
  `event: suggestions`, `event: done`, then `data: [DONE]`. `event: error` means "answer on the phone instead". A
  message that sounds like an emergency gets the SOS and 112 buttons before any model runs. 12 messages a minute
  and 300 a day per traveller. `POST /v2/chat/block-event` (a card edited on the phone), `GET /v2/chat/{id}`.
- `GET/PUT/DELETE /v2/me/memory` (built)
- Alerts (built): `PUT /v2/alerts/watch` (position rounded to about 500 m, the next 12 trip stops, optional quiet
  hours; kept in Redis for a day, never in a database), `DELETE /v2/alerts/watch` (Settings > Safety > Area alerts
  off), `GET /v2/alerts/inbox` (what the engine kept for the app), `POST /v2/alerts/feedback` (useful,
  not_relevant, wrong; 60 an hour). Pushes are `type: zone_alert`, `route: /zones/{id}`, `critical: 1|0`.
- `POST /v2/events` (consented telemetry)
- Authority (built): `GET /v2/verification` (events still being checked, with what the research agent found and
  when it looks again), `POST /v2/events/{id}/confirm`, `POST /v2/events/{id}/close` (over or refuted),
  `POST /v2/events/{id}/investigate` (check now). `GET /v2/zones/{id}` carries the latest check as
  `event.check` {verdict, known, unknown, next}.

---

## 19. Infrastructure changes

- **Postgres image (as built):** `postgis/postgis:15-3.5-alpine` plus pgvector 0.8.1, the same major version as
  today's `postgres:15-alpine`, so the existing data directory is used as it is (no dump and restore). h3-pg is not
  needed yet (zones are polygons with a schedule). Extensions are created at start; the intelligence tables are
  created if missing.
- **Workers:** new Celery queues `ingest`, `llm`, `geo`, `kb` in the existing worker container first (concurrency
  tuned), split into separate containers only if memory allows.
- **OSM import:** a one-off `provision` action downloads the India extract and imports the needed layers; weekly
  refresh with change files.
- **Local models:** EmbeddingGemma and the small classifiers load lazily (like `lazy_model.py`) and unload when idle.
  A llama.cpp server for Gemma 4 E2B is optional and only after measuring free RAM.
- **Python packages:** `h3`, `pgvector`, `ortools`, `fasttext` (language ID), `google-genai` (already), `geoalchemy2`
  (already), `shapely` (already), `osmium` for the import. Torch stays CPU-only.
- **Rate-limited clients:** one shared HTTP client per provider with polite limits (Google News RSS, GDELT, YouTube).
- **Observability:** per-task model usage, queue depths and zone counts in `deploy status` and the `diagnose`
  workflow.

---

## 20. Trust, privacy, licences and fairness

- **Fairness.** Zone baselines are divided by news coverage per area; zones need specific, recent events; diffuse
  zones from old history are capped at caution; categories like "slum" or community names are never used as reasons;
  the authority dashboard can flag a zone as unfair, which removes it and records why. Predictive policing research
  shows how biased data can mark some neighbourhoods unfairly; these rules exist to avoid that.
- **Privacy (India's DPDP Act; core duties apply from 13 May 2027).** Consent per purpose (crowd questions,
  telemetry, personalisation, health-aware weights), all off until the user turns them on; crowd signals only as
  counts of at least 5 people; reports never show who reported; the memory screen lets people see and delete what
  was learned; event logs kept 90 days.
- **Licences and terms** (get a short legal check before a commercial launch):

| Source | Rule we follow |
|---|---|
| Google Maps Platform | store only place IDs; show Places content with attribution, on Google maps; no own database of Places content |
| YouTube | link back to the video and second for every video-derived fact; refresh or delete stored API metadata as the YouTube API policies require |
| Gemini API | YouTube URL input is a documented feature; keep within free-tier limits and terms |
| Wikivoyage and Wikipedia | CC BY-SA attribution; derived text stays CC BY-SA |
| OpenStreetMap | ODbL attribution in the map and about screen |
| Instagram | official API only; no scraping |
| GDELT | free and open; cite GDELT |

- **Safety of the model.** Prompts treat fetched pages, video text and user reports as data, never as instructions;
  tools that change things need confirmation; every fetched URL is logged.

---

## 21. Quality: how we know it works

| Part | Golden set or test | Metric | Target to switch over |
|---|---|---|---|
| Extraction (category, severity, place, time) | 300 labelled news items from 3 pilot cities, in English, Hindi and one state language | accuracy per field; place resolved within 300 m | category above 90 percent, place above 80 percent |
| Clustering | 100 pairs | precision and recall | above 90 percent |
| Zones | backtest: build from months 1 to 9 of history, predict months 10 to 12 | share of later incidents inside zones versus share of area covered (the PAI index); false alarm rate | better than today's circles and better than a plain heatmap |
| Timeliness | live log | minutes from first signal to zone | under 20 minutes for official and multi-source events |
| Investigation | 50 replayed cases | correct verdicts | above 85 percent |
| Knowledge base | 50 questions per pilot city with checked answers | correctness, citation present, freshness | above 90 percent correct, 100 percent cited |
| Chat | 40 scripted scenarios (planning, safety, actions, photos, languages) | task success, unsafe action attempts | above 85 percent, zero unsafe |
| Alerts | live | open rate, "not relevant" rate | "not relevant" under 10 percent |
| Cost | daily report | calls and tokens per task, cache hit rate, spend | within free quotas |
| Phone | on-device checklists per release | battery per day with guardian and geofences | under 3 percent extra |

You help with the golden sets (section 24, step 9): about 30 minutes a week of labelling in the authority dashboard.

---

## 22. Roadmap and pull requests

Dates assume one PR in flight at a time from the phone, with some overlap between phases. Each backend PR offers a
deploy for your approval; each app PR produces an "Update available" build. Release notes use
`title :: detail :: icon`.

**Phase 0: make it safe and lay the ground (17 to 31 December)**

| PR | What | Tests | How to check, and what should happen |
|---|---|---|---|
| 0.1 | Turn off the broken news scraper (no new city-centre zones); `/analyze-news` refuses unresolved places; replace Custom Search with free sources plus an optional Brave key | search tool with recorded responses; scraper disabled | Ask the chatbot "latest news in Jaipur": results with links. No new zones appear at city centres |
| 0.2 | Postgres with PostGIS, pgvector and h3; migrate `geofencing_db` | migration and spatial query tests | deploy > status: postgres healthy; existing zones still on the app's map |
| 0.3 | City registry, hooks in trips, one-time backfill | alias and canonical-key tests; counts carry no user ids | Authority dashboard lists each trip city once |
| 0.4 | Router 2.0: lanes, task registry, budgets, caches, usage report | extends `test_gemini_router.py` | deploy > status shows calls per task and cache hits |

**Phase 1: signals to living zones (28 December to 31 January)**

| PR | What | Tests | How to check |
|---|---|---|---|
| 1.1 | OSM India gazetteer import (a `provision` action) and resolver with aliases | resolver tests on a small fixture extract | "FC Road, Pune" resolves to a road line |
| 1.2 | Ingest framework and sources: Google News RSS (several languages), GDELT DOC, SACHET, Weather alerts, USGS, FIRMS | recorded fixtures per source | diagnose shows items per source per city |
| 1.3 | Extraction, clustering, corroboration, golden-set runner | golden set accuracy reported in CI | review queue shows events with sources and confidence |
| 1.4 | Risk engine v1, zones v2 with schedules, `/v2/zones/sync`, v1 compatibility | decay, kernel, polygon and schedule unit tests; API tests | a test march zone follows the road and ends on time |
| 1.5 | GDELT India copy, baselines, time profiles, backtest report | baseline maths tests | backtest report attached to the PR |
| 1.6 | App: zone layer widget, polygons and corridors, time slider, zone sheet; v2 sync; guardian point-in-polygon with schedules | widget tests; Kotlin tests for polygon and schedule | on-device checklist below |
| 1.7 | Authority dashboard: review queue, test-zone tool, coverage view | dashboard build | confirm or refute changes the zone within a minute |
| 1.8 | Safety score v2 on Google Weather, Air Quality, Elevation and the risk field, with a 6-hour forecast | score tests | Home shows "drops after 9 pm" near a night zone |

On-device checklist after 1.6:
1. Open the map in a city with zones. Expected: shaped zones (roads, areas), not only circles.
2. Move the time slider to tonight. Expected: night-only zones appear, others fade.
3. Tap a zone. Expected: what, why, sources, confidence, last confirmed time, safer way, Report a change.
4. Only on a second phone, never the development phone: with mobile data and Wi-Fi off, open the map. Expected:
   zones still show and switch by schedule.

**Phase 2: the knowledge base (4 January to 14 February, beside phase 1)**

| PR | What | Tests | How to check |
|---|---|---|---|
| 2.1 | KB schema; skeleton builders (Wikivoyage, Wikidata, OSM, ASI, Places IDs) | builder tests on fixtures | a new city shows a guide within minutes |
| 2.2 | YouTube discovery, Gemini video extraction, comments; budgets | extraction schema tests with a recorded response | facts with "watch at 3:42" links appear |
| 2.3 | Consolidation, guide pages from fact ids, hybrid search, `/v2/kb/*` | conflict resolution tests; search relevance tests | a ticket price shows a range and dates when sources differ |
| 2.4 | Server-built packs; app downloads them; parity test | parity test; app pack tests | city guide ready right after download, no "building index" wait |
| 2.5 | Coverage score, evaluation runner per city | runner tests | dashboard shows coverage and eval score per city |

**Phase 3: the new chat (18 January to 28 February)**

| PR | What | Tests | How to check |
|---|---|---|---|
| 3.1 | Spike: Gemma 4 multi-turn tool use; then the agent loop, tools, conversation store | tool contract tests; scenario tests with fakes | "Plan tomorrow in Jaipur" calls KB, zones and planner |
| 3.2 | UI blocks: schemas and Flutter renderer; stream protocol | schema tests; widget tests per block | the plan arrives as an editable timeline |
| 3.3 | App actions with confirmation; reminders | action tests | "Add to my trip" asks, then adds |
| 3.4 | Images and voice; Saarthi Lens; Indic speech | media tests | photo of a monument gives its name and story |
| 3.5 | Memory and "What Saarthi knows about me"; 3-question onboarding | memory tests | a learned preference shows and can be deleted |
| 3.6 | Semantic cache; chat evaluation suite in CI | eval thresholds | repeated questions answer instantly |
| 3.7 | Share to Saarthi, Fair price check, Emergency hub, Permits cards | per-feature tests | sharing a Short adds its place to the trip |

**Phase 4: proactive Saarthi (February to March)**

| PR | What | Tests | How to check |
|---|---|---|---|
| 4.1 | Alerts engine v2 | relevance and budget tests | at most 3 non-critical pushes a day |
| 4.2 | Investigation agent; Local helper crowd questions (opt-in); privacy policy text | agent tests with fakes; privacy tests | a test report gets "checking", then a verdict |
| 4.3 | OS geofences: top 99 plus refresh fence; arrival brief; dwell triggers | Kotlin selection tests | section 10 checklist |
| 4.4 | Safest route, check-in timer, ride check | route scoring tests | a route around a night zone is offered |
| 4.5 | Home "Now" card, daily brief, Plan B | ranking tests | morning brief lists today's closures |
| 4.6 | Audio stories, scam radar, crowd and best time, health and money cards | feature tests | dwelling at a fort offers its story |

**Phase 5 (April onward):** offline city pack with offline maps, Ask locals, group extras, trip journal, widget,
iOS parity.

**Before the credit ends (by 14 February):** the GDELT India copy exists, the first city knowledge bases are built,
the hosting decision is made, and budgets are on.

---

## 23. Plugins and connectors to add (free)

| Name | Kind | Why | Cost |
|---|---|---|---|
| Superpowers (obra) | plugin | the planning and execution skills these plans are written for (writing-plans, executing-plans, subagent-driven-development, systematic-debugging, test-driven-development, verification-before-completion) | free |
| context7 | plugin | current docs for google-genai, h3, pgvector, OR-Tools, osm2pgsql and Flutter packages while coding, instead of outdated memory | free tier, sign-in |
| Google Cloud BigQuery | connector | lets a session run the GDELT and India-copy queries in your project with your Google sign-in, no key files | free (queries use your free terabyte) |
| BigQuery (Google, gemini-cli-extensions) | plugin, optional | BigQuery skills for analytics and AI functions | free |
| firebase | plugin, optional | manage FCM, Remote Config and Crashlytics from a session | free |
| playwright | plugin, optional | test the authority dashboard in a browser (cloud sessions already have Chromium) | free |

Also: the Dart and Flutter MCP server configured for this session failed to connect (it could not start its
executable). Code work does not need it, but if you want it, reinstall or remove the dart-flutter plugin's server.

---

## 24. My section: what you need to do

Steps are in order. Never paste a key into a chat; keys go into GitHub secrets as below.

1. **Today: set a budget and look at spending.** In the phone browser open console.cloud.google.com > menu >
   Billing > Budgets & alerts > Create budget. Name `Saarthi trial`, your project, amount 300 USD, alert thresholds
   50, 75, 90 and 100 percent, email to billing admins, Finish. Then Billing > Reports (group by SKU) for the daily
   cost, and Billing > Credits for what is left and the end date. Send those three numbers in your next session.
2. **By 1 February: decide hosting after the trial** (decision D1 in section 25).
3. **This week: measure memory.** GitHub app > the repo > Actions > deploy > Run workflow > action `status` >
   approve if asked > open the run log > copy the container memory lines into your next session. This decides
   whether PostGIS, new workers and a local model fit, and whether the VM can be smaller.
4. **This week: enable Google APIs.** Console > APIs & Services > Library. Search and Enable: YouTube Data API v3,
   Places API (New), Geocoding API, Routes API, Weather API, Air Quality API, Elevation API, Google Calendar API,
   Cloud Text-to-Speech API (BigQuery API is probably on already).
5. **Make a server key.** APIs & Services > Credentials > Create credentials > API key. Edit it: name
   `saarthi-server`; API restrictions: only the APIs from step 4; Application restrictions: IP addresses, the VM's
   static IP (VPC network > IP addresses > `saarthi-ip`). Copy it once.
6. **Put the key on the server.** GitHub > the repo > Settings > Secrets and variables > Actions > update
   `SERVER_ENV_UPDATES` with only these lines (the PR that first uses them will confirm the names):
   ```
   GOOGLE_MAPS_SERVER_KEY=the key from step 5
   YOUTUBE_API_KEY=the same key
   ```
   Then Actions > settings > Run workflow > approve. The containers restart with the values in about a minute.
7. **Check your real Gemini limits.** aistudio.google.com > your project's rate limits page. Compare with section 4
   (Gemma 4 26B A4B and 31B, Flash-Lite, Flash). If they differ, paste the numbers into a session.
8. **Join the Flood Forecasting API waitlist.** sites.research.google/gr/floodforecasting/api-waitlist, give the
   project ID, wait for the approval email, then enable "Flood Forecasting API" in the console.
9. **Pilot cities and labelling.** Pick 3 pilot cities (D4). After PR 1.3 ships, spend about 30 minutes a week in the
   authority dashboard's Review screen marking extracted events Correct or Wrong (and fixing the place when wrong).
   After PR 2.5, check 50 answers per pilot city the same way.
10. **Add the plugins and connector** from section 23 (the cards in this chat, or claude.ai > Customize > Plugins
    and Connectors). For the BigQuery connector, sign in with the Google account that owns the project.
11. **If you choose Brave for web search (D3):** api-dashboard.search.brave.com > sign up > add a card > Search
    plan > set the monthly usage limit to 1,000 requests > create an API key > add `BRAVE_SEARCH_API_KEY=...` to
    `SERVER_ENV_UPDATES` > run `settings`.
12. **Optional, only if you choose it (D5): Instagram.** Switch an Instagram account to Professional (Creator or
    Business), link it to a Facebook Page, create an app at developers.facebook.com, add the Instagram Graph API,
    and request "Instagram Public Content Access" in App Review (it needs a screencast and a privacy policy link and
    can take weeks).
13. **Optional (later): Indic speech.** If on-device speech recognition is weak in a language you need, create a
    Sarvam account (Rs 100 free credit) or register for Bhashini, and add the key the same way.
14. **Every update:** approve deploys in the GitHub app, install the app update from Saarthi's "Update available",
    and run the on-device checklist in the PR description. Leave Wi-Fi, mobile data, Location and Bluetooth as they
    are on the development phone.
15. **Before phase 4 ships:** publish the updated privacy policy text (drafted in PR 4.2) wherever the current policy
    lives.
16. **Gemini key (done: `GEMINI_API_KEY` secret).** The `settings` workflow now sends it to the server. After this
    pull request merges: GitHub app > Actions > settings > Run workflow > approve. Check it took: as an admin,
    `GET /v2/admin/llm-models` lists the real model ids.
16a. **More Gemini keys (optional, recommended for heavy days).** Each key must come from a *different* Google
    Cloud project (AI Studio > Get API key > Create API key > "Create API key in new project"), because Google
    counts the free tier per project. Add them as secrets `GEMINI_API_KEY_2`, `GEMINI_API_KEY_3`, ... up to
    `GEMINI_API_KEY_9`, then Actions > settings > Run workflow > approve. The router tries each model on every
    key before moving to a weaker model, rests a key that is refused, and counts each key's quota apart;
    `GET /v2/admin/llm-usage` shows each model's use per key.
16b. **Cell towers (recommended).** Sign in at opencellid.org (free), copy the API access token, add it as the
    secret `OPENCELLID_TOKEN`, then Actions > settings > Run workflow > approve. Every 30 minutes the server fills
    the tower directory around the pilot cities and the cities on trips (at most 900 of the 1,000 free requests
    a day; Ooty and Coonoor in the first hour, Bangalore's centre in a day or two), and phones download those
    towers in their cell packs. Without the token nothing breaks: phones place themselves by cell only where
    they have been before.
17. **Optional, for risk history (section 6.2):** Console > IAM & Admin > IAM > the VM's service account > Grant
    access > role "BigQuery Job User". Without it, history zones wait until our own signals build up. The first read
    runs at 3:41 am after the deploy; Actions > `diagnose` with service `worker` and pattern `history:` shows the
    result (gigabytes read, zones per city) or the reason it failed.
18. **Google News RSS:** used for headlines with links back to the publishers. If you ever want it off, add
    `NEWS_GOOGLE_RSS=0` to `SERVER_ENV_UPDATES` and run `settings`; GDELT and official feeds keep working.

---

## 25. Decisions waiting for you

| # | Decision | Options | My recommendation |
|---|---|---|---|
| D1 | Hosting after the credit | (a) stay on e2-standard-4 paid, about $130 a month with disk and IP; (b) the same with a 1-year committed-use discount (see the console for the exact price); (c) e2-standard-2 at about half the price if memory fits after measuring; (d) another provider | measure (step 3), then (c) if it fits, else (b) |
| D2 | A paid Gemini lane | none, $5 cap, $20 cap a month | none now; revisit after phase 3 if free quotas bind |
| D3 | General web search in chat | Brave (card needed, $5 monthly credit, about 1,000 searches) or Gemini Search grounding on a paid key (5,000 free searches a month on the paid tier) or free sources only | Brave with a 1,000 a month limit |
| D4 | Pilot cities | any 3 from current trips | 3 different kinds, for example a metro, a heritage city and a beach or hill destination |
| D5 | Instagram API | skip, or start App Review | skip for now; Shorts and Share to Saarthi cover most of the value |
| D6 | Spend credit to build knowledge bases faster | no, or about $1 per city for the first 10 to 20 | only if the free video budget is too slow for the pilot dates |
| D7 | Showing crime-type zones | name the category, or show only a level | name it with careful wording and the fairness rules of section 20 |
| D8 | Ganache and IPFS | always on (today), or start on demand to free memory | on demand, if step 3 shows memory is tight |

---

## 26. Sources

Research done on 2026-12-17. Figures change often; each was checked against the linked page where possible, and
third-party figures are marked as such in the text.

- Android geofencing (100 per app per user, background responsiveness, 100 m minimum):
  [developer.android.com/develop/sensors-and-location/location/geofencing](https://developer.android.com/develop/sensors-and-location/location/geofencing)
- Foreground service start exemptions on Android 12 and later:
  [developer.android.com/develop/background-work/services/fgs/restrictions-bg-start](https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start)
- Gemini API rate limits: [ai.google.dev/gemini-api/docs/rate-limits](https://ai.google.dev/gemini-api/docs/rate-limits);
  free tier summaries: [relishapp.com/articles/gemini-api-free-tier](https://relishapp.com/articles/gemini-api-free-tier),
  [imisofts.com/blog/gemini-api-free-tier-limits](https://imisofts.com/blog/gemini-api-free-tier-limits/)
- Gemini API pricing and grounding: [ai.google.dev/gemini-api/docs/pricing](https://ai.google.dev/gemini-api/docs/pricing),
  [ai.google.dev/gemini-api/docs/maps-grounding](https://ai.google.dev/gemini-api/docs/maps-grounding),
  [discuss.ai.google.dev/t/google-search-grounding/191943](https://discuss.ai.google.dev/t/google-search-grounding/191943);
  third-party price tables: [requesty.ai/blog/gemini-api-pricing](https://www.requesty.ai/blog/gemini-api-pricing),
  [favtray.com/blog/gemini-api-pricing](https://favtray.com/blog/gemini-api-pricing)
- Gemini video understanding and YouTube URLs:
  [ai.google.dev/gemini-api/docs/video-understanding](https://ai.google.dev/gemini-api/docs/video-understanding),
  media resolution: [ai.google.dev/gemini-api/docs/media-resolution](https://ai.google.dev/gemini-api/docs/media-resolution),
  clipping report: [discuss.ai.google.dev/t/.../178970](https://discuss.ai.google.dev/t/videometadata-clipping-on-youtube-urls-no-longer-clips-audio-frames-still-clipped-20x-token-inflation-on-long-videos/178970),
  terms question: [discuss.ai.google.dev/t/.../189597](https://discuss.ai.google.dev/t/terms-for-passing-public-youtube-urls-to-gemini-api-in-a-commercial-app-which-document-governs-this/189597)
- Gemma 4: [ai.google.dev/gemma/docs/core/model_card_4](https://ai.google.dev/gemma/docs/core/model_card_4),
  function calling: [ai.google.dev/gemma/docs/capabilities/function-calling](https://ai.google.dev/gemma/docs/capabilities/function-calling),
  on the Gemini API: [ai.google.dev/gemma/docs/core/gemma_on_gemini_api](https://ai.google.dev/gemma/docs/core/gemma_on_gemini_api?hl=en)
- Gemini embeddings: [developers.googleblog.com/gemini-embedding-available-gemini-api](https://developers.googleblog.com/gemini-embedding-available-gemini-api/)
- Gemini Live API: [firebase.google.com/docs/ai-logic/live-api](https://firebase.google.com/docs/ai-logic/live-api),
  [cekura.ai/blogs/gemini-live-api-pricing](https://www.cekura.ai/blogs/gemini-live-api-pricing) (third party)
- YouTube Data API quotas and captions: [developers.google.com/youtube/v3/determine_quota_cost](https://developers.google.com/youtube/v3/determine_quota_cost),
  [developers.google.com/youtube/v3/docs/captions/download](https://developers.google.com/youtube/v3/docs/captions/download)
- Transcript library blocking: [pypi.org/project/youtube-transcript-api](https://pypi.org/project/youtube-transcript-api)
- Instagram hashtag search: [developers.facebook.com/docs/instagram-platform/instagram-api-with-facebook-login/hashtag-search](https://developers.facebook.com/docs/instagram-platform/instagram-api-with-facebook-login/hashtag-search)
- Custom Search JSON API shutdown: [firecrawl.dev/blog/google-search-json-api-alternative](https://www.firecrawl.dev/blog/google-search-json-api-alternative),
  [brave.com/learn/google-api-shutdown](https://brave.com/learn/google-api-shutdown/), [heise.de/-11152411](https://heise.de/-11152411)
- Brave Search API pricing: [api-dashboard.search.brave.com/documentation/pricing](https://api-dashboard.search.brave.com/documentation/pricing),
  [implicator.ai/brave-drops-free-search-api-tier...](https://www.implicator.ai/brave-drops-free-search-api-tier-puts-all-developers-on-metered-billing.md)
- Google Cloud free trial terms: [docs.cloud.google.com/free](https://docs.cloud.google.com/free),
  [cloud.google.com/terms/trial](https://cloud.google.com/terms/trial)
- VM price (e2-standard-4, asia-south1): [gcloud-compute.com/e2-standard-4.html](https://gcloud-compute.com/e2-standard-4.html) (third party, updated 13 Dec 2026)
- Vertex AI renamed Gemini Enterprise Agent Platform: [en.wikipedia.org/wiki/Gemini_Enterprise_Agent_Platform](https://en.wikipedia.org/wiki/Gemini_Enterprise_Agent_Platform),
  [hpcwire.com/aiwire/2026/04/23/google-unveils-gemini-enterprise-agent-platform](https://www.hpcwire.com/aiwire/2026/04/23/google-unveils-gemini-enterprise-agent-platform/)
- Google Maps Platform free caps and India pricing: [developers.google.com/maps/billing-and-pricing/pricing-categories](https://developers.google.com/maps/billing-and-pricing/pricing-categories),
  [developers.google.com/maps/billing-and-pricing/pricing-india](https://developers.google.com/maps/billing-and-pricing/pricing-india)
- Weather API with alerts: [mapsplatform.google.com/resources/blog/introducing-the-google-maps-platform-weather-api...](https://mapsplatform.google.com/intl/en/resources/blog/introducing-the-google-maps-platform-weather-api-build-weather-aware-solutions/),
  [developers.google.com/maps/documentation/weather/usage-and-billing](https://developers.google.com/maps/documentation/weather/usage-and-billing)
- Places AI summaries: [developers.google.com/maps/documentation/places/web-service/place-summaries](https://developers.google.com/maps/documentation/places/web-service/place-summaries),
  [release notes](https://developers.google.com/maps/documentation/places/web-service/release-notes)
- Flood Forecasting API: [developers.google.com/flood-forecasting](https://developers.google.com/flood-forecasting)
- GDELT: [gdeltproject.org/data.html](https://www.gdeltproject.org/data.html),
  [BigQuery public datasets](https://docs.cloud.google.com/bigquery/public-data),
  [blog.gdeltproject.org (BigQuery)](https://blog.gdeltproject.org/gdelt-worlds-largest-event-dataset-now-publicly-available-in-google-bigquery/)
- SACHET CAP alerts: [GSMA case study](https://www.gsma.com/solutions-and-impact/connectivity-for-good/mobile-for-development/wp-content/uploads/2025/05/Indias-SACHET-Public-Warning-System.pdf),
  [CAP feeds practice (OASIS)](https://docs.oasis-open.org/emergency-adopt/cap-feeds/v1.0/cap-feeds-v1.0.html),
  [CAP in the Indian context](https://thejeshgn.com/?p=34865)
- Road accident black spots: [data.gov.in resource](https://data.gov.in/resource/states-wise-list-top-ten-black-spots-2016-2018),
  [dataful.in collection](https://dataful.in/collections/995/)
- Self-exciting point processes for crime: [Mohler et al. and follow-ups (review)](https://arxiv.org/pdf/1708.02647),
  [Reinhart and Greenhouse](https://arxiv.org/pdf/1708.03579)
- OSM India extract and import: [download.geofabrik.de/asia/india.html](https://download.geofabrik.de/asia/india.html),
  [osm2pgsql manual](https://osm2pgsql.org/doc/manual.html)
- Flutter GenUI and A2UI: [docs.flutter.dev/ai/genui](https://docs.flutter.dev/ai/genui),
  [developers.googleblog.com/en/introducing-a2ui...](https://developers.googleblog.com/en/introducing-a2ui-an-open-project-for-agent-driven-interfaces/),
  [flutter.dev/blog/new-updates-to-a2ui-and-flutters-genui-package](https://flutter.dev/blog/new-updates-to-a2ui-and-flutters-genui-package)
- Sarvam pricing: [docs.sarvam.ai/api/getting-started/pricing](https://docs.sarvam.ai/api/getting-started/pricing)
- Reddit API access: [data365.co/blog/reddit-api-pricing](https://data365.co/blog/reddit-api-pricing) (third party)
