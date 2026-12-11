# Saarthi: Problems and Improvements Register

Scope: analysis only. No fixes, no online research.

> **Read this first: how far to trust this document**
> - Parts 1 and 2 restate **your own list** (items 1-15 and the seven "not confirmed" items). Those statements are yours and are the reliable core.
> - The detailed code-level claims I added around them (specific functions, field names, numbers, line behaviours, "Confirmed" markers) were written **without the project dump being re-openable**. In this session the dump is not in the container (`/mnt/user-data/uploads` is empty and the saved transcript holds only the request text), so I could not re-check them. Treat every code-level detail as **a claim to verify against the repo**, not as established fact. Where this file says "Confirmed", read it as "stated from my earlier reading, unverified now".
> - Partial API-key strings I had quoted were removed. The keys themselves should still be treated as compromised if they really are in the files you pasted.
> - Part 7 at the end lists the extra topics from your latest notes and says which are already covered and which still need a verification pass.

**Severity labels**: `[Critical]` safety, security or data-loss risk. `[High]` visibly broken or misleading. `[Medium]` quality or reliability. `[Low]` polish or hygiene.

---

## 0. Quick answer: `OfflineSetupNotificationReceiver`

- It is **not implemented anywhere**. The manifest declares `<receiver android:name=".OfflineSetupNotificationReceiver">` with action `com.tourist_safety.STOP_OFFLINE_SETUP`, but the dump has no such class in `android/app/src/main/kotlin` (only two `MainActivity.kt` files) and none in `packages/saarthi_core` (which is the only package).
- It is a leftover from the old pre-overhaul app. `OfflineSetup` (Dart) now queues downloads through `ModelDownloadManager` and has no "stop" notification action.
- Because it is `exported="false"` and nothing sends that action, it does no harm today. If anything ever delivers that intent, Android would throw `ClassNotFoundException`. Treat it as dead manifest weight (see C-ANDROID).
- Related stale manifest entries: a `flutter_background_service` `<service>` with a wrong class path (`io.flutter.plugins.flutter_background_service.FlutterBackgroundService`; the plugin's real package is different), and two `MainActivity` classes (`com.example.tourist_safety` and `com.example.untitled4`).

---

# PART 1. Problems you reported, expanded

## R1. Group delete / leave: local cache is not reconciled `[High]`

**What the code does today (Confirmed)**
- `ApiService.leaveGroup` / `deleteGroup` only call the server. Neither touches the local DB. `DatabaseService.deleteGroup` exists but nothing calls it.
- `loadGroups()` yields cached groups first (`fromPhone: true`), then fetches, then **only upserts** (`saveGroup`) what the server returned. Rows missing from the server response are never removed. So a left, deleted, expired or kicked group stays in SQLite forever.
- After you leave, `_loadGroups()` re-runs: the cached row is shown first (flash of the group), then the server answer replaces the *in-memory* list but not the DB. Next offline start shows the group again.
- If leave/delete is done while offline, the API call fails and nothing is remembered. There is no pending-operation queue or tombstone.

**Connected problems**
- `group_members` rows are never deleted when a group goes (`saveGroupMembers` only replaces per-group lists; there is no cascade call on leave).
- `ChatDb.putConversations` explicitly "keeps conversations only known here". Group conversations whose group is gone stay in the Messages list with their history. `ChatRepository.syncConversations` never purges them.
- `GroupRouteLoader` resolves cache first, so a deep link or push to a left group opens the group page from cache.
- `GroupPhotos` versions and files, `PersonPhotos`, chat keys (`ChatKeys` from the vault cache `chat_peers_<user>`), and mesh peer keys keep entries for the dead group until the next successful key sync. Until then, mesh chat/SOS still accepts that group's key.
- `GroupModel.toDbMap` / `fromDbMap` do not store `photo_version` (no column), so every cached read loses the photo version. `GroupModel.isOwner` is wrong (`ownerId == groupId`) and never true.
- `GroupsScreen._confirmLeaveGroup` decides "delete vs leave" by `myRole == 'ADMIN'` while the comment says owner. A non-owner admin is told "you cannot leave, delete the group" (deleting everyone's group).
- Expired groups (`splitByExpiry`) are only shown under "Past Groups" and never cleaned. There is no UI to set expiry anyway.
- Home also calls `loadGroups` at startup and discards the result, so the same upsert-only logic runs twice.

**Done looks like**
- Leave/delete marks the group deleted locally at once (hidden everywhere, online or offline), then syncs; a failed or offline operation is retried and never resurrects the group; server-side removals are picked up on every sync; chat, members, photos, keys, notifications and routes for that group are cleaned together.

## R2. Messages do not travel over BLE when offline `[Critical]`

Your requirement: any device that goes offline starts passing its sent messages over BLE; DM stops once the recipient acknowledges; group sends continue until every member has acknowledged (one by one); behaviour like TCP/IP, not infinite polling; correct local-to-server sync and network-restored detection.

**Why it does not work today (Confirmed unless noted)**
1. **BLE chat only runs inside the guardian service.** Beacon, GATT server and fetch client are started by `MeshRuntime.start()`, which is called from `GuardianService.startWatching()`. `queueChatEnvelope` calls `refreshRadios()` but that returns immediately when `!started`. If protection is off (user paused it, never enabled, permissions missing, service killed), **no beacon is ever advertised** and `queueChatEnvelope` still returns success. The message is shown as "sent to nearby" while nothing is on the air. `queueChatEnvelope` does not start the service.
2. **Chat is coupled to the SOS scanner switch.** `refreshRadios()` scans only if `core.scannerEnabled || ownSos`. The "Emergency mesh" toggle (and the notification's "Pause scanner") therefore also stops chat reception. Pausing protection stops the service and everything with it.
3. **Beacon needs the mesh identity** (`engine.identity`) and the chat keys. First-run offline, or never synced online, means no beacon and no keys. `ChatSession.drainNearby` returns without reading when `keys` is empty.
4. **Hint window bug (Likely, from code).** Items live 24 h but receivers push only today's and tomorrow's hints (`ChatKeys.hints`). Native `wanted()` matches only those. After UTC midnight (05:30 IST), receivers no longer match items queued before midnight with yesterday's hint, although Dart's `resolve` would accept yesterday.
5. **Keys for new members are stale.** DM keys exist only for peers who published an X25519 key and were present when `/mesh/peers` was last fetched. `MeshKeysSync.sync` runs at sign-in/app start and on *your own* group changes (`_groupsChanged`), not when somebody else joins or publishes a key. A peer who joins later is invisible to you offline.
6. **No acknowledgements at all.** `DeliveryState` is `sending | nearby | sent | failed | received`. `nearby` means "queued in my mailbox", nothing more. No delivered/read receipts, no per-recipient state, no ack message type in the mailbox protocol. The native `ChatMailbox` has no remove/cancel API, so Dart cannot stop an item either. Items just expire after 24 h.
7. **No TTL or hop budget on flooding.** Group envelopes are re-queued by every receiver (`MeshChatTransport.receive` calls `port.queue` again). Each relay gets a fresh 24 h lifetime. Chain A to B to C extends life with no cap, so a message can live as long as the mesh is dense. `seen` is pruned at 24 h, so an old envelope can be re-accepted and re-relayed.
8. **DMs are never relayed** (not queued after receipt), and relays cannot carry DMs for others because fetch requires holding the conversation hint. The design only reaches directly adjacent phones.
9. **Scheduled retries never fire.** `ChatRepository` writes `next_at` backoff times but there is **no timer**. `flush()` runs only from `send()`, `retryNow()` (net restored, `_catchUp`) or another flush. A message that hit `retryLater` (server error while "online") can sit until the next unrelated event. In the opposite direction, rows that are `nearby` and never get online keep an outbox row and attempt counter growing without a cap or give-up.
10. **Route chosen once per send.** `RoutingSender` picks internet or mesh at send time from a single `NetState`. There is no hysteresis, so flapping signal flaps routes. A voice note recorded while online (AAC, up to 2 min) and sent after going offline is too big for BLE (`MessageTooBig` to `retryLater`) and sits "sending" with no explanation.
11. **No notification for nearby-delivered messages when the UI process is dead.** Native receives and stores envelopes but cannot decrypt (keys are in Dart). `CoreEvents.chatInbox` is dropped when no Dart listener exists. The user gets nothing until the app is reopened.
12. **Low-power duty cycle.** Idle scanner is `LOW_POWER`; beacon interval is `INTERVAL_HIGH`. A pairing can take many seconds and depends on both phones being in range at the right time. There is no "chat just queued, scan harder for a while" mode.
13. **Weak connectivity truth** feeds all of this (see R14).

**Protocol gaps vs. what you asked (TCP/OSI analogy)**
- No acknowledgement, sequence or window concept; no retransmission policy; no flow control; no congestion control; no anti-entropy ("have" set exchange) beyond a 50-entry index of 8-byte ids; no conversation-level ordering (sender clocks only); no member-set snapshot per message; no termination condition ("all members acked", "server confirmed delivered", "TTL reached", "sender cancelled").
- Acks themselves need a design: small, authenticated per member, aggregatable for groups, not spammable, and travelling over the same mesh.
- Server-delivery receipts per member are needed so the mesh can stop for members the server already reached. The app currently only has `markRead(up_to)`.

## R3. (not in your list; numbering kept as you wrote it)

## R4. Model download behaviour, notification, and Pune knowledge base `[High]`

**4a. Notification shows no time remaining for big models (Confirmed cause)**
- `download_policy.notificationBody(parallel)` returns only `{progress}` for parallel tasks and `{progress} · {networkSpeed} · {timeRemaining} left` otherwise. Parallel is used for files over 200 MB. Qwen-class models are over 200 MB, EmbeddingGemma is not, hence the difference you see. The app's own `SpeedMeter` computes speed/ETA correctly but only the in-app tile uses it; the OS notification is rendered by the downloader library.
- The `saarthi_downloads` notification channel in `PushChannels` is **never used** by downloads (no downloader notification configuration in the code). No "completed" or "failed" notification exists in `TaskNotificationConfig`.

**4b. Downloading after the app is removed from recents (Likely, unverified on device)**
- The OS-level transfer is owned by the downloader plugin (WorkManager; user-initiated jobs only matter on Android 14+, your Poco X3 is Android 12). MIUI is aggressive about background work; autostart/battery whitelisting is only requested in the protection setup, not tied to downloads.
- Everything *after* the file finishes is Dart-only: SHA-256 verification (`_finish`), `installModel`, marking ready, and `OfflineSetup._useWhenReady` choosing the model. If the process is dead, the file may be complete but unverified/uninstalled until the app is reopened and `initialize()` rebinds. No notification covers "verifying" or "installing".
- Wi-Fi-only and Data Saver are read once at task creation; changing the setting later does not affect running tasks.

**4c. Pune guide not chosen (Confirmed causes)**
- `OfflineSetup._downloadLocalGuide` uses `CityContext.current()`, which depends on `SaarthiCore.getLastEstimate()`. The offer dialog appears ~1 s after the shell mounts, usually **before the guardian has produced any estimate** (it also needs permissions that the first-run screen is still asking for). With no estimate, city is null and the function returns silently. It is attempted once; `resume()` never retries it.
- The city is the geocoder's first non-empty of `locality`, `subAdministrativeArea`, `administrativeArea`, then matched with exact lowercase equality against the server's guide name. A neighbourhood, "Pune City", "Haveli", "Pimpri-Chinchwad", or "Delhi" vs "New Delhi" style mismatch yields no match.
- Geocoding needs network and is cached per ~2 km cell. Offline first run has nothing.
- The itinerary cities (where the tourist is *going*) are not considered at all. Only the current position is.
- Whether the server even has a Pune guide cannot be checked from the dump.

## R5. Medical records fetch timing `[Medium]`

- In the dump, `HomeScreen.initState` calls `_loadMedicalRecords()` immediately, together with user info, alerts, groups, score details and a notification permission request (see R15). The card is at the very bottom, so the data is fetched at the worst time (startup contention) and long before it is visible. If you observed it only loading on tap, likely reasons: the request has **no timeout**, startup requests are contending, or the card shows a skeleton indefinitely.
- `MedicalService.getMyMedicalRecords` swallows every error and returns `[]`. Offline or on 401/500, Home and the Medical screen show the "no records / ready for first responders" empty state, which reads as "you have no documents". There is no cache, no stale-while-revalidate, no distinction between "empty" and "failed".
- `MedicalRecordsScreen._loadRecords` refetches from scratch on every open with a full skeleton.
- Wanted: fetch when the card nears the viewport, cache the last result, show cached data instantly, show an explicit offline/failed state.
- Related: `_ShareMedicalRecordsSheet` is duplicated in `home_screen.dart` and `medical_records_screen.dart`; the second version hardcodes `Colors.white` (broken in dark mode). A dead `AnalysisDialog` class duplicates `EnhancedAnalysisScreen`. Medical upload from Home allows PDF/doc, the Medical screen and registration allow images only.

## R6. Nothing tells the user when things finish later `[High]`

**Confirmed gaps**
- No completion/failure notification for model downloads, embedder downloads or city-guide downloads. `ModelDownloadManager` emits state only to open tiles. `OfflineSetup._useWhenReady` selects the model silently.
- No central notification/in-app-toast service. `AppNotifications.showPush` is only called for FCM foreground messages. In-app feedback is ad-hoc `SnackBar`s (the same `_showSnackBar` helper copied into ~20 files), which disappear and are only visible on the screen that made them.
- Assistant answers: `AssistantScreen` holds the answer in `State`. If the user leaves the tab or the app, nothing signals completion, there is no unread marker on the Chat tab (the badge counts only Messages), the answer is lost on restart (not persisted), and a backgrounded app may kill the online request.
- Chat messages that arrive over BLE while the UI is dead produce nothing (R2-11).
- Authority alerts / new danger zones arriving over SSE show a snackbar only on the Map screen (`_setupSSEListeners`); elsewhere they silently update the cache.
- Group SOS shows a non-dismissible dialog in the shell with no sound/vibration pattern of its own; several SOS stack dialogs.
- The `saarthi_sos` channel is defined twice with different settings (Dart: `max`, alarm sound; native `MeshNotifier`: `HIGH`, vibration). Whichever runs first fixes the channel on the device. SOS alerts do not request Do-Not-Disturb bypass or a full-screen intent.

**Wanted**: a single event pipeline: if the app is in the foreground show an in-app banner/toast; otherwise a system notification on the right channel with a route to the result.

## R7. On-device model catalogue, tiers, feature mapping, hub UI `[High]`

**What exists (Confirmed)**
- Catalogue = whatever `LiteRtLmModels.all` ships inside the package version (API 30+), or a hardcoded list of six MediaPipe `.task` files (API below 30, with pinned hashes dated in a comment, including TinyLlama and a gated Gemma). New models need an app update. Nothing is fetched from your server.
- "For this phone" is only a filter (`runsOn`) sorted **smallest first**: the weakest models are shown first. There are no tiers, no quality or speed metadata.
- `runsOn` heuristic: estimated RAM = size x 1.2 + 300 MB, must fit in half of **total** (not available) RAM; storage must fit; NPU variants match by exact SoC string. It ignores KV-cache growth with context, GPU vs CPU, CPU class (big/little cores, dotprod/i8mm), thermal state, current free RAM, other apps, and the always-on guardian service sharing the same process.
- `modelBackend = PreferredBackend.cpu` for **every** device (justified by a GPU crash on Poco X3/Adreno 618). There is no per-device allow/deny list and no crash-loop detection, so GPU/NPU is never used even where it is safe and much faster.
- `contextFor` caps context at 2048 for all models (even those with much larger windows); output budget fixed at 512 tokens unless the model can think. Temperature is hard-coded 0.4. No top-p/top-k/penalties/stop tokens per model.
- `starterModelIds` is a hardcoded priority list; offline setup picks the first that fits (currently a ~0.6B model), not a tier.
- Capabilities (`vision`, `audio`, `thinking`, `tools`) are shown as chips but **nothing in the app uses them**. The assistant is text-only; no image input (sign/menu translation), no audio input, no tool calling, and thinking is toggled only by a hard-coded rule (`deepSeek` always, others off).
- Built-in AI (Gemini Nano) engine is registered, but `entriesFrom` drops any variant without a file, so built-in models can never be selected. `fileTypeLabel` has a "Built-in" label that is unreachable.
- Hugging Face search: results get `caps: {}` and a model type guessed from the name. `guessModelType` knows only Gemma, DeepSeek, Qwen, Llama, Hammer, Phi, FunctionGemma; Mistral, SmolLM, Granite, LFM, OLMo, MiniCPM, InternLM, GLM, Exaone etc. fall to `general`. Vision projectors (`mmproj`) and split GGUFs are excluded, so vision GGUF models cannot work. No recommended quant is suggested; repos list every quant including huge ones; no pagination; no context length, params count, licence or language data.
- Gated models (Gemma etc.) require a Hugging Face token compiled into the APK (`--dart-define`), extractable by anyone, and unusable in builds without it.
- One loaded model lives in the same process as the guardian/mesh services. It is loaded on first use and never unloaded on idle or memory trim, so a 1-2 GB model can get the whole process, and therefore the SOS mesh, killed under memory pressure. `largeHeap` hides the symptom.
- `LocalLlm.instance` is shared by the assistant tab and the chat `@saarthi` local responder with no request serialisation; `_chat` is overwritten and `stop()` only reaches the latest.
- Each local question opens a fresh chat: **no conversation memory** offline; online sends only `message` and an empty `context`, so the backend assistant has no history either (follow-ups like "what about at night?" fail).
- Whole app and assistant are English only (`language_preference: 'ENGLISH'` hard-coded); small models are weak in Hindi and regional languages, which matters for tourists in India.

**Your requirements, restated for the later research phase**
1. Tier 1 "Fastest": one fixed model for all devices.
2. Tier 2 "Moderate": chosen per device from RAM, CPU/SoC, device class etc., matched via server data. **Offline setup downloads this tier.**
3. Tier 3 "Good accuracy": per-device match.
4. Tier 4 "Best available": the strongest model the device can run without hanging.
5. Research all strong mobile-local models (fastest to most accurate) and add them; map every option each model supports to real app features. HF-downloaded models must also be mapped to features from what they actually provide.
6. Remove the "All models" tab; show it as an expandable "All models" section under the tiers on the "For this phone" tab (down-arrow dropdown).
7. Cards are too large: smaller type, tighter padding, expandable for details, only the four tier models visible at first.

## R8. UI design quality `[Medium]`

**Confirmed observations**
- Two competing design systems: `AppColors` (static getters reading `ThemeManager.isDarkMode`) and Material `ColorScheme` from `buildTheme`. Screens that read only `AppColors` do not rebuild on theme change unless they add their own `ThemeManager` listener (Home, Groups, Map, Itinerary do; SOS, MeshStatus, model hub, alert detail, medical, many dialogs do not). In "System" mode `ThemeManager` has no platform-brightness observer, so a system theme switch changes Material widgets but leaves `AppColors` stale, producing half-dark/half-light screens.
- Old screens still use hardcoded `Colors.white`, `Colors.grey.shade*`, forced `ThemeData.light()` date pickers (itinerary, map, edit sheet), white `DateSelectionSheet`, green `LiveTrackingScreen` app bar, coloured `EditProfileScreen` app bar, white map FABs. All break or clash in dark mode.
- Mixed icon sets (`Icons.*` and Iconsax), mixed bars (floating `SaarthiTopBar`, plain `AppBar`, `NestedScrollView` hub, custom headers on Home and Map).
- Contrast: brand teal `#2DD4BF` is used as text and as button fill with white text in many places (`CustomButton`, assistant user bubble, ElevatedButtons with `foregroundColor: Colors.white`). That is roughly 1.9:1 and fails WCAG, while the theme itself defines a dark `onPrimary`.
- Duplicated widgets: `_RegistrationHeader` / progress dots in ~5 files, `TripProgressIndicator` twice, `_ShareMedicalRecordsSheet` twice, marker-building code in itinerary and map, two unrelated widgets named `SaarthiMark`.
- Registration numbering is inconsistent: "Step 1 of 5", then "Step 3 of 6", "4 of 6", "5 of 6", "6 of 6" (step 2 was removed); step 1's button still says "Next: Verify Identity".
- Welcome screen still says **"Rakshatra"** and carries an MVP banner and unverifiable claims ("Blockchain-powered data protection", "Govt. verified & secure"). Hindi tagline in constants only.
- Large dialogs/AlertDialogs are used for plain information where a bottom card/sheet would fit.
- Wanted: pick modern, maintained UI/animation libraries, one token system, motion rules per screen type, consistent feedback (haptics, skeletons, success/failure states), and a design review of every screen.

## R9. "SOS nearby" card has no Bluetooth control `[Medium]`

- `GroupsScreen._buildMeshCard` is a static card that only navigates to `/sos/mesh`. It reads no Bluetooth, permission or scanner state. The "Turn on" button exists only inside `MeshStatusScreen`.
- Dart has no live Bluetooth state: `bluetoothOn()` checks `Permission.bluetooth.serviceStatus` (errors read as "on"), re-read only on app resume or short timers. Native `MeshRuntime` receives Bluetooth state changes but `MeshInfo` has no field for Bluetooth state, advertising state or permission, so Dart cannot show them.
- The card sits on the Groups tab (hard to discover for an SOS feature). Home only shows a Bluetooth quick action when protection **and** scanner are on.
- Wanted on the card itself: Bluetooth off → "Turn on" button; permission missing → "Allow"; scanning/listening state; count of SOS nearby.

## R10. Location strategy: cell towers, minimal GPS, battery modes `[High]`

**Current state (Confirmed)**
- Native estimator: serving cell only (`isRegistered`), learned cell map (LRU 2000) that is device-local and learns only from earlier network fixes; accuracy floors at 500 m. No neighbour cells, no signal strength, no Wi-Fi scan positioning, no BLE proximity, no shared cell database, so every new city always needs a network fix first.
- Network fixes use the fused provider (`PRIORITY_BALANCED_POWER_ACCURACY`), which requires Google Play services. No fallback to `LocationManager.NETWORK_PROVIDER` on devices without it. No passive provider use.
- GPS appears elsewhere: Map calls `Geolocator.getCurrentPosition()` (default best accuracy) on every map init; Home "Share location" requests a high-accuracy fix; `LiveTrackingScreen` uses the `location` package with high accuracy, 5 m filter, 5 s interval; `SosController._gpsFix` (acceptable for an own SOS). Four location stacks coexist (geolocator, `location`, fused in native, plus permission_handler) with separate permission prompts, bypassing the orchestrator.
- Android 12+ approximate-only grants are not detected. `locationWhenInUse` reports "granted" even for coarse-only, so GPS-dependent features silently degrade.
- Danger zones are fetched by **itinerary cities**, not by the user's position (see C-MAP). That undermines any location-aware safety scoring.
- No user-facing explanation of accuracy vs battery: nothing says "using cell towers, reduced accuracy; turn on GPS for exact".

**Wanted (requirements)**
- Multi-tower detection and best-effort positioning from cell, Wi-Fi, BLE proximity and fused sources, with confidence/accuracy shown.
- Do not push the user to start GPS unless a feature truly needs it (live location share, navigation, own SOS). For other features show a short, clear note plus visual cue: "Approximate (cell towers) to save battery; turn on GPS for exact".
- A full battery-saving mode where accuracy drops but features keep working to a reasonable level.
- Needs in-depth research later.

## R11. Overflow `[High]`

**Confirmed causes**
- `conversations_screen.dart` `_Filters` is a plain `Row` of four chips (All, Unread + count badge, Groups, People) with no scroll, wrap or flex. It overflows on narrow screens, large font sizes, and when the unread badge grows.
- Other fixed-size layouts that will overflow at 1.3x+ text scale or ~320 dp width: bottom bar (`_NavItem` labels 11 sp in a fixed 68 dp bar), SOS banner (fixed 64 dp), `HomeActionsSection` (up to four equal tiles with 2-line labels), `GroupAction` row (four), `FactorTiles` row, registration headers, SOS hold button (fixed 220), various `Row`s of text + chips.
- No global text-scale clamp, no overflow testing at small widths/large fonts, and the orientation is not locked or designed for (no `screenOrientation`; floating bars were designed for portrait).
- Rule requested: **nothing in the app may overflow**. This needs a systematic sweep, not a single-widget patch.

## R12. Profile / group collapsing header, and person profile `[Medium]`

- `ProfileTopBar` only fades in a small photo and name once the big name is scrolled under. `ProfileHero` simply scrolls away. There is no shared motion that makes the photo shrink and travel into the bar. A `Hero(tag: 'profile_pic')` exists on one side only (Home's avatar has no matching Hero), so it does nothing.
- Group page (`GroupDetailScreen`): hero scrolls like normal content; the top bar is static with the group name. No collapse animation.
- In a **direct** chat, the header tap does nothing: `_groupId` is null for direct conversations, so `_TitleTap` has no handler. There is no screen for another person's profile at all (only own `/profile`); the only per-user endpoint used is the photo. Wanted: tapping the chat header opens that person's profile.
- Related: `ProfileScreen` has `_isLoading` but never shows a skeleton; `fetchAndCacheProfilePhoto(forceRefresh: true)` downloads the full photo on every open; offline with an empty DB it shows "Traveller".
- No block/mute/report, no shared-groups view, no media/links view for a person.

## R13. Page transitions and presentation patterns `[Medium]`

- Every pushed page uses the same `SharedAxisPageTransitionsBuilder` (horizontal). Tabs use `NoTransitionPage` with a PageView swipe. No content-aware transitions, no shared-element transitions, no bottom cards/sheets for quick info.
- Navigation is mixed: many screens use `Navigator.push(MaterialPageRoute(...))` (Groups to group detail, group to settings and live tracking, profile to edit, Home to profile, medical, QR scanner) while the router already has `/groups/:id` and `/groups/:id/live/:sessionId`. Two code paths with different back-stack, deep-link and transition behaviour.
- Info that needs only a glance (safety notice, alert, member info, QR invite) uses full dialogs or full pages.
- `/assistant` redirect performs a side effect (`ChatSections.show`) inside a `redirect`; `onException` silently sends bad routes to Home; signed-out redirect discards the original target (only the splash path remembers `from`), so a notification tap with an expired token lands on Home after login.
- Predictive back (Android 14+) is not configured in the theme (only SharedAxis for Android).
- Wanted: a documented pattern set (hero/shared-axis/fade-through/container-transform/bottom card/sheet/inline expand) applied per context.

## R14. App-wide, immediate online/offline truth `[High]`

**Confirmed**
- `ConnectivityService` is started only after sign-in in a post-frame lane. Until then `NetState.initial` is optimistic "online + validated".
- "Offline" is defined as `!online || !validated`, where `validated` means *your backend answered `GET <api>/` with 2xx*. So a down/changed ngrok tunnel, a 5xx, a captive portal or a slow server makes the **whole app** "offline" even with working internet. The AI router goes local, chat goes BLE-only, the top bar says Offline. "No internet" and "backend unreachable" are one flag.
- After the link comes back, `online` flips immediately but `validated` stays false until a probe (up to 6 s) returns; failures retry with backoff up to 60 s, and not at all in the background. There is visible flicker and recovery lag.
- `cellularLevel` is never filled (comment says later phase) and `backendRttMs` is only sampled at probe time, so `ChatTransportSelector`'s signal rules run on stale or missing data. No hysteresis.
- The offline chip exists only in `SaarthiTopBar`. **Home and Map have custom headers without it**; screens with plain `AppBar` have none.
- Screens do not react to network restoration: only geofences (`sseResyncProvider`), chat (`_onNet`) and SSE reconnect. Groups, Home alerts, medical, profile, itinerary, model hub, guides do nothing when the network returns, and many silently show empty states when offline (medical returns `[]`).
- `NetworkService` (older duplicate) is unused but still in the tree.
- `Groups` still shows a red error banner when the server is unreachable, contradicting the "no error banners, offline tint + chip" rule from the plan.
- Wanted: one authoritative network-state source (separating link, internet, backend reachability), updating every screen at once, with a defined "restored" event that triggers syncs.

## R15. Startup rush and permission UX `[High]`

**What fires at once after sign-in (Confirmed)**
- Post-frame lanes in parallel: notifications init, protection-setup screen push (first run), guardian connect (configure, chat start, mesh key sync, guardian start), model-download init, city-guide start, session check, profile photo, FCM start, connectivity, SSE.
- `FirebaseService.startMessaging` calls `requestPermission` for notifications **unconditionally** at startup, bypassing the orchestrator. The protection-setup screen asks for notifications again.
- `MainShell` shows the "Answer without internet?" dialog after 1 s. Home independently starts user info, medical, alerts, groups fetches. Home tour starts after ~3.5 s; map tour after 0.9 s; groups tour after 2 s. Map initialisation asks for location permission on first visit. The assistant autofocuses the keyboard.
- Result: permission dialogs, a full-screen setup page, an offer dialog and tour overlays can collide, while content is still loading.
- Location: when location services are off, Home/score fixes call `openSystemSettings(SystemSetting.location)` and send the user to the settings app. Live tracking is the only place using the on-screen service-enable prompt. Permission `blocked` states also go to settings.
- Wanted: stagger and sequence startup (content first, then one contextual prompt at a time); ask notification permission at a meaningful moment; ask location permission **and** device-location switch through in-app dialogs, not by jumping to settings (except when Android forces it).

---

# PART 2. Your "found but not confirmed" items: verification

| # | Claim | Result |
|---|---|---|
| S1 | Exposed Google keys | **Confirmed**, see below |
| S2 | Logout leaves data | **Confirmed**, plus more |
| S3 | Map card bug | **Confirmed**, three sub-bugs |
| S4 | Live tracking cannot connect | **Confirmed**, with a worse side effect |
| S5 | Registration final screen | **Confirmed** |
| S6 | Secrets in plaintext | **Confirmed**, plus backup exposure |
| S7 | Manifest items | **Confirmed**, plus more |

**S1. Keys `[Critical]`**
- `api_service.dart`: key `<key redacted>` hardcoded in `getPlacePhotoUrl`, `getPlaceSuggestions`, `getPlaceDetails` (each with a dead `== null` check on a non-null constant). The photo URL puts the key in a URL that is handed to `Image.network` (and its cache/logs).
- `enhanced_map_view_screen.dart`: key `<key redacted>` hardcoded in autocomplete, details, nearby search.
- `AndroidManifest.xml`: Maps key `<key redacted>` (same as ApiService).
- `.env`: `PLACES_API_KEY` (a third key) and `GOOGLE_MAPS_API_KEY`; and `pubspec.yaml` lists `.env` under `flutter: assets`, so it ships inside the APK.
- Consequences beyond rotation: three different keys for similar APIs; the map uses the **legacy** Places REST endpoints without session tokens (billed per keystroke), `ItineraryScreen` uses Places API (New) with session tokens; autocomplete input is not URL-encoded; the plan doc and this dump also expose the ngrok domain, a test phone number (`7891084191`) and local file paths.

**S2. Logout `[High]`**
- `clearAllData()` clears `user_profile`, `auth_tokens`, `itinerary_destinations`, `emergency_contacts`, `medical_conditions`, `app_settings`. It does **not** clear `groups`, `group_members`, `geofences`, `live_sessions`, `location_samples`, `group_invites`, `alerts`, `evidence`. `groups` has no user column, so the next user sees the previous user's groups from cache.
- Not cleared: `ProfilePhotoService` cache (also its in-memory `_cachedPhotoPath` is not keyed by user and is returned for *any* tourist id for 24 h), `PersonPhotos`/`GroupPhotos` files and versions, static chat drafts (`_ChatScreenState._drafts`), `SosController.instance`, `ChatSections`, `MainShell.currentTab`, `ai_last_city`, and other in-process singletons (the process survives logout).
- `ApiService.logout` clears DB **before** `AuthState.markSignedOut` flips, so chat/SSE/guardian are still running against a wiped DB and token during teardown. FCM token is not deleted/unregistered: the previous user's pushes may still reach this device. Backup/restore can bring the old DB back (see S6).

**S3. Map card `[High]`**
- `_buildBottomCards` checks `_selectedGeofence != null` before place/destination detail. `_selectedGeofence` is cleared only by the geofence card's close button. Tapping the map calls `_clearSelection` (does not reset it), so afterwards selecting a destination, place, or the itinerary list shows the geofence card (the list branch is checked first, so only list view is spared).
- `HIGH` risk uses the info (blue) branch in `_GeofenceDetailCard` and the yellow circle in `_buildGeofenceCircles`, while Home treats HIGH/CRITICAL as high.
- `_showGeofenceDetails` reads `lat`/`lng` only; DB rows use `latitude`/`longitude` so the camera does not move for cached zones.
- Also: the "Avoid" button only closes the card. `MainShell.isNavBarVisible` is a static flag set to false on card open; the shell's back handler jumps to Home without resetting it, so Home can appear **without a bottom bar**.

**S4. Live tracking `[High]`**
- `getWebSocketUrl` returns `tcp://xaihp-...pinggy.link:41017/tracking/ws/<id>`: wrong scheme for `WebSocketChannel`, a temporary tunnel host, and ignores `baseUrl`. The JWT goes in the query string.
- Worse: `_isConnected` is set true immediately after `connect()` (before it is verified), then the stream error sets it false and a 5 s reconnect timer repeats forever (not cancelled on dispose, `setState` after dispose). `_sendLocationUpdate` returns when `_isConnected` is false, so REST location uploads happen only in the flicker windows. Incoming member locations (WebSocket only) never arrive; `SSEManager.connectGroupStream` has no callers.
- The screen is a list of coordinates, with `TODO` for map and history; members are shown as `Member abc12345...`. Sharing stops when the screen closes. `saveLiveSession` is never called, so `getActiveLiveSession` is always empty and the group page cannot resume or stop an active session after leaving the screen.
- Starting "Share location" from a group always includes `authorities: ['POLICE']` in `shared_with` without a separate consent choice.

**S5. Registration final `[High]`**
- `_uploadMedicalDocumentsWithProgress` calls `showDialog` without `await`; the caller continues, shows a success snackbar and navigates home after 1 s while the dialog is still open. Its `catch` does `Navigator.of(context).pop()`, which can pop the registration route itself when the error occurs before a dialog exists (e.g. null token). `_isLoading` is never reset on success. Profile photo upload failure is swallowed.
- Picked photo/document paths come from `image_picker` cache. They may be cleaned by the OS before the final step (minutes later), and uploads are then skipped silently ("File not found" / `exists()` false).

**S6. Secrets `[Critical]`**
- Auth token in plain SQLite and in `CoreStore` (SharedPreferences). Mesh identity including **`releaseKey`** (authorises SOS cancel) and member mesh keys in `CoreStore` JSON (base64, plain). The Dart side also keeps a copy in `flutter_secure_storage`, so the secure store is used for a duplicate while the plain copy remains.
- `allowBackup` is not disabled (defaults to true): DB (token, chat history), `mesh.json`, `chat_mailbox.json` and prefs can be backed up and restored on another device, giving duplicate mesh identities and a chat DB without its secure-storage keys.
- `user_profile` has `document_number`/`document_image_path` columns (KYC step is now disabled but the schema and model remain).
- HF token compiled in. `debugPrint` is not stripped in release; `_handleResponse` logs raw bodies on decode errors.

**S7. Manifest**
- `OfflineSetupNotificationReceiver` declared, class missing (section 0). Two `MainActivity` classes in different packages. `usesCleartextTraffic="true"`. `READ_EXTERNAL_STORAGE` and `WRITE_EXTERNAL_STORAGE` declared twice; `requestLegacyExternalStorage`; `WRITE_SETTINGS` (special permission, not used); wrong-path `flutter_background_service` service entry; `FOREGROUND_SERVICE_DATA_SYNC` unused by the guardian.
- Additional: `MainActivity` has `showWhenLocked="true"` and `turnScreenOn="true"` (see C-SEC). `largeHeap="true"`. No `enableOnBackInvokedCallback`. `GeneratedPluginRegistrant.java` in the dump is stale (lists removed plugins such as `flutter_local_ai`, `large_file_handler`, `flutter_background_service_android`, and lacks the current edge-AI plugins), meaning generated files are checked in.

---

# PART 3. Additional problems found (not in your list)

## C-SEC. Security, privacy, compliance

1. `[Critical]` **Login has no real authentication.** `LoginScreen` sends an empty OTP; the welcome and login screens advertise "MVP mode: OTP disabled, use 7891084191". Anyone who knows a registered phone number gets a token. Registration also skips OTP. The test number is pre-filled in the field.
2. `[High]` `MainActivity` has `showWhenLocked` + `turnScreenOn`. Any launch (notification tap, deep link) shows the whole app, including chats and medical records, over the lock screen without unlocking.
3. `[High]` **Account deletion and data export do not exist.** The only stub is the unrouted legacy `settings_screen.dart` ("coming soon"). Play policy and India's DPDP Act expect in-app deletion and consent management. There is no screen to review or change the consents given at registration (all default to `true`: police sharing, medical sharing, location tracking), and no screen to edit emergency contacts or medical conditions after registration.
4. `[High]` The online assistant request (`OnlineAssistant.ask`) sends, on every message, the user's emergency contacts (names + phone numbers), health conditions, itinerary, name and location to the backend (and on to an LLM provider). Not minimised, no per-request consent.
5. `[Medium]` Chat crypto: group envelopes use a static server-issued key with no rotation (the `version` field exists server-side but the client ignores it); a removed member keeps the key. The sender id inside a group envelope is self-asserted, so a member can impersonate another over BLE. DM keys are static (no forward secrecy). The beacon carries a stable 3-byte `meshId`, and SOS frames carry the same id in clear, letting a passive observer track a phone over time. Conversation hints leak same-day conversation linkage.
6. `[Medium]` Mesh SOS acceptance: SOS from unknown (stranger) mesh ids cannot be verified on the phone, so any random frame is stored (up to 64), relayed, uploaded, and raises a max-importance "Someone nearby needs help" notification for each new sid. No rate limit, so spam can evict real strangers' SOS, drain battery and alert fatigue. The MIC is only 3 bytes.
7. `[Medium]` The tourist app contains authority-side API methods (`emergencyAccessByPhoto`, `emergencyAccessByDTID`). If the server relies on roles, harmless, but they should not live in the public client.
8. `[Medium]` FCM token is not unregistered on logout; `FcmTokenSync` remembers `user|token` as uploaded and would skip re-upload.
9. `[Medium]` Deep-link scheme `saarthi://` is open to any app/web page (can open `/sos`, `/chat/<id>?write=1`); invite sharing has no https App Links.
10. `[Low]` WebSocket JWT in query string; `.env` placeholders for Firebase unused; `ApiService.baseUrl` fallback hardcodes the ngrok dev domain in three places (`baseUrl`, `baseUrl2`, `AppConstants.baseUrl`), all traffic via a third-party tunnel.

## C-DATA. Persistence and sync

1. `[High]` **Upsert-only caches everywhere.** Groups (R1), geofences/authority alerts (`_syncGeofencesInBackground` saves each item, never deletes absent ones), conversations. Authority alerts are stored with `expires_at: null`, so a missed `authority_alert_deleted` SSE event (offline, app closed, SSE paused after 60 s in background) leaves a **ghost danger zone forever**. `clearExpiredGeofences` is never called. Ghost zones then feed the Home "Danger alert" action, the Live alerts carousel and the native offline score penalty (`dangerZonesFromRows`), producing wrong low safety scores.
2. `[High]` `_syncItineraryInBackground` replaces the cache only when the server list is non-empty. Deleting all destinations elsewhere leaves them locally. The replace is `clearDestinations` then N inserts without a transaction. After the server sync, `_itinerary` updates but markers/polylines are not rebuilt.
3. `[High]` **No generic outbox.** Only chat has an outbox. Creating/leaving/deleting groups, itinerary edits, profile updates, medical uploads/deletes, SOS online part and live session start all fail when offline and are forgotten.
4. `[Medium]` `ChatRepository.loadLatest` loads only the newest page (50); there is no way to load older history. Every change re-queries the whole list (up to 200) and conversation list does N+1 queries for last messages.
5. `[Medium]` `saveUserProfile` runs twice during registration; partial-registration rows and itinerary rows saved under a temporary timestamp id remain orphaned after the real id is issued.
6. `[Medium]` Unused tables: `alerts`, `evidence`, `group_invites`, `live_sessions` (never written), `location_samples` (written during live tracking, never pruned). DB migration code only handles `< 2`.
7. `[Medium]` Auth token expires after `expires_in` (default 24 h) with no refresh flow. `getValidAuthToken` deletes expired tokens; `AuthState` then signs the user out at next start. For a travel-safety app that is a daily forced re-login; the native core keeps using the stale token until a 401.
8. `[Low]` Three separate profile-photo caches (`ProfilePhotoService`, `PersonPhotos`, `GroupPhotos`) with different rules; the user's own photo can differ between screens.

## C-NET. Networking layer

1. `[Medium]` Most `ApiService` calls use the global `http.get/post` with **no timeout**, new connection each time. `triggerSOS` has no timeout, and `SosController.trigger` awaits it before the GPS refinement and before moving to `active`: on a bad network the SOS screen can stay in "Sending SOS" with only the (earlier) mesh path working.
2. `[Medium]` `dio` is a dependency but unused; no shared client, interceptors, retry/backoff, cancellation, or typed responses (`Map<String, dynamic>` and `dest['x']?.toDouble()` everywhere).
3. `[Medium]` Query values are not URL-encoded (`cities=` join, `input=`, `query=tourist attractions in $city`).
4. `[Low]` Circular dependencies between services (`ApiService` to `MeshKeysSync` to `ChatService` to `ApiService`; `DatabaseService` to `ApiService`). `ApiService.navigatorKey` is set but unused.
5. `[Medium]` Guardian native score client: when the server is down but the device is "online", the offline estimate is stored as `OFFLINE`, and `ScorePolicy` then re-fetches on every trigger ("back online") with a 15 s timeout and no backoff.

## C-SAFE. SOS, guardian, mesh

1. `[Critical]` **False reassurance.** After `triggerSos`, `SosController` marks `mesh = true` and the screen/notification say "Phones nearby are passing it on" even if Bluetooth is off, permission is missing, the service did not start (`GuardianService.start` can return SKIPPED/REFUSED), or advertising failed. `MeshInfo` has no radio state, so the UI cannot tell the truth.
2. `[High]` SOS needs the phone unlocked, the app open, a kind selected and a 5-second hold. No quick access: no lock-screen/Quick Settings tile, widget, shake/power-button trigger, no accessible alternative for users who cannot hold (the hold is a raw pointer `Listener`, not operable by TalkBack).
3. `[High]` No SMS or call fallback to emergency contacts when there is no data (cellular voice/SMS usually works). Emergency numbers are hard-coded `112` for every country; foreign tourists get no local number or India tourist helpline.
4. `[High]` Guardian runs in the same process as the on-device LLM (R7), so memory pressure from the model can kill the SOS service.
5. `[Medium]` `GuardianService.start` is skipped when the app is not in the foreground and no permission type is granted; the user sees only a persistent `blockedReason`. A watchdog restart works only with battery-optimisation exemption; the exemption and OEM autostart are requested in setup, never re-checked afterwards.
6. `[Medium]` SOS depends on device clocks (minutes mod 65536, 5-min skew). A wrong clock makes frames ignored.
7. `[Medium]` `SafetyScoreSnapshot.areaName` is always null (`ScoreClient` sets null), so the "where" row in the safety card never shows. `risk` is recomputed locally and the server's category is ignored.
8. `[Medium]` Score reasons are classified by regexes over English server text (`danger zone`, `air quality`, `night`, `battery`); wording changes silently break tiles and the Home factor view.
9. `[Low]` `MeshNotifier` uses the launcher icon as a small icon (renders as a white blob on many devices) while other notifications use `ic_stat_saarthi`.
10. `[Low]` `GroupModel.autoShareSOS` and `proximityAlertMeters` are stored and edited, but no client code consumes the proximity alert ("notify when members are too far away" is not implemented in the app).

## C-CHAT. Chat

1. `[High]` **Probable stream bug**: `ConversationsScreen._List.build` and `RecentChats._Body.build` create `view.watchConversations()` *inside* `build`. Every rebuild (each keystroke in search via `setState`, filter taps, any Home setState) creates a new stream, so `StreamBuilder` resets to waiting and shows the loading skeleton; the search field lives inside the builder, so it can be dropped and recreated (focus/keyboard loss). Verify on a device; the structure strongly suggests flicker.
2. `[Medium]` No message actions: reply (field exists, no UI), delete/edit, forward, copy exists, reactions, search inside a conversation, pin, media (images/files), location sharing in chat, typing indicator, delivered/read ticks.
3. `[Medium]` Mentions use an invisible word-joiner character stored in message bodies, so it travels to the server DB and any other client.
4. `[Medium]` Chat notifications: one per conversation with `id: 0` and a tag; no summary/grouping; FCM chat push suppressed when SSE is "connected".
5. `[Low]` Time format forced to 24 h (`HH:mm`) in chat lists while SOS uses `TimeOfDay.format` (device setting).

## C-GRP. Groups

1. `[High]` The group detail page has no leave/delete, no member removal, role change or ownership transfer, no description (it is stored in `settings` and never displayed), no expiry setting.
2. `[Medium]` Invite: QR holds a raw token only (no shareable link). In `groups_screen` the "Share Link" button is a `TODO` that just closes the dialog. The invite dialog calls `_generateInviteToken` inside the builder, so rebuilds mint new invites. QR scanner: `Navigator.pop(context)` in the error path can pop the scanner itself if no dialog is open; no camera-permission UX; no scan-from-image.
3. `[Medium]` Group page and list both fetch separately; `GroupMemberModel` online flags are server snapshots with no live update.
4. `[Medium]` Group settings screen still uses the old AppBar/colours and saves with a tick icon only.

## C-MAP. Map and itinerary

1. `[High]` **Danger zones are fetched by itinerary city**, not by the user's location or the viewport. A tourist with no itinerary, or standing in a different city, sees no zones; the offline score then lacks zones too. Destinations added from a place card or AI suggestions without a `city` are skipped.
2. `[High]` Home "Live alerts near you" reads the whole `geofences` table (`pickHomeAlerts`) with no distance filter, so a HIGH alert 500 km away triggers the urgent red "Danger alert" quick action.
3. `[Medium]` Marker icons are decoded from asset PNGs again for every marker on every rebuild; no icon cache. `_zoomToFitAll` triggers a geofence refresh each time.
4. `[Medium]` Using `placeId` as the destination id: adding the same place twice (different dates) creates duplicate marker ids; edit/remove by id hits the wrong or both rows.
5. `[Medium]` `showDateRangePicker` asserts when `initialDateRange.start` is before `firstDate: DateTime.now()`. Editing a destination with past dates (itinerary and map edit sheet) will hit this. The itinerary pre-fills a hidden default range (+10 to +20 days) that is applied silently to every place added; trips have no past/current/upcoming lifecycle.
6. `[Medium]` `TripItineraryScreen._places` is `late` and only set when `PLACES_API_KEY` exists; otherwise the first search throws `LateInitializationError`.
7. `[Medium]` Map screen refresh button on a destination card is labelled "Refresh" but recalculates scores for all destinations. Map header is a hand-built 100 dp constant instead of the shared top bar.
8. `[Low]` AI suggestions: random choice of up to 3 cities per visit (non-deterministic), photo URLs include the API key, stock Unsplash hotlinks, `Image.network` with no disk cache; in the dated variant, cancelling the date sheet calls `undo()` for a swipe that was blocked, which can step back to a previously skipped card.

## C-HOME. Home and profile

1. `[Medium]` Home does eight things at once in `initState` (see R15) and has no pull-to-refresh to refresh all sections together.
2. `[Medium]` Plan layout said "... Groups -> Quick actions ..." but there is no Groups section on Home; the Messages section appears only with chats; no summary of itinerary/today.
3. `[Low]` Profile screen duplicates the theme switcher (also in Settings) with a hand-timed ripple (`Future.delayed(250 ms)`), and a storage card duplicating Settings > Storage.

## C-AI. Assistant and RAG

1. `[High]` No conversation memory offline or online; messages not persisted; no regenerate/edit; no export.
2. `[Medium]` Online path has a 45 s timeout before falling back to local; online answers are not streamed.
3. `[Medium]` Streaming UI re-parses the whole Markdown on every token and animates scroll per token (jank on long answers).
4. `[Medium]` Guide indexing embeds every passage one by one with no progress, cancel, battery or storage warning; sequential `index.add` per chunk.
5. `[Medium]` Offline answers ignore the user's itinerary, medical conditions and emergency contacts (online sends them); inconsistent behaviour.
6. `[Low]` Suggested chips are static ("Nearest hospital open now" cannot be answered offline without map data).

## C-REG. Registration and auth

1. `[High]` Hard-coded `+91` and India-only phone validation (`^[6-9]\d{9}$`) while the form offers many nationalities: foreign tourists cannot register or enter foreign emergency contacts correctly.
2. `[Medium]` `validateName` allows only `[a-zA-Z\s]` (rejects D'Souza, Mary-Ann, accented, Indic-script names). Email regex limits TLD to 2-4 characters.
3. `[Medium]` Consent switches default to on; consent copy is generic.
4. `[Medium]` `AiSuggestionsScreen` (the non-dated version), `RegistrationStep2Screen` (with a **simulated** KYC progress and "Document verified successfully"), `registration_step1.dart`, `photo_upload_widget.dart`, `step_indicator.dart` remain in the tree. If step 2 is re-enabled, the fake verification is misleading.
5. `[Low]` `RegistrationFlowScreen._loadExistingData` calls `setState` without `mounted` checks and sets `_medicalDocuments = []` twice.

## C-ANDROID. Platform and build

1. `[Medium]` `abiFilters` arm64-v8a + x86_64 only: the APK will not install on 32-bit-userspace devices (still common on budget Android Go phones in India).
2. `[Medium]` Large permission surface (background location, FGS location + connectedDevice, Bluetooth scan/advertise/connect, camera, mic, storage, `WRITE_SETTINGS`) needs a Play declaration and justification for each; unused ones add review risk.
3. `[Medium]` Release logging: `debugPrint` is not stripped in release. Raw response bodies and many identifiers reach logcat. No crash reporting, analytics or ANR visibility for the native foreground services.
4. `[Low]` `proguard-rules.pro` still has MediaPipe/OpenCV/"Flutter Gemma" rules and a broad `io.flutter.plugins.**` keep; whether minify is enabled cannot be checked (Gradle files not in dump).
5. `[Low]` Four location libraries, plus `location` and `flutter_background_service` still in `pubspec` though the plan said to remove them (see Part 4).

## C-HYG. Hygiene (dead or duplicate code)

- Unreferenced or superseded: `lib/screens/profile/settings_screen.dart` (fake toggles, fake "cache cleared"), `lib/screens/registration/registration_step1.dart`, `features/suggestions/screens/ai_suggestions_screen.dart`, `RegistrationStep2Screen` (commented out of the flow), `widgets/photo_upload_widget.dart`, `widgets/step_indicator.dart`, `services/network_service.dart`, `AnalysisDialog`, `utils/constants.dart` URL/step lists, `ApiService.baseUrl2`, `updateMyProfile` (old endpoint), `uploadFile`, `getPlaceDetails`, `syncItineraryToServer`/`bulkUpdateItinerary`, `TourService.chatbotTour`, `KeyboardIntent.conversationEmpty`, `DatabaseService.clearGroupData/clearExpiredGeofences/saveLiveSession` (no callers), `ProfilePhotoService.getStorageInfo/clearCache`.
- Unused dependencies likely: `dio`, `validators`, `flutter_animate`, `flutter_edge_ai_diagnostics`.
- Root-level files outside any feature folder (`emergency.dart`, `itenarary.dart` (typo), `main_screen.dart`); folders `screens/`, `features/`, `widgets/` mix two architectures.
- Copy-pasted helpers: `_showSnackBar` (~20 copies), registration headers, `_RegistrationProgressIndicator`, share sheet, marker code.
- Generated/stale files in tree: `GeneratedPluginRegistrant.java`.
- Naming leftovers: "Rakshatra", `tourist_safety` package and `com.example.*` ids (`untitled4` namespace).
- Very large screens (Map ~2000 lines, Home ~900, group/chat screens) with heavy `setState`, hard to test.
- State management mixes Riverpod, singletons with `ChangeNotifier`/`ValueNotifier`, and static globals (`MainShell.isNavBarVisible`, `MainShell.currentTab`, `ChatSections`, `ThemeManager`, `AuthState.instance`).

---

# PART 4. Carry-over from the overhaul plan (items not finished or only partly met)

I judged each plan item against the dump. The backend items (Phase 2) cannot be checked.

| Plan item | Status in dump |
|---|---|
| D1-1 HF token only for gated files | Done in code; but token is compile-time and gated models need it (R7) |
| D1-2 FCM project, token refresh, foreground display, taps | Done; open: no logout unregistration, no background handler work, chat suppression rule |
| D1-3 Invite 500 (backend) | Cannot verify |
| D1-4 Gemini router (backend) | Cannot verify |
| D1-5 Native Guardian | Implemented; swipe-away test (Task 3.5/Review focus 1) not evidenced |
| D1-6 Native mesh | Implemented; gaps in C-SAFE and R2 |
| D1-7 Real device stats | Done |
| D1-8 GPS only on map and own SOS (Global constraint) | **Not met**: map uses best accuracy; Home share location; live tracking via `location` package at high accuracy |
| D1-9 Permission orchestrator, no startup burst | Orchestrator exists; startup burst and bypass prompts remain (R15) |
| D1-10 Local-first auth | Done |
| D1-11 `Services` vs `services` | Done |
| D1-12 Offline-aware SSE, offline theme, **no error banners** | SSE done; offline chip only on `SaarthiTopBar` screens; Groups still shows an error banner |
| D1-13 Dependency upgrades | `flutter_markdown_plus` done; plan said remove `location`, `flutter_background_service`, `flutter_foreground_task`, `eventflux`: `location` and `flutter_background_service` remain (and `location` is still used) |
| D1-14 No server VDB generation | Done |
| Task 0.2 secrets out of tracked files | HF token handled; Google keys and `.env` asset not; test number and domains in code |
| Task 1.3 cold start under 1.5 s measured | No evidence |
| Task 1.4 tests (SSE parser, backoff) | Test files not in dump |
| Task 3.7 permission orchestrator and setup screen | Done; bypasses remain |
| Task 4.7 chatbot fixes (naming, offline indicator, stop) | Partly in `AssistantScreen`; no memory/history |
| Task 5.4 SOS UX | Hold, undo window, notification action done; false radio status and no quick access remain |
| Task 6.5 Messages on Home, notifications | Done; BLE message notification when UI dead missing |
| 7.1 Home layout per D7 | Mostly done; no Groups section on Home |
| 7.2 Profile pinned photo, Settings screens | Done; collapsing animation missing (R12) |
| 7.3 Skeletons on every async section | Partial: not on Profile, Medical records open, Map overlays beyond a pill |
| 7.4 Emoji removal and naming sweep | Naming sweep incomplete ("Rakshatra" on Welcome) |
| 7.5 GPS only on map | Not met (see D1-8) |
| 7.6 Device verification pass (airplane mode, swipe-away, resume downloads, SOS, chat) | No evidence; items in R4/R2/R14 suggest it was not completed |
| D7 "Offline: no error banners" | Not met |
| D7 transitions: SharedAxis pages, swipe tabs, haptics | Done; richer transitions requested (R13) |
| Phase 8 handoff (release build, what to test with a second phone) | Not evidenced |

---

# PART 5. Improvements (beyond fixing the problems above)

**Data and sync**
- One repository + sync engine: typed models, local-first reads, outbox for every mutation, tombstones, versioned deltas from the server, conflict rules, "restored" triggers, per-screen staleness state.
- Typed API client with timeouts, retry/backoff, cancellation, auth refresh, and a single base-URL/config source.
- Move secrets to Keystore-backed storage; exclude databases and key files from backup; rotate and restrict all API keys.

**Safety features**
- Real OTP login, session refresh, device list and remote sign-out.
- SOS quick triggers (Quick Settings tile, widget, shake/power-button pattern, lock-screen access), accessible alternative to hold, false-positive protection, SMS/call fallback to contacts, country-aware emergency numbers (including India tourist helpline), offline medical ID card.
- Honest radio status in SOS UI (Bluetooth, permission, advertising, last relay seen) and a pre-flight check.
- Group SOS that breaks through Do-Not-Disturb with a full-screen intent, sound and repeat.
- Geofencing for danger zones using the platform geofence API (low power) instead of polling; zones fetched by position/viewport.
- Proximity-between-members alerts (using the existing group setting), trusted-contact check-ins, "arrived safely" timer, trip lifecycle (upcoming/current/past).

**Mesh and chat**
- Reliable delivery layer with acknowledgements, TTL/hop budget, receipts per member, delivery/read ticks, resumable history, older-message paging, and rotating pseudonymous mesh ids.
- Server-side delivery receipts so the mesh can stop for members the server already reached.
- Chat features: reply UI, delete/edit, forward, reactions, media/images/files, share location, search in conversation, typing/presence, pinned messages, mute/block/report, person profile page.
- Chat keys refreshed when membership changes (SSE or push), key rotation on leave.

**Assistant and AI**
- Conversation memory and persistence, regenerate/edit, streaming online answers, multilingual (Hindi and regional languages), voice input/output, translate-this-sign using vision models, itinerary-aware offline answers, tool use where supported.
- Per-model presets and context sizes, measured tokens/s and time-to-first-token on the user's device, safe GPU/NPU enablement with crash-loop protection, unload on idle/memory pressure, run the model out of the guardian's process.
- Server-driven model catalogue and tiering, mirrored weights on your own CDN (no shipped HF token), integrity and update checks.
- City guides chosen from current location **and** itinerary, background guide updates, indexing progress.

**UI and UX**
- Single token system built on Material `ColorScheme` (retire `AppColors` getters), reactive to system theme, contrast-safe primary text and button colours, text-scale and small-screen testing in CI.
- Pattern library for transitions (container transform, shared axis, fade-through, bottom cards, inline expand), collapsing headers for profile/group, shared-element avatars, skeleton and empty/failed/offline states on every screen, motion that respects reduced-motion.
- Central in-app notification/banner system, unread indicators on tab icons, grouped system notifications, per-category notification settings screen.
- Onboarding sequenced one prompt at a time with purpose screens; staged loading.
- Settings: privacy and consent management, emergency contacts and medical info editing, language, units and time format, data export, delete account.
- Accessibility: TalkBack labels and actions for custom widgets (SOS, tabs), focus order, min touch targets, localisation scaffolding.

**Location and battery**
- Tiered positioning (passive, cell/Wi-Fi/BLE, balanced, GPS) with confidence levels, shared or crowdsourced cell database, neighbour-cell and Wi-Fi fingerprinting, fallback when Play services are missing, approximate-location awareness, a visible "battery saver mode" with clear accuracy messaging.

**Quality and operations**
- Crash and performance reporting (Dart and native services), release-safe logging, CI with analyze/tests/size checks, widget tests for overflow at multiple sizes and text scales, device-matrix smoke tests for foreground service survival on MIUI/OneUI/ColorOS.
- Break up very large screens, dependency injection, remove dead code and duplicate packages, add Play-store compliance review (permissions, data safety form, background location video).

---

# PART 6. Not verifiable from the dump

- Backend: invite fix, Gemini router, FCM endpoint, mesh and chat endpoints, whether a Pune guide exists, how the server treats `shared_with` and consent flags, server-side OTP bypass.
- `build.gradle.kts`, `gradle.properties`, `file_paths.xml`, splash resources, fonts and assets, `analysis_options.yaml`, the `test/` folder.
- Device-only behaviours: download continuation after swipe-away on MIUI, notification update behaviour of parallel downloads, BLE range/timing, StreamBuilder flicker in the conversation list, whether Poco X3 supports extended advertising.

---

# PART 7. Cross-check against your latest notes (areas the other review passes looked at)

Your pasted notes are progress logs, not findings: they name the areas examined but not what was found. So nothing below is a verified problem. Each line is an **area to verify against the code**. "Listed" means the area already has an entry above (which itself needs verification per the banner). "Add after verification" means the README has no entry yet.

## 7.1 Already listed above

Group leave/delete cache (R1, C-GRP) · offline BLE chat, acknowledgements, retries, hint day boundary, voice size limit (R2) · download notification, post-recents behaviour, Pune guide match (R4) · medical lazy load (R5) · missing notifications (R6) · model hub tiers, capabilities, token, concurrency (R7) · UI consistency and contrast (R8) · Bluetooth control on SOS card (R9) · cell/GPS strategy (R10) · overflow (R11) · collapsing header and person profile (R12) · transitions (R13) · connectivity truth (R14) · startup prompt burst (R15) · the seven unconfirmed items (Part 2) · OTP bypass, consent defaults, foreign-user validation, API timeouts, SOS hold accessibility, manifest leftovers, dead code, legacy Places endpoints, plan carry-over (Parts 3-4).

## 7.2 Add after verification (not yet in this README)

**Chat and BLE internals**
- Whether a relayed copy of your own message can come back and be marked as sent or delivered (echo).
- Whether an early disconnect during a nearby fetch is still recorded as a completed sync.
- Whether the index characteristic (up to 50 ids) fits the attribute/MTU limit and how oversized indexes are handled.
- Whether the fetch lock can get stuck after a failure.
- Whether the GATT server reopens after Bluetooth permission is granted later.
- Phones limited to legacy advertising: how beacon and SOS share advertising slots.
- Scan filters and whether a stranger can spoof chat hints.
- Effect of the chosen scan mode on chat discovery time.
- Chat Markdown/link rendering, voice recorder and player edge cases, unread badge and notification actions, draft behaviour on cold start.
- Whether relayed envelopes uploaded by `RelayUploader` stop once the server has them.

**Assistant, guides and models**
- Duplicate assistant replies when routing switches between internet and local mid-request.
- Busy state getting stuck after an error or a stalled stream.
- Prompt length limits for the local model; how the installed model is looked up at start.
- Guide indexing and search: fallback across cities, short facts or list values dropping out of the index, a failed guide update leaving no offline guide, non-Latin keyword search.
- Pinned model hashes and revisions: correct lengths, stale entries.
- Download manager race when the active model changes mid-download; failed downloads that cannot be dismissed or removed; deleting or finding models downloaded from Hugging Face; storage-screen folder totals.

**Session, auth and sign-out**
- Token expiry triggering sign-out and what that wipes (chat, keys, cached profile) while offline.
- Cross-account profile or photo mix-up after an expired session.
- Profile-sync failure at startup leaving protection switched off.
- Sign-out during an active SOS: mesh keys wiped, cancel failing, mesh still running.
- Welcome/login back-button behaviour and navigation order; FCM background handler; deep-link validation; SSE reconnect backoff.

**SOS and routes**
- A stale cancelled SOS interfering with a new one; race windows between cancel and mesh; restore of mesh sessions after restart; SOS retry without a location; group SOS dialog behaviour.
- `/sos/mesh` links rebuilding the whole shell; whether a live-tracking deep link can start location sharing without a clear prompt.

**Guardian and location**
- Foreground-service start restrictions and boot-time starts; location services off blocking the guardian entirely; score-fetch backoff after failures; multi-SIM or multi-cell identity flip-flop; approximate-only permission; devices without Play services; stale estimates feeding SOS or fetches; offline score missing zone data.

**Medical**
- Upload progress and success messages, download handling, dark-mode bugs, analysis error and retry, offline medical ID card.

**Itinerary and map**
- Swipe/undo behaviour; first-destination add and its sync; deleted destinations reappearing from cache; trip date handling; dark-mode date sheet; place filters; the "Avoid" button; nearby-hospital lookups; tour anchors; geofence refresh cost and marker rebuilds.

**Other UI and data**
- Snackbar position over the bottom bar; the unused `Hero`; theme-change animation on Profile; create-group screen claims; fake or inert settings toggles; Edit Profile screen; text contrast.
- Database upgrade path for older installs, partially-failed multi-row writes, unclosed HTTP clients, cache growth.
- A phase-by-phase check of overhaul plan Phases 0-8 against the code (current status in Part 4 is only a first pass).

## 7.3 What is needed to finish the verification

The project dump (or at least the files named above) has to be available in the session again. With it, each item in 7.2 can be checked and either written up in the same format as Parts 1-3 or dropped, and every code-level claim in Parts 1-4 can be re-checked and marked verified, corrected or removed.
