# Device test run: offline chat, notifications, offline Saarthi (2026-12-10)

Phones: **P** = Poco (5ff04b67, MIUI, gives the PC its internet) and **R** = Realme (235098cf, Android 16).
Build: profile APK (release speed, logs kept), installed fresh on both (app data cleared).
Logs: `adb logcat` of both phones, recorded for the whole run (app tags: flutter, SaarthiMesh, SaarthiGuardian,
SaarthiChat, SaarthiNet, crashes) into the scratchpad `logs/run-*.txt`. Findings are added under each test.

"Offline" below means: on R turn off mobile data and Wi-Fi. On P (the PC's hotspot) do NOT turn anything off:
instead the PC side cuts P's app off the server (the tester stops the tunnel), so P is offline for the app too.

Expected-result notation: **Expect** is what should happen; **Log** is the line that proves it in logcat.

## 0. Fresh start
| # | Step | Expect |
|---|------|--------|
| 0.1 | Install, open, sign in on both (email code) | Code mail arrives; Home loads, no "limited" banner |
| 0.2 | Both in the same group (create on R, join on P by invite) | Group shows on both; group chat opens |
| 0.3 | Do NOT open any chat yet. Wait 1 min | Log: `[mesh] keys synced ... 1 group members` on both |

## 1. First offline chat without ever chatting online (the reported failure)
| # | Step | Expect |
|---|------|--------|
| 1.1 | Go offline on both (see above) | Within ~5 s: notification shows offline chat ready; Log `chat: ... online=false` |
| 1.2 | R: open the group chat, type, send "t1" | P shows "typing", then "t1" within ~3 s (P app open, any screen) |
| 1.3 | P: reply "t2" from the chat | R gets it within ~3 s; ticks on both reach delivered/read |
| 1.4 | Five quick messages each way | All arrive in order, none lost or doubled |

## 2. Latency in the background and with the screen off
| # | Step | Expect |
|---|------|--------|
| 2.1 | P: Home screen (not chat). R sends "b1" | P notification with R's real name (not "Someone") within ~5 s |
| 2.2 | P: screen off, wait 1 min. R sends "b2" | P notification within ~5 s |
| 2.3 | P: app in recents (Home pressed). R sends "b3" | Same |
| 2.4 | P: idle 10 min (screen off), then R sends "b4" | Arrives within ~10 s (radio has rested); next reply within ~5 s |
| 2.5 | R types for 10 s before sending | P scans at full rate on hearing the typing (Log: `scanning LOW_LATENCY`); message arrives within ~2 s |

## 3. App removed from recents (offline)
| # | Step | Expect |
|---|------|--------|
| 3.1 | P: swipe Saarthi away from recents. R sends "k1" | P still gets a notification (service kept the radio); may take up to ~10 s |
| 3.2 | R: swipe away too. P (reopened) sends "k2" | R notification arrives |
| 3.3 | Reopen both: messages in the chat, no duplicates | |

## 4. Back online
| # | Step | Expect |
|---|------|--------|
| 4.1 | Bring both back online | No "No connection to Saarthi" message on Home; score refreshes quietly |
| 4.2 | Notification "sending N via Bluetooth" | Drops to 0 within ~1 min after the other phone has the messages |
| 4.3 | Messages sent while offline appear on the server copy (reinstall-free check: open chat online) | No duplicates |

## 5. Notifications can always be closed
| # | Step | Expect |
|---|------|--------|
| 5.1 | Protection off + offline: "Protection is off / Offline chat keeps Bluetooth ready" | Has **Open** and **Turn off**; Turn off removes it (radio stops); opening the app offline turns chat back on |
| 5.2 | Risk alert pop-up (View / SOS) | Has **Dismiss**; Dismiss closes it and the permanent one goes back to normal |
| 5.3 | Permanent notification in risk mode | Has **Dismiss** |
| 5.4 | Normal mode | **Stop** stops protection |

## 6. Offline Saarthi in a group
| # | Step | Expect |
|---|------|--------|
| 6.1 | No model on the phone, offline, "@saarthi hi" | Note says how to get an offline model (Settings, Saarthi settings, Offline model and city guides) |
| 6.2 | With a model downloaded, offline, "@saarthi what is a good time to visit a fort?" | Answer from the phone's model appears in the group, and reaches the other phone |
| 6.3 | Model that can see (Gemma 4), offline, type "@saarthi what is this" | Photo button appears in the field; add a photo; strip says only Saarthi on this phone sees it |
| 6.4 | Send it | Question goes to the group, answer describes the photo; the photo is not sent |
| 6.5 | Online, "@saarthi ..." | No photo button (the online Saarthi cannot see photos) |

## 7. Unexpected situations
| # | Step | Expect |
|---|------|--------|
| 7.1 | Bluetooth off on R, send offline | Bubble says Bluetooth is off; message goes once it is back on |
| 7.2 | Phones apart (other room) then back | Messages wait, then arrive when near again |
| 7.3 | Send a voice note offline | Arrives and plays |
| 7.4 | Reboot P while offline | After unlock, offline chat works again without opening the app (if protection is on) |

## Findings
Logs: `C:\Users\swapn\AppData\Local\Temp\claude\s\271071409637\scratchpad\logs\run<N>-poco.txt` / `run<N>-realme.txt`.

### Run 1 (profile build, app data wiped on both phones, models kept)
- Part 1: sign-in, permissions, group and real sender names all worked. Realme to Poco: fast (t1 arrived in under 3 s).
- **Poco to Realme: nothing ever arrived** (the Realme still showed typing). Every Realme fetch from the Poco ended
  "index read failed" after 31 s.
- **Root cause: Android kept a dead handle table.** The Poco's Bluetooth service still held the GATT handle table of
  our app's previous process (server 7, handles 40-50), killed by the update install. Our live mailbox (server 10)
  had been given handles 45-55. The Realme's read of the index (handle 47) was looked up, matched server 7 first and
  was dropped: `BtGatt.ContextMap: Context not found for ID 7` / `app not found from id(7) for received callback`.
  - Typing still arrived because it travels in the advert, not over GATT. This also explains the original report:
    after a fresh install, typing shows but messages never arrive.
- **Fix, in `ChatGatt.kt`.** The mailbox now moves itself to fresh handles in two cases:
  - its handles overlap ones an earlier run of the app used since boot;
  - a phone sets up a link (MTU exchange) and its read never arrives within 6 s.
  - The reader also stops waiting after 6 s instead of 30 s, so its retry finds the moved mailbox.

### Run 2 (same phones, fix installed as an update, stale table still present on the Poco)
- 22:15:46 Realme fetch from the Poco; read dropped again (stale table).
- 22:15:54 Poco: "a phone nearby set up a link but its read never arrived; moving the mailbox", then "mailbox at
  handles 56-66". The Realme gave up after 8 s.
- 22:16:38 **Realme fetched all 10 stuck Poco messages in 3 s.** 22:16:46 the Poco fetched the Realme's reply in 3.5 s.
- Retest 1 (user): new messages both ways within about 3 s, quick bursts in order, notification with the real name.
  Three problems found:
  - **t2 never reached the Realme.** The Poco's index had grown to about 1.9 KB (29 items + 21 DONE records). One
    GATT read returns at most 512 bytes, and the index lists newest first, so the Poco's oldest message never fit.
    The DONE records at the end were cut off too. t2 also kept "sending 1 message" alive until its 30-min mesh
    lifetime ended (22:32), after which the notification went away.
    - **Fix: the index comes in pages.** Each page holds up to 8 items and 5 DONE records, plus a page trailer, so it
      fits in 507 bytes. The phone's own messages come first. The reader reads every page before it counts itself
      in sync.
  - **t2 showed two blue ticks without ever arriving.** A beacon "read up to T" tag marked every older message as
    read, including ones never delivered.
    - **Fix:** it now marks only the message it names, plus older messages already delivered to that person.
  - **No Reply on chat notifications.** It was never built.
    - **Fix:** every chat notification now has a Reply box. If the app is running, it sends the reply. If the app
      was swiped away, a background isolate starts chat, sends the reply and releases chat again, leaving Bluetooth
      listening on. A failed reply replaces the notification with "Reply not sent".
- Moving the mailbox, second try:
  - **"Add a new copy, then remove the old" failed on the Realme.** ColorOS never registers a second copy of the
    same service (tried 4 times).
  - **The Poco landed on dead handles again.** It had remembered only its last range.
  - **Fix:** a move now removes the copy, parks a same-size placeholder service on those handles, then adds the
    mailbox again. Every range used since boot is remembered.
  - Verified after update installs: Realme mailbox at 287-297 (placeholder on 276-286). Poco mailbox at 78
    (placeholders on 45, 56 and 67; dead entries at 40-50 avoided).
- Gap still open: the retry came 40 s after the move. Both apps were in the background, with LOW_POWER scan and
  advert, so the Realme heard the Poco's beacon only twice a minute.

### Round 2 (paging, placeholder move, receipt and reply fixes installed)
- Working: the move and placeholder on both phones; quick messages both ways.
- **Reply from a notification spun forever** (nr1, nr2, nr3; online and offline).
  - Root cause: flutter_local_notifications delivers actions through `ActionBroadcastReceiver`. The app must
    declare that receiver in its own manifest, and it never did, so Android dropped every Reply broadcast without
    a trace. The logs show no plugin or reply line at all.
  - Fix: the receiver is now declared. On success, "mark read" removes the notification, which ends the system
    spinner. A failed reply replaces the notification with "Reply not sent".
- **Messages arrived out of order in the notification** (right order in the app).
  - Root cause: the notification lines were kept in arrival order, but paged fetching brings items newest-first.
  - Fix: lines are sorted by send time, and duplicates are removed.
- **Long items from the Realme never reached the Poco.** Read receipts were unreliable, and long messages too.
  - The Realme logged `notify failed: notification should not be longer than max length of an attribute value`,
    and the Poco logged "resuming a message from piece 0 ... stalled 4 times".
  - Root cause: a piece was MTU-3 = 514 bytes, over the 512-byte attribute limit. Android 14+ (the Realme)
    refuses those; the Poco, on an older Android, did not. The mailbox "read" ack lists every message id, so after
    a burst it grew past one piece and never arrived. Only the single beacon tag (held 10 s) carried receipts, and
    a read tag counts only messages already delivered, so receipts landed patchily.
  - Fix: a piece is capped at 512 bytes, with 509 bytes of envelope.
- **Nothing arrived on the Realme with the app swiped from recents.**
  - The process stayed alive (protection service), so the native side went on fetching: "fetching from 8724053"
    at 23:00:41, and DATA notifications arrived.
  - Root cause: the event stream to Dart had one shared sink. It stayed set after the screen's Flutter engine was
    destroyed (the "FlutterJNI was detached" warnings). So no "message nearby" placeholder was posted, nothing
    could decrypt the messages, and no ack went back.
  - Fix:
    - Each engine gets its own sink, released when that engine detaches.
    - When the screen's engine goes while chat listens offline, or a message arrives with no Dart listening, a
      headless Flutter engine runs `chatHeadlessMain`. It starts chat for the signed-in user, which drains,
      notifies with real names, acks, and takes notification replies.
    - The headless engine stops as soon as the app's screen attaches again.

### Round 3 (receiver, 512-byte pieces, sorted lines, headless chat)
- Passed: burst plus long message in order, blue ticks on all, long message from the Realme, notification reply with
  the app in the background, messages received with the app swiped away (real notification, headless engine
  "chat running without the app screen").
- **A notification reply with the app swiped away never reached the Poco.**
  - The Realme's headless chat sent it: "queued 0b5526ff (index v111)", then v112.
  - The Poco said "not fetching from 5171271 v112: already synced at v112".
  - Root cause: when a live link settled, the client recorded "synced" at its own index version (`box.indexVersion`,
    the Poco's v112) instead of the other phone's. When the Realme's index reached the same number, the Poco skipped
    it. This can hit any time a live link closes, so it also explains occasional "stuck until the next message".
  - Fix:
    - The client tracks the other phone's version (from the beacon, then from each "index changed"
      notification) and records that.
    - A change notified during a transfer is no longer dropped: the index is read again before settling.
  - Also seen: `ActionBroadcastReceiver: Engine is already initialised`. That is normal; the plugin keeps one
    action engine per process and queues later actions to it.
- **Tapping a message notification on a cold start showed "Sign in to chat"** (fine after going back and in again).
  - Root cause: the chat screen read the chat session once, when it opened. A notification tap opens it before the
    signed-in session is restored and chat has started.
  - Fix: the screen attaches when chat starts, and shows a small spinner (not "Sign in") while a signed-in user's
    chat is starting.

### Round 4 (live-link version fix, chat screen attaches late)
- Passed (user): three notification replies after a swipe reached the Poco; a tap on the notification of a swiped
  app opened the chat straight to its messages; regression of 3 messages each way, with blue ticks.
- Reported: the Realme's typing reached the Poco late.
  - The receiver only sped up its scan after Dart had read the typing tag, and from LOW_POWER or BALANCED
    (worse with the screen off) the first beacon could take seconds to hear.
  - Fix, native:
    - The beacon carries a typing flag (`FLAG_TYPING` 0x20; version mask now 0x1F; a pre-fix build ignores a
      typing beacon while the flag is set).
    - A phone that hears it from a chat peer (the beacon names one of its conversations, or it has fetched from
      that phone) switches to LOW_LATENCY scanning for 20 s at once, with no Dart round trip. This also works in
      the background and with the app swiped away.
    - With no Dart running, it starts the headless chat engine so the coming message opens at once.
    - The typing phone also advertises at LOW_LATENCY.
  - Not device-tested (user asked to move on).
- Unit tests: Kotlin all pass. Flutter chat and mesh: 175 passed; the remaining failures are the known baseline,
  plus one flaky test under full-run load (passes alone). The chat tab test now drains the prompt queue it left
  pending, since the screen tour was added.

## Round 5 findings (2026-12-11, Poco + Redmi Note 8 Pro, release build)

| Report | Root cause | Fix |
|---|---|---|
| Redmi: own messages on the left | Phone's local `user_profile` held two accounts (one from May, one signed in today). `getUserProfile()` picked by `id DESC`, so chat ran as the old account. Older installs never recorded a cache owner, so sign-in did not wipe. | `getUserProfile()` takes the signed-in token's row and drops others; `saveUserProfile()` keeps one account; `bindCacheOwner` treats an existing verified profile as the owner; chat start deletes other accounts' chat DBs. Verified on the Redmi. |
| Redmi sends no read receipts | Same wrong identity, plus: any 404/405 on `/chat/receipts` turned receipts off for the whole process. ngrok answers 404 while the tunnel is down, so one blip silenced receipts on both phones (no receipt rows on the server after 21:31 UTC). Token refresh had the same flaw. | `MissingEndpoint`: only FastAPI's own `{"detail":"Not Found"}` (no `ngrok-error-code`) or 405 counts, and it is re-checked after 15 min; other failures keep receipts queued for retry. |
| "Kay challay" not delivered for minutes | Copies went over the mesh while the Poco was briefly offline; the Redmi (wrong identity, and online so not scanning) did not pick them up; they reached the server 13-14 min later via relay. | Identity fix, plus an online phone with conversations keeps a low-power chat scan while the service runs, so it fetches and relays an offline friend's messages. |
| Redmi messages: no Reply button | Backend sent FCM notification messages, drawn by the system. | Chat pushes are data-only; the app draws them with Reply. |
| No sound | Poco in Do Not Disturb (`zen_mode=1`): notifications intercepted. | Phone setting, not an app bug. |
| After SOS off, notification shows only "Open" | Cancelling mode held for 10 min. | Notification returns to normal (SOS, Share, Stop) with a "Telling phones nearby you're safe" line. |

| SOS on: notification stays normal (retest) | `ownSos()` returned the first own session not CANCEL_ACKED: an earlier SOS still waiting for its cancel to be confirmed (offline, 48 s here) hid the new one. And the model treated only ACTIVE as on, so an SOS the server confirmed (ACKED) dropped back to normal. | `SessionState.live` (ACTIVE or ACKED) used by the model, quick cancel and nearby count; `ownSos()` prefers the newest live session. Test: "an SOS the server has confirmed is still shown as on". |

Tests: Kotlin `:saarthi_core:testDebugUnitTest` pass; backend `test_notifications.py` 9/9; Flutter chat + push 177 pass, 3 fail (all on the baseline list).

Round 5 retest (2026-12-11, profile build, Poco + Redmi): SOS notification on/off/on, own messages on the right, read receipts both ways, Reply from a swiped app, emoji messages with the other app swiped: all passed.
