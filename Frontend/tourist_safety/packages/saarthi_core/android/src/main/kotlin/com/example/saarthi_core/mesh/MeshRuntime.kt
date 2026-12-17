package com.example.saarthi_core.mesh

import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.net.Reach
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.util.Log
import androidx.core.content.ContextCompat
import com.example.saarthi_core.CoreEvents
import com.example.saarthi_core.CoreStore
import com.example.saarthi_core.MeshInfo
import com.example.saarthi_core.ChatItemMeta
import com.example.saarthi_core.chat.Carousel
import com.example.saarthi_core.chat.ChatCodec
import com.example.saarthi_core.chat.ChatGatt
import com.example.saarthi_core.chat.Beacon
import com.example.saarthi_core.chat.ChatHeadless
import com.example.saarthi_core.chat.hex
import com.example.saarthi_core.chat.ChatMailbox
import com.example.saarthi_core.chat.ChatMailboxStore
import com.example.saarthi_core.chat.ChatNearbyNotifier
import com.example.saarthi_core.chat.InboxItem
import com.example.saarthi_core.guardian.GuardianRuntime
import com.example.saarthi_core.guardian.GuardianService
import com.example.saarthi_core.guardian.GuardianStartPolicy
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/**
 * The mesh while the guardian runs: radios driven by the [MeshEngine], alerts for SOS heard
 * nearby, uploads of what was heard (batched for 5 s) and the state kept on disk.
 *
 * Battery: the scanner is hardware-filtered and LOW_POWER unless an SOS is around; advertising
 * happens only while there is something to carry; one timer a minute checks expiry and retries.
 */
class MeshRuntime private constructor(context: Context) {
    private val app = context.applicationContext
    private val core: CoreStore = GuardianRuntime.get(app).store
    private val disk = MeshStore(app)
    val clock = ClockSync(app)
    val engine = MeshEngine(clock::now, disk.load())
    private val chatStore = ChatMailboxStore(app)

    /** Chat messages served to and fetched from phones nearby (design D3 mailbox). */
    val chat = ChatMailbox(System::currentTimeMillis, state = chatStore.load())
    private val chatNearby = ChatNearbyNotifier(app)
    private val chatGatt = ChatGatt(app, chat, onReceived = {
        chatActive()
        saveChat()
        CoreEvents.chatInbox()
    }, log = ::log)

    /** SOS frames are only processed while the user listens for SOS (switch on) or has an own SOS running. */
    @Volatile
    private var sosListening = true

    /** Dart says this phone is offline and in conversations: keep scanning even with nothing to send. Kept on disk,
     *  so a process killed with the app (swiped from recents) comes back listening. */
    @Volatile
    private var chatListening = core.chatListening

    /** Until when chat counts as active (a message sent or received, typing heard): the radio scans harder. */
    @Volatile
    private var chatActiveUntil = 0L

    /** Someone is typing to this phone: scan at full rate until then (their message is seconds away). */
    @Volatile
    private var chatTypingUntil = 0L

    /** Listening for chat right now: offline, and asked by the app or with conversations on this phone (the app may be
     *  closed, so the radio decides by itself). Online the internet carries chat. Never after "Turn off" on the
     *  notification, until the app is opened. */
    /** Chat listens for phones nearby right now (offline, not paused): worth keeping chat running headless. */
    fun chatListeningNow(): Boolean = listeningNow()

    private fun listeningNow(): Boolean =
        !core.chatPaused && !online() && (chatListening || chat.myHints.isNotEmpty())

    /** Until when a conversation is going on (a message or typing in the last few minutes): full-rate scanning. */
    @Volatile
    private var chatHotUntil = 0L

    /** Chat was active just now: scan at full rate for a few minutes, then faster than idle for half an hour. */
    private fun chatActive() {
        val t = System.currentTimeMillis()
        val wasHot = t < chatHotUntil
        chatActiveUntil = t + CHAT_ACTIVE_MS
        chatHotUntil = t + CHAT_HOT_MS
        if (!wasHot && started) scope.launch(Dispatchers.Main) { refreshRadios() }
        hotEnd?.cancel()
        hotEnd = scope.launch {
            delay(CHAT_HOT_MS + 1_000)
            refreshRadios()
        }
    }

    private var hotEnd: Job? = null

    /** After a message is queued the radio works harder for a while so neighbours pick it up quickly. */
    @Volatile
    private var chatBoostUntil = 0L

    /** Who owns each advertising slot when SOS and chat share one set, and how busy the air around is. */
    private val airtime = AirtimeScheduler { System.currentTimeMillis() }
    private val neighbours = NeighbourWatch { System.currentTimeMillis() }
    private val slotLog = ArrayDeque<String>()
    private val carousel = Carousel { System.currentTimeMillis() }
    private var carouselDoneTurn = false

    /**
     * The connectionless extended set (spec §5.22): small items, in turn, and the DONE records. Used when the developer
     * switch asks for it or connections to a neighbour keep failing, and only where an extended set is available.
     */
    private fun carouselSlot(): AdSlot? {
        val caps = advertiser.caps()
        if (!caps.extended || caps.maxSets < 2) return null
        if (!core.devFlags.connectionlessOnly && !chatGatt.connectionsFailing()) return null
        chat.activeItems().filter { it.envelope.size <= Carousel.MAX_ENVELOPE }.forEach { carousel.offer(it) }
        carouselDoneTurn = !carouselDoneTurn
        val frame = (if (carouselDoneTurn) Carousel.doneFrame(chat.doneToSpread(System.currentTimeMillis())) else null)
            ?: carousel.current() ?: return null
        return AdSlot(frame, AdPhy.EXTENDED_1M, RadioMode.BALANCED)
    }
    @Volatile private var beaconTurn = false

    /** A chat or the chat list is on screen (spec §5.22): scan and announce at low latency while chat needs the air. */
    @Volatile
    private var chatOnScreen = false

    /** This phone's "typing" tag in the beacon (spec §5.21), until [typingUntil] unless Dart refreshes it. */
    @Volatile
    private var typingTag: ByteArray? = null

    @Volatile
    private var typingUntil = 0L
    private var typingExpiry: Job? = null

    /** A delivered/read receipt in the beacon (spec §5.22): the fast path; the mailbox ack still follows. */
    @Volatile
    private var receiptTag: ByteArray? = null

    @Volatile
    private var receiptUntil = 0L
    private var receiptExpiry: Job? = null

    /** When each beacon tag was last passed to Dart: at most one report a tag per [TAG_REPORT_MS]. */
    private val tagReported = HashMap<String, Long>()

    @Volatile
    private var lastStrangerAlertMs = 0L

    private val scanner = MeshScanner(app) { payload, rssi, device ->
        if (payload.isNotEmpty() && (payload[0].toInt() and 0xFF) == Carousel.MAGIC_ITEM) {
            Carousel.parse(payload)?.let { (entry, envelope) ->
                if (chat.accept(entry, envelope)) {
                    chatActive()
                    saveChat()
                    CoreEvents.chatInbox()
                }
            }
        } else if (payload.isNotEmpty() && (payload[0].toInt() and 0xFF) == Carousel.MAGIC_DONE) {
            val acted = Carousel.parseDone(payload).count { chat.acceptDone(it.itemId, it.secret) }
            if (acted > 0) saveChat()
        } else if (payload.isNotEmpty() && (payload[0].toInt() and 0xFF) == ChatCodec.MAGIC_BEACON) {
            ChatCodec.parseBeacon(payload)?.let { beacon ->
                if (!chat.isOwnBeacon(beacon.meshId)) {
                    val wasAlone = neighbours.idle
                    neighbours.heard(beacon.meshId)
                    // The first phone after a quiet spell: the chat rates apply again now, not at the next tick.
                    if (wasAlone) scope.launch(Dispatchers.Main) { refreshRadios() }
                }
                if (beacon.tags.isNotEmpty() && !chat.isOwnBeacon(beacon.meshId)) heardTags(beacon.tags, rssi)
                if ((beacon.flags and ChatCodec.FLAG_TYPING) != 0) typingNearby(beacon)
                chatGatt.onBeacon(beacon, device)
            }
        } else if (sosListening) {
            engine.onPayload(payload, rssi)
            dirty = true
        }
    }
    private val advertiser = MeshAdvertiser(app)
    private val notifier = MeshNotifier(app)
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    /** One writer, in order, so an older snapshot never lands after a newer one. */
    private val writer = Dispatchers.IO.limitedParallelism(1)
    private var ticker: Job? = null
    private var rotator: Job? = null
    private var uploader: Job? = null
    private var scanRetry: Job? = null
    private var rotation = 0
    private var started = false

    @Volatile
    private var dirty = false

    val scanning: Boolean get() = scanner.scanning

    private val bluetoothReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                BluetoothAdapter.STATE_TURNING_OFF, BluetoothAdapter.STATE_OFF -> {
                    scanner.forget()
                    advertiser.forget()
                    chatGatt.closeServer()
                    log("mesh: Bluetooth off")
                }
                BluetoothAdapter.STATE_ON -> {
                    log("mesh: Bluetooth on, ${describe(advertiser.caps())}")
                    chatGatt.openServer()
                    refreshRadios()
                }
                else -> return
            }
            GuardianService.send(app, GuardianService.ACTION_UPDATE) // the notification says whether it can listen
            publish()
        }
    }

    init {
        // Posted, never run inline: the engine calls this while it is mid-update.
        engine.listener = { event -> scope.launch(Dispatchers.Main) { onEvent(event) } }
        advertiser.onChanged = {
            scope.launch(Dispatchers.Main) {
                publish()
                GuardianService.send(app, GuardianService.ACTION_UPDATE) // the notification must not claim a relay that is not on the air
            }
        }
        // Reach decides what the radios carry (others' frames only offline) and when relayed frames go up:
        // re-plan at once on a change, and upload the moment the gateway is back instead of at the next tick.
        NetWatch.listen { reach ->
            scope.launch(Dispatchers.Main) {
                // Offline with conversations: chat needs the radio even if the app is closed.
                if (!started) {
                    if (reach != Reach.ONLINE && chatNeedsService()) GuardianService.start(app)
                    return@launch
                }
                refreshRadios()
                if (reach == Reach.ONLINE && engine.pendingUploads().isNotEmpty()) {
                    uploader?.cancel()
                    uploader = scope.launch { upload() }
                }
            }
        }
        reloadKeys()
    }

    /** Starts the radios (idempotent). Main thread. */
    fun start() {
        if (started) return
        started = true
        reloadKeys()
        notifier.ensureChannel()
        ContextCompat.registerReceiver(
            app, bluetoothReceiver, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        chatGatt.openServer()
        ticker = scope.launch {
            while (isActive) {
                chat.prune()
                // Nothing left to carry and nobody asked us to listen: a mesh-only service has no reason to run.
                if (!needsService() && !core.guardianEnabled) GuardianService.send(app, GuardianService.ACTION_UPDATE)
                if (engine.tick()) {
                    save()
                    publish()
                } else if (dirty) {
                    save()
                }
                refreshRadios()
                if (engine.pendingUploads().isNotEmpty()) scheduleUpload()
                delay(TICK_MS)
            }
        }
        log("mesh started (${engine.sessions().size} sessions carried, ${if (bluetoothOn()) describe(advertiser.caps()) else "Bluetooth off"})")
    }

    /** Stops the radios and saves (idempotent). Main thread. */
    fun stop() {
        if (!started) return
        started = false
        listOf(ticker, rotator, uploader, scanRetry).forEach { it?.cancel() }
        scanner.apply(null)
        advertiser.stopAll()
        chatGatt.closeServer()
        chatStore.save(chat.snapshot())
        try {
            app.unregisterReceiver(bluetoothReceiver)
        } catch (e: IllegalArgumentException) {
            // not registered
        }
        dirty = false
        disk.save(engine.snapshot()) // now: the process may be about to go
        log("mesh stopped")
    }

    /** Starts (or refreshes) this phone's SOS. Throws IllegalStateException when the keys are not synced. */
    fun triggerSos(kind: Int, lat: Double, lon: Double, batteryPct: Int): String {
        if (engine.identity == null) reloadKeys()
        val sid = engine.triggerSos(kind, lat, lon, batteryPct)
        if (!started) { // the SOS runs in the service, even with protection off
            when (GuardianService.start(app)) {
                GuardianService.StartResult.REFUSED -> core.blockedReason = GuardianStartPolicy.NEEDS_APP
                GuardianService.StartResult.SKIPPED -> Log.w(TAG, "SOS radios not started: ${core.blockedReason}")
                GuardianService.StartResult.STARTED -> Unit
            }
        }
        publish() // so the app sees why the radios may not be running, instead of assuming they are
        return sid
    }

    fun updateSosLocation(lat: Double, lon: Double, batteryPct: Int): Boolean = engine.updateSosLocation(lat, lon, batteryPct)

    fun cancelSos(): Boolean = engine.cancelSos()

    fun stopRelaying(sid: String) {
        engine.stopRelaying(sid)
    }

    /** The service must run even with protection off: an own SOS going out, or chat that needs the air. */
    fun needsService(): Boolean = ownSos() != null || chatNeedsService()

    private fun chatNeedsService(): Boolean = !core.chatPaused && (chat.hasActive() || listeningNow())

    /**
     * The user's own SOS until the server has confirmed its cancel. A new SOS wins over an earlier one still
     * waiting for its cancel to be confirmed (offline, that can take minutes): otherwise the notification showed
     * the old cancel, not the SOS that is on.
     */
    fun ownSos(): SosSession? {
        val mine = engine.sessions().filter { it.own && it.state != SessionState.CANCEL_ACKED }
        return mine.filter { it.state.live }.maxByOrNull { it.firstSeenMs } ?: mine.maxByOrNull { it.stateSinceMs }
    }

    /** Other people's SOS this phone hears and carries right now. */
    fun nearbySosCount(): Int =
        engine.sessions().count {
            !it.own && it.sidHex !in dismissedSos && it.state.live
        }

    /** Chat messages this phone holds for people nearby. */
    fun chatWaiting(): Int = chat.ownWaiting()

    /** The last upload that carried other people's frames, for the notification's gateway line. */
    @Volatile var gatewayUploads = 0
        private set
    @Volatile var gatewayAtMs: Long? = null
        private set

    fun info(): MeshInfo =
        MeshInfoMapper.info(engine.sessions(), engine.peers, engine.identity != null, scanner.scanning, radio())

    /** What the radios can do right now. */
    fun radio() = RadioSnapshot(
        bluetoothOn = bluetoothOn(),
        bleSupported = app.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE),
        scanPermitted = MeshScanner.permitted(app),
        advertisePermitted = advertiser.permitted(),
        advertising = advertiser.onAir,
        advertiseFailed = advertiser.failed,
        serviceRunning = GuardianService.running,
        blockedReason = core.blockedReason,
        slots = synchronized(slotLog) { slotLog.toList() },
        dutyItems = chat.activeCount(),
    )

    /** The own SOS can really be heard: Bluetooth on, allowed, and a set is on the air. */
    fun relayHealthy(): Boolean = radio().let { it.bluetoothOn && it.advertisePermitted && it.advertising }

    /** Sends the mesh state to the app again (the service started, stopped or was blocked). */
    fun publishNow() = publish()

    private fun publish() = CoreEvents.mesh(info())

    /** Keys changed (sign-in, group joined or left). */
    fun reloadKeys() {
        engine.identity = core.meshIdentity
        engine.peers = core.meshPeers.associateBy { it.meshId }
    }

    /**
     * Serves an encrypted chat envelope to phones nearby and makes sure a radio is actually running.
     * Throws IllegalStateException (-> 'radio-unavailable' in Dart) when it cannot: the item is withdrawn,
     * so the app never shows "sent to nearby" for something that is not on the air.
     */
    fun queueChatEnvelope(envelope: ByteArray, hint: ByteArray, ttlMs: Long, hops: Int): String {
        require(envelope.size <= ChatCodec.MAX_ENVELOPE) { "envelope too big" }
        require(hint.size == 4) { "hint must be 4 bytes" }
        val id = chat.queue(envelope, hint, ttlMs, hops)
        afterQueued(id)
        return id
    }

    private fun afterQueued(id: String) {
        chatBoostUntil = System.currentTimeMillis() + CHAT_BOOST_MS
        chatActive()
        if (core.chatPaused) core.chatPaused = false // the user is writing: chat is wanted again
        if (!started && GuardianService.start(app) != GuardianService.StartResult.STARTED) {
            chat.cancel(listOf(id))
            throw IllegalStateException("Bluetooth chat cannot run in the background right now")
        }
        saveChat()
        refreshRadios()
        log("chat: queued ${id.take(8)} (index v${chat.indexVersion}, ${chat.ownWaiting()} of mine waiting, online=${online()})")
    }

    /** Chat v3 entry point; [queueChatEnvelope] stays as the v2-shaped wrapper until the Dart side moves over (Task 25). */
    fun queueChatItem(envelope: ByteArray, meta: ChatItemMeta): String {
        require(envelope.size <= ChatCodec.MAX_ENVELOPE) { "envelope too big" }
        require(meta.tag.size == 4) { "tag must be 4 bytes" }
        require(meta.itemId.size == 8) { "item id must be 8 bytes" }
        val id = chat.queue(
            envelope, meta.tag, meta.ttlSeconds * 1000, meta.hops.toInt(),
            itemId = meta.itemId, doneCommit = meta.doneCommit, kind = meta.kind.toInt(), budget = meta.budget.toInt(),
            fragIndex = meta.fragIndex.toInt(), fragCount = meta.fragCount.toInt(),
        )
        afterQueued(id)
        return id
    }

    fun setChatDuty(duties: List<Pair<ByteArray, Boolean>>) {
        chat.setDuty(duties)
        saveChat()
        refreshRadios()
    }

    /** The receiver has the item: end it here and let the neighbours hear (the index carries the DONE record). */
    fun publishDone(itemId: ByteArray, secret: ByteArray) {
        if (chat.acceptDone(itemId, secret)) {
            saveChat()
            refreshRadios()
        }
    }

    fun cancelChatEnvelopes(ids: List<String>) {
        if (chat.cancel(ids) > 0) {
            saveChat()
            refreshRadios()
            if (!needsService() && !core.guardianEnabled) GuardianService.send(app, GuardianService.ACTION_UPDATE)
        }
    }

    /** Offline and in conversations (Dart decides): keep the radio on; false lets the service end. */
    fun setChatListening(active: Boolean) {
        chatListening = active
        core.chatListening = active
        if (active) core.chatPaused = false // the app is open and offline: chat is wanted again
        if (active && !started) GuardianService.start(app)
        refreshRadios()
        if (!active && !needsService() && !core.guardianEnabled) GuardianService.send(app, GuardianService.ACTION_UPDATE)
    }

    /**
     * Chat's own scan need, independent of the SOS switch: continuous while a chat is on screen (spec §5.22), harder
     * right after queueing, gentle otherwise.
     */
    private fun chatScanMode(): RadioMode? {
        if (core.chatPaused && !chatOnScreen) return null
        // Online, the internet carries chat, but a friend nearby may be offline: their messages and read receipts
        // reach this phone only over Bluetooth (and it passes them on to the server). So while the service runs
        // anyway and this phone has conversations, it keeps listening gently (a hardware-filtered LOW_POWER scan).
        // Without this an offline friend's messages waited until a chat was opened here: 14 min on 2026-12-11.
        val gateway = online() && chat.myHints.isNotEmpty()
        if (!chat.hasActive() && !listeningNow() && !chatOnScreen && !gateway) return null
        val now = System.currentTimeMillis()
        // No Saarthi phone heard for 10 minutes: nobody is near enough to chat with over Bluetooth, so a recent message
        // (sent over the internet, most of the time) is no reason to scan hard in the background. The gentle scan
        // still hears a phone that turns up, and that starts a burst and ends this at once (battery, 2026-12-17).
        val alone = neighbours.idle && !chatOnScreen
        return when {
            // A conversation going on (a message or typing in the last 5 minutes): full rate. Only LOW_LATENCY keeps its
            // rate with the screen off; Android stretches LOW_POWER and BALANCED to its screen-off modes (about one
            // look every 10 s) even for a foreground service, which made messages arrive 10-20 s late (2026-12-10).
            chatOnScreen || (!alone && (now < chatTypingUntil || now < chatHotUntil)) -> RadioMode.LOW_LATENCY
            // Chat in the last half hour, or a new phone just appeared: a reply is likely.
            now < neighbours.burstUntilMs() || (!alone && (now < chatBoostUntil || now < chatActiveUntil)) -> RadioMode.BALANCED
            else -> RadioMode.LOW_POWER // nothing going on: rest
        }
    }

    /**
     * A phone this one chats with is typing (its beacon's typing flag): scan fast now, natively, so its message is
     * heard the moment it goes out, in the background or with the app swiped away too. With no Dart running
     * (the process restarted by the service), chat starts headless so the message is opened as soon as it arrives.
     */
    private fun typingNearby(beacon: Beacon) {
        val now = System.currentTimeMillis()
        if (now - typingHeardAt < TYPING_RENEW_MS) return // the flag repeats in every beacon, about 10 a second
        if (!listeningNow() || !chat.isPeer(beacon)) return
        typingHeardAt = now
        scope.launch(Dispatchers.Main) {
            if (System.currentTimeMillis() >= chatTypingUntil) log("chat: a phone nearby is typing; scanning fast")
            noteChatTyping()
            if (!CoreEvents.listening) ChatHeadless.start(app)
        }
    }

    @Volatile
    private var typingHeardAt = 0L

    /** Dart heard a typing tag from one of this phone's conversations (it alone knows whose tags are whose). */
    fun noteChatTyping() {
        val wasFast = System.currentTimeMillis() < chatTypingUntil
        chatTypingUntil = System.currentTimeMillis() + TYPING_SCAN_MS
        chatActive()
        if (!wasFast) refreshRadios()
        typingScanEnd?.cancel()
        typingScanEnd = scope.launch {
            delay(TYPING_SCAN_MS + 500)
            if (System.currentTimeMillis() >= chatTypingUntil) refreshRadios()
        }
    }

    private var typingScanEnd: Job? = null

    /** "Turn off" on the offline-chat notification: chat stops keeping the service (and the radio) until the app is
     *  opened again or the user sends a message. Messages already waiting stay and go out then. */
    fun pauseChatBackground() {
        core.chatPaused = true
        chatListening = false
        core.chatListening = false
        refreshRadios()
        log("chat: background Bluetooth chat turned off from the notification")
    }

    /** Other people's SOS shown now are put aside: the notification goes back to normal until a new one is heard. */
    fun dismissNearbySos() {
        engine.sessions().filter { !it.own }.forEach { dismissedSos.add(it.sidHex) }
    }

    private val dismissedSos = HashSet<String>()

    /** A chat or the chat list came on screen or left it. */
    fun setChatOnScreen(visible: Boolean) {
        if (chatOnScreen == visible) return
        chatOnScreen = visible
        chatGatt.setOnScreen(visible)
        refreshRadios()
    }

    /**
     * Puts this phone's 4-byte "typing" tag in the beacon (null takes it off). Dart refreshes it every few seconds while
     * the user types; without a refresh it drops after [TYPING_HOLD_MS], so a closed app never leaves "typing" on the air.
     */
    fun setChatTyping(tag: ByteArray?) {
        val next = tag?.takeIf { it.size == 4 }?.copyOf()
        val changed = if (next == null) typingTag != null else !next.contentEquals(typingTag)
        typingTag = next
        typingUntil = if (next == null) 0L else System.currentTimeMillis() + TYPING_HOLD_MS
        typingExpiry?.cancel()
        if (next != null) {
            typingExpiry = scope.launch {
                delay(TYPING_HOLD_MS)
                if (System.currentTimeMillis() >= typingUntil && typingTag != null) {
                    typingTag = null
                    refreshRadios()
                }
            }
        }
        if (changed) refreshRadios()
    }

    /** Own presence tags, shown one at a time (rotating each beacon rebuild) so a phone in two groups is heard by both. */
    @Volatile private var presenceTags: List<ByteArray> = emptyList()
    private var presenceTurn = 0

    fun setPresenceTags(tags: List<ByteArray>) {
        presenceTags = tags.filter { it.size == 4 }.map { it.copyOf() }
        refreshRadios()
    }

    private fun presenceNow(): ByteArray? = presenceTags.takeIf { it.isNotEmpty() }?.let { it[Math.floorMod(presenceTurn++, it.size)] }

    private fun typingNow(): ByteArray? = typingTag?.takeIf { System.currentTimeMillis() < typingUntil }

    /**
     * Puts a 4-byte receipt tag in the beacon for [RECEIPT_HOLD_MS] (a newer one replaces it): the phone that sent the
     * message hears it within a second or so, without a connection. The mailbox ack still goes, for phones that miss it.
     */
    fun setChatReceipt(tag: ByteArray) {
        if (tag.size != 4) return
        receiptTag = tag.copyOf()
        receiptUntil = System.currentTimeMillis() + RECEIPT_HOLD_MS
        receiptExpiry?.cancel()
        receiptExpiry = scope.launch {
            delay(RECEIPT_HOLD_MS)
            if (System.currentTimeMillis() >= receiptUntil && receiptTag != null) {
                receiptTag = null
                refreshRadios()
            }
        }
        refreshRadios()
    }

    private fun receiptNow(): ByteArray? = receiptTag?.takeIf { System.currentTimeMillis() < receiptUntil }

    /** Tags heard in other phones' beacons go to Dart, which knows whose they are (typing; presence later). */
    private fun heardTags(tags: List<ByteArray>, rssi: Int) {
        val t = System.currentTimeMillis()
        for (tag in tags) {
            val key = tag.hex()
            val last = tagReported[key]
            if (last != null && t - last < TAG_REPORT_MS) continue
            tagReported[key] = t
            CoreEvents.beaconTag(tag, rssi)
        }
        if (tagReported.size > 64) tagReported.values.removeAll { t - it > 10_000L }
    }

    fun drainChatInbox(): List<InboxItem> = chat.drain().also { if (it.isNotEmpty()) saveChat() }

    fun setChatHints(hints: List<ByteArray>) {
        chat.myHints = hints.filter { it.size == 4 }.map { it.toList() }.toSet()
        saveChat()
    }

    /**
     * The chat beacon: on while this phone has live messages for phones nearby to fetch, is typing, or has a receipt
     * to show. With a chat on screen it advertises at low latency, so a neighbour's connection sets up quickly.
     */
    private fun beaconSlot(): AdSlot? {
        chat.courierMode = core.devFlags.courierMode
        val typing = typingNow()
        val receipt = receiptNow()
        val presence = presenceNow()
        if (!chat.hasActive() && typing == null && receipt == null && presence == null) return null
        val mode = when {
            chatOnScreen || System.currentTimeMillis() < chatHotUntil -> RadioMode.LOW_LATENCY
            // Typing: the phones nearby should hear it (and then the message) at once.
            typing != null -> RadioMode.LOW_LATENCY
            receipt != null || System.currentTimeMillis() < chatBoostUntil -> RadioMode.BALANCED
            else -> RadioMode.LOW_POWER
        }
        return AdSlot(
            ChatCodec.beacon(
                chat.beaconId(),
                chat.indexVersion,
                chat.beaconHints(),
                listOfNotNull(typing, receipt, presence),
                spare = chat.newestTag(),
                flags = (if (core.devFlags.courierMode) ChatCodec.FLAG_COURIER else 0) or
                    (if (core.devFlags.connectionlessOnly) ChatCodec.FLAG_CONNECTIONLESS else 0) or
                    (if (typing != null) ChatCodec.FLAG_TYPING else 0),
            ),
            AdPhy.LEGACY,
            mode,
            connectable = true,
        )
    }

    private fun saveChat() {
        val state = chat.snapshot()
        chatGatt.notifyIndexChanged()
        scope.launch { withContext(writer) { chatStore.save(state) } }
    }

    /** The mesh screen opened or closed: scan hard only while someone is looking. */
    fun setScreenVisible(visible: Boolean) {
        engine.screenVisible = visible
        refreshRadios()
    }

    /** The user paused or resumed relaying, or something else changed what goes on the air. */
    fun refreshRadios() {
        if (!started) return
        // The mailbox server opens once at start; started before "Nearby devices" was allowed (a fresh install) it
        // never did, so phones nearby could hear the typing but not fetch a message. Idempotent once open.
        if (bluetoothOn()) chatGatt.openServer()
        val relaying = core.scannerEnabled
        val ownSos = engine.sessions().any { it.own && it.state != SessionState.CANCEL_ACKED }
        sosListening = relaying || ownSos
        // SOS scanning follows the user's switch; chat scanning follows chat's own need. The stronger one wins.
        val target = listOfNotNull(if (sosListening) engine.scanMode() else null, chatScanMode()).maxOrNull()
        if (!scanner.apply(target) && target != null && bluetoothOn()) retryScanSoon()
        val records = engine.advertised(includeOthers = relaying, offline = !online())
        val beacon = beaconSlot()
        val shared = records.isNotEmpty() && beacon != null && advertiser.caps().maxSets < 2
        advertiser.apply(AdPlanner.planWithBeacon(records, advertiser.caps(), rotation, beacon, beaconTurn) + listOfNotNull(carouselSlot()))
        if ((records.size > 1 || shared) && rotator?.isActive != true) {
            rotator = scope.launch {
                while (isActive) {
                    val urgent = engine.advertised(includeOthers = core.scannerEnabled, offline = !online())
                    val chatBeacon = beaconSlot()
                    val sharing = urgent.isNotEmpty() && chatBeacon != null && advertiser.caps().maxSets < 2
                    if (urgent.size <= 1 && !sharing) break
                    delay(if (urgent.any { it.mode != RadioMode.LOW_POWER } || sharing) ROTATE_MS else ROTATE_QUIET_MS)
                    rotation++
                    if (sharing) pickTurn(urgent.isNotEmpty(), chatBeacon != null)
                    advertiser.apply(
                        AdPlanner.planWithBeacon(urgent, advertiser.caps(), rotation, chatBeacon, beaconTurn) + listOfNotNull(carouselSlot()),
                    )
                }
            }
        }
    }

    /** With one advertising set SOS and chat take turns, weighted (fresh chat 2:1 over an old SOS, then SOS 2:1). */
    private fun pickTurn(sos: Boolean, chatWanted: Boolean) {
        val chatSince = chatBoostUntil - CHAT_BOOST_MS
        airtime.set(listOfNotNull(
            if (sos) AirItem("sos", 4, 0L) else null,
            if (chatWanted) AirItem("chat", 2, chatSince) else null,
        ))
        val pick = airtime.next()
        beaconTurn = pick == "chat"
        if (pick != null) synchronized(slotLog) {
            slotLog.addLast(pick)
            while (slotLog.size > 8) slotLog.removeFirst()
        }
    }

    private fun retryScanSoon() {
        if (scanRetry?.isActive == true) return
        scanRetry = scope.launch {
            delay(SCAN_RETRY_MS)
            refreshRadios()
        }
    }

    private fun onEvent(event: MeshEvent) {
        val s = when (event) {
            is MeshEvent.NewSos -> event.session
            is MeshEvent.Changed -> event.session
        }
        if (!s.own) alert(event, s)
        val rec = s.record
        val rssi = s.rssi
        if (!s.own && rec != null && rssi != null) {
            GuardianRuntime.get(app).offerPeerHint(rec.lat, rec.lon, 50.0, rssi, s.lastHeardMs)
        }
        log("mesh: ${if (event is MeshEvent.NewSos) "heard SOS" else "SOS now ${s.state}"} ${s.sidHex}${if (s.own) " (own)" else ""}")
        save()
        publish()
        if (!started) {
            if (needsService()) GuardianService.start(app)
            return
        }
        // The own SOS shows in the guardian notification; once over, a service that only ran for it stops.
        if (s.own) GuardianService.send(app, GuardianService.ACTION_UPDATE)
        refreshRadios()
        scheduleUpload()
    }

    private val strangerAlerts = ArrayDeque<Long>()
    private val alertedStrangers = HashSet<String>()
    private val pendingStrangers = HashSet<String>()

    /** Group members always alert. A stranger's SOS cannot be verified here, so it alerts only after it has stayed in range, and only a few times per window. */
    private fun alert(event: MeshEvent, s: SosSession) {
        if (s.record != null) {
            notifier.on(event, engine.peers, core.lastEstimate)
            return
        }
        when (event) {
            is MeshEvent.NewSos -> confirmStranger(s.sidHex)
            is MeshEvent.Changed -> if (s.sidHex in alertedStrangers) notifier.on(event, engine.peers, core.lastEstimate)
        }
    }

    private fun confirmStranger(sid: String) {
        if (!pendingStrangers.add(sid)) return
        scope.launch {
            delay(STRANGER_CONFIRM_MS)
            pendingStrangers.remove(sid)
            val s = engine.session(sid) ?: return@launch
            if (s.state != SessionState.ACTIVE && s.state != SessionState.ACKED) return@launch
            if (s.lastHeardMs - s.firstSeenMs < STRANGER_MIN_SPAN_MS) return@launch // heard once: noise, not a call for help
            val now = System.currentTimeMillis()
            while (strangerAlerts.isNotEmpty() && now - strangerAlerts.first() > STRANGER_ALERT_WINDOW_MS) strangerAlerts.removeFirst()
            if (strangerAlerts.size >= STRANGER_ALERTS_PER_WINDOW) return@launch
            strangerAlerts.addLast(now)
            alertedStrangers.add(sid)
            notifier.on(MeshEvent.NewSos(s), engine.peers, core.lastEstimate)
        }
    }

    private fun scheduleUpload() {
        if (uploader?.isActive == true) return
        uploader = scope.launch {
            delay(UPLOAD_BATCH_MS)
            upload()
        }
    }

    private suspend fun upload() {
        val frames = engine.pendingUploads()
        if (frames.isEmpty() || !online()) return
        val config = core.config ?: return
        val forOthers = engine.sessions().count { !it.own && !it.uploaded }
        when (val outcome = RelayUploader.upload(config, frames, core.lastEstimate)) {
            is UploadOutcome.Ok -> {
                if (outcome.serverMs > 0) clock.learn(outcome.serverMs)
                if (forOthers > 0) {
                    // This phone was a gateway: the notification says so for a minute (spec §5.7).
                    gatewayUploads = forOthers
                    gatewayAtMs = System.currentTimeMillis()
                    com.example.saarthi_core.guardian.GuardianService.send(app, com.example.saarthi_core.guardian.GuardianService.ACTION_UPDATE)
                }
                engine.onUploadResults(frames, outcome.results)
                log("mesh: uploaded ${frames.size} (${outcome.results.groupingBy { it.status }.eachCount()})")
                save()
                publish()
                refreshRadios()
            }
            UploadOutcome.Unauthorized -> log("mesh: upload refused, sign in again")
            is UploadOutcome.Failed -> log("mesh: upload failed (${outcome.reason}), retrying in a minute")
        }
    }

    private fun save() {
        dirty = false
        val state = engine.snapshot()
        scope.launch { withContext(writer) { disk.save(state) } }
    }

    private fun online(): Boolean = NetWatch.reach == Reach.ONLINE

    private fun describe(c: AdCaps) = "extended ${c.extended}, coded ${c.coded}, sets ${c.maxSets}"

    private fun bluetoothOn() = bluetoothOn(app)

    private fun strangerAlertAllowed(): Boolean {
        val t = System.currentTimeMillis()
        if (t - lastStrangerAlertMs < STRANGER_ALERT_GAP_MS) return false
        lastStrangerAlertMs = t
        return true
    }

    private fun log(line: String) {
        Log.i(TAG, line)
        CoreEvents.log(line)
    }

    companion object {
        private const val TAG = "SaarthiMesh"
        private const val TICK_MS = 60_000L
        private const val ROTATE_MS = 3_000L
        private const val TYPING_HOLD_MS = 6_000L
        private const val RECEIPT_HOLD_MS = 10_000L
        private const val TAG_REPORT_MS = 800L
        private const val ROTATE_QUIET_MS = 15_000L
        private const val UPLOAD_BATCH_MS = 5_000L
        private const val STRANGER_CONFIRM_MS = 20_000L
        private const val STRANGER_MIN_SPAN_MS = 10_000L
        private const val STRANGER_ALERT_WINDOW_MS = 10 * 60_000L
        private const val STRANGER_ALERTS_PER_WINDOW = 3
        private const val SCAN_RETRY_MS = 10_000L
        private const val CHAT_BOOST_MS = 10 * 60_000L
        private const val CHAT_ACTIVE_MS = 30 * 60_000L
        private const val CHAT_HOT_MS = 5 * 60_000L
        private const val TYPING_SCAN_MS = 20_000L
        private const val TYPING_RENEW_MS = 2_000L
        private const val STRANGER_ALERT_GAP_MS = 5 * 60_000L

        @Volatile
        private var instance: MeshRuntime? = null

        fun get(context: Context): MeshRuntime =
            instance ?: synchronized(this) { instance ?: MeshRuntime(context).also { instance = it } }

        fun bluetoothOn(context: Context) = context.getSystemService(BluetoothManager::class.java)?.adapter?.isEnabled == true

        /** The runtime if it was created (for status reads that must not create it). */
        fun peek(): MeshRuntime? = instance

        /** This phone can take part in the mesh: Bluetooth LE, and the scan permission granted. */
        fun available(context: Context): Boolean =
            context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE) && MeshScanner.permitted(context)
    }
}
