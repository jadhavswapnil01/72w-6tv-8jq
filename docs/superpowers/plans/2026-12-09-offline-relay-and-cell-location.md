# Offline relay, SOS rules, always-on notification, cell-tower location — Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Make Saarthi's offline core dependable. Bluetooth is used only when offline, with bounded SOS and chat relaying, recipient-aware stopping and fair priority. There is one always-on notification. Location comes from cell towers with GPS idle, and the safety score never vanishes.

**Architecture:**
- **Native `saarthi_core` (Kotlin, in `GuardianService`):** owns the radio, the SOS engine, the mailbox, the reach state, the notification and the cell estimator. Pure classes keep the rules unit-testable; Android adapters stay thin.
- **Dart:** owns everything that needs chat keys: sealing, signatures, have-sets, the half rule, fragments, gateway upload. It talks to native through Pigeon.
- **Server (FastAPI):** gains `/chat/relay`, cell packs and the OpenCelliD and GeoNames imports.

**Tech Stack:**
- Kotlin (Android SDK 37, minSdk 26), Pigeon 29 (Pigeon 30 from Task 6a).
- Flutter/Dart: Riverpod, sqflite, cryptography; `material_ui` and `cupertino_ui` from Task 6a.
- FastAPI + SQLAlchemy async, MySQL, Redis, running in Docker.

**Spec:** `docs/superpowers/specs/2026-12-09-offline-relay-and-cell-location-design.md` (approved 2026-12-09). Section references below (§x) point into it.

## Global Constraints

**Bluetooth gating**
- Bluetooth carries items only when `Reach = OFFLINE`.
- Exception: STOP frames for SOS sessions this phone already advertised (`wentOverBle`).

**Reach**
- ONLINE → OFFLINE immediately, on lost validation or backend down. Backend down = 2 failures within 30 s.
- OFFLINE → ONLINE after 10 s of validated network **and** one backend success.
- At start, ONLINE on the first validated network; OFFLINE if there is none within 3 s.

**Chat outbox**
- 2 send failures within 20 s → server unusable for 60 s.
- Bluetooth only when `!serverUsable`; a weak cellular signal alone is never a reason.

**SOS timings**
| Rule | Value |
|---|---|
| Own SOS | 6 h |
| Relayer holds an SOS | 2 h after last heard, ≤ 6 h from start |
| Own CANCEL on air | ≤ 10 min; stops early on CANCEL_ACK **and** an echo |
| Relayer STOP on air | ≤ 5 min, and only if it advertised that SOS |
| Zombie heal | 1 min |
| Crowd pause | 1 min, when ≥ 3 others relay the same SOS at ≤ our hop |

**Chat timings and limits**
| Rule | Value |
|---|---|
| TTL | 24 h |
| Duty | ≤ 2 h; no progress for 30 min → passive |
| Hops | 4 (voice 2) |
| Message size | ≤ 96 KiB, in fragments ≤ 8 KiB |
| Reassembly | 30 min / 16 messages / 2 MiB |
| DONE memory | 512 entries, 48 h |
| DONE spreading | 10 min |
| Courier budget | 8 (voice 4) |
| Courier caps | item 24 KiB; store 2 MiB / 100 items; 16 per session; 64 per hour |

**Scheduler**
- Base weights: own SOS 4, others' SOS 3, own chat 2, relayed chat and live location 1.
- Fresh items ×4 for 2 min.
- Slots of 3 s; starvation guard 4 slots.

**Neighbour-aware radio**
| Condition | Response |
|---|---|
| Nobody heard for 10 min | LOW_POWER, plus a 10 s BALANCED check every 2 min |
| A new phone appears | 30 s burst |
| Crowd: ≥ 20 distinct beacons a minute | Suppression applies |

**Item types**
- Live location: 15 min, 3 hops, newest wins.
- Presence: 4 B tag rotating every 15 min, hop 0.
- Connectionless items: ≤ 200 B, 10 min each.

**Notification**
- id `0x5A1`, channel `saarthi_guardian`, 9 modes (§5.7).
- The risk-alert heads-up clears itself after 60 s.
- `cancel()` is called **only** on Stop.

**Risk wording:** ≥ 85 "Low risk", 70–84 "Moderate risk", 50–69 "High risk", < 50 "Very high risk".

**Location**
- GPS is used only for: SOS, live share, Share-once (≤ 20 s), the map's my-location, and "precise once".
- Timing-advance radius: `r = clamp(TA·78.12 + 150, 300, r_cell)` metres.
- Re-score when moved more than `max(500 m, r_old + r_new)`; staleness 30 min moving / 2 h still.
- Packs: geohash-4 tiles, the current tile + 8 neighbours + itinerary cities, refreshed monthly.
- Place: locality within 3 km → district → telecom circle.

**Cell key:** `type:mcc:mnc:area:cell` with **MNC as an integer without leading zeros**. Type is one of lte, nr, wcdma, gsm. Pack key = first 8 bytes of SHA-256(key), as a big-endian u64.

**Secrets and attribution**
- The OpenCelliD token lives only in `Backend/.env.local` as `OPENCELLID_TOKEN`. Never print or commit it.
- Attribution text: "Cell locations: OpenCelliD (CC BY-SA 4.0) · Place names: GeoNames (CC BY 4.0)".

**Dependencies (user, 2026-12-09; spec §5.14)**
- Deprecated or old packages are replaced by the best, well-researched modern choice. This covers the mobile app in full (Flutter app, `saarthi_core`, Android build). The backend changes only where the current app work requires it, and the authority dashboard not at all. Offline AI stays on the current `flutter_edge_ai` packages, unchanged.
- UX bar: every user-facing change ships with Material motion (the `AppMotion` tokens, the `animations` transitions, predictive back) and immediate feedback (pressed states, haptics on key actions, progress and result messages).
- From Task 6a on, Dart imports `package:material_ui/material_ui.dart` and `package:cupertino_ui/cupertino_ui.dart`, never `package:flutter/material.dart` or `package:flutter/cupertino.dart`.
- New code uses no deprecated API. `flutter analyze` shows no `deprecated_member_use`, and compiling `app` and `saarthi_core` shows no Kotlin deprecation warnings.

**Standing rules**
- No commits unless the user asks. Each task ends with a **checkpoint** (its tests green) instead of a commit.
- Never toggle airplane mode, mobile data or Wi-Fi on the test phones (Poco `5ff04b67`, Realme `235098cf`); use **Act offline**.

**Commands**
- Native tests: `cd Frontend/tourist_safety/android && ./gradlew :saarthi_core:testDebugUnitTest --tests "<pattern>"`
- Dart tests: `cd Frontend/tourist_safety && flutter test <path>`
- Pigeon: `cd Frontend/tourist_safety/packages/saarthi_core && dart run pigeon --input pigeon/messages.dart`
- Backend tests: `docker exec -w /app dtid_backend python -m pytest test/<file> -q`
- Device: `cd Frontend/tourist_safety && flutter run -d <serial> --dart-define-from-file=secrets.json`

## Review Focus

1. **Network flapping every few seconds.** Expected: no radio thrash, and no duplicate SOS uploads or chat sends. Covered by Task 1, `flapping every 2 s never returns online`.
2. **App killed during an own SOS or its cancel window.** Expected: `wentOverBle`, the cancel window and the echo state come back after restart. Covered by Task 6, `own SOS flags survive a restart`.
3. **Fresh install offline, with no mesh identity and no chat keys.** Expected: SOS still goes to the server queue; chat shows the "no key" reason; nothing crashes. Covered by Task 8, `SOS without mesh identity still sends online`, and Task 31, `no key gives the noKey reason`.
4. **Clocks differ by up to ±10 min between phones.** Expected: presence and expiry still work. Covered by Task 29, `presence accepts the neighbouring window`, and Task 24, `index carries remaining minutes, not absolute time`.
5. **Bluetooth turned off during an SOS or chat duty.** Expected: the notification says so and offers Turn on; duty resumes afterwards. Covered by Task 9, `bluetooth off shows its line during offline SOS`.
6. **Third-party widgets that still use the SDK's Material inside the `material_ui` app.** These are country_picker, flutter_markdown_plus, mobile_scanner, google_maps_flutter, pretty_qr_code, speech_to_text and tutorial_coach_mark. Expected: they get the app's theme and localizations, with no "No MaterialLocalizations found" error. Covered by Task 6a, `legacy Material widgets see the app theme through the bridge`.
7. **An email typed with capitals or spaces, or one email in two old profiles.** Expected: one account, and the newest sign-in keeps the email. Covered by Task 6e, `email is matched however it is typed` and `backfill keeps the newest login`.
8. **The mail server is down or slow.** Expected: the code request fails within about 15 s with a clear sentence, nothing half-stored blocks an immediate retry, and no code is ever skipped. Covered by Task 6e, `a failed send can be retried at once` and `empty code never signs in`.
9. **A destination with past dates edited later.** Expected: the picker opens on those dates, and the list stays in date order. Covered by Task 6g, `past dates stay editable` and `undated stops sort last, in the order added`.

---

## File Structure

**Native: `packages/saarthi_core/android/src/main/kotlin/com/example/saarthi_core/`**
| Area | File | Responsibility |
|---|---|---|
| `net/` | `ReachMachine.kt` (pure) | Reach state machine |
| | `NetWatch.kt` | NetworkCallback adapter and backend reports |
| `mesh/` | `MeshEngine.kt` (modify) | SOS rules: gating, windows, zombie, crowd |
| | `AirtimeScheduler.kt` (pure) | Weights, boost, guard |
| | `NeighbourWatch.kt` (pure) | Idle, burst, crowd |
| | `MeshRuntime.kt`, `AdPlanner.kt`, `MeshScanner.kt` (modify) | Wiring |
| `chat/` | `ChatMailbox.kt`, `ChatGatt.kt` (modify) | v3 items, DONE, duty bounds |
| | `Carousel.kt` (pure) | Connectionless items |
| | `Courier.kt` (pure) | Budgets and caps |
| `guardian/` | `NotificationModel.kt` (pure) | 9 modes, risk wording |
| | `GuardianNotification.kt` (modify) | Rendering |
| | `GuardianService.kt` (modify) | Re-post, model input, share mode |
| | `LiveShareRunner.kt` | GPS stream and upload for live share |
| | `LocationOnActivity.kt` | In-app location dialog trampoline |
| `guardian/cells/` | `Geohash.kt`, `CellPack.kt`, `CellEstimator.kt`, `EstimateSmoother.kt`, `PlaceNamer.kt`, `TelecomCircles.kt`, `RouteSnapper.kt` (all pure) | Cell location rules |
| | `CellPackStore.kt` (SQLite), `PackSync.kt` (downloads) | Storage and sync |
| `res/layout/` | `saarthi_noti_collapsed.xml`, `saarthi_noti_expanded.xml` | Notification layouts |

**Dart: `Frontend/tourist_safety/lib/`**
- `features/dev/`: `dev_flags.dart`, `developer_page.dart`.
- `core/net/`:
  - `connectivity_service.dart` (modify: forced offline)
  - `outbox_net_guard.dart` (pure)
- `features/chat/relay/`:
  - `relay_duty.dart` (pure): HaveSet and the half rule
  - `relay_tracker.dart`: persistence, duties, DONE
  - `presence.dart` (pure): tags
  - `live_location_items.dart`
- `features/chat/transport/`:
  - `fragments.dart` (pure)
  - `mesh_transport.dart`, `chat_transport_selector.dart`, `routing_sender.dart` (modify)
- `features/chat/crypto/`: `chat_identity.dart`, `chat_crypto.dart` (modify: Ed25519).
- `features/location/`:
  - `location_switch.dart`: watch and turn on
  - `share_location.dart`
  - `approx_location_sheet.dart`
- `features/guardian/risk_label.dart` (pure).
- Modify: `features/sos/sos_controller.dart`, `features/tracking/live_share_controller.dart`, `features/home/safety_card.dart`, `features/groups/proximity_monitor.dart`, `features/settings/settings_page.dart`, `screens/main_page_screens/home_screen.dart`.

**Server: `Backend/`**
- `scripts/import_opencellid.py`, `scripts/import_geonames.py`.
- `server/cells/packs.py`.
- Modify: `server/routers/cells.py` (packs), `server/routers/chat.py` (`/chat/relay`), `server/routers/mesh.py` (`ed25519_pub`), `server/db.py` (columns and tables).
- Tests: `test/test_cells_import.py`, `test/test_cell_packs.py`, `test/test_chat_relay.py`.
- Added 2026-12-09:
  - `server/email_codes.py` and `test/test_email_codes.py`.
  - Modify: `server/routers/auth.py`, `server/notifications.py` (FID sends), `server/schema_upgrade.py` and `requirements.txt` (`firebase-admin==7.8.0`).

**Dart additions (2026-12-09):** `lib/app/screen_tour.dart`, `lib/widgets/app_qr_code.dart`, `lib/widgets/two_column_grid.dart` (6a); `lib/core/push/push_address.dart` (6a, reworked in 6d); `lib/widgets/trip_dates_sheet.dart` (6g); `lib/widgets/code_input.dart` (6h).

---

## Phase 0 — Baseline

### Task 0: Radio facts on both phones

**Files:** none in the repo. Record results in `C:\Users\swapn\AppData\Local\Temp\claude\s\271071409637\scratchpad\baseline.md`.

- [ ] **Step 1:** Build and install the current app on both phones.
  - Run: `flutter build apk --debug --dart-define-from-file=secrets.json`, then `adb -s <serial> install -r build/app/outputs/flutter-apk/app-debug.apk`.
  - Expected: `Success` on both.
- [ ] **Step 2:** With protection on, run `adb -s <serial> shell dumpsys bluetooth_manager` on each phone.
  - Record: are a scanner **and** an advertiser both active for `com.example.untitled4`? Is LE extended advertising supported? Which PHYs?
  - Expected: both active on both phones, which confirms scanning and advertising run together.
- [ ] **Step 3:** Confirm the native test runner works.
  - Run: `./gradlew :saarthi_core:testDebugUnitTest --tests "*MeshEngineTest*"`.
  - Expected: BUILD SUCCESSFUL.

---

## Phase 1 — Reach, Act offline, developer page

### Task 1: `ReachMachine` (pure)

**Files:**
- Create: `net/ReachMachine.kt`
- Test: `android/src/test/kotlin/com/example/saarthi_core/net/ReachMachineTest.kt`

**Interfaces:**
- Produces:

```kotlin
enum class Reach { ONLINE, OFFLINE }

class ReachMachine(private val now: () -> Long) {
  val reach: Reach                  // UNKNOWN maps to ONLINE (no Bluetooth work until we know)
  fun onNetwork(validated: Boolean, captive: Boolean)
  fun onBackendResult(ok: Boolean)
  fun setForcedOffline(on: Boolean)
  fun tick()                        // promotes OFFLINE→ONLINE when the 10 s window is met; UNKNOWN→OFFLINE after 3 s with no network
  companion object { const val PROMOTE_MS = 10_000L; const val FAIL_WINDOW_MS = 30_000L; const val START_GRACE_MS = 3_000L }
}
```

- [ ] **Step 1: Write the failing tests.**

```kotlin
@Test fun `first validated network is online at once`() { m.onNetwork(true, false); assertEquals(Reach.ONLINE, m.reach) }
@Test fun `no network for 3 s at start is offline`() { clock += 3_001; m.tick(); assertEquals(Reach.OFFLINE, m.reach) }
@Test fun `losing validation goes offline at once`() { online(); m.onNetwork(false, false); assertEquals(Reach.OFFLINE, m.reach) }
@Test fun `captive portal is offline`() { m.onNetwork(true, true); assertEquals(Reach.OFFLINE, m.reach) }
@Test fun `two backend failures within 30 s go offline`() { online(); m.onBackendResult(false); clock += 29_000; m.onBackendResult(false); assertEquals(Reach.OFFLINE, m.reach) }
@Test fun `failures 31 s apart do not`() { online(); m.onBackendResult(false); clock += 31_000; m.onBackendResult(false); assertEquals(Reach.ONLINE, m.reach) }
@Test fun `back online needs 10 s validated and a backend success`() {
  offline(); m.onNetwork(true, false); clock += 9_999; m.onBackendResult(true); m.tick(); assertEquals(Reach.OFFLINE, m.reach)
  clock += 2; m.tick(); assertEquals(Reach.ONLINE, m.reach) }
@Test fun `flapping every 2 s never returns online`() { offline(); repeat(20) { m.onNetwork(true, false); m.onBackendResult(true); clock += 2_000; m.tick(); m.onNetwork(false, false); clock += 100 }; assertEquals(Reach.OFFLINE, m.reach) }
@Test fun `forced offline overrides everything`() { online(); m.setForcedOffline(true); assertEquals(Reach.OFFLINE, m.reach); m.setForcedOffline(false); assertEquals(Reach.ONLINE, m.reach) }
```

- [ ] **Step 2:** Run `--tests "*ReachMachineTest*"`. Expected: FAIL (unresolved `ReachMachine`).
- [ ] **Step 3:** Implement `ReachMachine`.
  - Keep `validatedSinceMs`, `lastBackendOkMs`, `failures: ArrayDeque<Long>`, and a forced flag.
  - Promotion needs `validatedSinceMs` ≥ 10 s ago **and** `lastBackendOkMs > validatedSinceMs`.
- [ ] **Step 4:** Run the tests. Expected: PASS. **Checkpoint.**

### Task 2: `NetWatch`, Reach and DevFlags over Pigeon

**Files:**
- Create: `net/NetWatch.kt`
- Modify:
  - `pigeon/messages.dart` (then regenerate)
  - `CoreStore.kt`, `CoreJson.kt`, `CoreEvents.kt`, `SaarthiCorePlugin.kt`
  - `guardian/ScoreClient.kt`, `guardian/ServerSync.kt`, `mesh/RelayUploader.kt` (report backend results)
- Test: `CoreJsonTest.kt`

**Interfaces:**
- Consumes: `ReachMachine` (Task 1).
- Produces, in Pigeon:
  - `enum ReachState { online, offline }`
  - `class DevFlags { bool actOffline; bool courierMode; bool connectionlessOnly; bool radioOverlay; }`
  - HostApi: `void setDevFlags(DevFlags flags); DevFlags getDevFlags(); ReachState getReach();`
  - `CoreEventType.reach` and `CoreEvent.reach: ReachState?`
- Produces, in Kotlin:
  - `object NetWatch { fun start(ctx: Context); val reach: Reach; fun backendResult(ok: Boolean); fun listen(l: (Reach) -> Unit) }`
  - `CoreStore.devFlags: DevFlags`
  - `CoreJson.devFlagsToJson/devFlagsFromJson`

- [ ] **Step 1:** Write the failing test `dev flags survive JSON round trip`, with all four flags true, then all false. Run it. Expected: FAIL.
- [ ] **Step 2:** Add the Pigeon types and methods. Regenerate. Implement the JSON helpers and the CoreStore property.
- [ ] **Step 3:** Implement `NetWatch`:
  - Use `registerDefaultNetworkCallback`, reading `NET_CAPABILITY_VALIDATED` and `NET_CAPABILITY_CAPTIVE_PORTAL`.
  - Run a 1 s `tick` handler only while the state is UNKNOWN or promoting.
  - Emit `CoreEvents.reach(...)` on change.
  - `setForcedOffline(store.devFlags.actOffline)` at start and in `setDevFlags`.
- [ ] **Step 4:** Make each native HTTP call site report `NetWatch.backendResult(ok)`, where `ok` means a response with status < 500. Do this in ScoreClient, ServerSync and RelayUploader.
- [ ] **Step 5:** Run `--tests "*CoreJsonTest*"` and `flutter analyze packages/saarthi_core`. Expected: PASS, no analyzer errors. **Checkpoint.**

### Task 3: Dart Act offline, serverUsable and the transport rule

**Files:**
- Create: `lib/features/dev/dev_flags.dart`, `lib/core/net/outbox_net_guard.dart`
- Modify:
  - `lib/core/net/connectivity_service.dart`
  - `lib/features/chat/transport/chat_transport_selector.dart`
  - `lib/features/chat/transport/routing_sender.dart`
  - the app's HTTP wrapper (`SaarthiHttpClient`, find with `grep -rn "class SaarthiHttpClient" lib`)
- Test: `test/core/net/connectivity_service_test.dart`, `test/chat/transport_selector_test.dart`, `test/core/net/outbox_net_guard_test.dart`

**Interfaces:**
- Consumes: Pigeon `DevFlags` and `setDevFlags` (Task 2).
- Produces:
  - `class DevFlagsService { static final instance; ValueListenable<DevFlags> flags; Future<void> load(); Future<void> set(DevFlags f); }`. It persists in SharedPreferences under key `dev_flags_v1` and mirrors to `SaarthiCore.setDevFlags`.
  - `ConnectivityService.instance.forcedOffline` (bool setter). When true, `current.serverUsable == false` and `current.offline == true`.
  - `class OutboxNetGuard { OutboxNetGuard({DateTime Function()? now}); void failed(); void succeeded(); bool get blocked; }`: 2 failures within 20 s → blocked for 60 s.
  - `ChatTransportSelector.select(NetState, {bool guardBlocked = false}) → ChatRoute`.

- [ ] **Step 1: Write the failing tests.**

```dart
test('weak cellular but server usable goes over the internet', () {
  expect(ChatTransportSelector.select(netState(serverUsable: true, cellularLevel: 0, rttMs: 4000)), ChatRoute.internet);
});
test('server unusable goes nearby', () => expect(ChatTransportSelector.select(netState(serverUsable: false)), ChatRoute.mesh));
test('guard blocked goes nearby', () => expect(ChatTransportSelector.select(netState(serverUsable: true), guardBlocked: true), ChatRoute.mesh));
test('two failures within 20 s block for 60 s', () { g.failed(); t += 19.s; g.failed(); expect(g.blocked, isTrue); t += 61.s; expect(g.blocked, isFalse); });
test('failures 21 s apart do not block', () { g.failed(); t += 21.s; g.failed(); expect(g.blocked, isFalse); });
test('forced offline makes the server unusable', () { svc.forcedOffline = true; expect(svc.current.serverUsable, isFalse); });
```

- [ ] **Step 2:** Run the three files. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - Remove the cellular-level and RTT branches from `select`.
  - `RoutingSender` reports online send results to `OutboxNetGuard` and passes `guardBlocked`.
  - The HTTP wrapper throws `SocketException('Act offline')` for backend URLs while forced offline.
  - `DevFlagsService.load()` is called in bootstrap before `ChatService.start`.
- [ ] **Step 4:** Run the tests. Expected: PASS. **Checkpoint.**

### Task 4: Developer page

**Files:**
- Create: `lib/features/dev/developer_page.dart`
- Modify: `lib/features/settings/settings_page.dart` (version tile: 7 taps unlock, stored in prefs as `dev_unlocked`; always shown in debug builds), and the app router (`/settings/developer`)
- Test: `test/features/dev/developer_page_test.dart`

**Interfaces:**
- Consumes: `DevFlagsService` (Task 3).

**Page contents:** switches for Act offline, Courier mode, Connectionless only and Radio overlay, plus a "Cell estimate" read-out from `SaarthiCore.getLastEstimate()`.

- [ ] **Step 1:** Write the failing widget tests:
  - `seven taps on the version reveal Developer`
  - `toggling Act offline calls set with actOffline true`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Copy: title "Developer"; subtitles from §5.10.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 5: Reproduce today's Bluetooth chat failure (device)

**Files:** results go to `C:\Users\swapn\AppData\Local\Temp\claude\s\271071409637\scratchpad\baseline.md`.

- [ ] **Step 1:** Install the Tasks 1–4 build on both phones and sign in on both (dev OTP bypass). Make sure the two accounts share a group and a direct chat.
- [ ] **Step 2:** Turn on Act offline on both. Send a direct message A→B and B→A, then a group message. Capture the logs:
  - `adb -s <serial> logcat -v time | grep -E "\[chat\]|SaarthiMesh|ChatGatt|ChatMailbox"`
- [ ] **Step 3:** Classify each failure against the F7 causes: no key, voice file missing, too big, service refused. Note anything new.
  - **Expected:** a written list of causes. Any new cause becomes a step added to Task 31, or is fixed here if it's a one-line fix.

---

## Phase 2 — SOS rules and the always-on notification

### Task 6: `MeshEngine` SOS rules

**Files:**
- Modify: `mesh/MeshEngine.kt`, `mesh/MeshStateJson.kt`
- Test: `mesh/MeshEngineTest.kt`

**Interfaces:**
- Produces:
  - `SosSession` gains `var wentOverBle = false`, `var echoHeard = false`, `var pausedUntilMs = 0L`.
  - `fun advertised(includeOthers: Boolean = true, offline: Boolean): List<AdRecord>`. It sets `wentOverBle = true` on every session whose SOS frame it returns.
  - `fun onPayload(payload: ByteArray, rssi: Int?, sender: String? = null)`.
  - Companion constants: `OWN_CANCEL_AIR_MS = 600_000`, `RELAY_STOP_AIR_MS = 300_000`, `RELAY_STALE_MS = 7_200_000`, `ZOMBIE_HEAL_MS = 60_000`, `CROWD_RELAYERS = 3`, `SUPPRESS_MS = 60_000`, `FINISHED_CAP = 256`, `FINISHED_TTL_MS = 21_600_000`.
  - Finished SOS memory: sid → stop frame. An SOS heard for a finished sid is ignored, and its stop is put back on air for `ZOMBIE_HEAL_MS`.

- [ ] **Step 1: Write the failing tests.**

```kotlin
@Test fun `own SOS is silent while online`() { e.triggerSos(0, 1.0, 1.0, 80); assertTrue(e.advertised(offline = false).isEmpty()); assertFalse(e.sessions()[0].wentOverBle) }
@Test fun `own SOS goes on air offline and marks wentOverBle`() { e.triggerSos(0, 1.0, 1.0, 80); val r = e.advertised(offline = true); assertEquals(RadioMode.LOW_LATENCY, r.single().mode); assertTrue(e.sessions()[0].wentOverBle) }
@Test fun `cancel of an SOS that never went over Bluetooth is never on air`() { e.triggerSos(0,1.0,1.0,80); e.cancelSos(); assertTrue(e.advertised(offline = true).isEmpty()) }
@Test fun `cancel after Bluetooth is on air for at most 10 min`() { offlineSos(); e.cancelSos(); clock += 599_000; assertEquals(1, e.advertised(offline = false).size); clock += 2_000; assertTrue(e.advertised(offline = false).isEmpty()) }
@Test fun `own cancel stops early after cancel-ack and an echo`() { offlineSos(); e.cancelSos(); hearOwnCancelEcho(hop = 1); serverCancelAck(); assertTrue(e.advertised(offline = true).isEmpty()) }
@Test fun `relayer puts STOP on air for at most 5 min and only if it relayed`() { /* heard SOS offline → advertised → CANCEL heard → on air at +299 s, gone at +301 s; a phone that never advertised it: never */ }
@Test fun `relayer drops others' SOS 2 h after last heard`() { hearSos(); clock += 7_200_001; e.tick(); assertTrue(e.sessions().isEmpty()) }
@Test fun `nothing of others is on air while online`() { hearSos(); assertTrue(e.advertised(offline = false).isEmpty()) }
@Test fun `finished SOS is not re-accepted and a zombie gets its STOP for 1 min`() { /* cancel → finish → hear old SOS frame → no session; advertised contains the stop; gone after 60 s */ }
@Test fun `relayer pauses 1 min when 3 others relay the same SOS at equal or lower hop`() { /* three distinct senders, hop ≤ ours, within 60 s → advertised excludes it; back after 60 s */ }
@Test fun `own SOS flags survive a restart`() { offlineSos(); e.cancelSos(); val e2 = MeshEngine({ clock }, MeshStateJson.decode(MeshStateJson.encode(e.snapshot()))); assertTrue(e2.sessions()[0].wentOverBle); clock += 601_000; assertTrue(e2.advertised(offline = true).isEmpty()) }
```

- [ ] **Step 2:** Run `--tests "*MeshEngineTest*"`. Expected: the new tests FAIL; the existing ones still PASS.
- [ ] **Step 3:** Implement:
  - **Gating in `advertised`:**
    - Online: only STOP frames of `wentOverBle` sessions, inside their windows.
    - Offline: today's modes, plus the windows and the crowd pause.
  - **Echo:** hearing our own CANCEL stop at hop ≥ 1 sets `echoHeard`.
  - **Expiry:** stale-relayer and finished-memory expiry in `tick`.
  - **Persistence:** extend `MeshStateJson` with the 3 fields and the finished map.
  - **Plumbing:** pass `sender` through from `onPayload`.
- [ ] **Step 4:** Run. Expected: all PASS. **Checkpoint.**

### Task 6a: Flutter app and `saarthi_core` on modern packages

*Done 2026-12-09, with rulings in the ledger. showcaseview went to tutorial_coach_mark at the user's request, behind `lib/app/screen_tour.dart`. The firebase_messaging registration move became Task 6d.*

*Added 2026-12-09 at the user's request: "deprecated or old packages must be replaced by new modern ones" (spec §5.14). Tasks 6a–6c run here, after Task 6 and before Task 7, so every later task builds on the modern stack.*

**Files:**
- Modify: `Frontend/tourist_safety/pubspec.yaml`, `packages/saarthi_core/pubspec.yaml`.
- Modify: every `lib/` and `test/` file importing `package:flutter/material.dart` (156) or `package:flutter/cupertino.dart` (`lib/app/theme/app_theme.dart`).
- Modify: `lib/app/app.dart` (extract `saarthiMaterialApp`; bridge in `appChrome`), plus the call sites in Step 4.
- Modify: the 5 `qr_flutter` users (`lib/features/medical/share_medical_records_sheet.dart`, `share_records_sheet.dart`, `lib/screens/groups/group_detail_screen.dart`, `lib/screens/main_page_screens/groups_screen.dart` and one more found by grep) and `lib/emergency.dart` (masonry grid).
- Regenerate: `packages/saarthi_core/lib/src/messages.g.dart` and `Messages.g.kt`.
- Test: `test/app/material_bridge_test.dart` (create).

**Interfaces:**
- Produces:
  - Dart code imports `package:material_ui/material_ui.dart` and `package:cupertino_ui/cupertino_ui.dart`, never the SDK's `material.dart` or `cupertino.dart`.
  - `Widget saarthiMaterialApp({required RouterConfig<Object> routerConfig, required ThemeMode themeMode})` in `lib/app/app.dart` builds the app's `MaterialApp.router`; the app's `build` calls it.
  - `appChrome` keeps its signature and wraps what it returns in `MaterialUiCompatibilityBridge`.
  - Pigeon 30 keeps every generated name.

- [ ] **Step 1:** `flutter pub add material_ui cupertino_ui` in the app. Expected: it resolves (material_ui 1.13.0, cupertino_ui 1.1.8).
- [ ] **Step 2: Write the failing tests** in `test/app/material_bridge_test.dart`. Only this file may import the SDK's Material, as `import 'package:flutter/material.dart' as legacy; // ignore: deprecated_member_use`.
  - `legacy Material widgets see the app theme through the bridge`:
    - Pump `MaterialApp(theme: buildTheme(Brightness.dark), themeMode: ThemeMode.dark, builder: appChrome, home: probe)`, where the probe reads `legacy.Theme.of(context).colorScheme.primary` and `legacy.MaterialLocalizations.of(context)`.
    - Expect the primary to equal `buildTheme(Brightness.dark).colorScheme.primary`, with no exception.
  - `routes without a pageBuilder get Material transitions`:
    - Pump `saarthiMaterialApp(routerConfig: GoRouter(routes: [GoRoute(path: '/', builder: (_, _) => probe)]), themeMode: ThemeMode.dark)`.
    - Expect `ModalRoute.of(probeContext)` `isA<MaterialRouteTransitionMixin<dynamic>>()`.
    - Why it fails today: go_router 18.2 is built on `material_ui` and does not recognise the SDK's `MaterialApp`. It logs "Using WidgetsApp configuration" and gives the 15 `builder:` routes a `NoTransitionPage`.
- [ ] **Step 3:** Run `flutter test test/app/material_bridge_test.dart`. Expected: FAIL. The theme is the SDK fallback, MaterialLocalizations is missing, and `saarthiMaterialApp` does not exist.
- [ ] **Step 4: Migrate.**
  - Run `dart fix --apply --code=migrate_design_widgets` in the app and in `packages/saarthi_core`; it rewrites the imports in `lib/` and `test/`. No `localizationsDelegates` are in use today, so no localizations need moving.
  - In `lib/app/app.dart`, extract `saarthiMaterialApp`, and make `appChrome` wrap its result in `MaterialUiCompatibilityBridge`. The bridge covers the direct dependencies still on the SDK's Material: cached_network_image, country_picker, flutter_markdown_plus, flutter_staggered_grid_view, google_maps_flutter, mobile_scanner, qr_flutter, showcaseview and speech_to_text.
  - Replace every other deprecated call. Positions come from `flutter analyze`:

| Deprecated | Replacement | Where |
|---|---|---|
| `ShowCaseWidget(builder:)`, `ShowCaseWidget.of(c).startShowCase(keys)` | showcaseview 5: `ShowcaseView.register()` in `initState`, `ShowcaseView.get().startShowCase(keys)`, `ShowcaseView.get().unregister()` in `dispose` | `lib/itenarary.dart:207,455`; `lib/screens/main_page_screens/home_screen.dart:290,299`, `groups_screen.dart:131,324`, `enhanced_map_view_screen.dart:227,1152` |
| `Switch(activeColor:)` | `activeThumbColor:` | `lib/features/privacy/consent_switches.dart:67`; `lib/itenarary.dart:1200`; `lib/screens/groups/create_group_screen.dart:289,300` |
| `Radio(groupValue:, onChanged:)` | a `RadioGroup<T>(groupValue:, onChanged:)` around the radios | `create_group_screen.dart:254-264` |
| `controller.setMapStyle(json)` | `GoogleMap(style: json)` | `lib/itenarary.dart:153`; `enhanced_map_view_screen.dart:248,1172` |
| `getToken()`, `onTokenRefresh`, `deleteToken()` | firebase_messaging 17: `register()` + `onRegistered`, `unregister()` + `onUnregistered`. Read their dartdoc in the pub cache first, and keep `FcmTokenSync`'s `getToken` closure contract | `lib/services/firebase_service.dart:34,44,62,63,74`; `lib/core/session/session_cleanup.dart:46` |
| `listen(localeId:, listenFor:, pauseFor:)` | `listenOptions: SpeechListenOptions(localeId:, listenFor:, pauseFor:)` | `lib/features/ai/assistant/voice_io.dart:65-67` |
| `SizeTransition(axisAlignment:)` | `alignment:` | `lib/itenarary.dart:590` |
| `formatNsn()` | `format` with `PhoneNumberFormat.national` | `lib/utils/phone_utils.dart:42` |
| `containsSemantics` | `isSemantics` | `test/features/chat/ui/chat_tab_test.dart:70` |

  - Upgrade `cached_network_image` to ^4.1.1, `connectivity_plus` to ^7.3.2, `file_picker` to ^13.6.0 and `geocoding` to ^5.1.0. In `saarthi_core`, upgrade dev `pigeon` to ^30.0.4, then regenerate (see Commands). Apply the migration notes in the 4.0 and 30.0 changelogs.
  - Replace old packages (pub.dev audit, 2026-12-09):
    - `qr_flutter` (last release 2023-05) becomes `pretty_qr_code` ^3.6.0 in its 5 files, with square modules so the codes look the same.
    - `flutter_staggered_grid_view` (last release 2023-07) has one use, `MasonryGridView.count` at `lib/emergency.dart:329`. It becomes a two-column layout in our own code, and the dependency goes.
  - Keep, by decision:
    - `iconsax` 0.0.8: a static icon font. The maintained `iconsax_flutter` uses its plain names for filled glyphs and `_copy` for outlines (the reverse) and redraws some icons, so switching would restyle all 345 uses. An icon-family change is the user's call (D6).
    - `audioplayers` (maintained, fits voice notes), `http`, and the legacy `SharedPreferences` API (not deprecated).
    - Every `flutter_edge_ai*` package, exactly as it is.
- [ ] **Step 5: Verify.** Expected:
  - The bridge tests PASS.
  - `flutter analyze` in the app and in `saarthi_core` shows no `deprecated_member_use` and no `deprecated_member_use_from_same_package`.
  - `flutter pub outdated` in both shows every direct and dev dependency at its latest version, and none discontinued. Anything held back gets a ledger note naming the blocker.
  - `flutter test` failures are a subset of `baseline-flutter-failures.txt`.
  - `flutter pub deps` no longer lists `qr_flutter` or `flutter_staggered_grid_view`.
  - The native tests are green after the Pigeon regeneration.
  - `flutter build apk --debug` succeeds. **Checkpoint.**

### Task 6b: Android build on AGP 9 built-in Kotlin and the current toolchain

**Files:**
- Modify: `Frontend/tourist_safety/android/gradle.properties`, `android/settings.gradle.kts`, `android/app/build.gradle.kts`, `android/gradle/wrapper/gradle-wrapper.properties`, `packages/saarthi_core/android/build.gradle.kts`.
- Modify: every Kotlin source in `app` or `saarthi_core` that the compiler flags as deprecated.

**Interfaces:**
- Produces: AGP 9.5.3, Kotlin 2.5.0, Gradle 9.9.3 and Firebase BOM 35.2.0, with `saarthi_core` on `compileSdk = 37` and built-in Kotlin. No API change.

- [ ] **Step 1: Capture what has to go.** This list is the task's failing check. Run `cd Frontend/tourist_safety/android && ./gradlew :app:assembleDebug --warning-mode all > gradle-before.txt 2>&1`, keeping the file in the plan workspace (`.superpowers/sdd/2026-12-09-offline-relay-and-cell-location/`). Expected contents:
  - Flutter's "applies the Kotlin Gradle Plugin" warning, for the app and for 12 plugins.
  - Any Gradle, AGP or Kotlin `w:` deprecation lines from our scripts and sources.
- [ ] **Step 2: Toolchain.**
  - Set AGP `9.5.3` and Kotlin `2.5.0` in `settings.gradle.kts`.
  - Run `./gradlew wrapper --gradle-version 9.9.3`.
  - Set `firebase-bom:35.2.0`, after reading its release notes for removed artifacts.
  - Coroutines 1.11.0, play-services-location 21.4.0 and work 2.12.0 are already the latest.
- [ ] **Step 3: Built-in Kotlin and the new DSL.** Follow developer.android.com/build/migrate-to-built-in-kotlin.
  - Delete `android.builtInKotlin=false` and `android.newDsl=false`.
  - App: drop `id("kotlin-android")`.
  - `saarthi_core`: replace the `buildscript { … kotlin-gradle-plugin … }` block and the Kotlin plugin with `plugins { id("com.android.library") }` on built-in Kotlin. Set `compileSdk = 37`.
  - Jetifier: run `./gradlew -Pandroid.enableJetifier=true checkJetifier`. If it names no library, delete `android.enableJetifier=true`.
  - Build. Twelve third-party plugins still apply KGP themselves: android_file_picker, battery_plus, cryptography_flutter, firebase_core, flutter_edge_ai, flutter_edge_ai_mediapipe, flutter_local_ai, flutter_tts, large_file_handler, mobile_scanner, package_info_plus and share_plus. If one breaks the build under built-in Kotlin, restore only the flags it needs. Add a comment naming the plugin and its version, and ledger a ruling.
  - Our own modules stay off KGP either way. With built-in Kotlin off, Flutter's Gradle plugin applies KGP where it is needed.
- [ ] **Step 4:** Fix each Kotlin deprecation warning from Step 1 in `app` and `saarthi_core`, using the replacement its message names.
- [ ] **Step 5: Verify.** Expected:
  - `./gradlew :app:assembleDebug --warning-mode all > gradle-after.txt 2>&1` (in the plan workspace) builds, and none of its warnings come from our scripts or sources. Third-party warnings are listed in the ledger.
  - `./gradlew :saarthi_core:testDebugUnitTest` is green.
  - The debug APK installs on both phones and starts, and logcat shows the `SaarthiNet` reach line. **Checkpoint.**

### Task 6c: Backend off its deprecated libraries — dropped

*Dropped 2026-12-09 by the user: no backend upgrade now, only the backend changes this plan's app work requires. The medical analyzer still calls the deprecated `google-generativeai` SDK with the retired `gemini-2.0-flash-exp` model; that is noted for a later backend pass.*

### Task 6d: Push to installation IDs (spec §5.15)

*Added 2026-12-09. Task 6a left the three deprecated token calls in `lib/core/push/push_address.dart` (ledger ruling); this task retires them.*

**Files:**
- Modify: `lib/core/push/push_address.dart`, `lib/services/firebase_service.dart`, `lib/core/session/session_cleanup.dart`.
- Modify: `Backend/requirements.txt` (`firebase-admin==7.8.0`) and `Backend/server/notifications.py`.
- Test: `test/core/push/push_address_test.dart` (create) and `Backend/test/test_notifications.py`.

**Interfaces:**
- Consumes: `FcmTokenSync({getToken, tokenRefresh, upload, store})` and `StringStore`, both unchanged.
- Produces:
  - `PushAddress(PushPort port, StringStore store)` with `Future<String?> current()`, `Stream<String> get changes` and `Future<void> revoke()`. `PushAddress.instance` is wired to `FirebaseMessaging.instance` and `PrefsStringStore`.
  - `abstract interface class PushPort { Future<void> register(); Future<void> unregister(); Stream<String> get onRegistered; }`
  - Python: `is_fid(address: str) -> bool` and `build_message(address, …)`, which sets `fid=` or `token=`.

- [ ] **Step 1: Failing backend tests** in `test_notifications.py`:
  - `test_is_fid`: `'cXv7-AbCdEfGhIjKlMnOpQ'` (22 characters) is True. `'dGVzdA:APA91bH…'` and `'short'` are False.
  - `test_build_message_targets_fid`: a 22-character FID gives `message.fid == fid` and `message.token is None`.
  - `test_build_message_keeps_legacy_tokens`: a `:` token gives `message.token == token`.
- [ ] **Step 2:** Run `docker exec -w /app dtid_backend python -m pytest test/test_notifications.py -q`. Expected: FAIL, because `is_fid` does not exist.
- [ ] **Step 3: Implement the backend side.**
  - Read the firebase-admin 7.2–7.8 release notes and ledger anything that breaks.
  - Pin `firebase-admin==7.8.0`, rebuild the backend image and implement.
  - Cleanup on `UNREGISTERED` or `INVALID_ARGUMENT` keeps working for both address kinds.
- [ ] **Step 4:** Run the same command, then the whole backend suite. Expected: PASS, and at least the 79 baseline tests pass.
- [ ] **Step 5: Failing app tests** in `push_address_test.dart`, with a fake `PushPort` and a map `StringStore`:
  - `current registers and returns the stored address`: with `'fidA'` stored, `current()` returns `'fidA'` and the port saw `register()`.
  - `each new address is stored`: `onRegistered` emits `'fidB'`; `changes` yields it, and the store now holds `'fidB'`.
  - `revoke unregisters and forgets`: `revoke()` calls `unregister()`, and `current()` then returns null.
- [ ] **Step 6:** Run `flutter test test/core/push/push_address_test.dart`. Expected: FAIL to compile, because `PushPort` does not exist.
- [ ] **Step 7: Implement.**
  - The callers (`firebase_service.dart` and `session_cleanup.dart`) use `PushAddress.instance`.
  - The three `// ignore: deprecated_member_use` lines go.
- [ ] **Step 8: Verify.** Expected:
  - The new tests and `test/core/push_test.dart` PASS.
  - `flutter analyze` shows no `deprecated_member_use` and no ignore for it outside `app_chrome.dart`.
- [ ] **Step 9 (device, waits for the phones):** On both phones: sign in, kill and restart, then sign out and sign in again. Trigger a test alert after each step. Expected: the push arrives every time, and `tourists.fcm_token` holds an FID. **Checkpoint.**

### Task 6e: Sign-in by email code (spec §5.16)

*Added 2026-12-09 at the user's request: "otp from registerd email address must be enough and only that must be asked"; sign-in choice "Email, code to it".*

**Files:**
- Create: `Backend/server/email_codes.py` (codes, normalization, sending) and `Backend/test/test_email_codes.py`.
- Modify: `Backend/server/db.py` (`EmailCode` model, `Tourist.email_hash`), `Backend/server/schema_upgrade.py`, `Backend/server/main.py` (table list, startup backfill) and `Backend/server/routers/auth.py`.
- Modify: `lib/services/api_service.dart`, `lib/screens/auth/login_screen.dart`, `lib/features/auth/screens/registration_step1_screen.dart`, `lib/screens/auth/registration_final_screen.dart`, `lib/screens/auth/welcome_screen.dart` (banner), `lib/core/config/app_config.dart` (drop `otpBypass`).
- Test: `test/services/auth_api_test.dart` (create, using a `MockClient`).

**Interfaces:**
- Produces, in Python:
  - `normalize_email(raw: str) -> str` (trimmed, lower-case).
  - `email_hash(email: str) -> str` (peppered SHA-256, like `get_mobile_hash`).
  - `async issue_code(db, email, purpose) -> str`.
  - `async check_code(db, email, purpose, code) -> None`, which raises `HTTPException` 400 or 429.
  - `send_code_mail(to: str, code: str) -> None`, which raises `EmailNotConfigured` or `EmailSendFailed`.
  - `async backfill_email_hashes(db) -> int`.
- Produces, in Dart:
  - `ApiService.checkAvailable({required String email, required String mobileNumber}) -> Future<({bool emailTaken, bool phoneTaken})>`.
  - `sendOTP({required String email, required String purpose})`.
  - `login({required String email, required String otp, String? fcmToken})`.
  - `register({required String email, required String otp, required String mobileNumber, …})`. The rest of its parameters are unchanged.
- HTTP: as in spec §5.16.

- [ ] **Step 1: Failing backend tests** in `test_email_codes.py`, against the test database the other router tests use:
  - `email is matched however it is typed`: `' Asha@Example.COM '` and `'asha@example.com'` give the same `email_hash`.
  - `a code works once`: `check_code` with the right code passes once; the second time it is 400.
  - `five wrong tries end the code`: after five wrong codes, the right one is 429.
  - `a code expires after ten minutes`, using a frozen clock.
  - `a second code within 60 s is refused`: 429, and the detail names the seconds left.
  - `empty code never signs in`: `/auth/login` with `otp: ""` is 422 or 400, never 200.
  - `login for an unknown email says so`: 400 with "No account uses this email yet. Create one first."
  - `registration for a taken email says so`: 409.
  - `dev without SMTP logs the code`: with `SMTP_HOST` unset and `ENVIRONMENT=development`, the code appears in the captured WARNING log.
  - `production without SMTP refuses`: 503.
  - `a failed send can be retried at once`: when the SMTP fake raises, no code is stored, and a new request is not rate-limited.
  - `backfill keeps the newest login`: two profiles with the same email; the newer `last_login` gets the hash.
  - `check-available reports both`: an email and a phone, each taken or free.
- [ ] **Step 2:** Run `docker exec -w /app dtid_backend python -m pytest test/test_email_codes.py -q`. Expected: FAIL (module missing).
- [ ] **Step 3: Implement.**
  - `email_codes.py`: codes from `secrets.randbelow`; SMTP over STARTTLS or SSL per `SMTP_SECURITY`; `run_in_threadpool` with a 15 s timeout; the subject and bodies from spec §5.16.
  - Add `EmailCode` and `Tourist.email_hash`, plus `"tourists": {"email_hash": "VARCHAR(64) NULL UNIQUE COMMENT 'peppered sha256 of the normalized email'"}` in `ADDED_COLUMNS`.
  - Run the backfill at startup, after `add_missing_columns`.
  - Rewrite `send-otp`, `login` and `register` on email.
  - Add `check-available`.
  - Delete `verify-otp`, the empty-code bypass and the Twilio Verify helpers. `CompleteRegistrationRequest` takes `email` plus `mobile_number`.
- [ ] **Step 4:** Run the new tests, then the whole backend suite. Expected: PASS; the baseline 79 still pass.
- [ ] **Step 5: Failing app tests** in `auth_api_test.dart`:
  - `sendOTP posts the email and purpose`.
  - `login posts email and code`.
  - `register sends email, code and phone`.
  - `checkAvailable reads both flags`.
  - `a 400 on login surfaces the server's sentence`: an `ApiException` whose message is the server's detail.
- [ ] **Step 6:** Run `flutter test test/services/auth_api_test.dart`. Expected: FAIL (signatures still take `mobileNumber`).
- [ ] **Step 7: Implement the app side.** Change `ApiService` and the callers:
  - Login asks for an email, then the code, then signs in. The layout keeps its current look; Task 6h rebuilds it.
  - Registration step 1 checks availability on Next.
  - The final step sends the code to the email and registers with it.
  - Remove `AppConfig.otpBypass` and the demo banner.
- [ ] **Step 8: Verify.** Expected:
  - The new tests PASS.
  - The full `flutter test` failures are a subset of the baseline.
  - `grep -rniE "otp_?bypass" lib` finds nothing.
  - Calling `/auth/login` with an empty code on the running backend is refused. **Checkpoint.**
- [ ] **Step 9 (device, waits for the phones):** Register a new account and sign in on each phone, reading the code from `docker logs dtid_backend`. When the user supplies SMTP settings, check one real mail arrives.

### Task 6f: One top bar on every screen (spec §5.17)

*Added 2026-12-09 at the user's request: "peoper top bars everywhere".*

**Files:**
- Modify: the 12 stock-`AppBar` screens:
  - `lib/features/ai/ui/model_hub_screen.dart`
  - `lib/features/medical/medical_id_screen.dart`
  - `lib/features/privacy/emergency_profile_edit_screen.dart`
  - `lib/features/privacy/privacy_center_screen.dart`
  - `lib/features/settings/account_privacy_screen.dart`
  - `lib/features/sos/sos_screen.dart`
  - `lib/screens/groups/create_group_screen.dart`
  - `lib/screens/groups/join_group_screen.dart`
  - `lib/screens/medical/medical_records_screen.dart`
  - `lib/screens/profile/edit_profile_screen.dart`
  - `lib/widgets/enhanced_analysis_dialog.dart`
  - `lib/app/route_loaders.dart`
- Modify: the screens with no bar: `lib/screens/groups/group_detail_screen.dart`, `lib/screens/people/person_profile_screen.dart`, `lib/screens/profile/profile_screen.dart` and `lib/features/onboarding/protection_setup_screen.dart`.
- Modify: `lib/screens/groups/qr_scanner_screen.dart` (bar on a scrim, plus the torch) and `lib/app/shell/saarthi_top_bar.dart` (shadow).
- Test: `test/app/one_top_bar_test.dart` and `test/app/shell/saarthi_top_bar_test.dart` (both created).

**Interfaces:**
- Consumes: `AppPage({title, bodyBuilder(context, inset), actions, leading, showBack, fallbackRoute, onRefresh})` and `AppPage.list`, both unchanged.
- Produces: `SaarthiTopBar` keeps its constructor. Its shadow is clipped to its shape.

- [ ] **Step 1: Failing tests.**
  - `one_top_bar_test.dart`, `no stock AppBar in lib`: scan `lib/**/*.dart` for `AppBar(` and `SliverAppBar(` outside comments. Expected list: empty.
  - `saarthi_top_bar_test.dart`, `the bar's shadow stays inside its shape`: the bar's shadow-casting widget clips to the bar's `RoundedRectangleBorder` (`clipBehavior != Clip.none` on the shadowed `Material`, or `PhysicalShape` with the bar's path).
  - `the scanner's torch toggles`: a fake scanner controller sees `toggleTorch()` when the torch button is tapped.
- [ ] **Step 2:** Run them. Expected: FAIL, listing the 12 files; the shadow is unclipped; there is no torch button.
- [ ] **Step 3: Migrate.**
  - Each screen's body goes into `AppPage(bodyBuilder:)` and uses `inset` as its scroll padding.
  - Actions keep their icons and tooltips.
  - The SOS screen keeps its colour language inside the body.
  - The analysis dialog stays a full-screen route on `AppPage`.
  - Fix the bar's shadow.
- [ ] **Step 4: Verify.** Expected:
  - The new tests PASS.
  - The full `flutter test` failures are a subset of the baseline.
  - Screenshots of each migrated screen, light and dark, on a 360 × 800 test surface: the title clears the status bar, the content starts below the bar, and nothing hides under it. **Checkpoint.**

### Task 6g: Trip dates, one way to add and change them (spec §5.18)

*Added 2026-12-09 at the user's request: "proeprly handle things on places like itinerary selection screen reguarding adding dates".*

**Files:**
- Modify: `lib/utils/trip_dates.dart` (`suggestTripDates`, `sortByTripDates`), `lib/itenarary.dart`, `lib/screens/auth/ai_suggestions_with_dates_screen.dart` and `lib/screens/main_page_screens/enhanced_map_view_screen.dart` (the three add paths, and the edit dialog at ~3366).
- Create: `lib/widgets/trip_dates_sheet.dart`.
- Test: `test/utils/trip_dates_test.dart` (create or extend) and `test/widgets/trip_dates_sheet_test.dart`.

**Interfaces:**
- Produces:
  - `DateTimeRange suggestTripDates({required List<({String? city, DateTimeRange? dates})> stops, String? city, DateTime? today})`.
  - `List<T> sortByTripDates<T>(List<T> items, DateTimeRange? Function(T) datesOf)`, a stable sort with undated items last.
  - `Future<TripDatesChoice?> showTripDatesSheet(BuildContext context, {required String place, required DateTimeRange suggested, bool allowUndated = true})`.
  - `sealed class TripDatesChoice`, with `Dated(DateTimeRange range)` and `Undated()`. Null means cancelled.

- [ ] **Step 1: Failing tests.**
  - `trip_dates_test.dart`:
    - `a same-city stop lends its dates`: Jaipur 10–12 Jan, with today 1 Jan, gives 10–12 Jan for Jaipur.
    - `otherwise start where the trip ends`: stops ending 12 Jan and 15 Jan give 15–17 Jan.
    - `an empty or past trip starts today`: today to today + 2 days.
    - `past dates stay editable`.
    - `undated stops sort last, in the order added`.
  - `trip_dates_sheet_test.dart`:
    - `Add to trip returns the shown range`.
    - `Add without dates is offered only when allowed`.
    - `dismissing adds nothing`: the result is null.
    - `tapping the range opens the picker`.
- [ ] **Step 2:** Run them. Expected: FAIL to compile.
- [ ] **Step 3: Implement**, then use them:
  - **Itinerary step.** Picking a place opens the sheet: "Add to trip" adds with the range, and "Add without dates" adds the place undated. Each row shows its dates or an "Add dates" chip, which opens `pickTripDates` for that row and saves at once. The pre-place date field goes. Rows are sorted.
  - **AI suggestions.** `suggestTripDates` replaces "2 weeks from now". Undated is not allowed: a swipe right means "add with these dates".
  - **Map.** The search add and the place card's "Add to itinerary" use the sheet, with undated allowed. The trip list is sorted.
  - **Map tab fixes (spec §5.18, found on the Realme 2026-12-09)** in `enhanced_map_view_screen.dart`:
    - In `_buildTopControls`, the journey card stays one row. Title and subtitle are `maxLines: 1` with an ellipsis, and the chip is `NetStatusChip(compact: true)`.
    - A `LayoutBuilder` turns "Add Place" and "Done" into 48 dp `IconButton.filledTonal`s, with tooltip and semantics "Add place" / "Done", when the row is under 300 dp.
    - Add a status-bar scrim (top, `MediaQuery.padding.top` high) the same as `SaarthiTopBar`'s.
    - The `_tourGeofence` anchor (`Positioned(bottom: 160, left: 16)`) becomes an `IconButton` with tooltip "Zone colours". It opens a sheet with the zone-colour legend, reusing the tour's text.
- [ ] **Step 4: Verify.** Expected:
  - The tests PASS.
  - The full `flutter test` failures are a subset of the baseline.
  - On a phone (later, with the device checks), adding, re-dating and undating a place in each of the three flows works without searching again. **Checkpoint.**
  - Map tab on the Realme (adb screenshot, no user steps needed): the journey card is one row, and labels stay clear of the status bar.

### Task 6h: Welcome, sign-in and registration in the app's own look (spec §5.19)

*Added 2026-12-09 at the user's request: "fix login, welcome, register etc screen's UI according to new internal UI … whole welcome page must be improved". Runs after 6e (email sign-in), 6f (top bar) and 6g (trip dates), so it styles their final behaviour.*

**Files:**
- Modify: `lib/screens/auth/welcome_screen.dart`, `login_screen.dart`, `registration_flow_screen.dart`, `registration_chrome.dart`, `registration_final_screen.dart` and `ai_suggestions_with_dates_screen.dart`; `lib/features/auth/screens/registration_step1_screen.dart`; `lib/itenarary.dart`; `lib/emergency.dart`.
- Create: `lib/widgets/code_input.dart` (6-box code field).
- Test: `test/widgets/code_input_test.dart`, `test/screens/auth/welcome_screen_test.dart`, `test/screens/auth/login_screen_test.dart`, and `test/screens/auth/auth_look_test.dart` (source scan).

**Interfaces:**
- Produces: `CodeInput({required int length, required ValueChanged<String> onCompleted, ValueChanged<String>? onChanged, bool enabled = true, String? errorText})`.
- Consumes: `ApiService` from 6e, `AppPage` and the bar from 6f, and `TripDatesSheet` from 6g.

- [ ] **Step 1: Failing tests.**
  - `code_input_test.dart`:
    - `typing six digits completes once`.
    - `pasting a code fills every box and completes`.
    - `backspace on an empty box moves back`.
    - `non-digits are ignored`.
    - `autofill hint is oneTimeCode`.
  - `welcome_screen_test.dart`:
    - `both actions are reachable on a 360 × 640 screen without scrolling at text scale 1.0`.
    - `reduced motion shows everything at once`.
    - `no demo banner`.
  - `login_screen_test.dart`:
    - `unknown email offers Create account`, with a fake `ApiService` that answers 400.
    - `resend unlocks after 60 s`.
    - `Change email goes back with the email kept`.
  - `auth_look_test.dart`: the auth and registration files use no `AppColors.`, no `CustomButton(` and no `Icons.`.
- [ ] **Step 2:** Run them. Expected: FAIL.
- [ ] **Step 3: Implement.**
  - Rebuild each screen on `ColorScheme` roles, tokens, Iconsax and theme buttons, following spec §5.19 and the UI bar in Global Constraints.
  - Registration chrome: the bar, "Step x of 5" and a pinned primary action.
  - Fields capitalise words where they hold names.
- [ ] **Step 4: Verify.** Expected:
  - The tests PASS.
  - The full `flutter test` failures are a subset of the baseline.
  - Screenshots of every auth screen, light and dark, at 360 × 800 and at text scale 1.3: no overflow, and the hierarchy reads at a glance. **Checkpoint.**

### Task 6i: Ticks: sent, delivered, read (spec §5.20)

*Added 2026-12-09 at the user's request: "one tick -> sent from this device, double tick -> reached other device, blue … -> read by the viewer".*

**Files:**
- Modify: `lib/features/chat/data/chat_models.dart` (`DeliveryState.read`, appended so stored names stay valid), `lib/features/chat/data/chat_db.dart` (table `read_marks(conversation_id, read_upto, online_upto, nearby_upto)`, version 4; `everyoneRead(messageId)`), `lib/features/chat/data/chat_repository.dart`, `lib/features/chat/chat_session.dart`, `lib/features/chat/transport/mesh_transport.dart`, `lib/features/chat/crypto/chat_crypto.dart`, `lib/features/chat/ui/widgets/message_bubble.dart`, `lib/features/chat/ui/widgets/conversation_tile.dart`, `lib/utils/app_colors.dart`.
- Test (later, at the user's request): `test/features/chat/data/read_receipts_test.dart`.

**Interfaces:**
- `ChatRepository(…, sendReadNearby: Future<void> Function(String cid, List<({String id, String senderId})>)?)`. `_read(cid)` records `read_upto` and sends reads online (`_sendReceipts(cid, ids, ReceiptState.read)`), else nearby. `retryNow()` sends the online reads still owed.
- `MeshTransport.sendAck(cid, items, {bool read = false})`. A read ack is kind `ack` with `'s': 'r'` and the tag `ChatCrypto.ackTag(dm, id, me, read: true)`. `MeshAck.read`.
- `noteReceipt(…)` sets `delivered` when no target is pending and `read` when every target has read.
- `AppColors.readTickFor(Brightness)`.

- [ ] **Step 1: Implement** the above. The bubble and the chat list map clock (sending, waiting), one tick (sent, nearby), two ticks (delivered), and two blue ticks (read).
- [ ] **Step 2: Verify.** `flutter analyze` on the touched files shows nothing new. On the phones, with Act offline and then online: a message goes one tick, then two, then blue once the other phone opens the chat.

### Task 6j: Typing (spec §5.21)

*Added 2026-12-09: the user expected to see typing, offline too.*

**Files:**
- Modify: `Backend/server/routers/chat.py` (`POST /chat/conversations/{id}/typing`), `lib/features/chat/transport/online_transport.dart` (`typing(cid, {required bool on})`), `lib/features/chat/transport/mesh_transport.dart` (`sendTyping`, inbound `typing`), `lib/features/chat/chat_session.dart` (`chat_typing` live event, `TypingTracker`), `lib/features/chat/ui/chat_view.dart` (`typing(cid, {required bool on})`, `Stream<Map<String, Set<String>>> typingNow`), `lib/features/chat/ui/chat_screen.dart` (subtitle, composer hook), `lib/features/chat/ui/conversations_screen.dart` and `widgets/conversation_tile.dart` (the row), and `test/features/chat/ui/fake_chat_view.dart`.
- Create: `lib/features/chat/typing.dart` (`TypingTracker`, `TypingThrottle`, `typingLabel`).

**Interfaces:**
- `TypingTracker({Duration ttl = 6 s})`: `heard(cid, memberId)`, `stopped(cid, memberId)` (also called when that member's message arrives), `Stream<Map<String, Set<String>>> changes`, `Map<String, Set<String>> now`.
- `TypingThrottle(send, {Duration every = 3 s})`: `keystroke(cid)` and `stop(cid)`.
- `String typingLabel(List<String> names, {required bool group})`: "typing…", "Abhinav is typing…", "2 people are typing…".
- Mesh `typing` envelope: kind `typing`, `'s': 'on' | 'off'`, TTL 10 s, 1 hop, never acked or stored.

- [ ] **Step 1: Implement** the above.
- [ ] **Step 2: Verify.** The backend chat tests stay green. Analyze is clean. On the phones, typing shows within about 3 s online and over Bluetooth, and goes away when the message arrives.

**Revision (2026-12-09, after the phone test; spec §5.21 revised):**
- Modify: `lib/features/chat/typing.dart`, `lib/features/chat/ui/chat_screen.dart`, `lib/features/chat/chat_session.dart`, `lib/features/chat/transport/mesh_transport.dart`, `lib/features/chat/crypto/chat_crypto.dart`. Create: `lib/features/chat/ui/widgets/typing_bubble.dart`.
- Interfaces:
  - `TypingThrottle(send, {every = 3 s, idle = 3 s})`: "stopped" after `idle` without a keystroke.
  - `TypingTracker.heard(cid, memberId, {String? name, Duration? ttl})`: online 6 s, beacon 3 s.
  - `ChatCrypto.typingTag(List<int> key, String conversationId, String memberId, int minute) -> Uint8List` (4 bytes).
  - `MeshChatTransport.setTyping(String cid, {required bool on})` and `MeshTyping? typingFromTag(Uint8List tag)` replace the mailbox `sendTyping`. Old `typing` envelopes are ignored.
  - `TypingBubble({required List<({String id, String name})> people, required bool group, bool ai = false})`.
- [ ] **Step 3: Implement** the revision. The chat header loses its typing and "Saarthi is writing" subtitles. Both become the bubble at the newest end of the list.
- [ ] **Step 4: Verify** on the phones, offline and then online: the bubble shows within about a second of the first keystroke and stays while typing continuously. It leaves within about 3–6 s of stopping, and the chat list row shows the same.

### Task 6k: Fast Bluetooth chat (spec §5.22)

*Added 2026-12-09 at the user's request: "optimize that for faster delevery … conpression and very fast decompression … medium size messages as well should go in one packet", plus research.*

**Files:**
- Modify: `packages/saarthi_core/pigeon/messages.dart`, then regenerate:
  - `CoreEventType.beaconTag` with `CoreEvent.tag` and `CoreEvent.rssi`.
  - `void setChatTyping(Uint8List? tag)` and `void setChatOnScreen(bool visible)`.
- Modify native:
  - `chat/ChatMailbox.kt`: beacon tags after the hints; retry backoff from 3 s to 30 s.
  - `chat/ChatGatt.kt`: the "gone" piece; MTU 517, high priority and the 2M PHY; tags heard in beacons.
  - `mesh/MeshRuntime.kt`: the typing tag and its 6 s expiry; the on-screen duty.
  - The plugin's host API and `CoreEvents.kt`.
- Create: `lib/features/chat/crypto/mesh_body.dart` (the binary body, compact ids and dictionary 1).
- Modify Dart:
  - `lib/features/chat/crypto/chat_crypto.dart`: `MeshChatBody.pack/unpack` use the binary body and still read JSON.
  - `lib/features/chat/chat_service.dart`: wiring.
  - `lib/features/chat/ui/chat_view.dart`: `onScreen(Object owner, bool visible)`.
  - The chat and chat list screens.
- Test (later, at the user's request):
  - `test/features/chat/crypto/mesh_body_test.dart`: every field round-trips; old JSON is read; a sealed "hello" DM is under 130 bytes; text is compressed only when smaller.
  - `ChatMailboxTest.kt`: a beacon with a tag parses, and the v2 parser ignores the tag; backoff goes 3 s → 30 s.

**Interfaces:**
- `ChatCodec.beacon(beaconId, indexVersion, hints, tags: List<ByteArray> = emptyList())`; `Beacon.tags`.
- `MeshBody.encode(MeshChatBody b, List<int> audio) -> Uint8List` and `MeshBody.decode(List<int>) -> (MeshChatBody, Uint8List)`.
- `ChatCompress.pack(List<int> utf8) -> (Uint8List bytes, bool deflated)` and `ChatCompress.unpack(List<int> bytes, {required bool deflated}) -> Uint8List`.

- [ ] **Step 1: Implement** per §5.22 "Design, now".
- [ ] **Step 2: Verify.**
  - `flutter analyze` on the touched files shows nothing new.
  - The app builds.
  - On the phones, offline with both chats open, a message arrives in about a second, and sending while typing is not slower.
  - The log shows MTU 517 or the peer's maximum, and no "stalled" lines.

### Task 7: Runtime wiring of reach and sender address

**Files:**
- Modify: `mesh/MeshRuntime.kt` (`refreshRadios` passes `offline = NetWatch.reach == OFFLINE`; `NetWatch.listen { refreshRadios(); scheduleUpload() }`), `mesh/MeshScanner.kt` (callback gives `result.device.address`)
- Test: `mesh/MeshRadioTest.kt`, where the logic is pure

- [ ] **Step 1:** Write the failing test `reach change re-plans radios`. Use a fake planner callback counter if MeshRadioTest's seams allow it; otherwise verify on the device in Task 34.
- [ ] **Step 2:** Implement. On ONLINE, call `RelayUploader` immediately (gateway).
- [ ] **Step 3:** Run the `MeshRadioTest` and `MeshEngineTest` filters. Expected: PASS. **Checkpoint.**

### Task 8: Dart SOS path by reach

**Files:**
- Modify: `lib/features/sos/sos_controller.dart` (`_goOut`)
- Test: `test/features/sos/sos_controller_test.dart` (create it if missing, with fakes for meshTrigger, the online sender and connectivity)

- [ ] **Step 1: Write the failing tests.**

```dart
test('online: server first, mesh armed after', () async { /* calls == ['online', 'mesh'] */ });
test('offline: mesh first, server queued', () async { /* calls == ['mesh', 'queued'] */ });
test('SOS without mesh identity still sends online', () async { meshTrigger throws StateError('no mesh identity yet'); /* online called, no throw */ });
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement the ordering with `ConnectivityService.instance.current.serverUsable`. Native gating keeps an armed SOS silent while online.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 9: `NotificationModel` (pure) and risk wording

**Files:**
- Create: `guardian/NotificationModel.kt`, `lib/features/guardian/risk_label.dart`
- Modify: `lib/features/guardian/score_presentation.dart` and `lib/features/home/safety_card.dart`, so they use `riskLabel`
- Test: `guardian/NotificationModelTest.kt`, `test/features/guardian/risk_label_test.dart`

**Interfaces:**

```kotlin
enum class NotiMode { OWN_SOS, RISK_ALERT, SOS_NEARBY, CANCELLING, SHARING, CHAT_DUTY, LOCATION_OFF, APPROXIMATE, NORMAL }
enum class Tone { NEUTRAL, GOOD, AMBER, RED }
data class RiskAlert(val title: String, val detail: String, val untilMs: Long)
data class ShareInfo(val label: String, val endsAtMs: Long?)
data class NotiInput(
  val nowMs: Long, val score: SafetyScoreSnapshot?, val place: String?, val estimate: LocationEstimate?,
  val locationOn: Boolean, val bluetoothOn: Boolean, val offline: Boolean,
  val ownSos: SosSession?, val ownSosServerHas: Boolean, val contactsTold: Int, val phonesHeard: Int,
  val riskAlert: RiskAlert?, val nearbySos: Int, val sharing: ShareInfo?, val chatDuty: Int, val gpsReason: String?,
  val gatewayUploads: Int = 0, val gatewayAtMs: Long? = null,
)
object RiskAlerts {   // pure producer of mode 2
  fun detect(prev: SafetyScoreSnapshot?, next: SafetyScoreSnapshot, prevZones: Set<String>, nextZones: Map<String, Double>, zoneNames: Map<String, String>, nowMs: Long): RiskAlert?
}
data class NotiAction(val id: String, val label: String)   // ids: im_safe, open, view, sos, share, stop, stop_share, turn_on_location, turn_on_bluetooth
data class NotiView(val mode: NotiMode, val title: String, val line: String, val extra: List<String>, val badge: String?, val tone: Tone, val colorized: Boolean, val actions: List<NotiAction>)
object NotificationModel { fun of(i: NotiInput): NotiView; fun riskLabel(score: Int): String; fun accuracyText(m: Double): String }
```

Dart: `String riskLabel(int score)` with the same bands.

- [ ] **Step 1: Write the failing tests.**

```kotlin
@Test fun `own SOS wins over everything`() { assertEquals(NotiMode.OWN_SOS, of(input(ownSos = active(), riskAlert = alert(), sharing = share())).mode) }
@Test fun `cancelling keeps the score in the title`() { val v = of(input(score = score(82), ownSos = cancelled(wentOverBle = true))); assertEquals("Safety 82 · Low risk", v.title); assertTrue(v.line.startsWith("Telling nearby phones you're safe")) }
@Test fun `cancel without Bluetooth shows no cancelling mode`() { assertNotEquals(NotiMode.CANCELLING, of(input(ownSos = cancelled(wentOverBle = false))).mode) }
@Test fun `location off line names time and place`() { val v = of(input(locationOn = false, score = score(82, atHour = 13, min = 5), place = "Shivajinagar")); assertEquals("Location off · score from 1:05 PM near Shivajinagar", v.line); assertTrue(v.actions.any { it.id == "turn_on_location" }) }
@Test fun `approximate line shows km`() { assertEquals("≈ ±1.7 km", NotificationModel.accuracyText(1700.0)); assertEquals("≈ ±450 m", NotificationModel.accuracyText(430.0)) }
@Test fun `risk labels by band`() { mapOf(96 to "Low risk", 85 to "Low risk", 84 to "Moderate risk", 70 to "Moderate risk", 69 to "High risk", 50 to "High risk", 49 to "Very high risk").forEach { (s, l) -> assertEquals(l, NotificationModel.riskLabel(s)) } }
@Test fun `bluetooth off shows its line during offline SOS`() { val v = of(input(ownSos = active(), offline = true, bluetoothOn = false)); assertTrue(v.extra.any { it.contains("Bluetooth is off") }); assertTrue(v.actions.any { it.id == "turn_on_bluetooth" }) }
@Test fun `normal mode actions`() { assertEquals(listOf("sos", "share", "stop"), of(input(score = score(82))).actions.map { it.id }) }
@Test fun `gateway line shows for 1 min`() { val v = of(input(gatewayUploads = 2, gatewayAtMs = now - 30_000)); assertTrue(v.extra.contains("Passed 2 nearby messages to the server")); assertFalse(of(input(gatewayUploads = 2, gatewayAtMs = now - 61_000)).extra.any { it.startsWith("Passed") }) }
@Test fun `risk alert on a drop of 15 or more, below 50, or a new zone of severity 0·5 or more`() {
  assertNotNull(RiskAlerts.detect(score(80), score(64), emptySet(), emptyMap(), emptyMap(), now))
  assertNotNull(RiskAlerts.detect(score(55), score(49), emptySet(), emptyMap(), emptyMap(), now))
  assertNotNull(RiskAlerts.detect(score(80), score(80), emptySet(), mapOf("z1" to 0.6), mapOf("z1" to "Pickpocketing"), now))
  assertNull(RiskAlerts.detect(score(80), score(70), emptySet(), mapOf("z1" to 0.3), mapOf("z1" to "Low"), now)) }
```

The Dart file mirrors `risk labels by band`.

- [ ] **Step 2:** Run both test files. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - Precedence follows the §5.7 table order; secondary modes become `extra` lines.
  - `accuracyText`: under 1 km, round to 50 m; otherwise one decimal in km.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 10: Render the notification; it never disappears

**Files:**
- Modify: `guardian/GuardianNotification.kt`, `guardian/GuardianService.kt`
- Create: `res/layout/saarthi_noti_collapsed.xml`, `res/layout/saarthi_noti_expanded.xml`, and an alerts channel `saarthi_alerts` (IMPORTANCE_HIGH)

**Interfaces:**
- Consumes: `NotificationModel.of` (Task 9).
- Produces:
  - `GuardianNotification.render(v: NotiView): Notification`, using `DecoratedCustomViewStyle` with a big-text fallback when `Build.MANUFACTURER` is on a deny-list.
  - `GuardianService.ACTION_REPOST`.
  - `GuardianService.postRiskHeadsUp(alert: RiskAlert)`, which sets `setTimeoutAfter(60_000)`.

- [ ] **Step 1:** Remove the `buildOwnSos` replacement path. Every update calls `render(NotificationModel.of(input))` with id `0x5A1`.
- [ ] **Step 2:** Add `setDeleteIntent(PendingIntent → ACTION_REPOST)`. The REPOST handler re-renders the current model. Post the cached model at the start of `onCreate`.
- [ ] **Step 3:** Map each action id to a PendingIntent:
  - `im_safe` → QUICK_CANCEL
  - `turn_on_location` → `LocationOnActivity` (Task 13)
  - `share` → app deep link `/share-location`
  - `stop_share` → `ACTION_STOP_SHARE`
  - `stop` → STOP
  - `turn_on_bluetooth` → `BluetoothAdapter.ACTION_REQUEST_ENABLE` through the app
- [ ] **Step 3b:** Wire the inputs.
  - Each new score and each zone-touch change calls `RiskAlerts.detect`. A result is kept for 10 min, or while inside the zone, and posts `postRiskHeadsUp` once.
  - `MeshRuntime` upload results feed `gatewayUploads` and `gatewayAtMs`.
- [ ] **Step 4:** Build the debug APK and run on the Realme (Android 16):
  - Swipe the notification away. Expected: it is back within 1 s.
  - Take collapsed and expanded screenshots on both phones (`adb exec-out screencap -p`) for the user's UI review.
  - **Checkpoint.**

### Task 11: Live share inside the core service

**Files:**
- Create: `guardian/LiveShareRunner.kt`
- Modify: `pigeon/messages.dart`, `guardian/GuardianService.kt` (`needsService` includes sharing; mode SHARING), `lib/features/tracking/live_share_controller.dart`
- Test: `guardian/LiveShareRunnerTest.kt`, `test/features/tracking/live_share_controller_test.dart`

**Interfaces:**
- Pigeon:
  - `class LiveShareSpec { String sessionId; String label; int endsAtMs; int intervalMs; }`
  - `void startLiveShare(LiveShareSpec spec); void stopLiveShare();`
  - Fixes are emitted as `CoreEventType.estimate` with `source = gps`.
- Kotlin:
  - `object LiveShareRunner { fun body(sessionId: String, lat: Double, lon: Double, accuracyM: Double?, batteryPct: Int?): String; fun due(nowMs: Long, endsAtMs: Long?): Boolean }`
  - Posts to `POST {baseUrl}/tracking/location/update`, with fields `session_id, lat, lon, accuracy, battery_level`.

- [ ] **Step 1: Write the failing tests.**
  - `body has the server's field names`
  - `stops at endsAt`
  - Dart: `start calls core startLiveShare and no geolocator foreground service`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - Fused HIGH_ACCURACY at `intervalMs`.
  - Upload from native, so it survives the app being swiped away.
  - Dart keeps its session API calls (start and stop) and drops `_loc.watch(... ForegroundNotificationConfig)`.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

---

## Phase 3 — Score, Location-off UI, Share location

### Task 12: The score never vanishes

**Files:**
- Modify: `ConfigChange.kt` (add `signOut = new.userId.isEmpty() && old?.userId?.isNotEmpty() == true`), `SaarthiCorePlugin.configure` (emit SCORE(null) only when `newUser`), `lib/features/guardian/guardian_providers.dart` (errors keep the last value), `lib/features/home/safety_card.dart` (skeleton only before the first score)
- Test: `ConfigChangeTest.kt`, `test/features/guardian/guardian_providers_test.dart`

- [ ] **Step 1: Write the failing tests.**
  - `token refresh for the same user is not a new user`
  - `sign-out is a new user`
  - Dart: `score stream error keeps the previous score`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - `seededStream` swallows errors after a value has been emitted and logs `[guardian] score error kept last`.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5 (device root-cause hunt, superpowers:systematic-debugging):** on the Poco, log every `CoreEvents.score(null)` with a stack trace, and every Dart null arrival.
  - Exercise: app restart, sign-in token refresh, guardian restart, Location off/on, Act offline on/off.
  - Expected: no null after the first score. Any other path found gets a test plus a fix here. **Checkpoint.**

### Task 13: Instant Location-off UI and the in-app Turn on

**Files:**
- Create: `LocationOnActivity.kt` (transparent; runs the settings check and finishes), `lib/features/location/location_switch.dart`
- Modify: `pigeon/messages.dart`, `SaarthiCorePlugin.kt`, the safety card, the zones card, and `home_screen.dart` (`turnOnLocation`)
- Test: `test/features/location/location_switch_test.dart`, plus safety card widget tests

**Interfaces:**
- Pigeon:
  - `@async bool requestLocationOn();`, implemented with `SettingsClient.checkLocationSettings(LocationSettingsRequest.Builder().addLocationRequest(LocationRequest.Builder(Priority.PRIORITY_BALANCED_POWER_ACCURACY, 60_000).build()))`. On `ResolvableApiException`, call `startResolutionForResult` from the plugin's activity.
  - `bool isLocationOn();`
  - `CoreEventType.status` already carries `locationOn`; the native `locationModeReceiver` emits it immediately.
- Dart:
  - `class LocationSwitch { static final instance; Stream<bool> get on; bool get current; Future<bool> turnOn(); }`

- [ ] **Step 1: Write the failing widget tests.**
  - `chip says Location off with last known time when off`
  - `tapping Turn on calls LocationSwitch.turnOn and never opens settings`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - The chip is compact: icon plus "Location off · last known 25 min ago".
  - Tapping the chip opens the sheet from Task 14.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5 (device):** switch Location off from quick settings. Expected: chip and notification change within 2 s on both phones. **Checkpoint.**

### Task 14: Refresh with Location off, and the approximate sheet

**Files:**
- Modify: `guardian/ScorePolicy.kt`
- Create: `lib/features/location/approx_location_sheet.dart`
- Test: `guardian/ScorePolicyTest.kt`, plus a sheet widget test

**Interfaces:**
- `PolicyInput` gains `lastPlace: LatLon?`.
- A user refresh with no fresh estimate but a `lastPlace` returns `Decision(Action.FETCH_LAST_PLACE, "refresh at last known place")`.

- [ ] **Step 1: Write the failing tests.**
  - `user refresh with location off fetches for the last known place`
  - `sheet shows sources, accuracy and Use precise location once`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - The score label reads "for your last known place, 25 min ago".
  - The sheet's mini map is a `GoogleMap` lite-mode circle at the accuracy radius.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 15: Share location once

**Files:**
- Create: `lib/features/location/share_location.dart`
- Modify: `home_screen.dart` (`_shareLocation`), and the router (`/share-location` route calls it, then pops)
- Test: `test/features/location/share_location_test.dart`

**Interfaces:**
- `Future<void> shareLocationOnce({ShareDeps? deps})`
- `String shareText({required double lat, required double lon, required double accuracyM, required bool approximate, String? place})`

- [ ] **Step 1: Write the failing tests.**

```dart
test('precise text', () => expect(shareText(lat: 18.52, lon: 73.85, accuracyM: 12, approximate: false, place: 'Shivajinagar, Pune'),
  "I'm near Shivajinagar, Pune: https://maps.google.com/?q=18.52,73.85"));
test('approximate text says so', () => expect(shareText(lat: 18.52, lon: 73.85, accuracyM: 1700, approximate: true, place: 'Shivajinagar, Pune'),
  "I'm around Shivajinagar, Pune (approx. ±1.7 km): https://maps.google.com/?q=18.52,73.85"));
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - Use `Geolocator.getCurrentPosition(timeLimit: 20 s)`; on timeout, fall back to `SaarthiCore.getLastEstimate()`.
  - Share with `Share.share(text)`.
  - If Location is off, call `LocationSwitch.turnOn()` first.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

---

## Phase 4 — Cell location

### Task 16: OpenCelliD import (server)

**Files:**
- Create: `Backend/scripts/import_opencellid.py`
- Modify: `Backend/server/db.py` (`CellTower` gains `radio = Column(String(8))`, `range_m = Column(Float)`), `.gitignore` (`Backend/data/`)
- Test: `Backend/test/test_cells_import.py`

**Interfaces:**
- `parse_rows(lines: Iterable[str]) -> Iterator[dict]` yields `{key, lat, lon, accuracy_m, samples, radio}`.
  - Radio mapping: `LTE→lte, NR→nr, UMTS→wcdma, GSM→gsm`; CDMA is skipped.
  - `key = f"{radio}:{mcc}:{int(net)}:{area}:{cell}"`.
  - `accuracy_m = max(300, range)`.
- `import_files(paths, session)` upserts rows. It never overwrites a `source='crowd'` row that has `samples >= 5`.
- CLI: `python -m scripts.import_opencellid --mcc 404 405 406`. It reads `OPENCELLID_TOKEN` from the environment or `Backend/.env.local`, downloads `https://opencellid.org/ocid/downloads?token=…&type=mcc&file=<mcc>.csv.gz` into `Backend/data/opencellid/`, and skips a download if the file is younger than 25 days.

- [ ] **Step 1: Write the failing tests.**

```python
SAMPLE = ["radio,mcc,net,area,cell,unit,lon,lat,range,samples,changeable,created,updated,averageSignal",
          "LTE,404,22,65010,63461449,0,73.85,18.52,1200,40,1,0,0,0", "CDMA,404,1,1,1,0,1,1,1,1,1,0,0,0",
          "GSM,404,05,123,456,0,73.0,18.0,100,3,1,0,0,0"]
def test_lte_row_key_and_accuracy(): assert next(parse_rows(SAMPLE)) == {"key": "lte:404:22:65010:63461449", "lat": 18.52, "lon": 73.85, "accuracy_m": 1200, "samples": 40, "radio": "lte"}
def test_cdma_skipped_and_mnc_has_no_leading_zero(): keys = [r["key"] for r in parse_rows(SAMPLE)]; assert keys == ["lte:404:22:65010:63461449", "gsm:404:5:123:456"]
def test_small_range_floored_to_300(): assert list(parse_rows(SAMPLE))[1]["accuracy_m"] == 300
```

- [ ] **Step 2:** Run `pytest test/test_cells_import.py`. Expected: FAIL.
- [ ] **Step 3:** Implement. Add the columns with an idempotent `ALTER TABLE ... ADD COLUMN` in the script's `ensure_schema()`, as this backend applies schema changes at startup.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5:** Run the real import for 404, 405 and 406 inside the container.
  - Expected: a row count printed in the hundreds of thousands.
  - Expected: `lte:404:22:65010:63461449` is present or absent. Record which, without printing coordinates.
- [ ] **Step 6 (optional, §5.12):** if the Mozilla Location Service final export is reachable on archive.org, import it with `source='mls'`, only for keys OpenCelliD lacks. Otherwise note that it was skipped. **Checkpoint.**

### Task 17: Packs and localities (server)

**Files:**
- Create: `Backend/server/cells/packs.py`, `Backend/scripts/import_geonames.py`
- Modify: `server/routers/cells.py`, `server/db.py` (`Locality` table: `id, name, lat, lon, admin1, admin2, population, feature`)
- Test: `Backend/test/test_cell_packs.py`

**Interfaces:**
- `geohash(lat, lon, precision=4) -> str`
- `key64(key: str) -> int`: SHA-256, first 8 bytes, big-endian.
- `build_pack(tile: str, cells: list[dict], localities: list[dict], tac_centroids: list[dict]) -> bytes`
- `parse_pack(b: bytes) -> dict`, used by the tests.
- **Pack v1 layout:**

```
b"SCP1" | tile 4 ascii | version u32 | nCells u32 | nLoc u32 |
nCells × (key64 u64, lat i32 µdeg, lon i32 µdeg, radius u16 metres/10) |
nLoc × (lat i32, lon i32, pop u32, nameLen u8, name utf8, districtLen u8, district utf8)
```

- TAC centroids are ordinary cell entries with key `tac:<radio>:<mcc>:<mnc>:<tac>`.
- `GET /cells/packs?tiles=tek4,tek5` → `{"packs": [{"tile", "version", "bytes", "url"}]}`.
- `GET /cells/packs/{tile}.bin` streams the pack. Build on demand, cache files in `Backend/data/packs/`, and rebuild when older than 30 days.

- [ ] **Step 1: Write the failing tests.**
  - `test_round_trip`: build, then parse, gives the same cells and localities.
  - `test_geohash_known_vector`: `geohash(57.64911, 10.40744, 11) == "u4pruydqqvj"`.
  - `test_key64_stable`: a fixed key gives a fixed integer, computed once in the test with hashlib.
  - `test_tile_filter`: only cells inside the tile go in.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - The GeoNames import takes `IN.zip` from `https://download.geonames.org/export/dump/IN.zip`: feature class P, population ≥ 500 or code PPLA*/PPLC.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 18: Native pack store and sync

**Files:**
- Create: `guardian/cells/Geohash.kt`, `guardian/cells/CellPack.kt`, `guardian/cells/CellPackStore.kt`, `guardian/cells/PackSync.kt`
- Modify: `pigeon/messages.dart`
- Test: `guardian/cells/GeohashTest.kt`, `guardian/cells/CellPackTest.kt`

**Interfaces:**
- `object Geohash { fun encode(lat: Double, lon: Double, precision: Int): String; fun neighbours(hash: String): List<String> }`
- `object CellPack { fun parse(bytes: ByteArray): Parsed; fun key64(key: String): Long }`
  - `class Parsed(val tile: String, val version: Int, val cells: List<PackCell>, val localities: List<Locality>)`
  - `data class PackCell(val key64: Long, val lat: Double, val lon: Double, val radiusM: Double)`
  - `data class Locality(val name: String, val district: String, val lat: Double, val lon: Double, val population: Int)`
- `class CellPackStore(ctx)`: SQLite `cell_packs.db`.
  - `fun importPack(p: Parsed)`
  - `fun lookup(key: String): PackCell?`
  - `fun nearestLocality(lat: Double, lon: Double, maxM: Double): Locality?`
  - `fun tiles(): Map<String, Int>`
- `object PackSync { fun wanted(current: String?, trips: List<String>): Set<String>; fun stale(versionAgeMs: Long): Boolean }`
  - Current tile + 8 neighbours + trip tiles.
  - Stale after 30 days.
- Pigeon: `class TripPlace { String name; double lat; double lon; int order; }` and `void setTripPlaces(List<TripPlace> places);`. Dart calls it after itinerary changes.

- [ ] **Step 1: Write the failing tests.**
  - `known vector u4pr`
  - `neighbours are 8 and adjacent`: decode the centres and check each distance is below 2 tile widths.
  - `parse matches the server layout`: the fixture bytes are produced by Task 17's `build_pack` and saved to `src/test/resources/pack_fixture.bin`.
  - `key64 matches server`.
  - `wanted = current + 8 + trips`.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Downloads use the existing native HTTP client with the auth header, and run only when `Reach == ONLINE`.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 19: `CellEstimator` and `EstimateSmoother`

**Files:**
- Create: `guardian/cells/CellEstimator.kt`, `guardian/cells/EstimateSmoother.kt`
- Modify: `guardian/PositionModel.kt` (`CellObservation` gains `pci: Int?, earfcn: Int?, ta: Int?`), `guardian/CellWatcher.kt` (fill them in; **normalize MNC to an integer**), `guardian/CellMap.kt` (learn `pci/earfcn → key` per serving area; store TA samples; normalize keys on load), `guardian/LocationEstimator.kt` (use the estimator; resolve order CellMap → pack → server → TAC centroid → circle)
- Test: `guardian/cells/CellEstimatorTest.kt`, `guardian/cells/EstimateSmootherTest.kt`

**Interfaces:**
- `data class CellPos(val lat: Double, val lon: Double, val radiusM: Double)`
- `object CellEstimator { fun estimate(serving: CellObservation, neighbours: List<CellObservation>, resolve: (String) -> CellPos?, pciKey: (Int, Int) -> String?): Estimate? }`
  - `data class Estimate(val lat: Double, val lon: Double, val accuracyM: Double, val cellsUsed: Int)`
- `class EstimateSmoother { fun update(e: Estimate, moving: Boolean, nowMs: Long): Estimate }`

- [ ] **Step 1: Write the failing tests.**

```kotlin
@Test fun `timing advance 22 caps the radius`() { val e = est(serving(ta = 22, pos = CellPos(18.5, 73.8, 5_000.0))); assertEquals(1868.6, e!!.accuracyM, 1.0) }
@Test fun `radius never below 300 m`() { assertEquals(300.0, est(serving(ta = 0, pos = CellPos(18.5, 73.8, 5_000.0)))!!.accuracyM, 0.1) }
@Test fun `stronger neighbour pulls the centroid`() { /* serving −100 dBm at A, neighbour −70 dBm at B → estimate closer to B than the plain midpoint of A and B weighted ×2 */ }
@Test fun `unknown serving falls back to TAC centroid`() { /* resolve(key)=null, resolve("tac:lte:404:22:65010")=pos → that pos */ }
@Test fun `mnc with leading zero matches pack key`() { assertEquals("gsm:404:5:123:456", CellKeys.of("gsm", "404", "05", 123, 456)) }
@Test fun `still phone holds the estimate and shrinks the radius`() { /* 3 updates still, 1 min apart → same lat/lon, radius ×0.9 per min, floor 300 */ }
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - Weights `w = 10^((rsrp + 140)/20)`; the serving cell is weighted ×2.
  - Radius = max of (the TA-capped serving radius, the weighted spread).
- [ ] **Step 4:** Run the new tests plus the existing `PositionFusionTest` and `MovementTest`. Expected: PASS. **Checkpoint.**

### Task 20: `PlaceNamer` and `TelecomCircles`

**Files:**
- Create: `guardian/cells/PlaceNamer.kt`, `guardian/cells/TelecomCircles.kt`
- Test: `guardian/cells/PlaceNamerTest.kt`

**Interfaces:**
- `object TelecomCircles { fun circle(mcc: String, mnc: String): Circle? }`
  - `data class Circle(val name: String, val states: List<String>)`
  - The table comes from the India section of the ITU-T E.212 MNC list, compiled at implementation time.
- `object PlaceNamer { fun name(lat: Double?, lon: Double?, nearest: Locality?, circle: Circle?): Place }`
  - `data class Place(val label: String, val key: String)`
  - Labels:
    - "Near <locality>, <district>" when a locality is within 3 km
    - else "<district>"
    - else "<circle> (from your network)"

- [ ] **Step 1: Write the failing tests.**
  - `404-22 is Maharashtra & Goa`
  - `404-90 is Maharashtra`
  - `locality within 3 km names it`
  - `beyond 3 km uses district`
  - `no position uses circle`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Verify 404-22 and 404-90 against the source list; these are the networks seen on the test phones.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 21: Re-score triggers

**Files:**
- Modify: `guardian/ScorePolicy.kt`
- Test: `guardian/ScorePolicyTest.kt`

**Interfaces:**
- `PolicyInput` gains `lastScoredAccuracyM: Double?`, `placeKey: String?`, `lastPlaceKey: String?`, `zoneTouching: Set<String>`, `lastZoneTouching: Set<String>`, `timeBand: Int`, `lastTimeBand: Int`.
- Time bands: 0 = day, 1 = evening, 2 = night, from `Sun`.

- [ ] **Step 1: Write the failing tests.**
  - `moved beyond 500 m or both radii re-scores`: 600 m with r 100+100 → FETCH; 600 m with r 400+400 → no.
  - `place change re-scores`
  - `zone touch change re-scores`
  - `time band change re-scores`
  - `30 min moving or 2 h still re-scores`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement inside `decide()`. Order: user refresh, then zone, then place, then movement, then band, then age.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 22: Route anchoring on trip legs

**Files:**
- Create: `guardian/cells/RouteSnapper.kt`
- Modify: `server/routers/cells.py` (`GET /cells/route?from=lat,lon&to=lat,lon` returns an encoded polyline)
- Test: `guardian/cells/RouteSnapperTest.kt`

**Server route source:**
- Google Directions (transit, then driving) using the backend's Maps key.
- If unavailable (for example billing is off, item 26), fall back to a straight great-circle line.

**Interfaces:**
- `class RouteSnapper(val from: String, val to: String, val line: List<LatLon>) { fun snap(lat: Double, lon: Double, accuracyM: Double, nowMs: Long): Snapped? }`
- `data class Snapped(val lat: Double, val lon: Double, val kmFromStart: Double, val label: String)`
- Label: "Between <from> and <to> · about N km from <from>".

- [ ] **Step 1: Write the failing tests.**
  - `point within accuracy snaps onto the line`
  - `point outside the corridor is not snapped`
  - `progress never goes backwards`
  - `label format`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Use the projection onto the nearest segment; keep progress monotonic with `max(previous, new − 0.2 km)`.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 23: Approximate circle on the map, setup copy, attribution

**Files:**
- Modify: the map screen's my-location layer (find with `grep -rn "myLocationEnabled" lib`), `lib/features/onboarding/protection_setup_screen.dart` (copy from §5.8), the Settings → About attribution line
- Test: a widget test for `approx. · cell towers` when the estimate source is `cell`

- [ ] **Step 1:** Write the failing widget test. Run it. Expected: FAIL.
- [ ] **Step 2:** Implement. Draw a `Circle` with the accuracy radius plus a small chip. Copy is verbatim from Global Constraints.
- [ ] **Step 3:** Run. Expected: PASS. **Checkpoint.**

---

## Phase 5 — Chat v3

### Task 24: Mailbox v3 items, DONE and duty bounds (native)

**Files:**
- Modify: `chat/ChatMailbox.kt`, `chat/ChatGatt.kt`, `chat/ChatMailboxStore.kt`, `mesh/MeshRuntime.kt`, `pigeon/messages.dart`
- Test: `chat/ChatMailboxTest.kt`

**Interfaces:**
- Pigeon:
  - `class ChatItemMeta { Uint8List tag; Uint8List itemId; Uint8List doneCommit; int ttlSeconds; int hops; int budget; int kind; int fragIndex; int fragCount; }`
  - `String queueChatItem(Uint8List envelope, ChatItemMeta meta)`, which replaces `queueChatEnvelope`. Keep the old method as a wrapper until Task 25 lands.
  - `void setChatDuty(List<ChatDuty> duties)` with `class ChatDuty { Uint8List itemId; bool active; }`
  - `void publishDone(Uint8List itemId, Uint8List secret)`
  - `ChatEnvelope` gains `itemId`, `fragIndex`, `fragCount`, `doneCommit`.
- Kotlin:
  - `MailItem` gains `itemId, doneCommit, kind, budget, fragIndex, fragCount, active, activeSinceMs, lastProgressMs`.
  - `fun acceptDone(itemId: ByteArray, secret: ByteArray): Boolean`
  - `fun doneToSpread(nowMs: Long): List<ByteArray>`: 24 B records, for 10 min each.
  - Index entry v3: `itemId 8 | tag 4 | size u32 | hops u8 | remainingMin u16 | kind u8 | fragIndex u8 | fragCount u8 | flags u8` = 25 B.
  - The beacon `ver` byte's high bits become flags: bit 7 = courier items, bit 6 = connectionless capable.

- [ ] **Step 1: Write the failing tests.**

```kotlin
@Test fun `done with the right secret drops the item and refuses it later`() { val (item, secret) = itemWithSecret(); mb.add(item); assertTrue(mb.acceptDone(item.itemId, secret)); assertNull(mb.find(item.itemId)); assertFalse(mb.add(item)) }
@Test fun `wrong secret is ignored`() { val (item, _) = itemWithSecret(); mb.add(item); assertFalse(mb.acceptDone(item.itemId, ByteArray(16))); assertNotNull(mb.find(item.itemId)) }
@Test fun `duty ends after 2 h`() { addActive(); clock += 7_200_001; mb.tick(); assertFalse(mb.find(id)!!.active) }
@Test fun `no request for 30 min makes an item passive`() { addActive(); clock += 1_800_001; mb.tick(); assertFalse(mb.find(id)!!.active) }
@Test fun `a peer request counts as progress`() { addActive(); clock += 1_700_000; mb.onRequested(id); clock += 200_000; mb.tick(); assertTrue(mb.find(id)!!.active) }
@Test fun `beacon has only active tags but index lists passive items too`() { /* … */ }
@Test fun `index carries remaining minutes, not absolute time`() { /* parseIndex(index(entries)).remainingMin == expected */ }
@Test fun `done record spreads for 10 min`() { mb.acceptDone(id, secret); assertEquals(1, mb.doneToSpread(clock).size); clock += 600_001; assertTrue(mb.doneToSpread(clock).isEmpty()) }
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement:
  - The legacy beacon keeps its layout. Flags move into the high bits of `ver`, and the version becomes 3.
  - v2 beacons from un-updated phones are still parsed.
  - `ChatGatt` serves DONE records after the INDEX entries, with record type marker `0xD0`.
- [ ] **Step 4:** Run `ChatMailboxTest` and `MeshRadioTest`. Expected: PASS. **Checkpoint.**

### Task 25: Dart v3 sealing: DONE secret, Ed25519 and fragments

**Files:**
- Create: `lib/features/chat/transport/fragments.dart`
- Modify:
  - `lib/features/chat/crypto/chat_identity.dart`: an Ed25519 pair in the vault, published with x25519 via `PUT /mesh/identity {x25519_pub, ed25519_pub}`
  - `lib/features/chat/crypto/chat_crypto.dart`
  - `lib/features/chat/transport/mesh_transport.dart`
  - `Backend/server/routers/mesh.py` and `server/db.py` (`ed25519_pub` column)
- Test: `test/features/chat/fragments_test.dart`, `test/chat/chat_crypto_test.dart`, `test/features/chat/mesh_transport_test.dart`

**Interfaces:**
- `class FragmentSplitter { static List<Uint8List> split(Uint8List sealed, {int max = 8192}); }`
- `class FragmentAssembler { FragmentAssembler({DateTime Function()? now, int maxMessages = 16, int maxBytes = 2 << 20, Duration timeout = const Duration(minutes: 30)}); Uint8List? add(String itemId, int index, int count, Uint8List part); }`
- `ChatCrypto.sign(SimpleKeyPair k, List<int> msg) → Future<Uint8List>`
- `ChatCrypto.verify(String pubB64, List<int> msg, List<int> sig) → Future<bool>`
- The signed bytes are `utf8(messageId | conversationId | sha256(content) hex | createdAtMs)`.
- The packed body v3 is a JSON map: `{v:3, id, conv, sender, kind, body|media, created_at, done: b64(secret16), sig: b64}`.
- **Creates** `enum WaitReason { noKey, bluetoothOff, needsAppOrProtection, tooBig }` in `chat_models.dart`, and `SendOutcome.waitForNetwork` carries a `WaitReason`. Task 31 adds the UI and the remaining reasons' detection.

- [ ] **Step 1: Write the failing tests.**

```dart
test('96 KiB splits into 12 fragments', () => expect(FragmentSplitter.split(Uint8List(96 * 1024)).length, 12));
test('reassembles in any order', () { /* add fragments shuffled → original bytes */ });
test('drops a message idle for 30 min', () { /* add 1 of 3, advance 31 min, add rest → null */ });
test('refuses a 17th message in progress', () { /* … */ });
test('signature verifies and tampering fails', () async { /* sign → verify true; flip a byte → false */ });
test('message over 96 KiB waits with reason tooBig', () async { /* SendOutcome.waitForNetwork, reason WaitReason.tooBig */ });
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. `doneCommit` = `sha256(secret)[0..8]`, sent in the meta. Queue fragments with `ChatItemMeta(fragIndex, fragCount)`.
- [ ] **Step 4:** Run, plus the backend `test_mesh_api.py` for the new column. Expected: PASS. **Checkpoint.**

### Task 26: Have-set, half rule and DONE issuance (Dart)

**Files:**
- Create: `lib/features/chat/relay/relay_duty.dart`, `lib/features/chat/relay/relay_tracker.dart`
- Modify: `lib/features/chat/chat_session.dart` (acks carry have bitmaps; drain feeds the tracker), `lib/features/chat/data/chat_db.dart` (table `relay_have(message_id, conversation_id, have_bits, remaining_at_receipt, is_sender, item_ids)`)
- Test: `test/features/chat/relay/relay_duty_test.dart`, `test/features/chat/relay/relay_sim_test.dart`

**Interfaces:**
- `class HaveSet { HaveSet(this.members); final List<String> members; Uint8List bits; void add(String id); void merge(Uint8List other); Set<String> get have; }`
  - `members` is sorted. Bits are LSB-first in member order; more than 64 members switches to a u16 index list.
- `class RelayDutyPolicy`:
  - `static bool onDuty({required Set<String> recipients, required Set<String> have, required Set<String>? remainingAtReceipt, required bool isSender})`
  - `static bool complete(Set<String> recipients, Set<String> have)`
- `class RelayTracker`:
  - `Future<void> onSent(ChatMessage m, List<String> itemIds, Uint8List doneSecret)`
  - `Future<void> onReceived(ChatMessage m, Set<String> haveFromSender)`
  - `Future<void> onAck(String conv, String messageId, Uint8List bits)`
  - `Future<void> onServerReceipts(String messageId, Set<String> have)`
  - Each of these calls `port.setChatDuty(...)` and `port.publishDone(...)` as needed.

- [ ] **Step 1: Write the failing tests.**

```dart
test('sender stops when half of 4 have it', () { expect(RelayDutyPolicy.onDuty(recipients: r4, have: {'s','a'}, remainingAtReceipt: null, isSender: true), isTrue);
  expect(RelayDutyPolicy.onDuty(recipients: r4, have: {'s','a','b'}, remainingAtReceipt: null, isSender: true), isFalse); });
test('recipient with remaining c,d stops when one of them has it', () { expect(RelayDutyPolicy.onDuty(recipients: r4, have: {'a','b','c'}, remainingAtReceipt: {'c','d'}, isSender: false), isFalse); });
test('the last one relays until the last person has it', () { expect(RelayDutyPolicy.onDuty(recipients: r4, have: {'a','b','c'}, remainingAtReceipt: {'d'}, isSender: false), isTrue); });
test('complete when everyone has it', () => expect(RelayDutyPolicy.complete(r4, {'a','b','c','d'}), isTrue));
test('have bits merge', () { /* a.merge(b.bits).have == union */ });
```

**Simulator:** `relay_sim_test.dart` runs N members (2, 5, 10, 30) with Poisson encounters (λ = 6 per hour per pair) for 24 simulated hours, using `RelayDutyPolicy` with DONE. It asserts:
- delivery ratio ≥ 0.95
- mean on-duty minutes per phone ≤ 120
- every holder stops within one encounter after DONE

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Acks carry `{msgId: b64(bits)}` for up to 8 messages.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 27: `/chat/relay` and gateway upload

**Files:**
- Modify: `Backend/server/routers/chat.py`, `lib/features/chat/transport/online_transport.dart` (`relay(...)`), `lib/features/chat/chat_session.dart` (when the route is internet, upload mesh-origin messages not yet confirmed; merge receipts)
- Test: `Backend/test/test_chat_relay.py`, `test/features/chat/chat_session_test.dart`

**Interfaces:**
- `POST /chat/relay` takes body `{conversation_id, id, sender_id, kind, body, created_at, content_sha256, signature}`.
- It returns `{"message": message_json, "have": [member_id, …]}`.
- Errors: 403 if the uploader isn't a member; 403 if the signature is bad; 422 for a missing sender key.
- `OnlineChatApi.relay(ChatMessage m, String signatureB64) → Future<Set<String>>`.

- [ ] **Step 1: Write the failing tests.**

```python
async def test_valid_relay_is_stored_as_sender(world): ...  # B uploads A's signed message → GET messages shows sender A, origin "mesh"
async def test_bad_signature_403(world): ...
async def test_non_member_uploader_403(world): ...
async def test_duplicate_returns_existing(world): ...
async def test_have_lists_members_with_receipts(world): ...
```

Dart: `gateway uploads each mesh-received message once when back online`.
- [ ] **Step 2:** Run (backend in Docker; Dart locally). Expected: FAIL.
- [ ] **Step 3:** Implement:
  - Verify with PyNaCl (`nacl.signing.VerifyKey`) on the same signed bytes as Task 25.
  - Reuse `service.fan_out`.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 28: `AirtimeScheduler` and `NeighbourWatch` (native)

**Files:**
- Create: `mesh/AirtimeScheduler.kt`, `mesh/NeighbourWatch.kt`
- Modify: `mesh/AdPlanner.kt`, `mesh/MeshRuntime.kt` (`refreshRadios` every 3 s while anything is on duty)
- Test: `mesh/AirtimeSchedulerTest.kt`, `mesh/NeighbourWatchTest.kt`

**Interfaces:**
- `data class AirItem(val id: String, val base: Int, val createdMs: Long)`
- `class AirtimeScheduler(private val now: () -> Long) { fun set(items: List<AirItem>); fun next(): String? }`
  - Weight = `base × (if (now − createdMs < 120_000) 4 else 1)`.
  - Deficit round-robin with a guard of 4.
- `class NeighbourWatch(private val now: () -> Long) { fun heard(beaconId: Int); val idle: Boolean; fun burstUntilMs(): Long; val crowd: Boolean }`
  - `idle`: nothing heard for 10 min.
  - Burst: a new id gives 30 s.
  - `crowd`: ≥ 20 distinct ids in 60 s.

- [ ] **Step 1: Write the failing tests.**

```kotlin
@Test fun `fresh chat beats an older own SOS 2 to 1`() { clock = 300_000; s.set(listOf(AirItem("sos", 4, 0), AirItem("chat", 2, 300_000))); val picks = (1..9).map { s.next() }; assertEquals(6, picks.count { it == "chat" }) }
@Test fun `after the boost the SOS leads 2 to 1`() { /* clock += 121_000 → over 9 slots sos 6 */ }
@Test fun `fresh SOS over older chat gives S S S C`() { /* picks == [sos,sos,sos,chat,sos,sos,sos,chat] */ }
@Test fun `no item waits more than 4 slots`() { /* 1,000 random item sets, 40 slots each → max gap ≤ 4 */ }
@Test fun `idle after 10 min, burst on a new phone, crowd at 20 per minute`() { /* … */ }
```

- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement and wire:
  - **One advertising set** (from `AdCaps.maxSets`): `next()` picks the slot owner each 3 s.
  - **More sets:** SOS gets its own set; the beacon's tags are chosen by weight.
  - **NeighbourWatch** sets the scan and advertise modes per Global Constraints.
  - **During a GATT transfer:** scanning drops to LOW_POWER and returns afterwards.
  - **Radio overlay** (debug builds, `devFlags.radioOverlay`):
    - `MeshInfo` gains `slots: List<String>` (the last 8 picks) and `dutyItems: Int`.
    - A small Dart overlay (`lib/features/dev/radio_overlay.dart`) polls `getMeshState()` every 3 s and shows slots, items, have-set counts and DONEs.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 29: Live location and presence items

**Files:**
- Create: `lib/features/chat/relay/presence.dart`, `lib/features/chat/relay/live_location_items.dart`
- Modify: `lib/features/groups/proximity_monitor.dart`, `pigeon/messages.dart`, `mesh/MeshRuntime.kt` (`setPresenceTags(List<Uint8List>)` puts the own tag in a beacon slot when offline and proximity is on; heard tags → `CoreEventType.presence` with `tag`, `rssi`)
- Test: `test/features/chat/relay/presence_test.dart`, `test/features/groups/proximity_monitor_test.dart`

**Interfaces:**
- `Uint8List presenceTag(List<int> groupKey, String memberId, int window)`: HMAC-SHA256 over `"presence|$memberId|$window"`, first 4 bytes.
- `int presenceWindow(DateTime utc) => utc.millisecondsSinceEpoch ~/ 900000`.
- `String? whoIs(Uint8List tag, Map<String, List<int>> groupKeys, List<String> members, DateTime now)` checks windows `w-1, w, w+1`.
- Live location item: sealed `{v:3, type:'loc', sender, seq, lat, lon, acc, t}`, TTL 15 min, hops 3. A newer `seq` from the same sender replaces the older one.

- [ ] **Step 1: Write the failing tests.**
  - `tag is stable within a window and changes across windows`
  - `tags differ per member`
  - `presence accepts the neighbouring window`
  - `hearing a member cancels lost contact`
  - `newer live location from a sender replaces the older`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. RSSI to a rough band: > −70 → "very near", −70 to −85 → "near", below that → "in range".
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

*Revised 2026-12-09 (spec §5.22 "Next"): the carousel is a first path for items of 200 bytes or less, not only a fallback. Each small item rides the carousel and stays in the mailbox for GATT.*

### Task 30: Connectionless fallback

**Files:**
- Create: `chat/Carousel.kt`
- Modify: `mesh/MeshAdvertiser.kt` (an extended set for the carousel), `mesh/MeshScanner.kt` (`setLegacy(false)` when extended scanning is supported), `chat/ChatGatt.kt` (per-peer failure count), `mesh/MeshRuntime.kt` (route small items to the carousel when the rules in §5.3.8 or `devFlags.connectionlessOnly` apply)
- Test: `chat/CarouselTest.kt`

**Interfaces:**
- `class Carousel(private val now: () -> Long) { fun offer(item: MailItem): Boolean; fun current(): ByteArray?; fun drop(itemId: ByteArray); fun tick() }`
  - `offer` rejects items over 200 B.
  - Each item stays 10 min.
  - `current()` rotates every 3 s.

- [ ] **Step 1: Write the failing tests.**
  - `rejects items over 200 B`
  - `drops after 10 min`
  - `rotates every 3 s`
  - `done removes the item`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
  - Received carousel frames go through the same inbox path as GATT items.
  - On phones with extended advertising, the carousel set also carries `ChatMailbox.doneToSpread()` records, so DONE reaches phones that never connect.
  - Heard DONE records call `acceptDone`.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 30a: A live link while the chat is on screen (spec §5.22 "Next")

*Added 2026-12-09 from the research (BitChat keeps links open).*
- Modify: `chat/ChatGatt.kt`, `mesh/MeshRuntime.kt`.
- After a clean fetch, while `setChatOnScreen(true)`, the fetcher keeps the connection and subscribes to an INDEX_CHANGED notification. The server notifies it when its index changes, and the fetcher reads the index and fetches over the same link.
- The link closes when the chat leaves the screen, after 2 min with no traffic, or on any error.
- **Verify** on the phones: with both chats open, the second and later messages arrive in under 300 ms (log timestamps).

### Task 31: Waiting reasons and proactive key sync

**Files:**
- Modify: `lib/features/chat/data/chat_models.dart` (`enum WaitReason { noKey, bluetoothOff, needsAppOrProtection, tooBig }`; `ChatMessage.waitReason`), `transport/mesh_transport.dart`, the chat bubble status widget, `lib/features/chat/chat_session.dart` (`MeshKeysSync.sync()` on route → internet and on group change)
- Test: `test/features/chat/mesh_transport_test.dart`, `test/features/chat/ui/chat_screens_test.dart`

**Expected copy:**
| Reason | Text |
|---|---|
| `noKey` | "Waiting · open Saarthi once with internet to unlock nearby delivery" |
| `bluetoothOff` | "Waiting · Bluetooth is off", with a Turn on action |
| `needsAppOrProtection` | "Waiting · nearby delivery needs Saarthi open or protection on" |
| Bluetooth in flight | "Nearby · carried by N phones" |

- [ ] **Step 1: Write the failing tests.**
  - `no key gives the noKey reason`
  - `platform error radio-unavailable gives needsAppOrProtection`
  - `bubble shows the Bluetooth-off line and Turn on`
  - Plus any cause recorded in Task 5.
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

---

## Phase 6 — Courier mode

### Task 32: Courier mode

**Files:**
- Create: `chat/Courier.kt`
- Modify: `chat/ChatMailbox.kt` (store couriered items separately), `chat/ChatGatt.kt` (fetch from courier-bit beacons when `devFlags.courierMode`)
- Test: `chat/CourierTest.kt`

**Interfaces:**
- `object Courier`:
  - `fun split(budget: Int): Pair<Int, Int>`: given away = ⌊b/2⌋, kept = ⌈b/2⌉.
  - `fun mayTake(item: IndexEntry, stats: CourierStats, nowMs: Long): Boolean`
  - `fun mayHandTo(budget: Int, peerIsMember: Boolean): Boolean`: true when budget > 1, or when the peer is a member.
- `class CourierStats { var storedBytes: Long; var storedItems: Int; var sessionTaken: Int; val hourTaken: ArrayDeque<Long> }`

- [ ] **Step 1: Write the failing tests.**
  - `budget 8 hands over 4 and keeps 4`
  - `budget 1 only delivers to members`
  - `caps: item over 24 KiB, 2 MiB store, 100 items, 16 per session, 64 per hour`
  - `oldest dropped when full`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement. Members-only remains the default; courier code runs only when the flag is on.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

---

## Phase 7 — Hardening and device verification

### Task 33: Recents, OEM killers, watchdog, battery leak

**Files:**
- Modify:
  - `guardian/GuardianService.kt`: `onTaskRemoved` does nothing to the service
  - `guardian/GuardianWatchdogWorker.kt`: restart via exact alarm when `canScheduleExactAlarms()`, else post "Protection paused · tap to resume"
  - `lib/features/onboarding/protection_setup_screen.dart`: OEM step
  - the `battery_plus` listener owner (find with `grep -rn "onBatteryStateChanged" lib`): cancel the subscription
- Create: `lib/features/onboarding/oem_background.dart`
- Test: `guardian/GuardianStartPolicyTest.kt`, `test/features/onboarding/oem_background_test.dart`

**Interfaces:**
- `List<AndroidIntent> oemBackgroundIntents(String manufacturer)`:
  - xiaomi/poco/redmi: MIUI autostart `com.miui.securitycenter/com.miui.permcenter.autostart.AutoStartManagementActivity`, then battery saver for the app.
  - oppo/realme/oneplus: `com.coloros.safecenter/.startupapp.StartupAppListActivity`, with fallbacks.
  - All lists end with app details.

- [ ] **Step 1: Write the failing tests.**
  - `poco gets MIUI autostart first`
  - `realme gets ColorOS startup first`
  - `unknown gets app details`
  - `watchdog restarts when protection should be on and the service is gone`
- [ ] **Step 2:** Run. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS. **Checkpoint.**

### Task 34: Two-phone verification and battery

**Files:** results go to `C:\Users\swapn\AppData\Local\Temp\claude\s\271071409637\scratchpad\device-runs.md`, with screenshots alongside.

Steps (spec §5.11). Each step lists its pass criteria; capture the logs with `adb logcat -v time`.

- [ ] **Run 1:** direct message both ways with both phones on Act offline. Delivered, acks merge, DONE stops both: no item in `dumpsys bluetooth_manager` advertising after DONE.
- [ ] **Run 2:** SOS on A with A on Act offline and B online. B uploads and gets ACK; both stop within 1 min.
- [ ] **Run 3:** SOS with A online. No Saarthi advertiser in A's `dumpsys bluetooth_manager`.
- [ ] **Run 4:** cancel after an offline SOS. Advertising ends within 10 min (or earlier with an ack and an echo).
- [ ] **Run 5:** swipe the app from recents on both phones. Service and advertising are still alive 10 min later (`dumpsys activity services com.example.untitled4`).
- [ ] **Run 6:** Location off. Notification mode LOCATION_OFF within 2 s; the safety card chip changes.
- [ ] **Run 7:** cell estimate at the desk. Its circle contains a GPS fix taken once (precise-once button).
- [ ] **Run 8:** 1 h offline idle on the Poco. `dumpsys batterystats --charged com.example.untitled4` gives an estimate ≤ 1 %/h extra.
- [ ] **Run 9:** presence. Both phones in one group, Act offline. Each shows the other as near within 30 s.
- [ ] **Run 10:** connectionless only. A short text arrives within 1 min.
- [ ] **Final:** report to the user, with screenshots of the notification collapsed and expanded, plus the safety card chips, for UI review.
