# Saarthi App Overhaul Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the 8–10-month-old "Rakshatra" Flutter app into **Saarthi** — a reliable, battery-light tourist-safety companion whose background guardian, offline Bluetooth SOS mesh, on-device AI, chat and notifications actually work — with only the backend changes the app needs.

**Architecture:** A local Flutter plugin (`packages/saarthi_core`, Kotlin) owns everything that must survive the app being closed: a foreground "Guardian" service with a rich notification, movement-aware safety-score refresh (cell tower / activity / significant-motion, GPS never), and the BLE SOS mesh (compact encrypted packets, store-and-forward, cancel/ack chains, GATT chat mailbox). The Flutter app is the UI plus online features (REST, SSE, FCM), on-device AI through `flutter_edge_ai`, and chat. The backend (FastAPI) gets: invite fix, Gemini fallback router, FCM token endpoint, mesh keys + relay endpoints, chat endpoints.

**Tech Stack:** Flutter 3.50.1 / Dart 3.14, Riverpod 3, go_router 18, flutter_edge_ai 2.8 (+litertlm 1.22, mediapipe 1.3, llama 0.2, builtin_ai 0.4, rag 1.3, sqlite 2.3, embeddings 2.3), background_downloader 9.6, firebase_messaging 17, flutter_local_notifications 23, google_maps_flutter 2.20, cryptography 2.9, skeletonizer 3, animations 3, flutter_animate 4.5, record 7, audioplayers 6.8; Kotlin (AGP 9.1.1, Kotlin 2.4.10) with play-services-location; FastAPI + SQLAlchemy async + Redis + Firebase Admin.

**Spec:** The "Design" section below is the spec (the user's two requirement lists + research findings, condensed). Source requirements: conversation of 2026-12-02.

## Global Constraints

- App visible name everywhere: **Saarthi**; assistant name: **Saarthi**. Android `applicationId`/namespace stays `com.example.untitled4` (Firebase app is registered to it). Dart package name stays `tourist_safety`.
- Firebase config: `C:\Users\swapn\Downloads\google-services (4).json` → `android/app/google-services.json` (project `idyllic-pottery-443408-u8`, same as backend Admin SDK).
- Android: `minSdk 26`, `compileSdk 36`, `targetSdk 36`, ABIs `arm64-v8a` + `x86_64` only (llama.cpp & LiteRT-LM ship no armeabi-v7a).
- LiteRT-LM (`.litertlm`) only on API ≥ 30; API 26–29 use MediaPipe `.task` models.
- GPS (high accuracy) is used ONLY on map screens (map, live tracking) and during an active own SOS. Everywhere else: cached estimate from Guardian (cell/Wi-Fi network location, never GPS).
- No emojis in app UI strings (allowed only inside chatbot/AI output and user messages).
- Secrets never in git-tracked files: HF token in `Frontend/tourist_safety/secrets.json` (gitignored, `--dart-define-from-file`); Gemini key in `Backend/.env.local` (gitignored, compose `env_file` with `required: false`). HF token sent ONLY for `gated` artifacts.
- No git commits unless the user asks (harness rule) — the "Commit" steps of the skill are replaced by "Checkpoint" (analyze + build green).
- Every phase ends with: `flutter analyze` → 0 errors, `flutter build apk --debug --target-platform android-arm64 --dart-define-from-file=secrets.json` → success, install on the USB phone (Poco X3, Android 12/API 31, SM7150, 6 GB) and a logcat crash check.

## Review Focus

1. **App killed/swiped while Guardian runs** — service, scanner and notification must keep running; notification buttons must work with the UI process dead. Test: Task 3.6 swipe-away check via `adb shell dumpsys activity services`.
2. **Offline everywhere** — no "Reconnecting…" spam, SSE paused while offline, app usable from cache, score shows "offline estimate". Test: Task 1.4 connectivity unit test + Task 7.6 airplane-mode device check.
3. **Expired/invalid HF token or gated repo without access** — public models must still download; gated ones fail with a clear "needs access" message. Test: Task 4.3 `download_policy_test.dart`.
4. **Forged / replayed mesh STOP packets** — a cancel without the right chain secret must never stop an SOS. Test: Task 5.1 `MeshCodecTest.rejectsForgedCancel` + Python `test_mesh_codec.py::test_forged_cancel_rejected`.
5. **Mixed `Services/` vs `services/` imports** — duplicate singleton instances. Test: Task 0.1 grep check returns nothing.

---

## Design

### D1. Root causes found (fix list)
| # | Finding | Fix (task) |
|---|---|---|
| 1 | Expired HF token sent as `Authorization` on every download → even public models 401 | token only for gated artifacts, new token (4.3) |
| 2 | App used Firebase project `rakshatra-f1bb7`, backend sends from `idyllic-pottery-443408-u8` → no push ever arrived; token refresh never sent; foreground messages dropped; taps ignored | new google-services.json (0.2), FCM service + `PUT /auth/fcm-token` (2.3, 1.5) |
| 3 | Group invite 500: async lazy-load `membership.group.name` (MissingGreenlet) | explicit select (2.1) |
| 4 | Online chatbot hard-wired to `gemini-2.0-flash-001`/`gemini-2.5-flash` with hardcoded key | Gemini fallback router (2.2) |
| 5 | Guardian/foreground service: all work in UI isolate, task handler empty, high-accuracy GPS every 10 m, no buttons, boot restart does nothing | native Guardian service (3.x) |
| 6 | BLE lives in MainActivity (dies with UI), LOW_LATENCY/HIGH power 24/7, 20-byte cleartext, 6-char user id, one SOS at a time, relay stops scanning, resolved sent at 0,0 | native mesh (5.x) |
| 7 | Battery "18%" hardcoded, RAM guessed from feature flags, storage fixed 10 GB, battery 100/85 placeholders | native device stats (3.2) |
| 8 | GPS used in 11 files | Global constraint + 3.5, 7.x |
| 9 | 9 permissions requested at once in `main()` incl. background location (Android ignores) | permission orchestrator (3.7) |
| 10 | Auth check does DNS lookup + server round-trip before first screen | local-first bootstrap (1.3) |
| 11 | `lib/Services` imported as both `Services/` and `services/` → two copies of every singleton (score "--" etc.) | normalize (0.1) |
| 12 | SSE reconnects forever offline, red "Reconnecting" pill | connectivity-aware SSE + offline theme (1.4) |
| 13 | `flutter_markdown` discontinued; places SDK pinned via overrides; flutter_gemma discontinued | upgrades (0.3, 4.x) |
| 14 | Server-side VDB generation broken (Flutter path missing in container) | on-device embedding only (4.6) |

### D2. Guardian native service (`packages/saarthi_core`)
- Android `Service` `GuardianService`, `foregroundServiceType="connectedDevice|location"` (types applied at runtime only if their permission is granted; never `dataSync`). `START_STICKY`; restarted by `BootReceiver` (BOOT_COMPLETED, MY_PACKAGE_REPLACED) and a 15-min `WorkManager` watchdog (`GuardianWatchdogWorker`) that restarts it only if the user left it enabled and FGS start is allowed (battery-optimization exempt or visible).
- Notification channel `saarthi_guardian` (IMPORTANCE_LOW, silent, no badge). Collapsed: title `Safety 82 · Low risk`, text `Updated 3 min ago · Watching for SOS from your group`. Expanded: `DecoratedCustomViewStyle` RemoteViews: score ring (ProgressBar), risk label, top reason, scanner line (`Watching for SOS from your group · also relays for people nearby`), last update. Actions: **Refresh** (`ACTION_REFRESH`), **Pause scanner / Resume scanner** (`ACTION_TOGGLE_SCANNER`), **Stop** (`ACTION_STOP`). Content tap → `saarthi://home`.
- Persistent prefs (`SharedPreferences "saarthi_core"`): `baseUrl`, `authToken`, `userId`, `meshId`, `meshKey`, `releaseKey`, `guardianEnabled`, `scannerEnabled`, tracking prefs, last score JSON, learned cell map (≤ 2,000 entries LRU).
- **Movement-aware refresh (WIMT-style):** signals → serving cell change (`TelephonyCallback.CellInfoListener` API 31+, `PhoneStateListener` below), activity transitions (`ActivityRecognition` WALKING/RUNNING/ON_BICYCLE/IN_VEHICLE/STILL enter/exit), `TYPE_SIGNIFICANT_MOTION` trigger. Estimate position: learned cell map (cell key → lat/lon/acc) else `FusedLocationProviderClient.getCurrentLocation(PRIORITY_BALANCED_POWER_ACCURACY)` (network, no GPS), rate-limited (≥ 120 s in vehicle, ≥ 300 s otherwise). Every network fix teaches the cell map.
- **Decision function** `ScorePolicy.decide(state): Decision` (pure, unit-tested):
  - distance threshold D: score ≥ 75 → 1000 m; 50–74 → 500 m; < 50 → 250 m; × `distanceMultiplier` (Battery saver 2.0, Balanced 1.0, Precise 0.5).
  - staleness T: ≥ 75 → 60 min; 50–74 → 30 min; < 50 → 15 min; × 2 when STILL ≥ 10 min; × `stalenessMultiplier`.
  - FETCH when: no score; displacement > D (estimate accuracy ≤ 2·D, else ESTIMATE first); age > T; sunrise/sunset boundary crossed since last score (NOAA approximation); user Refresh.
  - offline → OFFLINE_ESTIMATE: `80 − Σ zone penalties (inside: severity·40, within 500 m: severity·15) − 10 at night − 5 if battery < 15 %`, clamped 0–100, `source="offline"`.
- Score fetch: `POST {baseUrl}/safety-scores/calculate {latitude, longitude}` with `Authorization: Bearer`, `ngrok-skip-browser-warning: true`, 15 s timeout; stores `{score, risk, updatedAt, source:"online", lat, lon, accuracy, reasons[≤5], areaName?}`.
- Device stats via `ActivityManager.MemoryInfo`, `StatFs(filesDir)`, `BatteryManager`, `Build`, `BluetoothAdapter.isLeExtendedAdvertisingSupported/isLeCodedPhySupported/leMaximumAdvertisingDataLength`.

### D3. Saarthi mesh protocol v1 (Kotlin + Python share test vectors)
- Transport: manufacturer data, company id `0xFFFF`, frame byte 0 = `0b10101` magic (high 5 bits) | type (low 3 bits). Types: `0 BEACON, 1 SOS, 2 STOP, 3 BUNDLE`. Scan filter: manufacturer `0xFFFF`, data `[0xA8]`, mask `[0xF8]`.
- **SOS record (27 bytes, fits legacy):** `[0] magic|1` `[1] hop(4b)|ver(4b)=1` `[2..5] sid` `[6..11] c0` `[12..14] meshId` `[15..16] minutes mod 65536` `[17..22] enc(lat24,lon24)` `[23] enc(kind4|battery4)` `[24..26] mic`.
  - `lat24 = round((lat+90)/180·(2^24−1))`, `lon24 = round((lon+180)/360·(2^24−1))`; battery bucket `round(pct/100·15)`; kind `0 GENERAL,1 MEDICAL,2 ACCIDENT,3 HARASSMENT,4 LOST,5 FIRE,6 DISASTER`.
  - Keys: `encKey = HMAC256(meshKey,"saarthi/enc/v1")[0:16]`, `macKey = HMAC256(meshKey,"saarthi/mac/v1")`. Cipher AES-128-CTR, IV = `sid‖minutes‖meshId‖type‖0x000000000000` (16 B). `mic = HMAC256(macKey, frame[0..16] with byte1 high nibble zeroed ‖ ciphertext)[0:3]`.
  - Time reconstruct: largest `t ≤ now+5 min` with `t mod 65536 == m`.
- **Release chain** (only user + backend know `releaseKey`): `s3 = HMAC256(releaseKey,"saarthi/release/v1"‖sid)[0:8]`, `s2 = SHA256(s3)[0:8]`, `s1 = SHA256(s2)[0:8]`, `c0 = SHA256(s1)[0:6]`.
- **STOP record (14 bytes):** `[0] magic|2` `[1] hop|subtype` (`1 ACK` reveals s1 — backend got the SOS; `2 CANCEL` reveals s2 — owner cancelled; `3 CANCEL_ACK` reveals s3 — backend got the cancel) `[2..5] sid` `[6..13] secret`. Verify by hashing forward to `c0`.
- **BUNDLE (extended adv only):** `[0] magic|3` `[1] count` then records back to back; ≤ 245 bytes per set (no chaining) → **9 SOS records per extended advertisement**; up to 4 advertising sets (legacy 1M + extended 1M + extended Coded PHY when supported) → **one phone carries up to 64 SOS sessions**, rotating sets every 3 s when more than fit; priority: own > group members > newest > lowest hop.
- Lifecycle per node: NEW SOS → store, relay (hop+1 ≤ 15), upload when online (`POST /mesh/relay`, batched 5 s) → server returns secrets → node broadcasts ACK / CANCEL_ACK. ACK → SOS advertised at LOW_POWER until expiry (6 h). CANCEL → stop SOS, spread CANCEL (BALANCED) until CANCEL_ACK seen, 2 h, or the relay user taps "Stop relaying". CANCEL_ACK → spread LOW_POWER 30 min then forget. Unverifiable STOPs (SOS unknown) kept 2 h, verified retroactively.
- Radio: scanner LOW_POWER idle; BALANCED for 10 min after any SOS seen; LOW_LATENCY while the mesh screen is visible; ≤ 4 scan restarts / 30 s. Advertise only when there is something to send (own SOS LOW_LATENCY, relays BALANCED).
- Privacy: strangers relay but cannot read; group members get members' `meshKey` → see name + location + distance; strangers see "Someone nearby needs help" + RSSI distance bucket (near < 10 m / close < 30 m / around).
- **Chat mailbox (GATT, pull):** BEACON `[0] magic|0 [1] 0|ver [2..4] meshId [5] indexVersion [6] n [7..] n×4-byte conversation hints` (n ≤ 5, connectable legacy). Hint = `HMAC256(convKey,"hint"‖yyyyMMdd)[0:4]` (Dart pushes today+tomorrow). GATT service `5a410001-7361-6172-7468-690000000001`; chars: `INDEX 0002` (read: ≤ 50 × [msgId 8][hint 4][size 2]), `REQUEST 0003` (write msgId), `DATA 0004` (notify chunks ≤ MTU−3, `[seq 2][last 1][bytes]`). Envelope opaque to native (Dart encrypts). Max envelope 24 KB (voice ≤ 20 s). Items kept 24 h; peer sync cache keyed by (meshId, indexVersion).

### D4. Chat
- Conversations: one per group (`id = group_id`) + direct (`dm-<sorted ids hash>`) between users sharing a group. Messages: client UUID v7 `id` (idempotent), kinds `text|voice|ai|system`, `origin online|mesh|local_ai`.
- Transport rule `ChatTransportSelector.select(net)`: INTERNET when validated internet && (wifi || cellularLevel ≥ 2 || backendRtt < 2000 ms); else MESH (text + voice ≤ 20 s); MESH-sent messages are also uploaded when INTERNET returns (dedupe by id).
- Crypto (Dart, offline only): group → AES-GCM with `groupKey` (from backend); DM → AES-GCM with HKDF(X25519(myPriv, theirPub), "saarthi-dm-v1"). Identity X25519 keypair generated on device (flutter_secure_storage), public key uploaded.
- `@saarthi`: online → backend detects mention, replies asynchronously as sender `saarthi` (Gemini router, last 10 messages context), SSE event `chat_ai_status` pending/done/failed; offline → sender's device answers with the active local model, posts `origin=local_ai`; no model → system note "Saarthi will answer when you are back online".
- Voice: `record` AAC-LC 16 kHz mono 24 kbps online (≤ 2 min), Opus 12 kbps offline (≤ 20 s); playback `audioplayers` with waveform from recorded amplitudes.
- Home shows "Messages" section only when unread > 0 (max 3 conversations) → `/chat/:id`.

### D5. On-device AI
- Engines: `LiteRtLmEngine(thinkingTokenBudget: 512)` (API ≥ 30), MediaPipe engine, `LlamaEngineProvider()` (GGUF), built-in AI (Gemini Nano, when available). `FlutterEdgeAi.initialize` lazily on first AI use (not in `main()`).
- Model hub tabs: **For this phone** (catalog variants runnable here, est. RAM = size·1.2 + 300 MB ≤ 50 % total RAM, size + 300 MB ≤ free storage, NPU variant only if SoC matches) sorted by size ascending; **All models** (full catalog + MediaPipe list on API < 30, searchable by name/family, filters Vision/Audio/Thinking/Tools); **Search Hugging Face** (GGUF repos `api/models?search=q&filter=gguf&sort=downloads&limit=30`, files via `api/models/{repo}/tree/main`, sha256 from `lfs.oid`).
- Downloads: background_downloader Transfer API, `ParallelDownloadTask` (4 chunks) for > 200 MB else `DownloadTask`; `retries: 10` (exponential backoff), `allowPause: true`, `priority: 0` + RUN_USER_INITIATED_JOBS (UIDT on 14+), `stallTimeout: 30 s`, Wi-Fi-only when Data saver on; notification `Downloading {displayName}` / `{progress} · {networkSpeed} · {timeRemaining} left`. After download: SHA-256 verify → `installModel(modelType, fileType).fromFile(path).install()`. States: queued, waitingForNetwork, downloading, paused, verifying, installing, ready, failed(reason) with retry.
- Active model card: name, size, `activeBackend` (GPU/CPU/NPU), context, capabilities, status (not loaded/loading/ready/error).
- RAG: `flutter_edge_ai_rag` + `flutter_edge_ai_sqlite`, embedder `LiteRtEmbedders.embeddinggemma2Text270m.generic` (open, 0.16 GB), index per city at `<docs>/rag/<city>-v1.db`, profile `forActiveModel(namespace:'saarthi-kb')`.
- Assistant routing: online backend chatbot first (`/api/chatbot/chat`), local model when offline or backend fails; city context from Guardian estimate (no GPS).

### D6. Notifications & deep links
- Channels: `saarthi_guardian` (low), `saarthi_sos` (max, alarm sound, vibration), `saarthi_alerts` (high), `saarthi_chat` (high, MessagingStyle, grouped per conversation), `saarthi_downloads` (low), `saarthi_general` (default).
- Routes (go_router): `/home`, `/map`, `/groups`, `/groups/:id`, `/chat`, `/chat/:conversationId`, `/assistant`, `/sos`, `/sos/mesh/:sid`, `/alerts/:id`, `/models`, `/settings`, `/settings/storage`, `/settings/safety`, `/settings/permissions`, `/profile`, `/medical`. Scheme `saarthi://<route>`.
- FCM: backend sends `notification` + `data{type, route, ...}` with `android.notification.channel_id` and `tag`; app: background tap → `onMessageOpenedApp`/`getInitialMessage` → router; foreground → local notification (same channel/tag); token refresh → `PUT /auth/fcm-token`.

### D7. UI/UX
- Theme colours unchanged (AppColors). Bundled Inter font. Motion tokens: 150/250/400 ms, enter `easeOutCubic`, exit `easeInCubic`. Page push: SharedAxis horizontal; tabs: PageView swipe (disabled on Map page), haptic `selectionClick`.
- Floating top bar and bottom bar share horizontal margin 12 dp, radius 22 dp; top bar height 56 dp below status bar; bottom bar 68 dp. Scrims: bottom black alpha 0→0.85 over bar+24 dp+inset; top black 0.6→0 over status bar+72 dp (light theme alpha ×0.4).
- Keyboard: bottom bar hides instantly when `viewInsets.bottom > 0`, re-appears with 250 ms slide-up when keyboard closes. Chat/assistant input autofocus.
- Offline mode: top bar tinted `AppColors.offlineTint` + "Offline" chip; no error banners.
- Splash: Android 12+ `windowSplashScreenAnimatedIcon` AnimatedVectorDrawable (Saarthi shield mark, 900 ms); pre-12 static; Flutter first frame within one frame of auth-token read.
- SOS: hold 5 s (ring progress, waveform vibration 150 ms on/350 ms off with rising amplitude), release cancels; after send, 60 s undo window (big "I'm safe — cancel SOS" + notification action) without confirmation; after 60 s cancel asks confirmation.
- Home order: collapsing header (collapsed shows real score pill) → Live alerts (horizontal PageView, one 92 dp card per page, tap → `/alerts/:id`) → compact Safety card (tap expands actions Refresh/Pause/Details + factor list with skeleton) → Messages (only if unread) → Groups → Quick actions → Assistant → Medical records (last).
- Profile: photo pinned (no parallax lift, never under back button); Settings with working Safety & tracking (mode + advanced sliders), Emergency mesh, Notifications, Offline assistant, Storage & data (real usage, clear actions, data saver), Appearance, Permissions & battery (status + fix buttons incl. OEM autostart), About.
- Skeletonizer on every async section; per-section loading.

### D8. Backend additions (only what the app needs)
- `server/routers/groups.py` invite fix; `tourist_safety_chatbot/utils/llm_client.py` → `GeminiRouter` (REST via httpx, key `GEMINI_API_KEY`), chain: `gemini-3.8-flash`, `gemini-4-hydrogen`, `gemini-3.6-flash`, `gemini-3.5-flash-lite`, `gemini-3.1-flash-lite`, `gemma-4-31b-it`, `gemma-4-26b-a4b-it`; 429 → cooldown 60 s (RPM) or until 00:00 America/Los_Angeles when the error says per-day; 5xx/timeout → next model; Gemma models skip when prompt > 12 k tokens (16 k TPM).
- `PUT /auth/fcm-token`; `notifications.send_push_notification(token, title, body, data, channel_id, tag)`.
- Mesh: tables `mesh_identities(tourist_id PK, mesh_id UNIQUE int, mesh_key BLOB16, release_key BLOB16, x25519_pub VARCHAR(64), created_at)`, `group_keys(group_id PK, key BLOB16, version int, rotated_at)`; endpoints `GET /mesh/identity`, `PUT /mesh/identity {x25519_pub}`, `GET /mesh/peers` (per group: members [tourist_id, name, mesh_id, mesh_key b64, x25519_pub], group_key b64, version), `POST /mesh/relay {packets:[b64], relay_lat?, relay_lon?}` → `[{index, status, stop_b64?}]`.
- Chat: tables `chat_conversations`, `chat_participants`, `chat_messages`, `chat_media`; endpoints under `/chat` (list, direct create, messages page, send, read, media upload/download); fan-out Redis `tourist:{id}` event `chat_message` + FCM `type=chat`.

---

## Phase 0 — Foundations (app compiles on upgraded stack, renamed, new Firebase)

### Task 0.1: Normalize `lib/Services` → `lib/services`
**Files:** rename dir `lib/Services` → `lib/services` (two-step via `lib/_svc_tmp`); modify every `package:tourist_safety/Services/` import.
- [ ] Step 1: Rename dir in two steps; replace `package:tourist_safety/Services/` → `package:tourist_safety/services/` in `lib/` and `test/`.
- [ ] Step 2: Verify `grep -rn "tourist_safety/Services/" lib test` → no output.

### Task 0.2: Config, secrets, rename, Firebase
**Files:** `android/app/google-services.json` (replace), `secrets.json` (new, gitignored), `.gitignore`, `.env` (drop HUGGING_FACE_TOKEN), `android/app/src/main/AndroidManifest.xml` (label Saarthi), `lib/utils/constants.dart` (appName Saarthi), `Backend/.env.local` (new), `Backend/docker-compose.yml` (env_file `.env.local` required:false for backend/worker/scheduler), repo `.gitignore` (`Backend/.env.local`, `Frontend/tourist_safety/secrets.json`).
- [ ] Step 1: Copy Firebase file; create `secrets.json` `{"HUGGINGFACE_TOKEN":"hf_…"}`; Backend `.env.local` `GEMINI_API_KEY=AQ.…`.
- [ ] Step 2: Verify `git check-ignore Frontend/tourist_safety/secrets.json Backend/.env.local` prints both paths.

### Task 0.3: Dependency upgrade
**Files:** `pubspec.yaml`, `android/app/build.gradle.kts`, `android/gradle.properties`.
- Set `environment.sdk: ^3.12.0`; latest of all deps (pub outdated "Resolvable"); remove `location`, `flutter_background_service`, `flutter_foreground_task`, `eventflux`, `sqflite_common_ffi`, `args`, `flutter_markdown`, `dependency_overrides`; add `flutter_markdown_plus`, `go_router`, `app_links`, `skeletonizer`, `animations`, `flutter_animate`, `cryptography`, `cryptography_flutter`, `flutter_secure_storage`, `collection`; keep `flutter_gemma` until Phase 4. `minSdk = 26`, `abiFilters arm64-v8a, x86_64`.
- [ ] Step 1: `flutter pub get` resolves.
- [ ] Step 2: Fix compile errors from API changes (riverpod 3 `StateNotifier`→`Notifier`, notifications 23, firebase 17, file_picker 13, geocoding 5, record 7, camera 0.12, permission_handler 13, device_info_plus 13, package_info_plus 10).
- [ ] Step 3: Checkpoint (analyze 0 errors, debug arm64 build, install, launch, screenshot).

---

## Phase 1 — Design system & app shell

### Task 1.1: Theme tokens, motion, Inter font
**Files:** Create `lib/app/theme/tokens.dart` (`AppSpacing`, `AppRadii`, `AppMotion {short=150ms, medium=250ms, long=400ms}`), `lib/app/theme/app_theme.dart` (`ThemeData buildTheme(Brightness)` with `PageTransitionsTheme` SharedAxis), add `assets/fonts/Inter*.ttf`; modify `lib/utils/app_colors.dart` (`offlineTint`, `scrim`).

### Task 1.2: Router + deep links
**Files:** Create `lib/app/router.dart` (`GoRouter buildRouter(AuthState)` with D6 routes, `refreshListenable` auth), `lib/core/deeplinks/deep_link_service.dart` (`app_links` → `router.go`), manifest intent-filter `saarthi://`.
**Interfaces:** Produces `appRouter`, `DeepLinks.handle(Uri)`, `Routes.*` string constants.

### Task 1.3: Local-first bootstrap + fast start
**Files:** Rewrite `lib/main.dart` (binding, Firebase init, dotenv, `runApp` — nothing else awaited), create `lib/app/bootstrap.dart` (`Future<void> postFrameInit(WidgetRef)`: token validation, photo, FCM sync, SSE, Guardian ensure, mesh keys), `lib/app/app.dart` (`SaarthiApp`), android splash resources (`res/drawable/saarthi_splash_avd.xml`, `values-v31/styles.xml`).
- [ ] Verify: cold start to first Flutter frame < 1.5 s on device (`adb shell am start -W` TotalTime).

### Task 1.4: Connectivity + SSE client (offline-aware)
**Files:** Create `lib/core/net/connectivity_service.dart` (`NetState {online, validated, transport, cellularLevel, backendRttMs}` stream), `lib/core/net/sse_client.dart` (`SseClient.connect(url, headers) → Stream<SseEvent>`; pauses when offline; backoff 2s→60s with jitter); refit `lib/services/sse_manager.dart` onto it; remove red reconnect pill.
**Test:** `test/core/sse_parser_test.dart` — parses `event:`/`data:` multi-line, ignores comments `:`; `test/core/backoff_test.dart` — `Backoff.next()` sequence ≤ 60 s.

### Task 1.5: Shell — floating bars, scrims, swipe tabs, keyboard behaviour
**Files:** Rewrite `lib/main_screen.dart` → `MainShell` (PageView, `SaarthiBottomBar`, scrims), create `lib/app/shell/saarthi_bottom_bar.dart`, `lib/app/shell/saarthi_top_bar.dart` (shared `SaarthiTopBar(title, actions, offline)` used by every tab), `lib/app/shell/edge_scrims.dart`.
- [ ] Verify on device: keyboard open → bar gone in same frame; close → slides up.

---

## Phase 2 — Backend necessities

### Task 2.1: Invite fix
**Files:** `Backend/server/routers/groups.py` (`create_invite`, `accept_invite`: fetch `TouristGroup` by id instead of relationship access; audit other `.group.`/`.tourist.` lazy accesses).
- [ ] Verify: `POST /groups/{id}/invites` → 200 via curl with a tourist token; accept → 200.

### Task 2.2: Gemini router
**Files:** Create `Backend/tourist_safety_chatbot/utils/gemini_router.py` (`class GeminiRouter: generate(prompt:str, system:str|None=None, max_output_tokens:int=1024) -> str`), adapt `utils/llm_client.py` to delegate; test `Backend/test/test_gemini_router.py` (fake transport: 429-per-minute → next model & cooldown; 429-per-day → skipped until reset; all fail → raises `LLMUnavailable`).

### Task 2.3: FCM token + push payloads
**Files:** `Backend/server/routers/auth.py` (`PUT /auth/fcm-token {fcm_token}`), `Backend/server/notifications.py` (`send_push_notification(fcm_token, title, body, data:dict|None, channel_id:str='saarthi_general', tag:str|None)`).

### Task 2.4: Mesh identity, peers, relay
**Files:** `Backend/server/db.py` (models `MeshIdentity`, `GroupKey`), create `Backend/server/mesh/codec.py` (`decode_sos(frame:bytes, mesh_key:bytes, now_min:int) -> SosRecord`, `chain(release_key, sid) -> (s1,s2,s3,c0)`, `encode_stop(subtype, sid, secret) -> bytes`), `Backend/server/routers/mesh.py` (D8 endpoints; SOS → create/refresh MESH alert via existing alert model + publish dashboard SSE; CANCEL → revoke alert), test `Backend/test/test_mesh_codec.py` with vectors file `Backend/test/mesh_vectors.json` (shared with Kotlin).
**Test names:** `test_sos_roundtrip_vector`, `test_chain_vector`, `test_forged_cancel_rejected`, `test_bad_mic_rejected`.

### Task 2.5: Chat backend
**Files:** `Backend/server/db.py` (models `ChatConversation`, `ChatParticipant`, `ChatMessage`, `ChatMedia`), create `Backend/server/routers/chat.py`, `Backend/server/chat/saarthi_responder.py` (`async respond(conversation_id, trigger_message_id)`), register in `main.py`; media dir `/app/storage/chat_media`.
**Endpoints:** `GET /chat/conversations`, `POST /chat/conversations/direct {peer_id}`, `GET /chat/conversations/{id}/messages?before&limit=50`, `POST /chat/conversations/{id}/messages {id, kind, body?, media_id?, reply_to?, created_at, origin}`, `POST /chat/conversations/{id}/read {up_to}`, `POST /chat/media` (multipart ≤ 5 MB), `GET /chat/media/{id}`.
- [ ] Verify with curl as two tourists: send → other receives SSE `chat_message`; `@saarthi hi` → AI reply message within 30 s.

---

## Phase 3 — Guardian native core

### Task 3.1: Plugin scaffold + channels
**Files:** Create `packages/saarthi_core/` (pubspec plugin android `com.example.saarthi_core`/`SaarthiCorePlugin`), `android/build.gradle.kts` (play-services-location 21.x, work-runtime-ktx 2.10), Dart `lib/saarthi_core.dart` (`SaarthiCore` static API per D2/D3 method list), MethodChannel `saarthi_core/methods`, EventChannel `saarthi_core/events`.
**Interfaces (Dart):** `configure(CoreConfig)`, `startGuardian({bool scanner=true})`, `stopGuardian()`, `setScannerEnabled(bool)`, `getStatus() → GuardianStatus`, `getScore() → SafetyScoreSnapshot?`, `refreshScore() → SafetyScoreSnapshot?`, `getDeviceStats() → DeviceStats`, `getLastEstimate() → LocationEstimate?`, `setTrackingPrefs(TrackingPrefs)`, `setDangerZones(List<DangerZone>)`, `openSystemSettings(SystemSetting)`, `events → Stream<CoreEvent>`; mesh methods in Task 5.3.

### Task 3.2: Device stats
**Files:** `packages/saarthi_core/android/src/main/kotlin/.../DeviceStats.kt`; replace hardcoded values in `home_screen.dart`, `live_tracking_screen.dart`, `offline_llm_service.dart`/model hub.

### Task 3.3: ScorePolicy (pure) + tests
**Files:** `.../guardian/ScorePolicy.kt`, test `packages/saarthi_core/android/src/test/kotlin/.../ScorePolicyTest.kt`.
**Tests:** `fetchWhenNoScore`, `skipWhenMovedLessThanThreshold` (score 80, moved 600 m → NONE), `fetchWhenMovedBeyondRiskThreshold` (score 45, moved 300 m → FETCH), `estimateFirstWhenAccuracyPoor`, `stillDoublesStaleness` (score 80, age 90 min, still → NONE; age 121 → FETCH), `sunsetCrossingTriggersFetch`, `offlineGivesEstimate`.

### Task 3.4: Movement sensors + learned cell map
**Files:** `.../guardian/CellWatcher.kt`, `ActivityWatcher.kt` (+ `ActivityTransitionReceiver`), `MotionTrigger.kt`, `CellMap.kt` (LRU 2000, JSON in prefs), `LocationEstimator.kt`.

### Task 3.5: GuardianService + notification + actions + boot/watchdog
**Files:** `.../guardian/GuardianService.kt`, `GuardianNotification.kt`, `res/layout/guardian_notification_{small,big}.xml`, `BootReceiver.kt`, `GuardianWatchdogWorker.kt`, `ScoreClient.kt`; plugin `AndroidManifest.xml` (service types, receivers, permissions).
- [ ] Verify on device: start, swipe app away, `adb shell dumpsys activity services com.example.untitled4` shows `GuardianService` isForeground; tap Refresh/Pause/Stop via `adb shell cmd notification` / manual; logcat shows decision lines `ScorePolicy: FETCH reason=…`.

### Task 3.6: Dart integration
**Files:** Create `lib/features/guardian/guardian_providers.dart` (`guardianStatusProvider`, `safetyScoreProvider` StreamProvider seeded with `getScore()`), remove `lib/services/foreground_service_handler.dart`, `safety_score_manager.dart`, `lib/widgets/safety_service_control_widget.dart` usage; home & header read `safetyScoreProvider` (fixes "--").

### Task 3.7: Permission orchestrator + settings prompts
**Files:** Create `lib/core/permissions/permission_orchestrator.dart` (`Future<PermissionReport> ensure(Feature)`, version-aware: notifications ≥ 33, nearby ≥ 31 else location, activity ≥ 29, background location ≥ 29 via settings on ≥ 30, battery optimization, OEM autostart for Xiaomi/Redmi/POCO/Oppo/Realme/Vivo/OnePlus/Huawei/Honor/Samsung), `lib/features/onboarding/protection_setup_screen.dart`; remove `_requestStartupPermissions` from main.

---

## Phase 4 — On-device AI (flutter_edge_ai)

### Task 4.1: Replace flutter_gemma with flutter_edge_ai stack
**Files:** `pubspec.yaml` (remove flutter_gemma; add flutter_edge_ai, _litertlm, _mediapipe, _llama, _builtin_ai, _rag, _sqlite, _embeddings, _diagnostics + `hooks: user_defines`), create `lib/features/ai/engine/edge_ai_runtime.dart` (`EdgeAiRuntime.ensureInitialized()` single-flight, engines per API level, `hfToken` from `String.fromEnvironment('HUGGINGFACE_TOKEN')`).

### Task 4.2: Catalog + recommender
**Files:** `lib/features/ai/models/model_entry.dart` (`ModelEntry {id, displayName, family, variantId, sizeBytes, fileType, modelType, gated, sha256, url, caps, npuSoc?}`), `model_catalog_service.dart`, `model_recommender.dart` (`List<ModelEntry> recommend(List<ModelEntry>, DeviceStats)` sorted by size asc); test `test/ai/model_recommender_test.dart` (6 GB phone, API 31, SM7150 → includes qwen3-0.6b int4, excludes NPU variants & > 3 GB; ascending order).

### Task 4.3: Download manager
**Files:** `lib/features/ai/models/model_download_manager.dart` (`Stream<ModelDownloadState> watch(id)`, `start(ModelEntry)`, `pause/resume/cancel/retry(id)`), `download_policy.dart` (`Map<String,String> headersFor(ModelEntry, String? token)`; `bool useParallel(int sizeBytes)`); test `test/ai/download_policy_test.dart` (`publicModelGetsNoAuthHeader`, `gatedModelGetsBearer`, `parallelAbove200MB`); manifest `RUN_USER_INITIATED_JOBS`.

### Task 4.4: HF search
**Files:** `lib/features/ai/models/hf_search_service.dart` (`Future<List<HfRepo>> search(String q)`, `Future<List<HfFile>> ggufFiles(String repo)`, `ModelType guessModelType(String repoOrFile)`); test `test/ai/hf_model_type_test.dart`.

### Task 4.5: Model hub UI + active model
**Files:** Replace `lib/screens/model_selection_screen.dart` with `lib/features/ai/ui/model_hub_screen.dart` (tabs per D5, search, filters, skeletons), `active_model_card.dart`, `model_tile.dart`; delete `model_selector_bottom_sheet.dart` usages → route `/models`.

### Task 4.6: RAG migration + assistant routing
**Files:** Rewrite `lib/services/rag_service.dart` on flutter_edge_ai_rag; rewrite `offline_llm_service.dart` → `lib/features/ai/assistant/local_llm.dart` (`Stream<String> generate(String prompt, {String? system})`); `chatbot_service.dart` online→local fallback; remove `vdb_generation_service.dart`, `server_vdb_generation_sheet.dart`, `vector_db_manager_sheet.dart` (replaced by KB section in model hub), `tools/vdb_generator_desktop.dart`, old download services; `offline_setup_service.dart` → queue via download manager.

### Task 4.7: Chatbot screen fixes
**Files:** `lib/screens/main_page_screens/enhanced_chatbot_screen.dart` (autofocus input, no GPS, Saarthi naming, offline indicator, streaming tokens, stop button).

---

## Phase 5 — Mesh SOS

### Task 5.1: Codec + crypto (Kotlin) with shared vectors
**Files:** `.../mesh/MeshCodec.kt`, `MeshCrypto.kt`, `ReleaseChain.kt`; tests `MeshCodecTest.kt` (`encodesVectorExactly`, `decodesVector`, `rejectsBadMic`, `rejectsForgedCancel`, `timeWrapReconstruct`, `bundlePacksNineSos`), vectors copied from `Backend/test/mesh_vectors.json`.

### Task 5.2: Radio + store + relay engine
**Files:** `.../mesh/MeshStore.kt` (SQLite `mesh.db`: sos, stops, inbox, peers), `MeshAdvertiser.kt` (AdvertisingSet API, legacy/extended/coded, rotation), `MeshScanner.kt` (filters, mode switching, throttle), `MeshEngine.kt` (lifecycle D3, priorities, 64 cap), `RelayUploader.kt` (`POST /mesh/relay`), mesh notifications (`saarthi_sos`).

### Task 5.3: Dart mesh API + keys sync
**Files:** `packages/saarthi_core/lib/src/mesh_api.dart` (`setMeshPeers`, `triggerSos`, `updateSosLocation`, `cancelSos`, `getMeshState`, `stopRelaying`), `lib/features/mesh/mesh_keys_sync.dart` (GET `/mesh/identity`, `/mesh/peers` → `SaarthiCore.setMeshPeers`), delete `lib/services/ble_emergency_service.dart`, MainActivity BLE code (keep only channel-free activity).

### Task 5.4: SOS UX
**Files:** Create `lib/features/sos/sos_hold_button.dart` (5 s hold + haptics), `sos_controller.dart` (online alert + mesh trigger + GPS updates every 20 s while active + 60 s undo), rewrite `panic_screen.dart` → `sos_screen.dart`, `mesh_sos_detail_screen.dart` (`/sos/mesh/:sid`); remove SOS/offline actions from group cards (`groups_screen.dart`), `ble_emergency_screen.dart` → mesh status screen.

---

## Phase 6 — Chat

### Task 6.1: Local chat store + repository
**Files:** `lib/features/chat/data/chat_db.dart` (sqflite tables conversations/messages/outbox), `chat_repository.dart` (`watchConversations()`, `watchMessages(id)`, `send(ChatDraft)`, `markRead`), models.

### Task 6.2: Transports
**Files:** `transport/chat_transport_selector.dart` (test `test/chat/transport_selector_test.dart`), `online_transport.dart` (REST + SSE `chat_message`), `mesh_transport.dart` (envelopes via `SaarthiCore.queueChatEnvelope` / `drainInbox`), `crypto/chat_crypto.dart` (test `test/chat/chat_crypto_test.dart` round-trip group + DM).

### Task 6.3: @saarthi
**Files:** `saarthi/mention.dart` (`bool mentionsSaarthi(String)`; test), `saarthi/local_responder.dart`.

### Task 6.4: Voice messages
**Files:** `voice/voice_recorder.dart` (record 7, amplitude stream), `voice/voice_player.dart`, `ui/widgets/voice_bubble.dart`.

### Task 6.5: Chat UI + notifications + home section
**Files:** `ui/conversations_screen.dart` (`/chat`), `ui/chat_screen.dart` (`/chat/:id`), groups screen entry points (group chat + member DM), `lib/core/notifications/notification_service.dart` (channels D6, MessagingStyle), `lib/core/notifications/fcm_service.dart`, home `MessagesSection`.

---

## Phase 7 — Screen polish

- [ ] 7.1 Home re-layout per D7 (alerts carousel, compact safety card + expandable details w/ skeleton, collapsed header score, medical last, alert detail screen `/alerts/:id`).
- [ ] 7.2 Profile fixes (pinned photo, no overlap) + Settings screens (safety, mesh, notifications, storage & data with real usage, appearance, permissions & battery, about).
- [ ] 7.3 Skeletonizer across groups, map overlays, medical, model hub, chat lists.
- [ ] 7.4 Emoji removal from UI strings (scan with Python unicode ranges), Saarthi naming sweep.
- [ ] 7.5 Map screen: only place GPS stream runs; pause on tab leave; remove other GPS callers (chatbot, rag, groups, home, offline setup, safety widget).
- [ ] 7.6 Device verification pass: airplane mode, app swiped, notification actions, model download pause/resume over Wi-Fi toggle, SOS hold/undo, chat online.

## Phase 8 — Handoff
- [ ] Release-ish APK build, install, summary of what changed, what to test with a second phone, open issues.
