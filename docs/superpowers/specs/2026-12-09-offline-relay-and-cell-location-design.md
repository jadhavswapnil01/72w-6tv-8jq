# Saarthi core: Bluetooth relay, SOS rules, always-on notification, cell-tower location

Date: 2026-12-09 · Status: draft for approval · Branch: `saarthi-overhaul`

Covers these items from the request:
- BLE chat inconsistency.
- SOS and relay rules, including the detailed explanations about the priority queue, the half rule, completion, fragmentation, and app removed from recents.
- The always-on notification and its scenario modes.
- The safety score disappearing.
- "Refresh says turn on location".
- Cell-tower location like Where Is My Train.
- The "approximate location" note appearing late.
- The zones card "Turn on" opening settings.
- "Excellent risk".
- Battery use.
- Share location's behaviour, and group proximity while offline.

Everything else in the request is mapped to a later design in §7.

---

## 1. Why

Tourists lose signal in hill stations, trains, crowds and basements. Saarthi has to keep three promises without internet:

1. **An SOS reaches someone.**
2. **Group and direct chat keep working between people near each other.**
3. **The app always knows roughly where the user is, and the safety score stays on screen**, without GPS draining the battery.

Today none of the three is reliable:
- An SOS goes over Bluetooth even when online.
- A cancelled SOS broadcasts for up to 2 h, and the cancel replaces the always-on notification.
- Bluetooth chat works on one phone and silently "waits for internet" on another.
- The score vanishes, and refresh demands Location.
- The approximate-location note shows up late.

## 2. Goals, non-goals, anti-goals

**Goals**
- **G1:** Bluetooth carries anything only when the phone is offline, meaning the server is unusable.
- **G2:** An online phone is a gateway. It uploads its own items and anything it heard over Bluetooth.
- **G3:** SOS has top priority and a bounded life.
  - Cancelling lasts minutes, not hours.
  - A cancel goes over Bluetooth only if that SOS ever did.
- **G4:** Chat relaying knows its recipients:
  - Relaying stops by the half rule.
  - Recipients learn who already has a message.
  - A completion record stops everyone at once.
- **G5:** Priority without starvation. SOS comes first; a fresh chat gets a temporary boost; they alternate.
- **G6:** Large messages (voice) are fragmented, with bounded reassembly.
- **G7:** Two relay modes, switchable by the developer:
  - **members-only** (default)
  - **courier**: any Saarthi phone carries sealed items.
- **G8:** One always-on notification that only Stop removes. It has modes per scenario and good collapsed and expanded layouts.
- **G9:** Location comes from cell towers with GPS idle, giving city and locality with accuracy shown. GPS is used only for SOS, live share, the map's my-location, and an explicit "precise once".
- **G10:** Once a user has a score, it is always shown. Refresh is never blocked by Location being off. "Approximate" and "last known" appear instantly.
- **G11:** Every radio boost has an expiry, and the radio returns to its defaults.
- **G12:** Every kind of Bluetooth item has explicit rules: who carries it, its priority, how long it lives, and what stops it. The kinds are SOS, cancel, chat, acks, completion, live location and group presence.

**Non-goals (this design)**
- Getting chat keys without internet. A phone that never synced keys can't chat offline.
- Live multi-hop routing over GATT. This design is store-carry-forward only.
- Reading towers with the Location switch off. That's impossible on consumer phones (§3).
- Wi-Fi Direct / Wi-Fi Aware transports.
- iOS.
- Couriers uploading sealed chat to the server.

**Anti-goals (failure even if it "works")**
- In the default mode, a stranger's battery pays for other people's chats.
- Any attempt to locate the user while Location is switched off.
- A new notification per relay event, or the always-on notification vanishing.
- GPS running in the background without a visible reason.

## 3. Facts this rests on (verified 2026-12-09)

**F1 · Location switch off ⇒ zero towers for apps.** Tested on two phones:
- Poco X3, Android 12, MIUI.
- Realme, Android 16, ColorOS.

The test app polled `getAllCellInfo` and `requestCellInfoUpdate` every 5 s and registered `CellInfoListener`, `CellLocationListener` and `ServiceStateListener`.
- **With Location on:** 3–9 cells, serving LTE cell with RSRP and timing advance.
- **Within 5 s of switching Location off:**
  - 0 cells from every call.
  - Cell pushes stopped.
  - ServiceState identity sanitized.
- **Still available while off:**
  - `getNetworkOperator()` (MCC+MNC: 404-22, 404-90).
  - Signal-level pushes.
- **When switched back on:** cells return in under 5 s.

**F2 · Where Is My Train doesn't beat F1.** It holds only location permissions: no phone-state and no activity-recognition.
- "Inside this train?" with Location on asks for high-accuracy GPS every second. Android's location log shows fused → `gps` HIGH_ACCURACY @1 s for its package, including 6 Dec 20:51.
- With Location off, it logs `lat`/`lng` null and answers "not inside the train" as a default.
- The train's moving position on screen comes from its servers. It went from "3 km to Vilad" to "1 km to Nimblak" while this phone had Location off.
- Its "Cell Tower" mode needs the Location switch on but not GPS. That is our model.

**F3 · Timing advance is available.** Both phones report LTE timing advance: TA 22–23 ≈ 1.7–1.8 km to the serving site, at 78.12 m per unit.

**F4 · The SIM network identifies the telecom circle.** Indian MCC/MNC identify the circle, for example 404-22 is Vi Maharashtra & Goa and 404-90 is Airtel Maharashtra. This is available with Location off. Source: public MNC tables.

**F5 · Android limits.**
- Android 14+ lets users swipe away foreground-service notifications; the service keeps running.
- Android 12+ forbids starting a foreground service from the background, except in documented exemptions.
- Apps get at most 5 BLE scan starts per 30 s. Our `ScanThrottle` uses 4.
- A legacy advert is 31 B. The SOS frame is 27 B.
- An extended advert is up to 255 B per PDU, chained to 1650 B, where supported.
- The number of advertising sets varies per phone; `AdPlanner` learns it from `TOO_MANY_ADVERTISERS`.
- One GATT client connection at a time is the reliable choice.
- **Scanning and advertising run at the same time.** The phone's single radio interleaves them, and the current mesh already does both. A GATT transfer takes radio time from both while it runs. Step 0 (§6) confirms this on both phones with `dumpsys bluetooth_manager`.

**F6 · Mailbox today.**
- Items ≤ 24 KiB, ≤ 50 items, ≤ 6 hops (default 4, voice 2).
- TTL ≤ 24 h; relaying ≤ 3 h.
- Beacon `0xA8` with up to 4 four-byte conversation hints, which uses about 26 of 31 B.
- Chat envelopes carry **no sender signature**.

**F7 · Why chat waits for internet on some phones.** `MeshChatTransport.send` returns `waitForNetwork` in four cases:
- no conversation key
- the voice file is missing
- the item is too big
- the radio service is refused. On Android 12+, the foreground service can't start from the background when protection is off.

Separately, `ChatTransportSelector` routes over Bluetooth even when online but on a weak signal.

**F8 · SOS today.**
- `SosController._goOut` always starts the mesh SOS first, whatever the connectivity.
- CANCELLED is spread for up to 2 h, until the server's CANCEL_ACK.
- `GuardianText.ownSos` replaces the score notification's text while cancelling.

**F9 · "Excellent risk".** The server's categories are safety words: Excellent ≥95, Good ≥85, Moderate ≥70, Poor ≥50, Critical below that. The notification prints `"${risk} risk"`.

**F10 · One known path that clears the score.** Native `configure()` emits SCORE(null) when the user id changes, and sign-out passes an empty id. Other paths are still to be found (§5.9).

**F11 · Group proximity alerts already exist.** `ProximityMonitor` raises "far", "back together" and "lost contact" from members' live positions, which come from the server. Offline, those positions stop, so the alerts go quiet or misfire.

**F12 · Live location sharing has its own notification.** `LiveShareController` uses geolocator's foreground service, which posts a second ongoing notification.

## 3a. Prior art studied, and what we take

| System | How it works | We take | We leave |
|---|---|---|---|
| **bitchat** (whitepaper v2.2) | BLE mesh where every phone is both central and peripheral. Controlled flooding: TTL 7 (5 in dense areas), duplicate filter of 1,000 ids for 5 min, 10–220 ms random delay with suppression, fan-out ≈ log₂(neighbours). 469 B fragments (128 in progress, 30 s, 1 MiB cap). Per-peer outbox: 100 items, 24 h, 8 resends. Couriers: spray-and-wait with budget 4 (cap 8), hand over half, 16 KiB, 24 h. Gossip sync every ~15 s. Noise XX sessions. | Courier spray-and-wait, fragment limits, duplicate filter, suppression in crowds, bounded outboxes. | Flooding every chat to everyone; links held open all the time (battery); Noise handshakes (our keys come from the server). |
| **Briar** | Syncs only between contacts, over Bluetooth and Wi-Fi, store-and-forward. | Members-only as the default. | Bluetooth Classic and always-on connections. |
| **Bridgefy** | BLE broadcast mesh. A 2021 study broke its early design: no authentication, trackable ids. | Authenticate everything, rotate identifiers, hide the sender. | Broadcast-to-all. |
| **Apple Find My / Google Find My Device network** | A lost device advertises rotating keys; passing phones upload what they hear. | Online phones as gateways; rotating ids. | — |
| **Exposure Notifications** (Apple/Google) | Rotating BLE ids every 10–20 min, derived from keys. | Rotating tags derived from group keys. | — |
| **Meshtastic** (LoRa) | Managed flooding: farther nodes rebroadcast first, others cancel when they hear it. | SOS relay suppression in crowds. | — |
| **DTN research** (spray-and-wait, 2005; epidemic routing with "anti-packets") | Bounded copies; after delivery, anti-packets stop the spread. | Courier budgets; DONE is an authenticated anti-packet. | — |
| **Where Is My Train** | See §5.8.1. | Its "Cell Tower" mode, end to end. | GPS for the train check. |

## 4. Approaches considered

### 4.1 Who carries chat
| Option | Trade-off | Decision |
|---|---|---|
| **(a) Members only** (today) | Private; strangers spend nothing. Reach depends on how members are spread. | **Default.** |
| **(b) Courier**: any Saarthi phone carries sealed items, spray-and-wait (bitchat's courier idea) | Much better reach in crowds. Strangers spend bounded battery; more metadata is visible (sizes, timing, a daily-rotating tag). | **Built too, behind a developer switch** (user, 2026-12-09). |
| (c) Full flood, like bitchat's mesh with TTL 7 | Airtime and battery grow with crowd size, and the most metadata is visible. | Rejected. |

### 4.2 When Bluetooth is used
| Option | Decision |
|---|---|
| Always (today, for SOS) | Rejected by the user. |
| **Only when offline; online phones scan lightly and act as gateways** | **Picked.** |
| Only when offline; online phones ignore Bluetooth | Rejected. It loses the fastest path for an offline SOS to reach the server. |

### 4.3 Where location comes from
| Option | Decision |
|---|---|
| Periodic GPS | Rejected: battery, and the user wants GPS only when needed. |
| **Cell towers, Location switch on, GPS idle** (Where Is My Train's "Cell Tower" mode) | **Picked.** |
| Google network location (balanced power) only | Used **opportunistically** when online and rate-limited (`NetworkFixLimit`), never relied on. It needs Google Location Accuracy and internet for unknown cells. |

### 4.4 Cell database
| Option | Decision |
|---|---|
| Self-learned only | Too sparse at first. |
| **OpenCelliD India seed (token provided) + our crowd + Mozilla Location Service's final export where obtainable** | **Picked.** |
| Paid geolocation APIs (Google, Unwired Labs, Combain) | Not offline; cost money. Possible later as an online fallback. |

---

## 5. Design

### 5.0 How data moves over Bluetooth

You described relaying as advertising and receiving as scanning. That holds for small records; bigger ones need a short connection:

- **Advertising** announces and carries tiny records:
  - SOS (27 B) and STOP (14 B)
  - the chat beacon: up to 4 conversation tags, or many more with extended advertising
  - DONE (24 B, extended advertising only)
  - presence tags
- **Scanning** hears them.
- **Chat content** is encrypted and runs from tens of bytes to 96 KiB, too big for an advert. A legacy advert holds 31 B; an extended one about 250 B, and not every phone supports it. So a phone that hears a tag it cares about opens a short GATT connection and pulls the items, which takes about 1–3 s per small batch.
- **When connections fail**, short items can go connectionless instead (§5.3.8). That is the "advertise for a while" simple version you asked for, kept as a fallback.

### 5.1 One meaning of "offline", shared by Dart and native

**Native.** A new `NetWatch` in saarthi_core:
- **Network:** `registerDefaultNetworkCallback`. The network counts only when `NET_CAPABILITY_VALIDATED` is set and it isn't a captive portal.
- **Backend reachability:** learned from the core's own HTTP calls (relay upload, score fetch). Two consecutive failures within 30 s means **backend down**; the first success means up.

**Reach states.** `Reach = ONLINE | OFFLINE`, with hysteresis:
- ONLINE → OFFLINE immediately, when validation is lost or the backend goes down.
- OFFLINE → ONLINE after 10 s of validated network **and** one successful backend call. This prevents flapping on captive portals and edge coverage.

**Dart.** `ConnectivityService.serverUsable` stays the app's view. It follows the same rules and the same "act offline" switch (§5.10). Native also exposes `Reach` to Dart, so the two never disagree for long.

**If they briefly disagree.** Dart decides chat sends; native decides radio work. A short disagreement is harmless, because every send and upload is idempotent by id.

**Chat route (fixes F7's selector part).** Bluetooth only when `!serverUsable`.
- A weak but working link sends over the internet.
- If a send fails twice within 20 s, the outbox treats the server as unusable for 60 s; during that window Bluetooth is "needed".

### 5.2 SOS rules

The core keeps a `wentOverBle` flag per own SOS. It is set the first time the SOS frame is advertised.

| Situation | Own SOS | Others' SOS heard over Bluetooth |
|---|---|---|
| Online when sent | Server only (existing API). **No advertising.** | Upload as gateway (existing `POST /mesh/relay`). No relay advertising. |
| Goes offline while ACTIVE | Advertise at LOW_LATENCY; `wentOverBle = true`. | Relay at BALANCED (scheduler §5.6). |
| Comes online while ACTIVE | Sync to the server. Stop advertising once the server confirms it holds the SOS. | Upload. Stop relaying every SOS the server reports as acked or cancelled. |
| Cancel, `wentOverBle = false` | Server cancel only; **nothing over Bluetooth.** | n/a |
| Cancel, `wentOverBle = true` | Server cancel when online, plus advertise CANCEL for at most **10 min** at BALANCED. Stop early once the server's CANCEL_ACK has arrived **and** at least one nearby phone echoed the CANCEL. | Only phones **holding that SOS** re-advertise its CANCEL, for at most **5 min**, then drop it. Others ignore it. |

**Lifetimes.**
- An own SOS stays ACTIVE until the user cancels it, or for 6 h (today's limit).
- A relayer holds someone else's SOS until 2 h after it last heard it from anyone, and never more than 6 h after the SOS started.

**Server change.** `/mesh/relay` returns a status per SOS (active, acked or cancelled), so gateways and relayers know when to stop.

**Sending path change.** `SosController._goOut` chooses by `Reach`:
- **Online:** server first; the mesh SOS is armed but not advertising.
- **Offline:** mesh at once, plus the server in the background whenever it's reachable.

### 5.3 Chat over Bluetooth, protocol v3

#### 5.3.0 Same behaviour on every phone
Each cause in F7 gets a fix and a visible reason:

| Cause | Fix | What the message shows while it waits |
|---|---|---|
| No conversation key | Keys are synced on every app start, every group change and every route change back to online, and cached (today: on sign-in only, plus a restore hook). | "Waiting · open Saarthi once with internet to unlock nearby delivery" |
| Bluetooth off or not permitted | — | "Waiting · Bluetooth is off" with a **Turn on** action |
| Protection off and app in background | With protection on, the core service always runs, so nothing is refused. With protection off, the radio works only while Saarthi is open. | "Waiting · nearby delivery needs Saarthi open or protection on" |
| Item too big | Fragmentation (§5.3.5) | n/a |

In-flight Bluetooth status shows "Nearby · carried by 2 phones", using the existing Bluetooth icon.

#### 5.3.1 Item header and sealed body

**Public header**, readable by any carrier:
| Field | Size |
|---|---|
| `itemId` (random) | 8 B |
| `tag` (existing daily-rotating conversation hint; a courier can't link it to a conversation) | 4 B |
| `doneCommit` = SHA-256(`doneSecret`)[0..8] | 8 B |
| `expiry` (minutes) | 2 B |
| `hop` | 1 B |
| `budget` (courier copies; 0 in members-only) | 1 B |
| `kind`: message, ack or fragment | 1 B |
| `frag` index/count | 1+1 B |
| length | — |

**Sealed body**, readable with the conversation key:
- sender id and message id
- content
- `doneSecret` (16 B)
- **Ed25519 signature by the sender** over (message id, conversation, content hash, created_at). This is new; the gateway needs it (§5.4).

**Key publishing.** The signing key is published next to the existing X25519 key: `PUT /mesh/identity` gains `ed25519_pub`.

#### 5.3.2 Have-set: recipients learn who already has a message
- Every member knows the conversation's member list from its keys. `have(M)` is a bitmap over that list sorted by member id: up to 64 members fits in 8 B, and larger groups use a list of 2-byte indices.
- Acks are sealed, so members only can read them. They are batched (existing 3 s batching) and each carries the acker's `have` bitmaps for up to 8 messages. Merging is a bitwise OR.

#### 5.3.3 Relay duty: the half rule
Let `R` be all members except the sender, and `n = |R|`.

**Duty** means the item's tag is in this phone's beacon and the item is listed in its INDEX.

- **Sender:** on duty until `|have(M) ∩ R| ≥ ⌈n/2⌉`.
- **Each recipient r, on receipt:**
  - `remaining_r = R \ have_r(M)`.
  - On duty until `⌈|remaining_r|/2⌉` of `remaining_r` appear in `have(M)`.
  - When `|remaining_r| = 1`, that means until the last person has it.
- **After duty:** the item is kept **passive**. It's listed in INDEX when a member connects anyway, but not advertised. It is still bounded by expiry and DONE.
- **Bounded-time fallback** (for phones without extended advertising, or when stuck): an item with no new recipient for 30 min goes passive.
- **Hard cap:** duty ends after 2 h in total, whatever the counts. The sender's outbox still uploads the message when the phone is next online.

#### 5.3.4 Completion: everyone stops at once
1. A member who sees `have(M) ⊇ R` broadcasts `DONE(itemId, doneSecret)`: 24 B, public, unforgeable without the secret.
2. Any holder, member or courier, that checks `SHA-256(doneSecret)[0..8] == doneCommit`:
   - drops M immediately
   - keeps the `itemId` in a seen-LRU (512 entries, 48 h) so it never takes M again
   - re-sends the DONE only if it was holding M (bounded spread)
3. **Carriage.**
   - DONE rides in an extended-advertising set where supported.
   - It always goes in INDEX on the next GATT connection.
   - The legacy beacon (26/31 B used) has no room for it.
4. **Server path.** When a gateway's upload (§5.4) answers "all recipients have it", the gateway issues DONE.

#### 5.3.5 Fragmentation
- Messages up to 96 KiB, in fragments of 8 KiB or less; each fragment is a mailbox item sharing `itemId` plus an index.
- Fragments travel independently, so a transfer resumes on the next encounter.
- **Reassembly limits:**
  - 30 min since the last fragment
  - at most 16 messages in progress
  - 2 MiB in total
- Voice keeps its 2-hop limit.
- Missing fragments are requested by index via REQUEST.

#### 5.3.6 Courier mode (developer switch)
Members-only remains the default.

**Discovery.** A holder whose item still has `budget > 1` sets a "courier items" bit in its beacon. Couriers fetch those items.

**Spray-and-wait:**
- The sender sets `budget = 8`; voice gets 4.
- A holder with `b > 1` that hands the item to another courier gives it `⌊b/2⌋` and keeps `⌈b/2⌉`.
- With `b = 1`, the holder delivers only to members whose tag matches.

**Courier caps:**
| Limit | Value |
|---|---|
| Item size | 24 KiB (fragments as above) |
| Store | 2 MiB, at most 100 items |
| Per GATT session | at most 16 items |
| Per hour | at most 64 items |
| Expiry | `expiry`, capped at 24 h |
| When full | drop oldest first |

**What couriers can't do.** They can't read have-sets. They stop on DONE or expiry, and never upload chat.

**Members in courier mode** still follow the half rule for their own duty.

#### 5.3.7 Every item type
| Type | Carried by | Stop rule | Priority class | Lifetime | Hops | Moves by |
|---|---|---|---|---|---|---|
| SOS | everyone | server ack / responder ack; relayers go stale (§5.2) | S0 own, S1 others | 6 h; relayers 2 h after last heard | 15 | advert |
| STOP (ack, cancel, cancel-ack) | phones holding that SOS | 10 min own, 5 min relayers | S0 / S1 | as left | 15 | advert |
| Chat message (direct, group, voice) | members; couriers in courier mode | half rule → DONE | C0 fresh own, C1 others | 24 h; duty ≤ 2 h | 4 (voice 2) | GATT, fragments |
| Ack + have-set | members | newest per message replaces older | rides along | 6 h | 4 | GATT / INDEX |
| DONE | phones that held the message | 10 min of spreading | rides along | 48 h memory | n/a | extended advert / INDEX |
| Live location (only while the sender is sharing with that group or person) | members of the share | newest from a sender replaces older; no acks | L (between C1 and acks) | 15 min | 3 | GATT, or connectionless (≈ 60 B sealed) |
| Group presence (for proximity alerts) | never relayed | a rotating 4 B tag per member, recomputed every 15 min | in the beacon | 15 min | 0 | advert |

**Presence and proximity.**
- An offline phone in a group with proximity alerts on advertises its member tag. Tags are derived from the group key, so only members can tell who it is.
- Members hearing it learn "Riya is near you", with a rough distance from signal strength.
- `ProximityMonitor` uses that, plus offline live-location items, instead of going quiet. Hearing a member directly cancels a "lost contact" alert.

#### 5.3.8 Connectionless fallback
- **For phones with extended advertising:** short sealed items can be broadcast in a rotating advert carousel, with no connection at all. Short means 200 B or less: text up to about 120 characters, acks, live location.
- **Used when:**
  - a GATT pull from that phone failed twice, or
  - a phone flags that it can't serve GATT, or
  - the developer switch "Connectionless only" is on.
- **Limits:** each item stays in the carousel for at most 10 min. It still stops early on DONE, and acks still feed the have-set.
- **Phones without extended advertising** use only the GATT path and the 30 min / 2 h bounds.

### 5.4 Gateways (online phones upload what they heard)

**SOS.** Existing `RelayUploader` → `POST /mesh/relay`, batched 5 s after an event. It now reads the per-SOS status.

**Chat: new `POST /chat/relay`.** It accepts the sealed body's plaintext fields plus the sender's signature from a **member** who decrypted M. The server:
1. checks the uploader is a member of that conversation
2. verifies the Ed25519 signature against the sender's registered key
3. stores the message **as the original sender's**, with `origin = "mesh"` and dedup by message id (existing behaviour)
4. fans it out
5. returns receipts showing who has it

The gateway merges those receipts into `have(M)`.

**Sender's outbox.** A message delivered "nearby" stays in the outbox until the server has it; uploads are idempotent by id.

**Notification.** After uploads it shows a line such as "Passed 2 nearby messages to the server" for 1 min.

### 5.5 App removed from recents, process death, OEM killers

**Protection on.**
- `GuardianService` (foreground, `location|connectedDevice`) runs continuously, and mesh work rides on it.
- `onTaskRemoved` does nothing, so swiping the app away doesn't stop it on stock Android.

**Protection off.** Bluetooth chat runs only while Saarthi is visible (Android 12+ rule), and chat says so (§5.3.0).

**OEM killers (MIUI, ColorOS).**
- **Setup step.** A one-time step in protection setup with deep links:
  - MIUI: Autostart, and battery set to "No restrictions"
  - ColorOS: "Allow background activity"
- **Watchdog.** If protection should be on but the service is gone, restart it through a path that's exempt from the background-start rule (exact alarm where allowed). Otherwise post "Protection paused · tap to resume".

**Device check.** Verified on both phones (§5.11).

### 5.6 Radio scheduling (battery, priority, defaults)

**States and their radio defaults:**
| State | Scan | Advertise |
|---|---|---|
| Online, nothing pending | LOW_POWER, only if the SOS scanner is on (gateway for others' SOS) | none |
| Offline, idle | LOW_POWER plus chat listening | none |
| Offline, items on duty | BALANCED for 30 s after each new item or encounter, then LOW_POWER | by scheduler |
| Own SOS, offline | BALANCED (to hear acks and responders) | SOS at LOW_LATENCY |

**Resources the scheduler allocates:**
- advertising sets (learned per phone)
- the beacon's 4 tag slots
- one GATT client slot
- up to 2 concurrent GATT server sessions

**Classes:**
| Class | Contents |
|---|---|
| S0 | own SOS and own CANCEL |
| S1 | others' SOS and CANCEL relays |
| C0 | own chat less than 2 min old (fresh boost) |
| C1 | chat on duty |
| D | DONE and acks (piggyback) |

**Weights.** Every item on duty has a weight: `base × boost`.
| Item | Base |
|---|---|
| Own SOS | 4 |
| Others' SOS | 3 |
| Own chat | 2 |
| Relayed chat, live location | 1 |

- **Fresh boost:** ×4 for the first 2 min of an item's life.
- Acks and DONE ride along and take no slots.
- An item leaves the schedule once it's **satisfied**: an SOS acked by the server or a responder, or a chat whose half rule is met.

**Slots.** 3 s each. The slot goes to the item with the most credit: every slot, each item gains its weight, and the winner pays the total. Shares therefore follow the weights.

**Starvation guard.** No item on duty waits more than 4 slots (12 s).

**What that does, with one advertising set:**
- **Own SOS running for 5 min, then you send a chat:** the chat (2×4 = 8) beats the SOS (4) and gets about 2 of every 3 slots for 2 min. After that the SOS gets 2 slots to the chat's 1.
- **Chat running, then you press SOS:** the SOS (4×4 = 16) takes nearly every slot. The guard still gives the chat every 4th slot (S, S, S, C) for 2 min, then 2:1.
- **Either one satisfied:** it leaves; the other gets every slot.

**With 2 or more sets free.** SOS frames get their own set and never compete with chat. The weights then share only the beacon's tag slots among chat and location items.

**Following what the scan hears:**
- **Nobody heard for 10 min:** items on duty advertise at LOW_POWER, with a 10 s BALANCED check every 2 min.
- **A new Saarthi phone appears** (unseen beacon id): a 30 s burst, scanning at BALANCED and advertising what it might want at LOW_LATENCY. Then back to normal.
- **Crowd** (20 or more distinct beacons a minute): a relayer that hears 3 or more others relaying the same SOS at an equal or lower hop count pauses its own relay for 1 min. This is bitchat's and Meshtastic's suppression.
- **During a GATT transfer:** scanning drops to LOW_POWER and returns afterwards.
- **DONE, acks and new have-sets** are applied the moment they're heard.

**GATT fetch queue:**
- Fetch the newest `indexVersion` first, for tags of this phone's own conversations.
- Per-peer backoff from 30 s to 5 min.
- 45 s per session (existing).

**Expiry rule.** Every elevated state has an expiry; with nothing pending, the radio returns to the default row.

**Also:**
- Fix the battery listener leak (`battery_plus` subscription never cancelled).
- **Battery targets**, to be measured on the Poco:
  - offline idle: ≤ 1 %/h extra
  - offline with relays: ≤ 3 %/h
  - own SOS: ≤ 6 %/h

### 5.7 The always-on notification

One notification is used throughout: id `0x5A1`, channel `saarthi_guardian`, silent and ongoing.

**Built from state.** Its content is a pure function `NotificationModel.of(state)`, which makes it unit-testable.

**Score always visible.** The title shows the score whenever one exists: "Safety 82 · Low risk", "Safety 82 · last known", or "Safety 82 · ≈ ±2 km".

**Modes.** The first match sets the main line; the others add lines when expanded.
| # | Mode | Main line | Actions |
|---|---|---|---|
| 1 | Own SOS active (red, colorized) | "SOS active · server has it · 3 contacts told", or "No internet · sending over Bluetooth · heard by 2 phones" | I'm safe · Open |
| 2 | Risk alert (amber or red, 10 min, or while inside the zone) | "High-risk zone · Medium: pickpocketing reported" or "Safety dropped to 48 · night, isolated area" | View · SOS |
| 3 | SOS nearby | Offline: "Someone nearby needs help · relaying their SOS". Online: "Someone nearby needs help · passed to the server" | View |
| 4 | Cancelling own SOS (only if `wentOverBle`) | Title keeps the score; line "Telling nearby phones you're safe · 8 min left" | — |
| 5 | Sharing live location | "Sharing live location with Trek group · 1 h 20 min left" | Stop sharing |
| 6 | Offline chat on duty | "3 messages waiting for group members nearby" | — |
| 7 | Location off | "Location off · score from 1:05 PM near Shivajinagar" | Turn on (opens the in-app dialog, §5.8) |
| 8 | Approximate | "Near Shivajinagar, Pune · ≈ ±1.7 km (cell towers)" | — |
| 9 | Normal | "Near Shivajinagar, Pune · updated 3 min ago" | SOS · Share location · Stop |

**One notification, not several.** You suggested several permanent notifications swapped by scenario. Changing the content of one notification gives the same result with no gap or flicker when modes change, which is how the cancel made the score "disappear" today. Android also ties a foreground service to a single notification.

**Risk alerts.** The always-on notification sits on a silent channel, so it can't make a sound itself. When a risk event happens it switches to mode 2, and a single heads-up alert posts on the alerts channel and clears itself after 1 min. The details stay in the always-on notification.

**Live sharing runs inside the core service.** It no longer uses geolocator's separate foreground service and notification (F12). When protection is off, the core service runs in share-only mode and shows only mode 5.

**Layouts.**
- `DecoratedCustomViewStyle`.
- **Collapsed:** a coloured score badge, the title and one line.
- **Expanded:** the badge, 3–4 lines (top reasons, nearest danger zone, active modes) and the actions.
- Plain big-text fallback if an OEM renders custom views badly. Checked on MIUI and ColorOS with screenshots.

**Never disappears:**
- Nothing calls `cancel()` except Stop.
- A `deleteIntent` re-posts it if swiped away (Android 14+).
- `onCreate` posts the cached model within the 5 s foreground window.
- Urgent things (SOS sent, SOS heard nearby, chat) use their own heads-up notifications on their own channels, and never replace this one.

**Risk wording (fixes F9).** Words come from score bands on the device, never "server word + risk":

| Score | Label |
|---|---|
| ≥ 85 | Low risk |
| 70–84 | Moderate risk |
| 50–69 | High risk |
| < 50 | Very high risk |

One function serves the app and the notification.

### 5.8 Cell-tower location

**Pipeline**, native, in `GuardianService`. It never requests GPS.

1. **Read.**
   - `CellInfoListener` pushes.
   - `requestCellInfoUpdate` on: a handover, screen on, every 2 min while moving, and every 10 min while still. Moving is detected with the significant-motion sensor, which needs no permission.
   - Serving and neighbour cells: ids, PCI/EARFCN, RSRP/RSRQ, timing advance, NR fields.
2. **Resolve each cell**, in this order:
   1. self-learned `CellMap`
   2. offline pack
   3. server `/cells/lookup` (online)
   4. TAC centroid
   5. carrier circle (MCC/MNC → state)
3. **Estimate.**
   - Start from the serving cell's position and radius.
   - Timing advance bounds the radius: `r = clamp(TA·78 m + 150 m, 300 m, r_cell)`.
   - Neighbours with known positions (PCI/EARFCN→cell mapping learned in `CellMap`) give an RSRP-weighted centroid, with the serving cell weighted ×2.
   - Smoothing gated by motion: when still, hold the estimate and slowly shrink its radius.
4. **Output.** `LocationEstimate(lat, lon, accuracyM, source, at)` to the engine and to Dart.
5. **Learn.** On any good fix, record cell observations including TA and neighbour PCI → `CellMap` and `POST /cells/contribute` (existing, batched). Good fixes are:
   - GPS for SOS, live share or the map
   - passive fixes from other apps at ≤ 50 m

**Data, on the server:**
| Source | Use | Licence |
|---|---|---|
| **OpenCelliD**, India MCCs 404, 405 and 406 | Imported by a server job, refreshed monthly. Token in `Backend/.env.local` (git-ignored), never in code. | CC BY-SA 4.0: in-app credit, and packs shared under the same licence |
| Mozilla Location Service final export | Fills cells OpenCelliD lacks, if the archived copy can be obtained | CC0 |
| Our crowd (existing aggregator, at least 3 cohorts) | Preferred once it has enough samples | ours |
| GeoNames India populated places | Place names | CC BY 4.0, credited |

**Offline packs:**
- **Tiles:** one per geohash-4 (≈ 39 × 20 km). A city is 2–4 tiles.
- **Contents:** cells (packed key, lat/lon in micro-degrees, radius; about 18 B per cell) plus the localities in the tile. Roughly 0.3–0.7 MB gzipped per urban tile.
- **Which tiles:** the current tile plus its 8 neighbours once a position is known, and every itinerary city's tiles.
- **Refresh:** monthly.
- **Server:** `GET /cells/packs?tiles=…` returns static files with versions.
- **Phone:** stored in SQLite, keyed by cell.

**Place names.** In order of preference:
1. Nearest locality within 3 km: "Near Shivajinagar, Pune".
2. Otherwise the district.
3. Otherwise the telecom circle: "Maharashtra (from your network)". This works even with Location off.

**GPS only for:**
- SOS: high accuracy until sent, then every 30 s while active.
- Live location share, run inside the core service (§5.7).
- **Share location** (home screen and the notification action): one GPS fix of at most 20 s.
  - If the fix doesn't arrive, it shares the cell estimate, labelled approximate.
  - It shares a maps link plus the place name through the system share sheet (`ACTION_SEND`, text). Today's share passes an invalid action, which is why the sheet is empty.
- The map's my-location.
- "Use precise location once".

While GPS is on, the notification says so, for example "GPS on for live share".

**On the map without GPS:** the blue dot becomes a shaded circle sized to the accuracy, labelled "approx. · cell towers".

**What the user is told once** (in protection setup): "Keep Location on. Saarthi finds your area from mobile towers and doesn't use GPS unless you share your location or send an SOS, so your battery is safe."

**Location switch off:**
- Only the carrier circle and the last estimate remain.
- The UI changes **instantly** through the mode-change broadcast (native receiver exists; Dart listens too).
- **Turn on** opens Google Play services' in-app location dialog (`SettingsClient` with balanced-power priority) instead of system Settings. That dialog turns Location on but does not force GPS.
- This applies to the safety card, the zones card and the notification.

#### 5.8.1 Where Is My Train's method, and how we copy it

**How it works**, from public interviews and articles plus our device tests (F2):
1. **A crowd-built database** maps cell ids to positions along railway lines, learned from users' GPS whenever GPS was available. It ships inside the app, so lookups work offline, and it's updated.
2. **On the phone:** read the serving cell (Location switch on, GPS idle) and look it up.
3. **The train's route anchors the estimate.** A sequence of cells over time pins the position along the line.
4. **The timetable and the server's live status** (other passengers, railway data) fill the gaps. That's why the train keeps moving on screen with your Location off.
5. **The "Inside this train?" check uses GPS.**

**How Saarthi copies it:**
| WIMT | Saarthi |
|---|---|
| Crowd database | OpenCelliD seed plus our users' contributions (`/cells/contribute`) |
| Bundled offline database | Offline city packs (§5.8) |
| Serving-cell lookup, no GPS | Same, plus timing advance and neighbour cells |
| Route anchoring | On trip legs in the itinerary (see below) |
| Timetable and live feed | Not needed: we place the user, not a train. Known group positions are used when online. |

**Route anchoring on trips.** When the itinerary has a leg A → B and the motion sensor says the phone is moving:
- The server supplies the leg's route line (rail or road).
- The phone snaps estimates that fall within the route corridor (distance less than the accuracy) onto the line.
- Progress along the line is smoothed and can only move forward.
- The result reads like "Between Pune and Lonavala · about 35 km from Pune".

### 5.9 Safety score: when it refreshes, and why it never vanishes

**Re-score triggers** (`ScorePolicy`). Any of:
- moved more than `max(500 m, r_old + r_new)` from the last scored point
- locality or city changed
- the uncertainty circle starts or stops touching a danger zone
- the time band changed (day, evening or night)
- older than 30 min while moving, or 2 h while still
- the user tapped refresh

**Where the score comes from:**
- **Online:** the server scores the estimate and its accuracy.
- **Offline:** an estimate from cached zones, the time band and the last server score.

**Refresh with Location off.** Re-score the last known place; the server recomputes time and zones. Label it "for your last known place, 25 min ago" and show the **Turn on** chip. Refresh never says "turn on location first".

**Invariant.** After a user's first score, the card and the notification always show a score; it is cleared only on sign-out or a different user.
- SCORE(null) is emitted only for a real user change.
- Errors keep the previous value instead of mapping to null.
- The planning stage includes a root-cause hunt for any other disappearance path, such as a provider error, or a skeleton shown after restart while loading.

**Approximate chip.** Compact; appears instantly. Tapping it opens a sheet with:
- a mini map with the accuracy circle
- "3 cell towers · ±1.7 km"
- when GPS last fixed
- **Use precise location once**

### 5.10 Developer page
**Access.** Hidden: in release builds, Settings → About → tap the version 7 times. Always visible in debug builds.

**Contents:**
- **Chat relay mode:** Members only (default) or Courier.
- **Connectionless only:** forces the advert-carousel path (§5.3.8), to test the simple version on its own.
- **Act offline:** forces `Reach = OFFLINE` in both Dart and native. Two-phone tests need this because the test phones can't drop their network.
  - Every path that checks `Reach` behaves as offline.
  - The app's HTTP client refuses requests to our backend while it's on, so nothing reaches the server by accident.
- **Radio log overlay:** scheduler slots, items, have-sets and DONEs. Debug builds only.
- **Cell estimate details:** cells, TA, sources and radius.

**Storage.** Settings live in `CoreStore` (native) and SharedPreferences (Dart), and are mirrored through Pigeon.

### 5.11 Testing

**Kotlin unit tests:**
- NetWatch hysteresis.
- Every row of the SOS table; cancel bounds.
- Scheduler fairness property: no class waits more than 4 slots.
- A **discrete-event simulator** of N phones (2–30) with random encounters, run in both relay modes. It asserts:
  - delivery ratio
  - advertising seconds per phone
  - stop latency after DONE
- DONE verification and forgery rejection.
- Fragment reassembly limits.
- `NotificationModel` mode selection and precedence (9 modes).
- Scheduler: the exact slot sequences in §5.6's examples.
- Live-location replacement, presence-tag rotation, connectionless carousel limits.
- Route snapping on trip legs.
- Estimator maths (TA, centroid, motion gating) and pack lookup.

**Dart tests:**
- No Bluetooth when online on a weak link.
- Waiting reasons.
- Outbox and gateway flow.
- Score invariant.

**Server tests:**
- `/chat/relay`: signature, membership and dedup checks.
- `/mesh/relay` status.
- Packs endpoint.
- OpenCelliD importer, on a sample CSV.

**Two-phone device runs** (Poco + Realme, with "Act offline"):
1. Direct message both ways offline: delivered, acks merge into the have-set, DONE stops both phones.
2. SOS offline on A, relayed by B; B goes online and uploads; both stop.
3. SOS while online: no Saarthi advertiser in `dumpsys bluetooth_manager`.
4. Cancel: no advertising after 10 min at most.
5. Swipe from recents: service and advertising still alive 10 min later.
6. Location off: the notification switches mode within 2 s.
7. At the desk: the estimate's circle contains the GPS truth.
8. 1 h offline idle: battery against target.
9. Presence: both phones in one group, acting offline. Each shows the other as near within 30 s.
10. Connectionless only: a short text arrives within 1 min.

### 5.12 Left to the builder
- Exact byte layouts within the sizes above, and extended-advertising detection per phone.
- Threshold values, kept as named constants in one place.
- Notification visuals at the UI bar. The user reviews screenshots.
- OEM deep-link intents.
- Whether the Mozilla export can be obtained.

### 5.13 Calls I made (correct any)
1. The members-only default and the courier caps.
2. Durations:
   - cancel 10 min, relayer cancel 5 min
   - relayer SOS hold 2 h, at most 6 h
   - 30 min no-progress fallback
3. Risk wording by score band.
4. The hidden developer page and how to open it.
5. Ed25519 sender signatures, so gateways can upload others' chat honestly.
6. Geohash-4 tiles, and monthly pack refresh.
7. The OEM background setup step inside protection setup.
8. Scheduler weights (4/3/2/1), the ×4 fresh boost for 2 min, and the 12 s starvation guard.
9. Live location over Bluetooth only while a share is on, newest wins, 15 min; presence tags rotate every 15 min.
10. The connectionless carousel: items of 200 B or less, 10 min each.
11. Live sharing moves into the core service, so there's one notification instead of two.
12. Email is the sign-in identity. The phone number stays unique but unverified, so a number can be claimed by someone who does not own it.
13. Email codes: 6 digits, 10 minutes, 5 tries and a 60 s gap. Without SMTP, development codes go to the server log.
14. Trip dates default to a same-city stop's dates, otherwise to 3 days starting at the latest stop's end.
15. The welcome screen's copy and its three value rows.

### 5.14 Dependencies (added 2026-12-09)

The user asked that deprecated or old packages be replaced by modern ones. The scope now is the mobile app (Flutter app, `saarthi_core`, Android build), with the best, well-researched package for each concern; offline AI stays on the current `flutter_edge_ai` packages as they are. The backend changes only where the app work requires it. The authority dashboard is out of scope.

- **Material and Cupertino.**
  - Flutter 3.50 deprecates `package:flutter/material.dart` and `cupertino.dart` in favour of the `material_ui` and `cupertino_ui` packages, and the app moves to them.
  - Third-party widgets still on the SDK's Material are bridged with `MaterialUiCompatibilityBridge`.
  - Side effect: go_router 18.2 recognises only `material_ui`'s `MaterialApp`, so the 15 routes built with `builder:` get Material page transitions back. Today they have none.
- **Other deprecated calls.** Every other deprecated call in the app is replaced: `RadioGroup`, `GoogleMap.style`, speech_to_text options and the rest.
  - showcaseview gives way to `tutorial_coach_mark` (the user's research, 2026-12-09), behind one `ScreenTour` mixin.
  - firebase_messaging 17's registration move needs firebase-admin 7.8 on the backend, so it has its own section (§5.15).
  - Direct dependencies go to their latest releases, including cached_network_image 4 and Pigeon 30. Two wait on other packages: connectivity_plus 7.3.2 (battery_plus still needs dbus 0.7) and cross_file 0.4 (share_plus still needs 0.3).
- **Old packages.** A pub.dev audit (2026-12-09) found none discontinued and three without a release since 2021–2023:
  - `qr_flutter` gives way to `pretty_qr_code`.
  - The one masonry grid moves to our own layout, retiring `flutter_staggered_grid_view`.
  - `iconsax` stays for now. Its only maintained successor reverses outline and filled names and redraws icons, so a change of icon family is a visual decision for the user (D6).
- **Android.**
  - The build moves to AGP 9's built-in Kotlin and new DSL, and drops Jetifier if nothing needs it.
  - AGP, Kotlin, Gradle and the Firebase BOM are updated.
  - A flag stays only where a third-party plugin still needs it, named in a comment.
- **Backend.** No upgrade now (user, 2026-12-09). The medical analyzer's deprecated `google-generativeai` SDK, with its retired `gemini-2.0-flash-exp` model, and the 127 outdated pins wait for a backend-focused pass.

### 5.15 Push to installation IDs (added 2026-12-09)

firebase_messaging 17 deprecates registration tokens (`getToken`, `onTokenRefresh`, `deleteToken`). Their replacement is the Firebase Installation ID (FID): `register()` then `onRegistered` gives it, and `unregister()` then `onUnregistered` retires it. Task 6a kept the three old calls in `lib/core/push/push_address.dart`, because sending to an FID needs the backend on firebase-admin 7.8 or later (`Message(fid=…)`, where `token=` is now deprecated). That bump is a backend change the app upgrade requires.

- **App.** `PushAddress` stays the only code that talks to Firebase about this device's address.
  - `current()` calls `register()` and returns the last FID that `onRegistered` delivered, stored on the device, or null before the first one.
  - `changes` is `onRegistered`; each FID it brings is stored.
  - `revoke()` is `unregister()`, and it clears the stored FID.
  - `FcmTokenSync` keeps its contract. It subscribes to `changes` before it reads `current()`, so the first FID is uploaded when it arrives.
- **Backend.**
  - The column stays `tourists.fcm_token`; it now holds either kind of address.
  - A send uses `fid=` for an FID and `token=` otherwise, so phones on old builds keep getting pushes. An FID is 22 characters of `[A-Za-z0-9_-]` with no `:`. A registration token is longer and contains `:`.
  - Invalid-address cleanup works for both.
- **Check on a phone.** Sign in, kill and restart the app, then sign out and in again. A push must arrive after each step on both phones, because pushes carry SOS alerts.

### 5.16 Sign-in by email code (added 2026-12-09)

The user asked: "app must not need the OTP from mobile number, otp from registered email address must be enough and only that must be asked". Asked how sign-in should work, they chose "Email, code to it". The email address becomes the sign-in identity. The phone number stays on the profile for SOS and contacts, and it is not verified.

- **Who is who.**
  - `tourists.email_hash` (VARCHAR(64), nullable, unique) is the peppered SHA-256 of the normalized email (trimmed, lower-case), using the scheme `mobile_hash` uses. It is added through `schema_upgrade.ADDED_COLUMNS`.
  - At startup, every row without one gets it from the email in its encrypted profile. Rows with no email are left alone; those users register again. When two rows share an email, the one with the latest `last_login` keeps it and the others are logged.
  - `mobile_hash` is unchanged and stays unique. Because phones are not verified, a number can be claimed by someone who does not own it; that is a call in §5.13.
- **Codes.**
  - A new table, `email_codes` (made by `create_all`), holds one live code per email and purpose.
  - A code is 6 digits from `secrets`, stored as SHA-256 and compared in constant time. It lasts 10 minutes (the `otp_expiry_minutes` setting overrides). Five wrong tries end it, a new code can be asked for at most once every 60 s, and a code works once.
- **Endpoints** (same paths; bodies keyed by email):
  - `POST /auth/check-available {email, mobile_number}` returns `{email_taken, phone_taken}`. Registration step 1 calls it before moving on.
  - `POST /auth/send-otp {email, purpose}`, where purpose is REGISTRATION or LOGIN:
    - REGISTRATION for an email that has an account: 409, "An account already uses this email. Sign in instead."
    - LOGIN for an unknown email: 400, "No account uses this email yet. Create one first." This also replaces the "404 endpoint not found" a missing account showed before.
    - A request inside the 60 s gap: 429, with the seconds left.
  - `POST /auth/login {email, otp, fcm_token}`.
  - `POST /auth/register {email, otp, mobile_number, registration_data, fcm_token}`.
  - A code is always required. The empty-code bypass in `_verify_otp_or_dev_bypass` goes, and so does `/auth/verify-otp`, which only Twilio used. Twilio Verify is no longer part of sign-in.
- **Mail.**
  - Sent with stdlib `smtplib`, using STARTTLS or SSL per `SMTP_SECURITY`. Settings come from `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`, `SMTP_PASSWORD` and `SMTP_FROM` in `Backend/.env`, which is never committed. The send runs in the thread pool with a 15 s timeout.
  - Subject: "{code} is your Saarthi code". The plain-text and HTML bodies give the code, say it lasts 10 minutes, and say to ignore the mail if you did not ask for it.
  - When `SMTP_HOST` is unset and `ENVIRONMENT` is not `production`, the code goes to the server log at WARNING. That is the development path, and how the phones sign in during device checks. In production it answers 503, "Email sign-in isn't set up yet."
  - The user supplies the SMTP account. Until then, development uses the log.
- **App.**
  - `ApiService`: `checkAvailable({email, mobileNumber})`, `sendOTP({email, purpose})`, `login({email, otp, fcmToken})` and `register({email, otp, mobileNumber, …})`.
  - Sign in: an email field, then a 6-digit code (see §5.19).
  - Registration: email and phone are both required in step 1, and only the email is verified, in the last step.
  - `AppConfig.otpBypass` and the "verification codes are skipped" banner go.

### 5.17 One top bar on every screen (added 2026-12-09)

The user asked for "proper top bars everywhere". Today 11 screens use the floating `SaarthiTopBar`, 12 use a stock `AppBar`, and several have none.

- Every pushed screen uses `AppPage`, the floating `SaarthiTopBar` frame with back, offline chip and scrim:
  - **Stock `AppBar` today:** model hub, medical ID, emergency profile edit, privacy center, account privacy, SOS, create group, join group, medical records, edit profile, the full-screen analysis dialog, and the route loader placeholder.
  - **No bar today:** group detail, person profile, profile and protection setup.
- **Full-bleed screens** keep their content edge to edge but use the same bar component on a scrim:
  - The QR scanner gets back, plus the torch button its unused `_toggleFlash` was meant for.
  - The map tab keeps its own floating controls.
- The auth screens get theirs in §5.19.
- The bar's shadow stays inside its rounded shape. This is the "Top-bar shadow spreads sideways" item from §7.
- A source test fails on any `AppBar(` in `lib/`. (Ruled out after the user asked for no new tests; a search for `AppBar(` replaces it.)
- **Identity pages** (profile, person, group) keep their collapsing header. At rest the avatar is big on the header's tint, with back and the actions floating above it. As the page scrolls, the avatar shrinks into the app's floating bar, which fades in around it with the name, the status pill and the shadow every other screen has.
- **Protection setup** uses the shared bar: "Set up protection" with no back on the first run, "Permissions & battery" with back from Settings.
- **Status pills settle** (user, after the chat's Nearby pill: "first … show full nearby text and then minimize to a small icon not glowing … use this design technique at many places").
  - A status pill shows its icon and words, with a soft glow, when it appears or its status changes. After 4 s the words slide away and it rests as a still icon. The words stay in the tooltip and for screen readers.
  - The app-wide network pill (Offline, Limited, Sign in to Wi-Fi) says its words once per change, wherever the user is. A screen opened later shows the icon on the tinted bar.
  - When a bar's title would not fit beside the words (large text, a narrow phone), the pill starts as the icon.
  - The chat's Nearby pill says "Nearby" each time a chat opens with no internet. The Home safety card's Offline/Online source pill does the same, quietly, so the age line keeps its words.

### 5.18 Trip dates: one way to add and change them (added 2026-12-09)

The user asked to "properly handle things on places like itinerary selection screen regarding adding dates". Today:
- In the itinerary step, dates are picked before the place. Once a place is added, changing its dates means searching for the place again.
- The three ways to add a place behave differently:
  - The itinerary step adds it with no dates.
  - The map will not add it without dates; cancelling the picker drops the place.
  - AI suggestions default to "2 weeks from now, 3 days".
- Destinations are not in date order.

Design:
- **`suggestTripDates`.** A pure function returns the dates of a same-city destination, if that destination is current or future. Otherwise it starts on the latest end date among current and future destinations, or today, and lasts 3 days.
- **`TripDatesSheet`.** One sheet wherever a place joins the trip (itinerary step, AI suggestions, map):
  - Title: "When will you be in {place}?"
  - The suggested range appears as a field; tapping it opens the range picker.
  - "Add to trip" adds the place with the range.
  - "Add without dates" appears where a place may be undated (itinerary step and map).
  - Dismissing the sheet adds nothing.
- **Changing dates.** Every destination row shows its dates, or an "Add dates" chip. Tapping either opens the range picker for that destination and saves at once. Changing a place itself still goes through search.
- **Order.** Lists are sorted by start date. Undated places come last, in the order they were added.

**The map tab's own fixes (found on the Realme, 2026-12-09).** The user asked for these to go "to task where maps screen fixes are scheduled", which is this one. At font 1.15 with a large display size:
- **Journey card.** It shares one row with the Offline chip and "Add Place", which leaves the words about 30 dp. "Your Journey" and "1 destination • Tap to view" then break one or two letters a line, and the card covers half the map.
  - Fix: the card stays one row. Title and subtitle are one line each, with an ellipsis.
  - The Offline chip is icon-only there (`NetStatusChip(compact: true)`, the Home bar's rule).
  - When the row is still too narrow, "Add Place" (and "Done") becomes a 48 dp icon button with a tooltip and semantics label.
- **Status bar.** The map runs under the clock and icons with no scrim, so labels collide with them. Fix: the same status-bar scrim as `SaarthiTopBar`.
- **The "!" hexagon.** This is the earlier "likely Maps billing" report; it is not billing. It is the guided tour's anchor for the zones explainer (`_tourGeofence`), drawn as a visible 44 dp orange button that does nothing when tapped.
  - Fix: it becomes a real button. Tapping it opens the zone-colour legend (the tour's text), with the tooltip and label "Zone colours". The tour keeps pointing at it.
- **The trip pin is about 100 dp tall.** This stays with D6's "markers half size".

### 5.19 Welcome, sign-in and registration in the app's own look (added 2026-12-09)

The user asked to "fix login, welcome, register etc screen's UI according to new internal UI" and to improve the whole welcome page. The signed-in app is built from theme `ColorScheme` roles, tokens (`AppSpacing`, `AppRadii`, `AppMotion`), Iconsax icons and the theme's buttons. The auth screens use `AppColors`, Material icons, `CustomButton` and no tokens.

- **Scope.** Welcome, sign-in and every registration step (about you, trip, suggestions, safety info, verify email) move to the signed-in app's building blocks, in light and dark.
- **Welcome.** Rebuilt:
  - The mark, "Saarthi" and the promise line.
  - Three value rows: SOS, sharing with people you choose, and you are in control.
  - "Create account" (filled), "Sign in" (outlined) and the privacy policy link.
  - A staggered fade-and-rise entrance, none under reduced motion.
  - It fits a small phone without scrolling at text scale 1.0, and scrolls beyond that.
- **Sign in.**
  1. Email.
  2. "Send code".
  3. Six code boxes:
     - The one-time-code autofill hint, so a pasted code fills every box.
     - The code submits on the sixth digit.
     - "Resend" after 60 s, and "Change email".
  - Errors show in place, not as snackbars. An unknown email offers "Create account".
- **Registration chrome.**
  - One top bar in the `SaarthiTopBar` style, with back, the step title and "Step x of 5".
  - The primary action is pinned above the keyboard.
  - Drafts are kept, as today.
- **Inputs.** Every input has a visible label. Fields validate when focus leaves and clear the error as you type. Name fields capitalise words.

### 5.20 Ticks: sent, delivered, read (added 2026-12-09)

The user asked for "three types of read receipts: one tick -> sent from this device, double tick -> reached other device, blue making that double tick blue -> read by the viewer". Today the app shows one tick and two ticks, but never sends a read receipt, so blue never appears. The backend already stores and forwards `read` receipts.

- **On my own messages:**
  - **Clock:** it has not left this phone yet (sending, or waiting for internet with nobody nearby).
  - **One grey tick:** it left this phone. The server has it, or it is on the air for people nearby.
  - **Two grey ticks:** every recipient's phone has it (a server receipt or a Bluetooth ack).
  - **Two blue ticks:** every recipient has read it. Blue is `#2563EB` in light theme and `#53BDEB` in dark theme, readable on the teal bubble.
  - "Not sent" stays as it is.
- **Groups** show the slowest member: two ticks once everyone has it, blue once everyone has read it.
- **What counts as read:** the conversation is on screen with the app in front. Every message from others in it, up to that moment, is read.
- **How reads travel:**
  - Online: `POST /chat/receipts` with `state: "read"` (exists).
  - Nearby with no internet: the Bluetooth ack carries a read flag. It is tagged with the pairwise key like a delivery ack.
  - A read sent only over Bluetooth also reaches the server once the reader is online again.
- A read receipt implies delivered. States only move forward.
- **Shown** in the bubble's time row and the chat list's last-message row, with "Sent", "Delivered" and "Read" for screen readers.
- No switch to turn read receipts off in this version (my call; correct it if you want one).

### 5.21 Typing (added 2026-12-09; revised the same day after the phone test)

The user expected to see when the other person is typing, including offline over Bluetooth. After the first phone test they asked: "typing of anything must be just in chat like small chat bubble (3 dots) not on top bar, for both individual chat as well as group". Offline, typing showed only when they paused and stayed after they stopped. The chat list should show it online and offline.

- **Sending.** The first keystroke signals "typing", then at most once every 3 s while keys keep coming. "Stopped" goes out after 1 s without a keystroke, and when the box is cleared, the message is sent or the chat is left. (It was 3 s: in the second phone test the dots stayed 5 to 6 s after typing stopped, online and offline. At 1.5 s the third test passed, and the user asked for 1 s.)
- **Online.** `POST /chat/conversations/{id}/typing` with `state: "typing" | "stopped"` sends a `chat_typing` live event to the other members. Nothing is stored and there is no push.
- **Nearby with no internet: a tag on the beacon, never a mailbox item.**
  - Typing puts a 4-byte tag after the hints in the chat beacon: HMAC-SHA256(the conversation's hint key, `typing|{conversationId}|{memberId}|{minute}`), first 4 bytes, `minute` = UTC epoch minutes.
  - Typing and receipt tags take hint room: with both on, the beacon carries at most 2 hints. Phones that do not know the format ignore the trailing bytes. Task 29's presence tags use the same place and event.
  - The beacon is on the air while typing even with an empty mailbox. The tag drops by itself 6 s after Dart last refreshed it.
  - "Stopped" is a tag too: the same HMAC over `stopped|{conversationId}|{memberId}|{minute}`. It replaces the typing tag for 2 s, then the beacon goes quiet. A phone that hears it drops the dots at once, instead of waiting for the typing tag to lapse.
  - Receivers report each tag they hear (at most once every 0.8 s per tag). Dart matches it against the members of its conversations for this minute, the one before and the one after.
  - Why: a mailbox item has to be fetched over a GATT connection. Replacing it every 3 s made fetches stall on items that were gone, then back off 30 s, which also held up messages (phone test, 2026-12-09).
- **Shown in the chat, as a bubble.** A received-side bubble with three animated dots sits after the newest message.
  - In a group it carries the typist's avatar in the avatar column, with a name line above: "Abhinav", "Abhinav and Riya" or "3 people".
  - Saarthi's "writing" is the same bubble in Saarthi's colours, with its mark.
  - The top bar never shows typing. Screen readers hear "Abhinav is typing".
- **Shown in the chat list.** The row's preview line reads "typing" or "Abhinav is typing" with the dots, online and offline.
- **It goes away** on "stopped" (online event or beacon tag), when that person's message arrives, 6 s after the last online signal, or 3 s after their beacon last carried the typing tag. In practice that is about 1.5 s after the last keystroke.
- **Light theme.** Received bubbles and the typing bubble are white with a soft 1 dp shadow on the light chat background (#F0F2F5); the raised grey they used was #EEF1F5, the background's own colour, so they could not be seen (phone test). Dark theme is unchanged. The composer field follows the same rule.
- The dots animate, and stay still under reduced motion.

### 5.22 Fast Bluetooth chat (added 2026-12-09)

After the phone test the user wrote: "the message in offline mode is reaching a bit slow after implementation of this typing. optimize that for faster delivery … compression and very fast decompression … so certain medium size messages as well should go in one packet". They also asked for research into what other offline messengers do.

**Research (December 2026).**
- BitChat (whitepaper v2.2):
  - Every phone is a GATT central and peripheral at once, pushing over links it keeps open.
  - It fragments at about 469 bytes, which implies a large MTU.
  - It pads private messages to 256/512/… byte buckets.
  - It moves media bursts to Wi-Fi Aware, with Bluetooth as the fallback.
- Meshtastic compresses short texts with Unishox2; forum tests show 20–45 % smaller. General compressors do nothing for short strings unless they start from a dictionary.
- With a 247-byte MTU and the 2M PHY, GATT notifications reach about 1.3 Mbit/s. L2CAP channels add only a few bytes per packet, so the gains are in the MTU, the PHY and the connection interval, not in leaving GATT.
- Measured here:
  - A "hello" DM is 259 bytes sealed today: two notifications at MTU 247.
  - A preset-dictionary DEFLATE (dart:io; raw mode ignores dictionaries, so zlib mode with its fixed 6-byte header and 4-byte checksum stripped) cut held-out chat messages by 30 % (7–58 %).
  - It decodes in about 30 µs.
- Found on the phones: the receiver scans at LOW_POWER (about 0.5 s in every 5 s) even while the chat is open, so it notices new messages late.

**Design, now (Task 6k).**
- **Typing never touches the mailbox** (§5.21).
- **A gone item is answered, not waited for.** A request for an item that is no longer held gets a 3-byte "gone" piece (`seq 0xFFFF`, flag 2). The fetcher skips it at once, and the fetch still counts as clean.
- **Retries back off from 3 s, not 30 s,** doubling per failed attempt up to 30 s. A clean fetch resets it.
- **Fast while chat is on screen.** While a chat or the chat list is visible, and chat needs the radio (offline, or items on the air), the phone scans and its beacon advertises at LOW_LATENCY. While typing, holding a receipt tag or just after sending, the beacon advertises at BALANCED. Otherwise the duty stays as today.
- **No fetch for nothing new.** The third phone test's logs showed many fetches that found nothing: taking an item off the air bumped the beacon's version, and a group message re-served by the phone it reached was fetched again by the phone that wrote it.
  - The version now counts additions only.
  - When room is left after the hints and tags, the beacon carries the first 4 bytes of its newest item's id. A neighbour one version behind that already holds that item marks the beacon read without connecting.
- **Receipts as beacon tags** (moved up from Task 29 after the third phone test: "read recepants are not being recieved as fast as the typing does").
  - The receiving phone puts a 4-byte tag in its beacon for 10 s: HMAC-SHA256(the conversation's hint key, `got|{conversationId}|{readerId}|{messageId}`) naming the newest message it just received, or `read|…` naming the newest message from someone else when the user has read the chat ("read up to"). A newer receipt replaces it.
  - The writer's phone matches tags against its messages still waiting on someone. "got" marks that message delivered to that member; "read" marks its messages in that conversation up to the named one read.
  - The mailbox ack still goes, for phones that miss the tag.
- **Shown in the chat's top bar.** With no internet, a "Nearby" pill (a soft pulse; still under reduced motion) replaces the app-wide "Offline" pill, and a tap explains the path: you, members nearby over Bluetooth, everyone once online, and what the ticks mean. A group's subtitle lists its members by first name, you last.
- **Bigger packets, a faster link.** The fetcher asks for MTU 517, high connection priority and the 2M PHY where both phones have it. A notification then carries up to 511 bytes.
- **A compact, compressed body.** The packed body becomes binary, with first byte `0xC1`. Old JSON bodies, whose first byte is below `0x80`, are still read.
  - Flags, kind and origin bytes come first. UUIDs travel as 16 bytes; `DTID-`, `dm-` and `grp-` ids as their hex bytes. Numbers are varints, and auth tags are 8 raw bytes per recipient.
  - The text (and an ack's list) is DEFLATE with preset dictionary 1: common chat words and phrases in English, Hinglish and Hindi.
  - It is sent without zlib's fixed header and checksum (AES-GCM already guards integrity), and only when it is smaller and decodes back on the sender's own phone.
  - Dictionary 1 never changes once shipped; a new one gets a new flag.
  - Result: a "hello" DM is about 120 bytes. Text up to roughly 500 characters travels in one notification at MTU 517.

**Next (planned).**
- **Connectionless first for small items** (Task 30, now a first path rather than a fallback). Items of 200 bytes or less also ride an extended-advertising carousel. Nearby members get them in a scan, with no connection, and a whole group at once. GATT stays for everything else, and for phones without extended advertising.
- **A live link while both people are in the chat** (Task 30a). After a fetch, the fetcher keeps the GATT connection while the chat is on screen, and the server notifies an index change. The next message then arrives in tens of milliseconds, not after a reconnect.
- **Media over Wi-Fi Aware** where both phones have it, with Bluetooth as the fallback (BitChat's approach), for voice notes. This is a later design.
- Task 25's v3 body extends this binary body: the DONE secret and the Ed25519 signature go in as raw bytes, not as JSON with base64.

## 6. Build order (for the plan)
0. **Reproduce today's Bluetooth chat failure** on both phones with logs, and confirm which F7 causes apply (anything new is fixed in step 5). Confirm scanning and advertising run at the same time.
1. `NetWatch`, "Act offline" and the developer page.
2. SOS rules, bounded cancel, the notification model and its 9 modes, and live sharing moved into the core service. These fix the most visible bugs first.
3. Score invariant, risk wording, instant Location-off UI, the in-app Turn on dialog, and Share location.
4. Cell location: estimator, OpenCelliD import, packs and place names; then route anchoring on trips.
5. Chat v3: header, have-set, half rule, DONE, scheduler, fragmentation; signatures and `/chat/relay`; live location and presence items; the connectionless fallback.
6. Courier mode.
7. Recents and OEM hardening; battery measurement on both phones.

Dependency modernization (§5.14) slots into step 2, right after the SOS engine rules. The 2026-12-09 additions (§5.15–§5.22) follow it, before the runtime wiring.

## 7. Where every point of the request goes

Later designs, one at a time after this one: **D3** Offline AI, **D4** Saarthi abilities, **D5** Guided tour, **D6** UI batch.

| Request | Where |
|---|---|
| Capital first letter in every text box | D6 |
| Login for a missing account shows "404 endpoint not found" | §5.16 |
| No photo resizing when setting any picture | D6 |
| Re-open "set up offline AI"; choose by accuracy; lazy advanced search in the dialog | D3 |
| Score disappears; refresh says "turn on location"; cell-tower location | §5.8, §5.9 |
| Bluetooth icon on some phones, "waiting for internet" on others; Bluetooth chat not working | §5.3.0, step 0 |
| "Excellent risk" | §5.7 |
| Cancel relay when SOS went with internet; Bluetooth only offline; upload own and heard when online; scan and advertise together; back to defaults; unlimited cancel; score notification disappearing | §5.0–§5.7 |
| Explanation 1: always-on notification | §5.7 |
| Explanation 2: priority without starvation, half rule, who-has-it, completion, parts, simple fallback, every type (chat, SOS, location, proximity), not in recents | §5.0, §5.3, §5.5, §5.6 |
| Explanation 3: city and place from towers, when to re-score, GPS only when needed, Where Is My Train's way, show when approximate | §5.8, §5.8.1, §5.9 |
| Explanation 4: notification types, collapsed and expanded | §5.7 |
| Gemma 3 1B not downloading; model research; Fastest, Moderate, Good accuracy and Best tiers | D3 (token fixed today for debug builds; release builds still send none) |
| Recent downloads section | D3 |
| "All models" dropdown; Hugging Face search suggestions, recent and device-fit models | D3 |
| "Preparing smart search" for everyone; server-built knowledge base with tests; city guides redesign and rename; expandable cards | D3 |
| Model card expands on a tap anywhere | D3 |
| Remove showcaseview | Done in Task 6a (tutorial_coach_mark) |
| Share location button | §5.8 (behaviour); D6 (look) |
| Chat ⋮ menu makes the keyboard flash | D6 |
| Profile scroll tears between name and photo | D6 |
| Saarthi online model "cannot reach server" | D4 |
| Model abilities (audio, vision, text, tools), tool system, showing what the model does, prompts by mode and device, "Saarthi settings" | D4 |
| Top-bar shadow spreads sideways | §5.17 |
| Map "!" hexagon (verified 2026-12-09: the tour's zones anchor, a dead 44 dp button, not billing) | §5.18 (plan Task 6g) |
| SOS screen redesign | D6 |
| My Groups top-bar button; maps top bar | D6 |
| Itinerary: instant add, sheet closes at once, failures as in-app notices, places not saving, markers half size | D6 (with the server fix) |
| Map tab at large text and display size (Realme, found 2026-12-09): journey card breaks per letter, no status-bar scrim, trip pin ~100 dp | §5.18 (plan Task 6g: card and scrim); D6 (pin, with "markers half size") |
| Profile button predictable; theme toggle in profile | D6 |
| Battery and resources | §5.6 (radio, location); D6 (whole-app audit) |
| Approximate note late and too big | §5.9 |
| Zones card: both lines at once; summary with details; in-app Turn on; zones in notes after reopening | §5.8 (Turn on); D6 (card and notes bug) |
| Guided tour replacing showcaseview | Tour engine done in Task 6a; tour content D5 |
| Saarthi typing dots | D4 |
| Medical records card; icons for Your trips, Live alerts, Quick actions | D6 |
| Deprecated or old packages replaced by modern ones (added 2026-12-09) | §5.14, §5.15 |
| Sign-in needs only a code sent to the registered email, never a phone OTP (added 2026-12-09) | §5.16 |
| Proper top bars everywhere (added 2026-12-09) | §5.17 |
| Itinerary selection and other places: adding dates handled properly (added 2026-12-09) | §5.18 |
| Login, welcome and registration in the new internal UI; the whole welcome page improved (added 2026-12-09) | §5.19 |
| Three ticks: sent, delivered, read in blue (added 2026-12-09) | §5.20 |
| See when the other person is typing, offline too (added 2026-12-09) | §5.21 |
| Typing as a bubble in the chat, never the top bar; in the chat list online and offline; offline typing shows at once and leaves when typing stops (phone test, 2026-12-09) | §5.21 (Task 6j revision) |
| Faster offline delivery; compression; medium messages in one packet (2026-12-09) | §5.22 (Task 6k) |
| Research into other offline messengers' techniques (2026-12-09) | §5.22 "Next" (Tasks 29, 30, 30a; Wi-Fi Aware media later) |

## 8. Offline trust: chat that keeps working however long a phone is offline (added 2026-12-10)

**Why.** Bluetooth chat was checked with per-pair tags built from each person's cached public key. A key that changed
(new key at every sign-in, reinstall) left the other phone with the old one until its next online sync; every offline
message and receipt between them failed the check and was dropped, and the sender's copies waited forever.
Requirement from the user: someone offline for any length of time can always chat offline, without weakening security.

**Design.**
1. *Authority.* The server holds an Ed25519 signing key. Its public key is served at `GET /mesh/authority` and in
   `/mesh/peers`; a phone pins it the first time it sees it and keeps it (it never changes without an app update).
2. *Stable identity.* Each phone keeps an X25519 key (encryption) and an Ed25519 key (signing) per user in the secure
   vault, kept across sign-out. The server issues a certificate:
   `sig_auth("saarthi-cert-v1|uid|x25519_pub|ed25519_pub|issued_ms")`.
3. *Self-verifying messages.* Every mesh chat body (messages and receipts) carries the sender's certificate and an
   Ed25519 signature over the canonical body. Checking it needs only the pinned authority key: no cache of the other
   person's key, no online sync. Bodies without a signature (older app) still use the old tag check.
4. *Learning keys over the air.* A valid certificate newer than the cached one replaces it (persisted with the peers
   cache) and the direct-message keys are rebuilt; direct messages still waiting for that person are re-sealed.
5. *Group key changes.* The server keeps the last 4 versions of each group key; phones open any version they hold and
   send with the newest. After a rotation the server issues, per current member, a sealed bundle (X25519 + AES-GCM to
   the member's key) of the new key, signed by the authority together with the member list. Online phones carry the
   bundles in their Bluetooth mailbox under the previous key's hint for 7 days, so a member who was offline during the
   rotation gets the new key from any group member nearby.
6. *Removed members.* A message under an older group key is accepted only from a sender on the newest signed member list.
7. *Nothing silently lost.* An envelope that cannot be opened or verified yet is parked and retried whenever keys change
   (kept 7 days), and every such case is logged.
