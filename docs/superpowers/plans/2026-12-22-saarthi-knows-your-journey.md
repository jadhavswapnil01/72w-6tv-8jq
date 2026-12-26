# Saarthi knows your journey: implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: use superpowers:executing-plans (or
> superpowers:subagent-driven-development when the owner asks for it) to work through this plan task by task. Steps use
> checkbox (`- [ ]`) syntax. Started on 23 December 2026; the owner's decisions are in section 30 of the design and
> change these tasks: 2.3 (free models only: lanes without a paid key or money limit), 3.6 (nightly backups exist
> already), 4.8 (RailRadar within 500 free calls a month), 8.1 (girl and boy start different in taste too), 8.4 (learning
> on without a question; pause and delete stay), 10.2 (normal share menu, no Facebook App ID).

> Where the work stands and every decision taken on the way: `2026-12-22-saarthi-knows-your-journey-progress.md` next to
> this file. A new session, or another computer, starts there.

**Goal:** one dated, explained record of where the traveller is and what is happening, read by every screen, answer
and question, and on top of it a readable trip page, better answers, a live map, honest risk zones, ready trip plans
and things worth posting.

**Architecture:** observations are appended, small readers turn them into dated claims, a pure function derives a small
state; the same state logic runs on the server (Python) and, reduced, on the phone (Dart) so it works offline.
Language models read and write language; rules, small models and a route solver decide. Every smart result carries a
flow id so feedback can bring the whole flow back.

**Tech stack:** FastAPI, Celery, Postgres with PostGIS and pgvector, MySQL, Redis; Flutter (Riverpod, go_router),
Kotlin plugin `saarthi_core`; Gemini API; Google Places and Routes; OR-Tools; ML Kit and LiteRT on the phone.

**Spec:** `docs/superpowers/specs/2026-12-22-saarthi-knows-your-journey-design.md` (section numbers below refer to it).

## Global constraints

- No emojis anywhere in the app UI: words and icons only. Show, then tell: icon plus few words, numbers as tiles, long
  text behind "Read more". No screen opens with a wall of text.
- Never commit secrets, key files, `.env*`, model weights, databases or `Backend/storage`. No README, no repository
  description. Never rotate `MASTER_KEY` or `MOBILE_HASH_PEPPER`. Never change the release signing key.
- The repository is public: no phone numbers, names, ticket numbers or real journeys in code, tests, commits or logs.
  Test people and trips are invented.
- Work on `saarthi-3.2`; never push to `main`; open a pull request only when asked. One
  commit per finished task; the app works after each one.
- Older app versions keep working: server fields are added, never renamed or removed; `/v2/trip` keeps its shape.
- A missing key or setting turns a feature off quietly; it never causes an error.
- Times in plans stay local wall clock strings (`2026-12-24T14:00`); "now" is India time on the server and the phone's
  clock converted to India time in the app.
- minSdk 26, compileSdk 37. UI files import `package:material_ui/material_ui.dart`. Icons only from normal code
  points (Task 1.3).
- Phone tests never switch on airplane mode or switch off mobile data or Wi-Fi.

## Checks before every commit

```
cd Frontend/tourist_safety && flutter analyze lib test
flutter test --machine --no-pub > m.jsonl; python3 ../../ops/ci/flutter_check.py m.jsonl ../../ops/ci/baseline-flutter-failures.txt
cd android && ./gradlew :saarthi_core:testDebugUnitTest          # when Kotlin changed
cd Backend && python -m pytest test/<files that need no database> -q
python -m pytest ops -q                                            # when ops or workflows changed
```

Expected: no analyzer issue, no failure outside the baseline list. Tests that need the running stack are marked
**stack** and run in CI.

## Review focus

| Input the design implies but a reader may forget | Expected | Owner task |
|---|---|---|
| Phone offline for hours, then many old observations arrive in any order | State follows the time things were true, not the time they arrived | 4.2 |
| Night journeys and "tonight" after midnight | A train at 23:50 belongs to one leg; at 00:30 "tonight" is still the night that began yesterday | 4.4, 5.3 |
| Two trips touching the same day, a trip with one item, items without a date | Each item in exactly one trip; undated items stay visible under "Any day" | 5.2, 5.3 |
| Same place twice in one trip, same name in two towns | Ticking one does not tick the other; nearest and planned town wins | 4.3, 5.1 |
| Phone clock in another time zone | Trip times do not move | 4.5 |

## New files at a glance

| Path | Responsibility |
|---|---|
| `Backend/server/intel/me/` | `observe.py` log, `claims.py` merge, `weights.py` certainty, `readers/*.py`, `phases.py`, `state.py`, `questions.py`, `taste.py`, `replay.py` |
| `Backend/server/intel/rail/` | `charts.py`, `refund.py`, `status.py`, `options.py`, `parse.py` |
| `Backend/server/intel/chat/` | `route.py` first look, `prompt.py`, `claims.py` claim check, `cards.py`, `evaluate.py` |
| `Backend/server/intel/near.py`, `trace.py`, `jobs.py`, `trips/store.py` | nearest places, flows, jobs, several trips |
| `Backend/server/intel/signals/worth.py`, `same_event.py` | does it deserve a zone, is it the same event |
| `Backend/server/intel/plans/` | best trip plans: `schema.py`, `research.py`, `read.py`, `solve.py`, `live.py` |
| `Backend/server/routers/` | `me_v2.py`, `near_v2.py`, `feedback_v2.py`, `dev_v2.py`, `plans_v2.py` |
| `Frontend/tourist_safety/lib/features/me/` | state cache, outbox, offline state, "How Saarthi knows" |
| `lib/features/questions/`, `feedback/`, `best_plans/`, `flex/`, `photo_ideas/`, `dev/console/` | one folder per feature |
| `lib/features/map/` | `trip_lines.dart`, `place_card.dart`, `journey_sheet.dart`, `show_sheet.dart`, `route_follower.dart` |

---

# R1. Repairs (app 3.1)

### Task 1.1: The scanner opens

**Files:** modify `lib/app/routes.dart`, `lib/app/router.dart` (~487), `lib/features/chat/ui/conversations_screen.dart`
(90, 734), `lib/screens/groups/join_group_screen.dart`; test `test/screens/groups/scan_entry_test.dart`.

**Interfaces:** produces `Routes.scan = '/scan'` (opens `QRScannerScreen`); uses `GroupInvite.tokenFrom(String)`.

- [x] Tests first:
  - `scan or join opens the scanner`: tapping the button in Messages leads to `QRScannerScreen`.
  - `join page without a code offers Scan and Paste`: finds "Scan a code" and "Paste a link", finds no "not valid".
  - `pasted invite link joins`: pasting `saarthi://join?invite_token=abc` calls `acceptInvite('abc')`.
  - `a wrong paste explains`: pasting `hello there` shows "That is not an invite. Copy the whole link and try again."
- [x] Run `flutter test test/screens/groups/scan_entry_test.dart`; expect failures.
- [x] Add the route, point both buttons at it, give the join page its two buttons when `inviteToken` is empty.
- [x] Tests pass; commit "Scan or join opens the camera again".

### Task 1.2: The dot goes when the answer is on screen

**Files:** modify `lib/features/ai/assistant/assistant_screen.dart` (`_inFront`, ~368); test
`test/ai/assistant/assistant_seen_test.dart`.

- [x] Tests: `late answer shows the dot when Messages is in front`; `opening Saarthi clears the dot and its
  notification`; `the dot does not appear when Saarthi is in front`.
- [x] Call `AssistantSession.markSeen()` whenever the section becomes `ChatSection.saarthi` with the tab in front, and
  when the app returns to the front there.
- [x] Commit "Reading Saarthi's answer clears its dot".

### Task 1.3: No icon jumps

**Files:** create `lib/core/ui/flush_icon.dart`; modify `lib/app/shell/saarthi_bottom_bar.dart` (34) and the six files
using `Iconsax.tick_circle5`; test `test/app/icon_code_points_test.dart`.

**Interfaces:** `FlushIcon(IconData icon, {double? size, Color? color})`: a box of the icon's size with the glyph drawn
from its left edge, so a glyph without width still sits right. (`Icon` centres it, which moves it by half.)

- [x] Test: read every `Iconsax.<name>` used under `lib/`, look up its code point in the package file; when
  `RegExp(r'^\p{M}$', unicode: true)` matches the character, the name may appear only inside `FlushIcon(`. Before the fix
  it lists exactly `routing_25` and `tick_circle5`. (`routing5`, `tick_square5`, `briefcase5` have the same fault, so
  swapping to them does not help.)
- [x] The bottom bar and the six files draw these two through `FlushIcon`; the look stays the same.
- [x] Commit "Trip tab and tick icons stay in place".

### Task 1.4: Chat header, small buttons, sources, offline strip

**Files:** modify `lib/app/shell/saarthi_top_bar.dart`, `lib/features/chat/ui/chat_sections.dart`,
`conversations_screen.dart`, `assistant_screen.dart` (~924, 1144), `chat_deck.dart` (59, 90); create
`lib/features/ai/assistant/offline_strip.dart`; tests `test/features/chat/ui/chat_header_test.dart`,
`test/ai/assistant/offline_strip_test.dart`.

**Interfaces:** `SaarthiTopBar({Widget? below, double belowHeight = 0})`; `HeaderIconGroup({required List<Widget>
children})` (36 px signs, 44 px touch); `OfflineStrip({required OfflineStripState state, required VoidCallback onSetUp,
required VoidCallback onClose})` with `enum OfflineStripState { setUp, downloading, ready }`.

- [x] Tests: `switch sits inside the header block` (switch rect lies within the bar rect; the bar starts at the top of
  the screen with a solid colour); `no message text is visible between header and switch`; `three buttons take at most
  116 px`; `sources stack ends 8 px or less above the bubble`; `strip shows when offline without a model, hides while
  the field has focus, returns after, stays away for 7 days after the cross`; `strip says Answering from your phone
  when the model is there`.
- [x] Implement: the switch moves into `below`; stack height `42 + layers * 6` and bottom padding 2.
- [x] Commit "One solid chat header, closer sources, offline strip".

### Task 1.5: Map repairs

**Files:** create `lib/features/map/trip_lines.dart`; modify
`lib/screens/main_page_screens/enhanced_map_view_screen.dart` (270, 615, 703, 1594, 1604 to 1632, 1784); test
`test/features/map/trip_lines_test.dart`, `test/features/map/position_pill_test.dart`.

**Interfaces:** `List<Polyline> tripLines(List<TripRoad> roads, {required DateTime today, String? selectedDay})`;
`PositionPill({required LocationFix fix, required bool saving, required VoidCallback onUseGps})`.

- [x] Tests: `every trip road is 3 wide and dashed`; `no white border lines`; `done legs are grey`; `pill reads Exact,
  12 m` and `About 800 m, cell towers`; `only one position badge exists on the map`.
- [x] Use `GoogleMap(onPointOfInterestTap: (id) => ...)`: closes any open card, then opens the existing place card for
  that id. The journey card also closes on `onTap`.
- [x] Commit "Thin dashed roads, one position pill, cards close on any tap".

### Task 1.6: Exact position is kept

**Files:** create `packages/saarthi_core/.../guardian/BestFix.kt`; modify `GuardianEngine.kt` (48, 59, 65),
`GuardianRuntime.kt` (187, 223), `LocationEstimate` source enum; create `lib/core/location/exact_fix.dart`; modify
`location_service.dart` (`precise`), `app_location.dart` (`exactOnce`), `home_screen.dart` (~560); tests
`guardian/BestFixTest.kt`, `test/core/exact_fix_test.dart`.

**Interfaces:** Kotlin `object BestFix { fun uncertainty(fix: LocationEstimate, now: Long, motion: Motion): Double; fun
replaces(new: LocationEstimate, old: LocationEstimate?, now: Long, motion: Motion): Boolean }`, growth in metres per
second: still 0.1, walking 1.5, vehicle 15. Dart `Stream<ExactProgress> exactFix(FixSource source, {Duration limit =
const Duration(seconds: 20), double goodM = 15, Duration settle = const Duration(seconds: 5)})`, `ExactProgress {
LocationFix best; bool done; }`.

- [x] Kotlin tests: `cell change does not replace an exact fix while still` (exact 12 m, 20 min old, still, cell 800 m:
  false); `in a vehicle the cell estimate wins after a while` (12 m, 10 min, vehicle: 12 + 9000 > 800: true); `a better
  fix always wins`; `nothing before: accepted`.
- [x] Dart tests with a fake source: `keeps the best of 80, 35, 60, 14 m and stops at 14`; `stops 5 s after the last
  improvement`; `returns the best at the limit`; `every exact fix is handed to the guardian`.
- [x] Use the rule in `onCellChanged`, `onPositionHint`, `offerPeerHint`; add `EstimateSource.EXACT`; `precise()` and
  `exactOnce()` both go through `exactFix` and `LocationCaps.injectFix`. The button shows "35 m, getting better".
- [x] Commit "Use GPS listens for the best fix and keeps it".

### Task 1.7: Saarthi knows how old its facts are

**Files:** modify `lib/features/ai/assistant/city_context.dart`, `online_assistant.dart`, `assistant_privacy.dart`;
`Backend/server/routers/intel_v2.py` (`ChatPoint`, `ChatIn`), `intel/chat/agent.py` (`_context_text`), `tools.py`
(`Ctx`); tests `test/ai/assistant/city_context_test.dart`, `Backend/test/test_chat_context.py`.

**Interfaces:** `ChatPoint.accuracy_m: Optional[int]`, `ChatPoint.at: Optional[datetime]`, `ChatIn.city_seen_at:
Optional[datetime]`; `Ctx.pos_age_s`, `Ctx.city_age_s`; `def where_text(ctx, now) -> str`.

- [x] Python tests: fresh exact point gives `in Bengaluru, position 4 minutes old, 15 m`; a town seen 9 hours ago gives
  `last seen in Ooty 9 hours ago; where they are now is not known` and never contains `is in Ooty`; no data gives `where
  they are is not known; ask if it matters`.
- [x] Dart tests: `an old town is sent with its time`; `position is sent for every question about here, now, there or
  how to get somewhere`; `medical shop near me does not send health data`.
- [x] Failed questions are removed from the history that is sent; two user messages in a row are not joined.
- [x] Commit "Saarthi is told how old a position is and no longer assumes the town".

### Task 1.8: A reminder promised is a reminder set

**Files:** create `Backend/server/intel/chat/claims.py`; modify `agent.py`, `tools.py` (~693), `blocks.py`;
`lib/features/ai/assistant/chat_actions.dart`, `chat_cards.dart`, `place_reminders.dart`; tests
`Backend/test/test_chat_claims.py`, `test/ai/assistant/auto_reminder_test.dart`.

**Interfaces:** `def claimed(text: str) -> set[str]` over `{"place_reminder", "reminder", "add_to_trip",
"share_location", "call", "booked"}`; `def unsupported(text: str, done: set[str]) -> set[str]`; `ChatIn.can_do:
list[str]` (new app sends `["place_reminder", "reminder"]`); block `did(kind, title, params, undo)`.

- [x] Python tests:

```python
def test_promise_without_action_is_found():
    assert claims.unsupported("Done. I'll remind you when you reach the station.", set()) == {"place_reminder"}
def test_offer_is_not_a_claim():
    assert claims.unsupported("Would you like me to remind you at the station?", set()) == set()
def test_done_is_fine():
    assert claims.unsupported("I've set a reminder for the station.", {"place_reminder"}) == set()
def test_never_claims_a_booking():
    assert "booked" in claims.unsupported("I have booked the cab for you.", set())
```

- [x] With `can_do`, a missing reminder is created through the `did` block; otherwise the sentence is replaced by "Tap to
  set it" and the button. The app saves it with `PlaceReminders.instance.save`, shows "Reminder set" with Undo, and it is
  on the Reminders page. Dart test: `a did block creates one reminder, twice delivered still one`.
- [x] Commit "Saarthi only says done when it is done".

### Task 1.9: Guides reach the phone

**Files:** modify `Backend/server/intel/kb/build.py`, `prefetch.py`, `youtube.py` (259), `export.py`;
`lib/features/guide/city_pack.dart` (510), `lib/features/ai/rag/guide_sync.dart`, `city_guides.dart`,
`lib/features/guide/city_guide_screen.dart`; `guardian/GuidePrefetch.kt`; tests `Backend/test/test_kb_queue.py`,
`test/features/guide/city_pack_test.dart`.

**Interfaces:** `def rank(cities: list[CityNeed], now) -> list[CityNeed]` with `CityNeed(id, people_soon, sections,
places, tries_without_gain, last_step_at)`; `PackProblem { String city; String reason; }`; `GuideSync.problems:
ValueNotifier<List<PackProblem>>`.

- [x] Python tests: `a town with 0 places and 2 empty tries is set aside for 7 days`; `a town with travellers soon comes
  first, but no town gets more than 3 steps in a row`; `cite.at is seconds as a number` (`"3:42"` becomes 222).
- [x] Dart tests: `one bad fact is dropped, the guide stays`; `cite.at accepts 222 and "3:42"`; `the list names why a
  guide is missing` ("Not made yet", "No internet", "Could not be read").
- [x] The closed-app download uses the same pack address and file name as the app. A locality with fewer than 15 known
  places is not registered; the nearest bigger town's guide is offered.
- [x] Commit "Guides are built fairly, read tolerantly, and say what is missing".

### Task 1.10: Unrelated news stops becoming one zone

**Files:** create `Backend/server/intel/signals/same_event.py`; modify `events.py` (`attach`), `zones.py`
(`_reasons`, `zone_json`), `pipeline.py`; `lib/features/map/zone_sheet.dart`; test `Backend/test/test_same_event.py`.

**Interfaces:** `def alike(a: Story, b: Story) -> float` (0 to 1 from words, place, hours apart); joined only at 0.55 or
more, whatever the kind.

- [x] Tests: `two scams in one town with different victims stay two events`; `the same crash in two papers joins`; `an
  event known only by its town makes no zone`; `the sheet has publisher and date for each source`.
- [x] Commit "A zone is one event, with its papers and dates".

### Task 1.11: Forgotten background jobs run

**Files:** modify `Backend/docker-compose.prod.yml` (168), `Backend/server/worker.py`; test
`ops/deploy/test_worker_queues.py`.

- [x] Test: every queue named in `beat_schedule` and `task_routes` is read by the worker command in the production
  compose file. Fails today for `geofence`, `notifications`, `default`, `medical`, `face`.
- [x] Look at each job before switching it on; remove the ones the newer code replaced (`cleanup_expired`,
  `check_inactivity` if the check-in timer covers it).
- [x] Commit "Every scheduled job has a worker".

### Task 1.12: The Trip page opens on today

A first, small step before the new page of R5: same cards, better order.

**Files:** create `lib/features/trips/day_groups.dart`; modify `lib/features/trips/trip_screen.dart` (`_body`); test
`test/features/trips/day_groups_test.dart`.

**Interfaces:** `DayGroups groupDays(List<(DateTime?, List<TripItem>)> days, DateTime now)` with `today, coming, earlier,
anyDay`.

- [x] Tests: `today comes first, coming days next, earlier days last and closed`; `before the trip nothing is earlier`;
  `after the trip everything is earlier and open`; `items without a date stay visible`.
- [x] Number tiles move below the days. Commit "The trip opens on today".

**R1 release:** version `3.1.0+31`, release notes, phone checklist (section "Phone checks").

---

# R2. Answers you can trust (3.2)

### Task 2.1: A question set to measure with

**Files:** create `Backend/test/answers/cases.json` (60 invented cases copying real situations),
`Backend/server/intel/chat/evaluate.py`; test `Backend/test/test_answer_cases.py`.

**Interfaces:** case `{id, state, trip, history, question, must: [..], must_not: [..], depth, needs_tools: [..]}`;
`async def run(cases, lane) -> Report(score, by_kind, worst)`.

- [x] Tests (no network): every case parses; each depth has at least 8 cases; 12 cases are "near me", 10 trains, 8 "where
  am I" traps (old town name, no position).
- [x] `python -m server.intel.chat.evaluate --lane smart` prints a table; run by hand with keys, not in CI.
- [x] Commit "Sixty cases to judge answers with".

### Task 2.2: First look

**Files:** create `chat/route.py`; modify `llm/tasks.py`, `agent.py`; test `Backend/test/test_chat_route.py`.

**Interfaces:** `class Look(BaseModel): intent; depth: Literal["line","short","normal","detailed","plan"]; needs:
list[Literal["place","time","trip","live","near","rail"]]; ask: Optional[Ask]; lane: Literal["quick","smart","best"]`;
`async def look(ctx, message, history) -> Look`; `def adjust(look, state, taste) -> Look`.

- [x] Tests with a fake model: `greeting is quick and one line without tools`; `on the move, normal becomes short`;
  `emergency words skip the model`; `"plan my day" is best and plan`; `a failing model gives normal, smart`.
- [x] Commit "A quick first look chooses length, tools and model".

### Task 2.3: Lanes and a monthly limit

**Files:** modify `llm/tasks.py`, `llm/run.py`, `llm/quota.py`; create `llm/spend.py`; test
`Backend/test/test_llm_spend.py`.

**Interfaces:** tasks `chat_quick`, `chat_smart`, `chat_best`; settings `GEMINI_PAID_KEY`, `LLM_MONTHLY_INR` (default
0 = free lanes only); `async def allow(task, est_tokens) -> bool`; `async def spent(month) -> float`; `def personal(task)
-> bool`.

**Not built: the owner decided for free models only (design 30). It is here for the day that changes.**

- [ ] Tests: `no paid key: free lane, as today`; `limit reached: general questions go to the free lane without personal
  details, personal ones return "phone"`; `prices come from one table with dates` (3.8 Flash doubles on 2027-01-01).
- [ ] Commit "Paid lane with a monthly limit".

### Task 2.4: Prompt by length, facts first

**Files:** create `chat/prompt.py`; modify `agent.py`; `assistant_screen.dart` footer; test
`Backend/test/test_chat_prompt.py`, `test/ai/assistant/length_chips_test.dart`.

**Interfaces:** `def system(look: Look, facts: Facts, language: str) -> str`; `Facts.from_state(state, trip, taste,
screen)`.

- [x] Tests: `line asks for one sentence`; `plan asks for a dated list with times`; `every fact older than 10 minutes
  carries its age`; `no sentence limit text from the old prompt remains`. Dart: chips "Shorter" and "More" resend with
  `want=shorter|more` and disappear after use.
- [x] Run the 60 cases on both candidate models for the smart lane and keep the better one; record both scores in the
  commit message.
- [x] Commit "Answers as long as the question deserves".

### Task 2.5: Cards that belong

**Files:** create `chat/cards.py`; modify `tools.py` (`t_search_guide`); test `Backend/test/test_chat_cards.py`.

**Interfaces:** `def pick(cards: list[dict], look: Look, shown: list[str], limit: int = 3) -> list[dict]`.

- [x] Tests: `a place card appears only when that place is asked about or suggested in the text`; `a card shown within
  the last 10 messages is not repeated`; `never more than three`.
- [x] Commit "Only cards that answer the question".

### Task 2.6: Asking with buttons

**Files:** modify `tools.py`, `blocks.py`; `chat_cards.dart`, `chat_actions.dart`; tests
`Backend/test/test_chat_ask.py`, `test/ai/assistant/ask_card_test.dart`.

**Interfaces:** tool `ask_user(question: str, options: list[Option])`, `Option(label, do: Literal["share_ticket",
"add_trip_item","open_screen","reply"], params)`; at most four options.

- [x] Tests: `a train mentioned without a ticket offers Share the ticket, Add it directly, Type the details`; Dart: `Add
  it directly opens the filled editor`; `a chosen option stays marked and the others fade`.
- [x] Commit "Saarthi asks with buttons".

### Task 2.7: Nearest places

**Files:** create `Backend/server/intel/near.py`, `routers/near_v2.py`; modify `geo/google.py`, `chat/tools.py`
(`t_nearby`); `lib/features/near/near_api.dart`, `near_kinds.dart`; map `_fetchNearbyPlaces` (1156), Home quick actions,
emergency hub; tests `Backend/test/test_near.py`, `test/features/near/near_text_test.dart`.

**Interfaces:** `KINDS: dict[str, Kind]` (24), `Kind(label, icon, google_types, own_categories, needs_hours)`; `async def
find(lat, lng, kind, limit=8) -> list[Near]`, `Near(name, lat, lng, distance_m, walk_min, open_now, gid, place_id,
source)`; `GET /v2/near?lat&lng&kind&limit`; Dart `String distanceText(int m, int? walkMin)`.

- [x] Tests with recorded answers: `Google and own rows of one shop become one`; `sorted by distance`; `grows from 500 m
  to 1.5 km when fewer than five`; `Google down: own places, marked`; `daily limit for hours falls back to the plain
  search`; `position is used as given, not rounded`. Dart: `180 m, 3 min walk`, `1.4 km, 18 min walk`.
- [x] Google text is not written to the database; only the place id.
- [x] Commit "Near me finds what is really nearest".

### Task 2.8: Claim check for every action

- [x] Extend `claims.py` to trip changes, calls, sharing, contacts, saved preferences; add the 60-case run rule "no
  unsupported claim" as a hard fail. Tests: 20 sentences in English, 6 in Hindi written in Latin letters.
- [x] Commit "Claim check covers all actions".

### Task 2.9: The itinerary on the map, long press, Clear trip

**Files:** `lib/features/map/` (`journey_sheet.dart`, `spot_card.dart`, `stop_card.dart`, `map_camera.dart`),
`lib/features/trips/` (`trip_changes.dart`, `add_place_card.dart`); tests `test/features/map/map_camera_test.dart`,
`journey_line_test.dart`.

- [x] The sheet reads by day: now, next, times, the way between two stops with its own minutes. Holding the map anywhere
  opens that point with its nearest place name, "Add to trip" asks for the day. "Clear trip" with Undo for 8 seconds.

### Task 2.10: Home buttons do what they say

- [x] "Find breakfast" opens a card with places near you, sorted, with the minutes on foot; "Remind me at a place" opens a
  new reminder.

### Task 2.11: City guides: one list, filled

**Files:** `routers/intel_v2.py` (`GET /v2/kb/guides`), `intel/kb/{facts,guide,build}.py`;
`lib/features/ai/rag/city_guides.dart`, `features/ai/ui/city_guides_tab.dart`, `features/guide/city_guide_screen.dart`;
tests `Backend/test/test_kb_guides_list.py`, `test/features/guide/guides_list_test.dart`.
**Interfaces:** `GuideRow {city_id, name, state, status: ready|part|writing, sections, of: 12, places, help, bytes, version,
refreshed_at, legacy}`; Dart `class GuideListing` shared by both pages.

- [x] Find out why sections stay empty although hundreds of places are known, and fix that first.
- [x] Tests: `a guide with nothing in it is not offered as a download, it is shown as being written`; `one Get button
  fetches the guide and its passages for offline answers`; `a refused sign-in says "Sign in again"`; `both pages show the
  same towns in the same order: on this phone, your trip, near you, others`. Commit.

### Task 2.12: A new tour of the app

**Files:** `lib/app/tour/` (`tour.dart` the engine, `tour_overlay.dart`, `tour_card.dart`, `tour_hand.dart` the moving
finger, `chapters.dart`); replaces `lib/app/screen_tour.dart` and the package `tutorial_coach_mark`; test
`test/app/tour_test.dart`.
**Interfaces:** `TourStop {GlobalKey target, TourHand hand: tap|swipe|hold|none, String title, String text, bool tryIt}`;
`Tour.play(List<TourChapter>)`; `TourChapter {tab, stops}`.

- [x] The light follows its item every frame, with the item's own shape. One run through Home, Chat, Trip and Map; the
  swipe between Saarthi and Messages is shown by a moving finger and can be tried. A title and at most twelve words.
- [x] Tests: `the light stays on an item that moves`; `an item that is not there is skipped`; `a swipe on the page goes
  through and moves the tour on`; `Skip ends all chapters`; `less motion: no moving finger`. Commit.

### Task 2.13: Small models on our own server

**Files:** `intel/small/` (`shelf.py` files, `meaning.py`, `heads.py`, `grounded.py`, `examples/`), `intel/geo/towns.*`;
used by `chat/route.py`, `chat/agent.py`, `chat/answers.py`, `kb/guide.py`, `near.py`; test
`Backend/test/test_small_models.py`, labelled messages `Backend/test/small/first_look.tsv`.

- [x] First look without a Google call when it is sure; towns found in ten languages; guides searched by meaning; numbers
  and open or closed without a source are looked at once more; the server works as before while a model is not there.
- [x] The measuring pipeline (`answers`) fetches the same models, our own too once the private storage has them.

### Task 2.14: Teach our own models

**Files:** `training/` (own `requirements.txt`; nothing in it is used by the server): `fetch.py` (pinned downloads),
`labels.py`, `write.py` (sentences written and read twice on the laptop), `patterns.py`, `data.py`, `teach.py`, `pack.py`,
`tests/`.
**Interfaces:** a pack is a folder `model.onnx`, `tokenizer.json`, `labels.json`, `card.json` (version, data, licences,
scores); the server takes a pack from `storage/models/small/own/<job>/` when its scores beat what runs now.

- [x] Reader: written, read twice, taught, compared with today's numbers per language and per question kind.
  Packed as `small4` (design 23.4); the server's own code gives the same numbers, 15 ms a message.
- [x] The server uses the Reader and the Checker when their packs are there (`small/reader.py`, `small/grounded.py`), else
  works as today. The Reader also sees danger in every language, before anything is looked up.
- [x] The way to the server: `pack.py bundle`, private storage, Actions > provision > "models"; no deploy.
- [x] Checker: the same way, against `tests/planted.json` and the real answers. 9 of 10 planted mistakes, no false alarm
  (design 23.3).
- [x] Tests: `no test sentence is in the teaching data`; `a pack that is worse is not taken`. Commit.

### Task 2.15: What the second measurement showed

**Files:** `llm/run.py`, `llm/tasks.py`, `chat/route.py`, `chat/agent.py`, `chat/prompt.py`; test
`Backend/test/test_llm_hedge.py`.

- [x] When a model hangs, the next one starts beside it and the first good answer counts; one that is overloaded rests 40
  seconds, then twice as long each time. A one-line answer never uses the best lane. Live train facts are not searched on
  the web.
- [x] All situations again: 95 of 100; the plans and places nearby, the weakest of them, 96 after their fixes.

### Task 2.16: Words as they are written (design 23.4)

**Files:** `llm/run.py` (a streamed call with the same rotation and rest), `chat/agent.py` (a gate that lets whole
sentences through), `routers/intel_v2.py` (a `replace` event), app `chat_v2.dart`, `assistant_router.dart`; test
`Backend/test/test_chat_stream.py`.
**Interfaces:** an app that can put a text in place of another says `"replace"` in `can_render` and gets sentences as
they are written; any other app gets the answer as before.

- [x] A sentence goes out once it is whole and passes the number and claim rules and the Checker; a doubted one and all
  after it wait; when the answer had to be changed, `replace` carries the whole text.
- [x] Tests: `a number nobody gave is not shown before it is checked`; `an old app gets the answer as before`; `a model
  that stops halfway is finished by the next one`. First words after 5 seconds in the middle, 14 before.

### Task 2.17: The right passage first

- [x] Measured and left out: a reranker puts the answering passage first no more often than the search does today (84 %).

---

# R3. Foundations (3.3)

### Task 3.1: Flows

**Files:** `intel/models.py` (`Trace`), `intel/trace.py`; test `Backend/test/test_trace.py`.
**Interfaces:** `class Trace(IntelBase)`: `id` (text), `user_id`, `feature`, `at`, `input`, `state`, `steps`, `output`,
`model`, `version`, `app_version`, `kept_until`; `async with flow(uid, feature, input) as f: f.step(name, data)`; `f.id`
is returned to the app as `flow_id`.

- [x] Tests: `steps keep order and time`; `keys, tokens and phone numbers are masked`; `a flow never breaks the request
  when storing fails`; `kept 30 days`.
- [x] Names and numbers a person wrote are hidden by the personal-data model before a flow is stored (design 23.2); the
  masks above stay as the first net. Test: `"I am Asha, call me on ..." is stored without both`.
- [x] Used by chat, near, import.
- [x] Questions, new times for the day, safety score and zones: these are worked out on the phone or kept with the thing
  itself, so the thumb takes along what was shown (`shown`) instead of a flow of the server. Thumbs now also stand under new
  times, trip plans, photo ideas and what was made of a trip; a question that is put away offers "Why?" instead of thumbs.
  "Not needed" under a question makes Saarthi ask less, "Too much for a day" makes plans calmer (`me/likes.py _THUMB`).

### Task 3.2: Thumbs everywhere

**Files:** `Feedback` model, `routers/feedback_v2.py`; `lib/features/feedback/helpful_bar.dart`, `reasons.dart`,
`feedback_outbox.dart`, `local_flows.dart`; tests `Backend/test/test_feedback.py` (**stack**),
`test/features/feedback/helpful_bar_test.dart`.
**Interfaces:** `HelpfulBar({required String flowId, required SmartPlace place})`; `enum SmartPlace { answer, card, near,
now, question, import_, replan, plan, guide, zone, score, directions, photoIdea, video }`; `POST /v2/feedback {flow_id,
place, up, reason, text, flow?}`.

- [x] Tests: `thumbs down opens the reasons of that place`; `one tap on a reason is enough`; `offline feedback waits and is
  sent once`; `first use shows what is sent`; server: `the flow is copied and kept one year`; `another person's flow is
  refused`.
- [x] Existing zone and alert feedback go through the same table. The developer page groups what people wrote by meaning, so
  twenty ways of saying the same thing are one line with a count. Commit.

### Task 3.3: Jobs with history and controls

**Files:** `Job`, `JobRun` models, `intel/clock.py`; modify `worker.py`, `tasks/intel_tasks.py`, the compose files; test
`Backend/test/test_clock.py`.
**Interfaces:** `@job(name, title, about, every=None, at=None, lane="intel", timeout_s=600, always=False, off="")`; `def
next_run(every, at, after: datetime) -> datetime`; `async def due(now, fresh) -> list[(Spec, run id, seconds it may wait)]`;
`async def start(name) -> run id`; `async def set_job(name, enabled=None, every=None, at=None, usual=False)`; `async def
overview() -> list[dict]`, `history(name)`; its own process, `python -m server.intel.clock`, looks every 20 s.

- [x] Tests: `when a job is due next`; `what somebody in trouble waits for goes on without table and worker`; `a job that
  hangs is ended and says so`; `a round is handed out once and the developer decides` (switched off, by hand, own times, a
  missed night once).
- [x] All 15 jobs move over with the same times; the count of cache entries goes, the server does it already. Commit.

### Task 3.4: Developer section

**Files:** `routers/dev_v2.py`; `lib/features/dev/console/` (`console_screen.dart`, `overview_page.dart`,
`jobs_page.dart`, `feedback_page.dart`, `flow_view.dart`); modify `settings_screen.dart`; tests
`Backend/test/test_dev_access.py` (**stack**), `test/features/dev/console_test.dart`.
**Interfaces:** setting `DEV_ACCOUNTS` (comma separated account ids or number hashes, never numbers in code); dependency
`require_dev`; `GET /v2/me/flags -> {dev: bool, switches: {...}}`; `GET/POST /v2/dev/jobs`, `/v2/dev/jobs/{name}/run`,
`/v2/dev/feedback`, `/v2/dev/overview`.

- [x] Tests: `every /v2/dev address answers 404 to a normal account` (loop over all routes with that prefix); `the section
  is absent in the app without the flag`; `run now adds a run with status`; `turning a job off asks once more`.
- [x] Commit.

Built as: `server/dev_access.py`, `pulse.py`, `intel/review.py`, `routers/dev_v2.py`; in the app `dev_api.dart`,
`dev_widgets.dart`, `console_screen.dart`, `answers_page.dart`, `flow_view.dart`, `said_page.dart`, `jobs_page.dart`,
`models_page.dart`, `errors_page.dart`. The server tests stand together in `test_dev_section.py`; the pages were looked at
with real answers of the server and have no test of their own (the owner's wish).
Rulings: somebody else's flow is readable only when they sent it along with a thumb, and then with positions rounded to
about 100 m; a case has a fourth state, "for the test"; an error is one line with a count, kept for a week.

### Task 3.5: City guides in the developer section

**Files:** `lib/features/dev/console/guides_page.dart`, `guide_raw_page.dart`; `dev_v2.py`; `kb/build.py` writes a
`KbStep(city_id, at, stage, took_s, model, tokens, gained)`.

- [x] Tests: `progress is sections ready of 12`; `raw shows section text, facts with sources, places, videos, essentials`;
  `pause, build now, redo section, hide, delete act on one town`.
- [x] Commit.

Built as: `kb/steps.py` (writes a step down while it runs), `kb/backstage.py` (what the pages show, and the five things that
can be done with a town), `/v2/dev/guides` in `dev_v2.py`; the pages have no test of their own, the server's tests are in
`test_kb_backstage.py`.
Rulings: one row per step with its stages inside, not one row per stage: a step is what somebody looks for, and its stages
belong side by side on one time line. A hidden guide keeps its number and goes on being built, only nobody is offered it, and
phones that have it put it away. A deleted one starts from nothing, but its next edition has a higher number, so that phones
take it. While a step runs or waits its town cannot be deleted.
Found on the way: the guide's steps, the news and the enrichment each wrote a town's whole state back from their own copy, so
one undid what the other had noted. Now every note is merged in the database (`cities.note`).

### Task 3.6: Safer storage

**Files:** `docker-compose.prod.yml` (service `redis_state`: 64 MB, `noeviction`, append only), `intel/common/cache.py`
(`state()` next to `redis()`), `intel/decide.py`, `intel/trips/extract.py`, alembic-free start-up additions in
`intel/db.py`; job `backup` calling `ops/deploy/backup.sh` through a host timer; tests `Backend/test/test_state_store.py`,
`ops/tests/test_backup_timer.py`.

- [x] Decisions, questions and import jobs live in Postgres; live positions and locks in `redis_state`. Running items are
  copied on the first start. Tests: `a decision survives emptying the cache`; `an import continues after a restart`.
- [x] The developer overview shows the age of the last nightly backup and whether it reached the bucket.
- [x] Commit.

Built as: `intel/common/kept.py` (one encrypted table `kept` for questions and imports), `cache.redis()` (keeps) and
`cache.droppable()` (the cache), service `redis_cache`, `storage/backup.json` written by `ops/deploy/backup.sh` and read by
`server/pulse.py`; tests `test_state_store.py`, `ops/deploy/test_deploy.py`.
Rulings: the Redis that was there became the one that keeps, and the new one is the cache: this way nothing that waits has to
be moved while the server runs, and a rollback loses at most the open questions of that day. Questions and imports share one
table, because both need the same: an owner, a time when somebody has to look at them, and an end. The timer for the nightly
backup was there already; what was missing is that it says how it went. Live positions stay in Redis only, as promised to the
travellers.
Found on the way: one question whose change could not be made held up all others for good. Now it is tried three times and then
given up with a word. Deadlines of check-ins that are missing in Redis are put back from the check-ins themselves.

### Task 3.7: Switches

- [x] `DevSwitch('name')` in the app and `switch_on(uid, name)` on the server read one table; unfinished features are
  wrapped from here on. Test: `off for everyone, on for the developer account, on for all when released`. Commit.

Built as: `server/switches.py` (each switch is declared there and appears in the list by itself; the table `switches` keeps only
what was chosen), `/v2/dev/switches`, `/v2/me/flags` (`on`), app `lib/features/dev/dev_access.dart` and the page
`console/switches_page.dart`; test `test_switches.py`.
Rulings: a request says once who asks (`switches.begin(user)`), and `switches.on("name")` knows it anywhere below, instead of
handing the account through every function. Three choices: nobody, developers, everyone. The first two switches are our own
Reader and Checker: their packs can go to the server now and answer only the developer's account until they have proved
themselves on real messages; everybody else keeps the models of today.

### Task 3.8: A plan from the chat goes into the trip

Asked for on 24 December: "Plan tomorrow for me" gave a wall of text, one place twice, no day card and no way to put the day
into the trip. The day card was only made when the model thought of its tool, and that tool knew no opening hours, closed
days, weather or what is booked that day already.

**Files:** `intel/plans/hours.py` (when a place is open on a day), `intel/plans/day.py` (the day calculated; no database),
`intel/plans/when.py` (which day and which part of it they mean), `intel/plans/draft.py` (candidates from the guide, the map,
the weather and the trip; the card), `routers/plan_v2.py`; modify `chat/agent.py`, `tools.py`, `prompt.py`, `blocks.py`,
`cards.py`, `gate.py`, `evaluate.py`; app `lib/features/plans/` (`day_plan.dart`, `day_plan_card.dart`,
`day_plan_editor.dart`), `trip_changes.dart`; tests `Backend/test/test_day_plan.py`, `test_day_hours.py`.
**Interfaces:** `def open_on(day: date, *, osm: str, texts: Iterable[str]) -> Optional[list[tuple[int, int]]]` (minutes of the
day; `[]`: closed; `None`: not known); `Stop(key, name, lat, lng, stay, value, open, best, at, must, kind)`; `def best(stops,
start, end, *, here, way, most) -> Day(visits, left)`; `async def draft(s, city, ask: Ask, ...) -> Optional[Draft]`; card
`day_timeline` with `city`, `days`, `totals`, `more`, `replaces` and per stop `km`, `closes`, `ticket`, `image`, `fixed`;
`POST /v2/plan/day` works a day out again after a change; an app that draws all of it says `"plan"` in `can_render`.

- [x] The plan by code, the words by the model: a question for a day gets its day worked out while the guide is searched. The
  model may ask for another one (slower, without temples, two more places); it writes two or three sentences, never the steps.
- [x] Tests: `closed on Monday is left out on Monday`; `nothing before it opens or after it closes`; `the train at 17:40 is
  caught`; `lunch lies between 12 and half past 2`; `a viewpoint is there at sunset`; `the best of all orders in small days`;
  opening hours as the map and as people write them; `kal`, `Sunday`, `25 Dec`, `three days`.
- [x] Add to my trip: one tap with Undo when nothing clashes, else the preview first. Adding twice changes nothing; a new plan
  for the same hours takes the place of the one before. Then the card says "In your trip".
- [x] Change the day on a page of its own: order, start, day, remove, add one that would fit; times and opening are worked out
  again. Without internet the phone estimates.
- [x] "Make it slower" changes the plan on their screen; it stands in the facts of the next answer.
- [x] No sentence and no place twice in an answer; the answers test asks whether a plan question has its card. Commit.

---

# R4. Saarthi understands (3.4)

Built with other files and names than written here; what was decided differently, and why, stands under R4 in the progress file.

### Task 4.1: Observations

**Files:** `Observation` model (split by month, indexed by person and time, place), `me/observe.py`, `routers/me_v2.py`;
`lib/features/me/outbox.dart`; tests `Backend/test/test_me_observe.py` (**stack**), `test/features/me/outbox_test.dart`.
**Interfaces:** `Obs(kind, at, source, data, accuracy_m)`; kinds `position, activity, arrive, leave, ticket, trip_change,
said, answer, reminder, photo, pnr`; `POST /v2/me/observe {items: [Obs]}` (at most 200); `async def add(s, uid, items) ->
int` ignores repeats by `(uid, kind, at, source)`.

- [x] Tests: `sent twice, stored once`; `positions older than 30 days are removed by the nightly job`; phone: `waits
  offline, sends in batches, keeps order`. Commit.

### Task 4.2: Certainty and merging

**Files:** `UserClaim` model, `me/weights.py`, `me/claims.py`; test `Backend/test/test_me_claims.py`.
**Interfaces:** `def certainty(source: str, predicate: str, age_s: float, moving: bool) -> float` (table of design 4.3);
`Claim(predicate, value, start, end, certainty, because: list[int])`; `def merge(open_claims, new) -> list[Claim]`.

- [x] Tests: `exact GPS after 3 h still is about 0.5`; `a saved town name never gives a present place`; `a late, older
  observation does not overwrite a newer one` (review focus 1); `two strong claims at the same time open a question`;
  `ending a claim keeps it in the history`. Commit.

### Task 4.3: Readers

**Files:** `me/readers/{stay,place,movement,night,ticket,plan,talk,answers}.py`; tests
`Backend/test/test_me_readers.py`, data `Backend/test/journeys/*.json`.
**Interfaces:** `@reader(kinds)` on `def read(ctx: ReadCtx, new: list[Obs]) -> list[Claim]`; `ReadCtx(plan, claims, near,
rails, now)`.

- [x] Tests: `15 minutes within 100 m is a stay, a traffic jam on a road is not`; `the planned garden 60 m away wins over
  an unplanned shop 40 m away`; `the same viewpoint visited twice gives two stays` (review focus 4); `60 km/h along the
  railway during the ticket's time is the train`; `the same speed on the highway without a ticket is a car or bus`; `"we
  reached, now lunch" gives arrive and eating`; `"trip is over, train at 4" ends the trip and starts a leg at 16:00`.
- [x] The talk reader asks our own Reader first (2.14: "we arrived", "missed it", tired, hungry, likes), then task `me_talk`
  with a fixed form; offline the same Reader on the phone, and a phrase list in Dart until it is there. Commit.

### Task 4.4: Phase and state

**Files:** `me/phases.py`, `me/state.py`, `me/replay.py`, `TravellerState` model; tests
`Backend/test/test_me_state.py`.
**Interfaces:** `PHASES` (12, design 4.4); `def phase(ev: Evidence, prev: str) -> tuple[str, float, list[Reason]]`; `def
derive(plan, claims, now, prev) -> State`; `State.model_dump()` under 3 KB; `GET /v2/me/state`; `POST /v2/me/not-right
{what, value?}`; `def replay(journey) -> list[State]`.

- [x] Tests, one recorded journey each: `waitlisted ticket, day passes, phone in the old town: the leg is not "done", a
  question opens`; `fresh position in another town beats yesterday's town`; `phone off during the train: on journey until
  arrival plus 45 min, then asks`; `train 23:50 to 08:00 is one leg across midnight` (review focus 2); `00:30 is still
  tonight`; `home again after the last item: trip over`.
- [x] Commit.

### Task 4.5: The phone's own state

**Files:** `lib/features/me/{me_state.dart, me_store.dart, derive_offline.dart}`; `ActivityWatcher.kt`,
`GuardianRuntime.kt` feed the outbox; tests `test/features/me/derive_offline_test.dart` with the same journeys.
**Interfaces:** `MeState` (same fields); `MeState deriveOffline(TripPlan plan, List<LocationFix> fixes, List<Activity>
moves, DateTime nowIndia)`; `DateTime indiaNow([DateTime? device])`.

- [x] Tests: `the six journeys give the same phase as the server`; `a phone set to London time gives the same day plan`
  (review focus 5); `no fixes: from plan and clock, marked unsure`.
- [x] The Reader on the phone (int8, only the letters of Indian languages and English kept) with the same test messages as on
  the server; photos: kind of picture and monument by the Eyes model. Newer phones may use ML Kit Decisions; it is never
  needed. Test: `phone and server agree on 95 of 100 messages`.
  Built as `training/phone.py`: 46,359 of 256,000 word pieces kept, weights in blocks of 8 and 4 bits (shrinking the usual
  way lost 8 of 23 danger messages), 57 MB instead of 270. It answers like the server's in 98 of 100 of the 418 messages
  written by hand, sees 24 of 26 dangers with 1 false alarm in 27, 19 ms on two laptop threads (a phone is not measured yet).
  App: `features/ai/reader/` cuts the text into the same pieces (422 of 422) and runs it with the engine the picture model
  already brought; it loads by itself on Wi-Fi for people with a trip or a guide on the phone (`GET /models/small/reader`,
  behind the switch `own_reader`), and has a row in Settings > Storage. Pictures: decided in 10.5 (TinyCLIP, 24 MB).
  What the phone answers itself without internet and without a big model (`assistant/alone.dart`): danger (112, SOS, nearest
  police and hospital), help nearby, the trip, safety here, and the closest passages of the guide; by the Reader where it is,
  else by the words of the near list and of an emergency. "Open SOS" and "Call 112" stand under a message that sounds like
  danger at once, also while the server is still writing. The offline model gets the right tools for questions in Indian languages.
- [x] Small helpers download by themselves with a checksum and are listed in Settings: built with the picture model of 10.5.
  Dates and times without internet: `lib/features/reminders/when_said.dart`, **by rules and not by ML Kit entity reading**
  (it knows no Indian language, is a beta and adds up to 5.6 MB:
  https://developers.google.com/ml-kit/language/entity-extraction ). It reads English, Hindi, Hinglish and Marathi, and the
  days, parts of the day and hours of the other languages the server knows; 84 ways of saying a time were tried, 84 right.
  Without the server a reminder is set at once on the phone with the same card and Undo, also without an offline model
  (`remind_on_phone.dart`); the offline model's `set_reminder` now has a day (before, "tomorrow at 4" was set for today).
  A time that cannot be read for sure ("20 minutes before my train", "every day") is never guessed. Flight numbers are
  read from tickets by the server only.

### Task 4.6: One state on every screen

**Files:** `home/now_card.dart`, `trip_today_card.dart`, `safety_card.dart`, `explore_card.dart`, `chat/prompt.py`, map
header; `lib/features/me/how_sheet.dart`; `lib/features/dev/console/understanding_page.dart`; tests
`test/features/me/how_sheet_test.dart`, `test/features/home/expand_test.dart`.

- [x] Tests: `Home, Trip and chat name the same town`; `How Saarthi knows lists reasons with times`; `Not right asks what is
  right and changes all screens`; `Home cards open in place and close again; the safety card's open view shows what the
  score is made of`; `the order of Home cards follows the phase`.
- [x] Developer page "Understanding": own state, claims with sources, replay of a day. The older city cache is removed.
  Commit.

### Task 4.7: Questions

**Files:** `Question` model, `me/questions.py`; `lib/features/questions/{question_card.dart, question_api.dart}`;
notification buttons in `core/notifications`; tests `Backend/test/test_me_questions.py`,
`test/features/questions/question_card_test.dart`.
**Interfaces:** `CATALOGUE: dict[str, Kind]` (design section 5); `def choose(state, asked, now) -> Optional[Question]`;
`GET /v2/me/questions`, `POST /v2/me/questions/{id} {option, value}`.

- [x] Tests: `13:00 without a stay asks, with a stay does not`; `18:00 again only if still open`; `21:30, still 45 min:
  "Is this where you are staying tonight?" with four answers`; `never while driving, during SOS, or 22:30 to 07:00`; `at
  most four a day`; `ignored twice rests for the trip`; `answering in the notification removes it from Home, Trip and
  chat`; `Yes adds the stay with Undo`. Commit.

### Task 4.8: Trains

**Files:** `intel/rail/*`, `trips/plan.py` (`Item.pnr`, `travel_class`, `chart`, `history`), `trips/extract.py`;
`lib/features/trips/rail_card.dart`, `works_now_card.dart`; tests `Backend/test/test_rail_charts.py`,
`test_rail_refund.py`, `test_rail_options.py`, `test/features/trips/rail_card_test.dart`.
**Interfaces:** `def chart_times(dep: datetime, rules=RULES) -> Chart(first, final)`; setting `RAIL_RULES` overrides; `def
refund(fare, passengers, cls, status, dep, now) -> Refund(amount, why)`; `class StatusSource(Protocol): async def
status(pnr) -> Optional[PnrStatus]` with `RailRadar` (setting `RAILRADAR_KEY`) and `None`; `def read_reply(text) ->
Optional[PnrStatus]` for a 139 message or screenshot text; `async def works_now(leg, now) -> list[Option]`.

- [x] Tests: `leaves 09:15: chart 20:00 the evening before`; `leaves 16:00: chart 06:00 the same day`; `leaves 03:30: chart
  17:30 the day before`; `fully waitlisted e-ticket after the chart: cancelled by itself, fare minus 60 per person`; `30 h
  before, confirmed: 25 percent off`; `partly confirmed is not cancelled`; `a 139 reply with CNF, RAC and WL lines is
  read`; `600 km, 6 pm: bus tonight first, flight shown, cab not`; `no option later than its last booking time`.
- [x] Ticket numbers are encrypted and never in flows or logs. Commit.

---

# R5. The new Trip page (3.5)

### Task 5.1: Done, skipped, real times

**Files:** `trips/plan.py` (`Item.state: planned|now|done|skipped|missed|cancelled`, `actual_start`, `actual_end`,
`by: you|saarthi`), `trip_v2.py`, `trip_plan.dart`, `trip_api.dart`; tests `Backend/test/test_trip_state.py`,
`test/features/trips/trip_state_test.dart`.
**Interfaces:** `POST /v2/trip/items/{id}/state {state, at?, by?}` returns the plan; Dart `Future<TripView> mark(String id,
ItemState s, {DateTime? at})`.

- [x] Tests: `ticking one of two visits to the same place changes one`; `an old app's save keeps states it does not know`;
  `undo brings back the former state and time`; `works offline, sent later`. Commit.

### Task 5.2: Several trips

**Files:** `Trip` model (encrypted with the person's key), `trips/store.py`, `trip_v2.py`; `lib/features/trips/
trips_list.dart`; test `Backend/test/test_trip_store.py`.
**As built:** one living plan, cut into trips when it is read (`trips/split.py`); only trips that are over leave it
(`trips/store.py`). No new trip has to be made first: it begins with its first item. See the decisions under R5 in the progress file.
**Interfaces (as planned first):** `def split(plan) -> list[Plan]` (gap of more than two days, or home between); `async def active(uid)`,
`async def close(uid, trip_id)`; `GET /v2/trips`, `POST /v2/trips`, `POST /v2/trips/{id}/close`; `/v2/trip` serves the
active one.

- [x] Tests: `one item is one trip`; `two trips touching on one day: every item in exactly one`; `undated items stay with the
  active trip`; `closes 12 h after the last item`; `the present plan is moved once, and the old copy stays readable for a
  month`. Commit.

### Task 5.3: What to show, in which order

**Files:** `lib/features/trips/trip_sections.dart`; test `test/features/trips/trip_sections_test.dart`.
**Interfaces:** `TripSections sectionsOf(TripPlan plan, MeState me, DateTime now)` with `now, today, tonight, question,
coming, earlier, anyDay, progress`.

- [x] Tests: `day four: today first, three earlier days closed at the end`; `after 18:00 tomorrow is open`; `00:30 still
  shows the evening's day` (review focus 2); `items without a date under Any day`; `nothing left today: tonight and
  tomorrow`; `trip over: recap first`. Commit.

### Task 5.4: The page

**Files:** replace `trip_screen.dart` body; create `trip_header.dart`, `now_faces.dart`, `today_list.dart`,
`day_line.dart`; test `test/features/trips/trip_page_test.dart`.

- [x] Tests: `each of the 12 phases draws its face without overflow at 320 and 412 px, text 1.0 and 1.6`; `no paragraph
  longer than two lines before a tap`; `every line has a spoken label`.
- [x] Follow the picture in design section 7; use `glance.dart` parts and the tokens. Commit.

### Task 5.5: Managing it

**Files:** `today_list.dart`, `move_sheet.dart`, `undo_bar.dart`, `replan_sheet.dart`; `trips/replan.py`; tests
`test/features/trips/manage_test.dart`, `Backend/test/test_replan.py`.
**Interfaces:** `def replan(plan, now, pos, matrix) -> Preview` (keeps booked items, opening hours, end of day).

- [x] Tests: `tap the circle: done with time, Undo for 8 s`; `swipe: Skip, Move`; `hold and drag changes order and times
  with a preview`; `late by 90 min: replan drops the least important open stop and says which`. Commit.

### Task 5.6: Tickets, Money, Memories

**Files:** `tickets_tab.dart`, `money_tab.dart`, `memories_tab.dart`, `trips/money.py`; tests
`test/features/trips/money_test.dart`.
**Interfaces:** amounts in whole paise; `List<Settle> settle(List<Expense>)`.

- [x] Tests: `three people, four expenses: the fewest payments`; `a price on a ticket is offered as an expense`; `Pay opens
  the chosen payment app with the amount; nothing is marked paid by itself`. Commit.

---

# R6. Map and live directions (3.6)

### Task 6.1: Roads by zoom and day

**Files:** `trip_lines.dart`, `trip_roads.dart`, `trip_map_model.dart`; server `trips/roads.py` (railway line for trains,
arc for flights); test `test/features/map/trip_map_model_test.dart`.
**Interfaces:** `TripMapModel.of(plan, roads, me, {String? day, required double zoom}) -> (pins, lines, bounds)`; levels:
under 9 trip, 9 to 13 town, over 13 street.

- [x] Tests: `whole trip: one line per pair of towns`; `town: today strong, others faint`; `a road used twice is drawn once`;
  `lines stop at the pin's edge`; `at most 400 points per line at any level`; `order without times is the shortest sensible
  one`. Day strip under the map. Commit.

### Task 6.2: One place card

**Files:** `GET /v2/place/{gid}` in `near_v2.py`; `lib/features/map/place_card.dart`, `place_info.dart`; test
`test/features/map/place_card_test.dart`, `Backend/test/test_place_info.py`.
**Interfaces:** `PlaceInfo(name, kind, photos, rating, openNow, price, phone, website, distanceM, travel, ours:
GuideBits?, trip: TripItem?)`.

- [x] Tests: `a tapped Google name opens the card within one step`; `a trip stop shows its trip part first`; `photo shows its
  author`; `missing phone: no Call button`; `nothing of Google's text is stored`; buttons Directions, Add, Remind me here,
  Ask, Call, Save each do one thing.
- [x] Saved places form a list and can be shown on the map. For stays the card has rating, price level, Call, Website and
  a booking page opened with town and dates filled in. Commit.

### Task 6.3: My journey sheet

- [x] `journey_sheet.dart` with heights 0.18, 0.5, 0.92; content from `sectionsOf`. Tests: `closes on map tap, on a place
  name, and by pulling down`; `ticks work inside it`; `the map keeps the current stop visible above it`. Commit.

### Task 6.4: Show on map

- [x] `show_sheet.dart`: six groups of design section 11 with counts, search, "Clear all"; choices are remembered per
  trip. Tests: `24 kinds come from near_kinds`; `turning on photo spots draws them`; `zones tonight uses the evening
  level`. Commit.

### Task 6.5: The way you are on

Changed on 24 December 2026: Google's terms (3.2.3 d) do not let its routes and its Android map be joined into turn by turn like
Google Maps, nor its times be spoken (3.2.3 c). So the app shows what is its own, and turns and voice are one tap away in Google Maps.

**Files:** `route_follower.dart` (only sums), `live_way.dart`, `way_bar.dart`, `way_row.dart`, `place_card.dart`; `intel/routing.py`,
`intel_v2.py` `POST /v2/route {from, to, mode}`.
**Interfaces:** `RouteFollower(RoadLeg way, {to, others}).onFix(lat, lng, accuracy, at) -> FollowState {way, at: on|off|there, along,
done, metresLeft, left, rough}`; `LiveWay.instance {start, end, resume, again, ahead}`; `WayChoice.ask(here, to, mode:)`.

- [x] The ways to a place rated by the risk zones they lead through, "Safest" first, with the traffic of now by car.
- [x] "Start": time and metres left, when they are there, the next risk zone on the way, arrival with "Done" for a stop of the trip.
- [x] Off the way after three readings (35 m or twice the accuracy) and only while they move; a way that was offered is taken over at once;
  a new one comes on a tap, at most one in 20 s; without internet the old one stays.
- [x] Rests after 5 min beside the way or 15 min in one place, behind other apps and with the screen off. Commit.

### Task 6.6: Cell towers from country files

> 25 December: the files hold no tower of India. The area requests are back; see the progress file.

**Files:** `Backend/server/cells/country.py` (`rows`, `build`, `load`, `find(keys)`, `within(tile)`, `tick`), `packs.py`,
`routers/cells.py`; `lib/features/settings/about_card.dart` (`showAbout(context, version)`).

- [x] Job `cells` reads the files for India (codes 404, 405, 406) once a week; the area requests are gone. When the country files do
  not come, the file of the whole world is read and only India kept. Towers not seen for 18 months go. Commit.
- [x] Whose open data the app is made with, each with its licence and a link: About Saarthi, in Settings and Profile.

---

# R7. Risk zones and guides (3.7)

### Task 7.1: Does it deserve a place on the map?

**Files:** `signals/worth.py`; `extract.py` (event date, who is affected, what to do); test `Backend/test/test_worth.py`
with 50 invented stories.
**Interfaces:** `class Worth(BaseModel): happened, place_ok, still_true, meets_visitor, can_act, who: list[str], outcome:
zone|town_note|trip_note|nothing, why`; `def decide(story, now) -> Worth`; `LIMITS_H: dict[str, int]`.

- [x] In 3.3 already, as plain rules without a model: `judge(event, now, by_authority, others)` with `zone | past |
  nothing`. `a stabbing two days ago: information, never an area`; `the same two hours later: an area until six hours
  after`; `a spate of thefts, or the third in one place: an area, never red`; `a crash 30 hours ago: nothing`. Zone kind
  `past`: a grey mark on the map, "Good to know" on Home, not in fences, routes, score, pushes.
- [x] The model's reading replaces the word lists of `worth.py` (does it come back, is it over, can a visitor meet it), and
  crimes near each other in kind count together. Compare with the rules on 50 stories before the switch. Done in 3.3.9
  (`signals/reading.py`, compared on 151); the word lists stand in while no model answers.
- [x] Tests: `card fraud against a resident: nothing or town note`; `fake taxi touts at the station: zone`; `crash 30 hours
  ago: nothing`; `known only by its town: never a zone`; `three thefts in one market in 90 days: zone as a pattern`; `New
  Year traffic order for tonight: zone until its end`; `article of today about an event of last year: nothing`. Commit.

### Task 7.2: Same event with a model, patterns

- [x] The news judge (2.14) reads every headline first; only what it is unsure about goes to a Google model
  (`training/news.py`, `small/news.py`, switch `own_news`; design 23.3).
- [x] `same_event.py`: near pairs (0.4 to 0.7) go to task `same_event`; different events of one kind join as
  `Pattern(count, first, last)`; text "3 thefts reported here since October". Tests: wire copies count once; certainty no
  longer rises with unrelated stories. Commit.

### Task 7.3: For whom, and the new card

- [x] `Zone.who`; `score` in `alerts.py` uses it with the state and the profile; `zone_sheet.dart`: what, when, where, what
  to do, papers with dates. Tests: `a night-only risk is quiet at noon`; `not on my route and not in my town: no
  notification`; `the card names real publishers`. Commit.

### Task 7.4: Judge everything once more

- [x] Job `zones.rejudge` (once), developer page Risk with the failed test of each story, sample of 50 to mark useful or
  not. One shared speed limit for the news source, 15-minute files instead of a request per town. Tests: `limiter spaces
  requests 5 s apart across workers`. Commit.

### Task 7.5: Guides that fill up

- [x] Levels 1 to 3 (design 14), sources: state tourism pages, Wikipedia for all sights, videos with
  `YOUTUBE_API_KEY`, emergency hospitals checked with Google; the list shows the progress of guides being written. Only
  towns in use get work (`cities.in_use`, done in 2.11). Tests: `level 1 within one builder step`; `a scan centre is not a
  hospital`; `ready needs 8 of 12 sections and 40 places`; `a town added to a trip gets work in the next step`. Commit.

### Task 7.6: Walks that talk by themselves

**Files:** `lib/features/guide/tour/` (present tour screens), `tour_follow.dart`; `intel/kb/tour.py`; test
`test/features/guide/tour_follow_test.dart`.
**Interfaces:** `TourStep next(TourPlan p, LocationFix f, Set<int> heard)` with the distance to the next stop.

- [x] Tests: `a story starts within 25 m of its stop, once`; `Up next, 55 m counts down`; `back and forward 15 s, speed,
  pause at a call`; `works with the guide on the phone and no internet`; `at home it can be listened to in order`. Before
  the start: length, distance, "Bring headphones". Commit.

---

# R8. Taste (3.8)

### Task 8.1: The numbers

**Files:** `me/taste.py`, `Taste`, `PersonaType` models; test `Backend/test/test_taste.py`.
**Interfaces:** `DIMENSIONS` (40); `def start(types: list[PersonaType]) -> dict[str, Belief]`; `def learn(b: Belief, weight:
float, at) -> Belief`; `def fit(item, taste, ctx) -> Fit(score, reason)`; `def type_share(n_signals) -> float` (0.30 at 0,
0.05 from 20).

(The owner decided on 22 December that girl and boy start differently in taste as well, in small steps; checked by hand instead of with tests, as the owner asked.)

- [x] Checked: `girl and boy start in small steps that fade`; `after 20 own signals
  the type counts 5 percent`; `half after 120 days`; `vegetarian is a rule: no signal changes it`; `one in eight is new`;
  `under 18 nothing is stored`. Commit.

### Task 8.2: Signals in

- [x] One function `signal(uid, kind, subject, weight)` called from trip edits, visits, skips, thumbs (only "Not my kind"),
  opened details, questions asked, dismissed suggestions. Tests: `"Wrong place" does not lower the taste`; `the same tap
  counts once an hour`. Commit.

### Task 8.3: Used everywhere

- [x] Closeness between a place and what someone liked comes from the meaning numbers the guides already have.
- [x] Order and "fits you" reasons in Explore, near me, place card, best plans; pace and start time in replanning; length
  and tone in answers; number and time of questions; alert threshold; template order. Tests: one per place with two
  invented people giving two orders. Commit.

### Task 8.4: "What Saarthi thinks you like"

- [x] `lib/features/me/taste_page.dart`: chips with reason, slider, cross; editable sentence; pause; delete all (no
  question before learning starts: the owner's decision 4). Tests: `delete all empties server and phone`; `an edited sentence moves the values`; `no
  line says it is because of gender`. Commit.

### Task 8.5: Finding more types

- [x] Weekly job once 200 people have 20 signals: groups similar people, proposes a type with its typical likes in the
  developer section; used only after the owner approves it. Checked with invented people: `groups under 15 people are not proposed`. Commit.

---

# R9. Best trip plans (3.9)

Built on 25 December 2026, in 3.7.0. What was decided differently on the way is in design 15, "As built". By the owner's rule the
tests named below were run as trials and not kept; the measuring of the readers stays (`evaluate.py --plans`).

### Task 9.1: One form for every plan

**Files:** `plans/schema.py`, `BestPlan`, `PlanSource` models; test `Backend/test/test_plan_schema.py`.
**Interfaces:** `BestPlan(city_id, title, theme, days, stops: list[Stop], price: Price(amount, per: person|car|group,
seen_on), includes, excludes, contacts: list[Contact(name, kind: government|operator|stay|market, phone, whatsapp, url,
seen_at, seen_on)], for_whom, months, versions)`.

- [x] Tests: `a price without a date is refused`; `per person and per car are never mixed`; `a contact needs a source`.
  Commit.

### Task 9.2: Finding and reading

- [x] `research.py` (searches per town and theme, respects robots rules, at most 40 pages a town a month), `read.py` for
  pages and for posters photographed by a traveller. Tests: two invented posters and three saved pages give the expected
  stops; `phone numbers only next to a business name and an offer`; `a poster can become "my plan" without publishing`.
  Commit.

### Task 9.3: The day calculated

- [x] `plans/day.py` of Task 3.8 (no OR-Tools: a day of 15 places is worked out in a few milliseconds without it) also for
  the stops of a researched plan; how busy a place is at which hour comes from Chronos-2 where there is a history of it.
  Tests: `half a day keeps the most valuable stops`; `closed on Friday is left out on Friday`. Commit.

### Task 9.4: Versions and today's fit

- [x] Saver, comfortable, premium; half, one, two days; rain; parents; children; photos. `live.py`: `def today(plan, wx,
  zones, holidays) -> Verdict(good|better_on|avoid, why)`. Tests: `rain moves viewpoints down`; `a local holiday closes the
  museum stop`. Commit.

### Task 9.5: In the app

- [x] `lib/features/best_plans/`: list with chips (time, budget, for whom), detail (map, timeline, cost, how to arrange),
  draft editor (remove, add, reorder, start time, budget slider), "Add to my trip" on a day with a preview of clashes.
  Entry from Explore, Trip, guide and chat (tool `best_plans`). Tests: `a draft never changes the trip until added`;
  `removing a stop recalculates times and cost`; `Call and WhatsApp open with a ready text`; `wrong number can be reported
  and hides it after two reports`. Commit.

### Task 9.6: Developer page and partner tours

- [x] Drafts, sources, publish, edit; Viator tours when `VIATOR_KEY` is set. Test: `nothing unpublished is served`. Commit.

---

# R10. Flex and photo ideas (4.0)

### Task 10.1: Scenes

**Files:** `lib/features/flex/scene.dart`, `scene_painter.dart`; test `test/features/flex/scene_test.dart`.
**Interfaces:** `Scene(size, duration, layers)`; `Layer` kinds photo, text, shape, map, sticker, each with values over
time; `void paintScene(Canvas c, Scene s, double t, SceneAssets a)`.

- [x] Built; looked at as drawings instead of kept goldens (the owner wants few tests). Was: `the same scene and time give the same picture` (golden of three scenes); `text stays 250 px from top and bottom
  in a story`; `long place names shrink, never cut`. Commit.

### Task 10.2: Pictures out

- [x] Built as `export.dart` and `maker_sheets.dart`, without the Facebook app id. Was: `export_image.dart` (PNG and JPG at full size), `share_targets.dart`: Instagram story (`FACEBOOK_APP_ID`), normal share,
  save. Tests: `a set has one shape`; `without the app id Instagram opens through the normal share`; `no ticket number,
  home or exact stay in any text`. Commit.

### Task 10.3: The map in our own drawing

- [x] Built as `map_piece.dart` and `map_layer.dart`, the ways as bent lines. Was: `map_painter.dart` from OpenStreetMap outlines and the trip's roads in five looks; server gives small map pieces.
  Test: `the OpenStreetMap credit is readable in every export with a map`. Commit.

### Task 10.4: What every photo knows about itself

Asked for by the owner on 24 December 2026: the full facts of photos are kept and used whenever Saarthi needs photos for
stories, posts and videos. Built before anything that picks a photo.

**Files:** `lib/features/flex/photo_facts.dart`, `photo_book.dart` (SQLite), Kotlin `PhotoReader.kt` (channel
`saarthi_core/photos`); server `intel/flex/facts.py`, `GET|POST|DELETE /v2/flex/facts`.
**Interfaces:** `PhotoFacts(id, kind photo|video, takenAt, zone, lat, lng, metresOff, heading, width, height, turn, bytes,
seconds, fps, sound, camera, lens, focal, aperture, shutter, iso, flash, hdr, panorama, selfie, burst, screenshot, edited,
trip, item, day, seen, usedIn)`; `PhotoBook.instance.{read(trip), of(trip), find(wanted)}`.

- [x] Kotlin reads everything a file carries: EXIF for photos, `MediaMetadataRetriever` for videos. The place of a photo is
  hidden by Android unless the app has `ACCESS_MEDIA_LOCATION` and asks for the original (`setRequireOriginal`); without it
  the place comes from where the trip was at that minute (Task 4.4), marked as "worked out", never as measured.
- [x] Every photo is tied to its trip, day and stop: by time first, then by place; a wrong camera clock is noticed when many
  photos are off by the same hours, and corrected for all of them.
- [x] Kept on the phone, one row a photo, read once and again only when the file changed. Only photos of trip days, newest
  first, in small groups while the phone is idle. "Selected photos only" works too: then just those are known.
- [x] The server gets a short sealed description, never the picture, the exact point, the file's name or the camera's number.
  *(Built smaller than planned: only counts for each stop, "14 photos, 5 with people, 2 of food" (`intel/flex/photos.py`,
  `PUT /v2/flex/photos`). They stand sealed in the `kept` table, so no new table is needed: they go with the account and
  with a fresh start, and are in the export.)*
- [x] Every exported picture and video is written without these facts: no place, no camera, no time inside the file. The one
  test that must exist: `an exported file carries no place`. Commit.

### Task 10.5: Which small models really see (research, then connect)

The backend and the phone must know what is on a picture, not guess it from the place or the file's time.

**Files:** `training/eyes_compare.py`, `training/eyes_teach.py`, `training/eyes/` (marks and phrases), `training/out/eyes/` (results,
not in git), `lib/features/flex/small_eyes.dart`, `small_words.dart`, Kotlin `media/Eyes.kt`; results as a table in design 23.6.
Nothing of it runs on the server, because no photo goes there.

- [x] One list of what must be known: scene (wide view, street, inside), subject (monument, dish, people, animal, vehicle,
  ticket, sign), people (how many, how large, from behind, faces turned, eyes open), light (golden hour, night, backlight),
  room for text (which third is calm), colours, sharpness, tilt, near-twins; in videos also movement, shake, best three
  seconds, speech or wind. Each answer has a certainty; "not sure" is an answer.
- [x] *(Changed: 310 photos of 23 kinds, no videos; a film is judged by a picture out of it.)* A test set of 400 free photos and 40 short videos (Wikimedia Commons, Indian sights and dishes, own test shots), marked
  by hand, never used for teaching. No traveller's photo is in it.
- [x] *(Changed: five picture models and four talking ones. Not measured: MiniCPM-V, Gemma 4 E2B and Florence-2, because models
  half their size were already too slow or too weak for a phone; NIMA, the plain sums for sharpness, light and faces stay; battery and
  seconds on a phone, which only a phone can tell.)* Compared on it, each at its own job, for rightness, seconds, memory and battery:

| Job | To compare | Licence | Size |
|---|---|---|---|
| Labels, search by words, twins | SigLIP 2 base (fixed and free shape), ours taught on top (Eyes, 2.14) | Apache-2.0 | 375 M |
| Describe, answer a question about a picture | SmolVLM2 256M and 500M, VisionPsy2 490M and 850M, Qwen3.5 0.8B, MiniCPM-V 4.7 1B, Gemma 4 E2B (already offered offline) | Apache-2.0 | 256 M to 5.1 B |
| Where things are, words on signs | Florence-2 base, ML Kit text | MIT, Google | 232 M |
| How good a picture is | NIMA, a small part of our own on SigLIP 2 | Apache-2.0, own | 3 M |
| Faces, eyes, smile, people cut out | ML Kit faces and selfie segmentation | Google | few MB |
| Yes or no on newer phones | ML Kit Decisions with a picture, where the phone has it | Google | none |

- [x] Left out for their licence unless it changes: MobileCLIP2, FastVLM, LFM2.5-VL.
- [x] Taken is the smallest one that is right often enough per job, not one model for all. Files are pinned with checksum,
  downloaded like the other models ("Wi-Fi only" switch holds), each can be switched off, and without them the plain facts
  of 10.4 still choose. Results in design 23.6. Commit.
  *(TinyCLIP 8M, packed to 24 MB, with 273 plain phrases and one start value a kind. A taught layer was no better and is left out.)*

### Task 10.6: The right photo

- [x] Built (slots in `template.dart`). Was: `slots.dart` (`Slot(role, shape, optional, hint)`), `photo_finder.dart` (asks the `PhotoBook` of 10.4), `photo_score.dart` (NIMA,
  faces, labels, sharpness, duplicates). Tests with eight sample pictures: `a blurred twin loses`; `closed eyes lose`; `wide
  view slot does not take a selfie`; `photos never leave the phone`. The two models come through `small_models.dart`.
- [x] The Eyes model (2.14) tells a dish, a monument, a ticket and a sign apart, so a slot "food" gets food. *(The small one of 10.5.
  It also tells when two photos show the same scene: from 0.93 on only one is taken, from 0.78 on the second has to be clearly better.)*
- [x] A missing picture is offered as our map, a drawing, or a free stock photo (`PEXELS_KEY`) marked "Stock photo" in the
  editor. *(Changed: no key exists, so they come from Wikimedia Commons, and only those given away without any condition (CC0):
  `intel/flex/stock.py`, `GET /v2/flex/stock`. A stock photo gets in only through the traveller's own tap; Saarthi's choice never
  sees one, so there is no test for it.)* Commit.

### Task 10.7: Fourteen template families

- [x] Built in three files, looked at as drawings. Was: one file each under `templates/`; every family in three looks, story and post shape. Tests: goldens with short and
  long names, 1 to 10 photos, a missing photo. Owner looks at all before release. Commit per three families.

### Task 10.8: Video

**Files:** `video_encoder.dart` (interface), `clipforge_encoder.dart`, `quick_encoder.dart`.
**Interfaces:** `abstract class VideoEncoder { Stream<double> encode(Scene s, {int fps = 30, String? music, required File
out}); }`.

- [x] Built otherwise than planned: an encoder of our own (`FilmWriter.kt`), because both packages were weak (design 18, "As
  built"). Cancel removes the file, low storage is said before starting, a length can be chosen.
- [x] Sound: "No sound" first, then a song on the phone (`sound_sheet.dart`, `song.dart`, `Song.kt`). The phone listens to it,
  finds its beats and its best part; the part can be dragged. In the beat cut every photo changes on a beat that was heard. No
  list of ready music: a licence that covers every use by every traveller was not found worth its upkeep, and Instagram has the
  songs people want.
- [x] On the owner's phone (26 December): no film was ever finished before, because the native side read the call wrongly; put right.
  A film of 14 seconds with a song took about a minute in the slow test build; picture and sound end within 0.06 seconds of each
  other, the cuts stand on the beat.

### Task 10.9: Map film, beat cut, trip book

- [x] Map film: route draws, vehicle by mode, photos at stops. Beat cut: fast cuts of many photos (to the marks of a track with
  the music of 10.8).
- [x] Trip book: cover, the way on a map, a page for each day (a second one for a day with many good photos, a map for one
  without), the trip in numbers; four looks; other mix, own words per page, pages left out; shared as a PDF, printed or saved in
  Downloads. Made with the same parts as a story (`features/flex/book/`). No test was added: every page was drawn and looked at
  in all looks, and the PDF opened with another reader.

### Task 10.10: Now, or the best there is

**Files:** `lib/features/flex/maker.dart`, `maker_page.dart`; `intel/flex/director.py`, `POST /v2/flex/plan`; chat tool
`make_media`.
**Interfaces:** `enum Pace {now, soon, best}`; `Stream<MakeStep> make(Wish wish, Pace pace)`; `Wish(kind, trip, days, mood,
length, people, words, music)`.

- [x] Saarthi hears the wish in plain words ("a 15 second story of today, no faces") and only asks for the pace when it was
  not said: **Now**, **Look closer**, **The best**. How long it still takes is measured while it looks and said on the page.

| Pace | What happens | Who does it |
|---|---|---|
| Now, a few seconds | Facts of 10.4, scores already there, one template, one result | Phone |
| Soon, a minute or two | The best thirty candidates are looked at, twins and blurred ones out, three results to choose from | Phone, small models |
| Best, while one does something else | Every photo and video of the days is looked at; a story is planned first (opening, middle, end), then each place in it gets its best picture and cut; several versions are made, compared by the bigger model, and the weak ones are made again; colours are matched, words are written and checked | Phone, then our server for the plan |

- [x] "Best" goes on while they use the app for something else, says what it is doing and when it is ready, says so when the
  battery is low, and "Show me now" ends it at any moment with what is known by then. *(Changed: it does not go on after the
  app was closed, because Android draws nothing for a closed app. What was looked at is kept, so the next try goes on there.)*
- [x] *(Changed on 25 December 2026: no copy of a photo leaves the phone, not even after a yes. Google's terms for its free
  model service say "Do not submit sensitive, confidential, or personal information", and people may read what is sent. The
  bigger model gets words about each photo (stop, hour, what is seen, how good) and answers with three ways to tell the trip;
  numbers and names it made up are thrown away: `intel/flex/director.py`, `POST /v2/flex/plan`.)*
- [x] Every choice can be looked at ("why this photo": sharp, eyes open, golden light) and changed by one tap. Nothing is
  posted by itself. Commit.
- [x] What was changed teaches the taste (8.2). *(Two parts. On the phone only, `maker_taste.dart`: photos swapped for others, colours
  and templates that were really used tip the next choice. Our server hears which places of the plan something was made of,
  `POST /v2/flex/made`: who makes a story of a place liked it. Paused and deleted with "What you like".)*

### Task 10.11: Photo ideas

**Files:** `intel/photo_ideas.py`, `GET /v2/trip/photo-ideas`; `lib/features/photo_ideas/`.
**Interfaces:** `Idea(kind, how, where, light, helper_needed, fee, warning, frame)`; `def ideas(place, at, wx, taste) ->
list[Idea]`; `def sun(lat, lng, at) -> Sun(altitude, azimuth)`.

- [x] Tests: `17:00 gives sunset, 12:00 does not`; `moving the stop changes the ideas`; `rain ideas on a wet day`; `camera
  not allowed is said first`; `"still needed for Route line: one wide, one of you" counts from the slots`. Commit.
  *(Checked by hand on 15 invented and four real stops instead of kept tests: the owner's rule on tests.)*

### Task 10.12: Where to find it

- [x] Trip over card, Memories tab, share sign on finished days and places, Home next morning. Test: `while the trip runs
  the exact place is offered only after leaving it`. Commit.

---

## Phone checks after each release (for the owner)

| Release | Try | Expected |
|---|---|---|
| R1 | Messages, scan | Camera opens |
| | Ask "remind me when I reach the station" | "Reminder set" with Undo; it is on the Reminders page |
| | Use GPS on Home outdoors, then lock the phone for 20 min | Number shrinks, then stays exact |
| | Map: My journey, then tap any place name | Card closes, place opens |
| | Trip tab | Icon does not move |
| | Leave the chat, wait for the answer, open it | Dot appears, then goes |
| | Trip page in the middle of a trip | Today on top, earlier days closed below |
| R2 | "Medical shop near me" next to Google Maps | Same nearest shops |
| | A short and a "plan my day" question | One line; a real plan |
| | The same question in your language and in English | Both find the guide's answer, quickly |
| | Settings, City guides: get one, then ask about it offline | It downloads, and the answer comes from it |
| | Map: hold any point, "Add to trip", choose the day; then Clear trip, Undo | It is in the plan; everything comes back |
| | Home: Find breakfast | Places near you with minutes on foot, no chat |
| | Settings, App tour | One run through four pages; the light sits on its item; you can try the swipe |
| R3 | Thumbs down on an answer, then Developer, Feedback | The whole flow is there |
| | Switch a job off and on, Run now | History shows it |
| | "Plan tomorrow for me", then Add to my trip, Undo, add again | Two or three sentences, then one day card with its map; it is in the trip once |
| | "Make it slower", or Edit on the card | The same day with fewer stops; times fit again |
| R4 | Travel somewhere with the app closed | State and reasons fit |
| | Evening without a booked stay | One question, right buttons |
| R5 | Tick, skip, move, undo | Page stays clear, right order |
| R6 | Take another road on purpose | New route within about 20 s |
| R7 | Zones around you | Each has date, paper, reason |
| R8 | What Saarthi thinks you like | Fits you; changes work |
| R9 | A one-day plan, call the number shown | It is the right business |
| R10 | Story to Instagram | Opens as a story, sharp, right size |

## Self-review

- Coverage: see the table below; every point of the request has a task.
- Names checked across tasks: `MeState`, `sectionsOf`, `near_kinds`, `flow_id`, `StatusSource`, `Look`, `Slot`.
- The five review focus rows each have a named test.
- R3 to R10 tasks are complete in decisions and tests; before a release starts, its tasks are re-read against the code as
  it is then, because earlier releases change it.

## Where each request is built

| Request | Tasks |
|---|---|
| Reminder not on its page | 1.8, 2.8 |
| Near me | 2.7 |
| Scanner | 1.1 |
| City guides empty, two different pages | 1.9, 2.11, 7.5 |
| Itinerary on the map vague, long press adds a point, Clear trip | 2.9 |
| Find breakfast only opened the chat | 2.10 |
| Tour points at the wrong things, no swipe shown | 2.12 |
| Free models of every kind, not only for deciding | 2.13, 2.14, 3.1, 3.2, 4.3, 4.5, 7.2, 8.3, 9.3, 10.5, 10.6 |
| Train and test them on large data on the laptop | 2.14 |
| Dot on Saarthi | 1.2 |
| Use GPS, two badges | 1.5, 1.6 |
| Card stays on tapping a name | 1.5, 6.3 |
| Trip icon moves | 1.3 |
| Chat gap, small buttons, sources, offline note | 1.4 |
| Better answers, right length, best models | 1.7, 2.1 to 2.5 |
| A plan from the chat goes into the trip | 3.8, 9.3, 9.5 |
| Buttons to share or add a ticket | 2.6 |
| Understanding engine, server and phone, small models | 4.1 to 4.6 |
| Questions through the day | 4.7 |
| Trains, chart, waitlist, what works now | 4.8 |
| Trip page, done, earlier, manage | 1.12, 5.1 to 5.6 |
| Two preference profiles | 8.1 to 8.5 |
| Thumbs everywhere with the whole flow | 3.1, 3.2 |
| Developer section, guides, jobs with controls | 3.3 to 3.5, 3.7, 4.6, 7.4, 9.6 |
| Right databases | 3.6, 4.1, 5.2 |
| Risk zones | 1.10, 7.1 to 7.4 |
| Map roads, tappable places, journey card, show on map | 1.5, 6.1 to 6.4 |
| Directions that follow the road taken | 6.5 |
| Best trip plans with contacts | 9.1 to 9.6 |
| Stories, posts, videos, map film, book, templates | 10.1 to 10.9, 10.12 |
| Full facts of photos kept and used (24 December) | 10.4, 10.6 |
| Small models that really look at pictures (24 December) | 10.5 |
| Fast now or best when there is time (24 December) | 10.10 |
| Which photos to take | 10.11 |
| Guide like VoiceMap | 7.6 |
| Left over from last round: Home cards that open, safety card view, remind me on a stop | 4.6, 6.2 |
