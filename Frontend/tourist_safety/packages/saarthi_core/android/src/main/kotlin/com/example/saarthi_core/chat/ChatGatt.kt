package com.example.saarthi_core.chat

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothGattServer
import android.bluetooth.BluetoothGattServerCallback
import android.bluetooth.BluetoothGattService
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothStatusCodes
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import androidx.core.content.ContextCompat
import java.util.UUID

/**
 * The chat mailbox over GATT (design D3): a server that lists and hands out this phone's items,
 * and a client that, when a beacon names one of this phone's conversations, connects, reads the
 * index, fetches what is new and disconnects. One fetch at a time; nothing runs between beacons.
 */
@SuppressLint("MissingPermission") // permitted() is checked before any GATT call
class ChatGatt(
    private val context: Context,
    private val box: ChatMailbox,
    private val onReceived: () -> Unit,
    private val log: (String) -> Unit,
) {
    private val main = Handler(Looper.getMainLooper())
    private var server: BluetoothGattServer? = null
    private val mtus = HashMap<String, Int>()
    private val pending = HashMap<String, ArrayDeque<ByteArray>>()

    @Volatile
    private var fetch: Fetch? = null

    fun permitted(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_CONNECT) == PackageManager.PERMISSION_GRANTED

    private fun manager() = context.getSystemService(BluetoothManager::class.java)

    // ------------------------------------------------------------------ server

    @Synchronized
    fun openServer() {
        if (server != null || !permitted() || manager()?.adapter?.isEnabled != true) return
        moves = 0
        server = try {
            manager()?.openGattServer(context, serverCallback)
        } catch (e: RuntimeException) {
            log("chat: GATT server refused: ${e.message}")
            null
        }
        if (server != null) addCopy()
    }

    @Synchronized
    fun closeServer() {
        try {
            server?.close()
        } catch (e: RuntimeException) {
            // adapter already off
        }
        server = null
        live = null
        adding = null
        addingSpacer = null
        spacers.clear()
        badRanges.clear()
        awaitingRead.clear()
        mtus.clear()
        pending.clear()
        watchers.clear()
        nextPage.clear()
        servedPage.clear()
    }

    // ------------------------------------------------------------------ where the mailbox sits
    //
    // Android's Bluetooth service can keep the handle table of a server whose app process died (an update, a
    // swipe from recents, a low-memory kill) after the handles themselves were freed. A new copy of the mailbox
    // that lands on those handles is then shadowed: a phone's read reaches the Bluetooth service, which looks the
    // handle up, finds the dead server first and drops the read without an answer; the reader waits out its 30 s
    // and nothing is ever fetched from this phone (seen on MIUI: "app not found from id(7) for received callback").
    // The mailbox therefore moves to fresh handles when it lands where an earlier run of the app sat since boot, or
    // when a phone sets up a link and its read never reaches us.

    /** The copy of the mailbox phones nearby should use; null until the stack has added it. */
    private var live: BluetoothGattService? = null
    private var adding: BluetoothGattService? = null

    /**
     * Placeholder services parked on suspect handles so the mailbox lands elsewhere. A second copy of the mailbox
     * next to the first is refused by some stacks (ColorOS), so a move is: remove the copy, park a placeholder of
     * the same size on the freed handles, add the mailbox again. Placeholders stay until the server closes.
     */
    private val spacers = ArrayList<BluetoothGattService>()
    private var addingSpacer: BluetoothGattService? = null
    private var moves = 0
    private var lastMoveMs = 0L

    /** Handles this run caught being dropped: a later copy that lands there again moves on at once. */
    private val badRanges = ArrayList<IntRange>()

    /** Phones that set up a link (MTU exchange) and whose first read or write has not arrived yet, with when. */
    private val awaitingRead = HashMap<String, Long>()
    private val handlePrefs by lazy { context.getSharedPreferences(HANDLE_PREFS, Context.MODE_PRIVATE) }

    @Synchronized
    private fun addCopy() {
        val s = server ?: return
        if (adding != null || live != null) return
        val copy = service()
        adding = copy
        val ok = try { s.addService(copy) } catch (e: RuntimeException) { false }
        if (!ok) {
            adding = null
            log("chat: the stack refused the mailbox service")
        }
    }

    /** The service's handle range, first to last. */
    private fun rangeOf(svc: BluetoothGattService): IntRange {
        var last = svc.instanceId
        // A characteristic's descriptors take the handles right after its value handle.
        svc.characteristics.forEach { ch -> last = maxOf(last, ch.instanceId + ch.descriptors.size) }
        return svc.instanceId..last
    }

    /** Ranges earlier runs of the app used since this boot ("pid:start:end"); the Bluetooth service may still hold them. */
    private fun earlierRanges(): List<IntRange> {
        if (handlePrefs.getInt(K_BOOT, -1) != bootCount()) return emptyList()
        val me = android.os.Process.myPid()
        return handlePrefs.getString(K_RANGES, "").orEmpty().split(',').mapNotNull { entry ->
            val p = entry.split(':')
            val pid = p.getOrNull(0)?.toIntOrNull() ?: return@mapNotNull null
            val a = p.getOrNull(1)?.toIntOrNull() ?: return@mapNotNull null
            val b = p.getOrNull(2)?.toIntOrNull() ?: return@mapNotNull null
            if (pid == me) null else a..b
        }
    }

    /**
     * Records handles this run's mailbox sat on (every copy, and handles caught dropping reads): any of them may be
     * left in the Bluetooth service's table when this process dies, so the next run keeps clear of them all.
     */
    private fun rememberRange(range: IntRange) {
        val boot = bootCount()
        val me = android.os.Process.myPid()
        val entry = "$me:${range.first}:${range.last}"
        val kept = if (handlePrefs.getInt(K_BOOT, -1) == boot) {
            handlePrefs.getString(K_RANGES, "").orEmpty().split(',').filter { it.isNotBlank() && it != entry }
        } else emptyList()
        val next = (kept + entry).takeLast(MAX_REMEMBERED)
        handlePrefs.edit().putInt(K_BOOT, boot).putString(K_RANGES, next.joinToString(",")).apply()
    }

    private fun bootCount(): Int = try {
        android.provider.Settings.Global.getInt(context.contentResolver, android.provider.Settings.Global.BOOT_COUNT)
    } catch (e: Exception) {
        -1
    }

    private fun onServiceAddedHere(status: Int, svc: BluetoothGattService) {
        if (svc.uuid == SPACER) {
            val ours = synchronized(this) {
                (svc === addingSpacer).also {
                    if (it) {
                        addingSpacer = null
                        if (status == BluetoothGatt.GATT_SUCCESS) spacers.add(svc)
                    }
                }
            }
            if (!ours) return
            if (status == BluetoothGatt.GATT_SUCCESS) log("chat: placeholder parked on handles ${rangeOf(svc).first}-${rangeOf(svc).last}")
            // Never from inside this callback: some stacks drop an add made here.
            main.postDelayed({ addCopy() }, MOVE_DELAY_MS)
            return
        }
        if (svc.uuid != SERVICE) return
        val range: IntRange
        val suspect: Boolean
        synchronized(this) {
            if (svc !== adding) return
            adding = null
            if (status != BluetoothGatt.GATT_SUCCESS) {
                log("chat: the stack could not add the mailbox service (status $status)")
                return
            }
            range = rangeOf(svc)
            val earlier = earlierRanges() + badRanges
            suspect = moves < MAX_MOVES && earlier.any { it.first <= range.last && range.first <= it.last }
            live = svc
            rememberRange(range)
        }
        if (suspect) {
            log("chat: mailbox landed on handles ${range.first}-${range.last}, used by an earlier run; moving it")
            moveMailbox()
        } else {
            log("chat: mailbox at handles ${range.first}-${range.last}")
        }
    }

    /** Remove the mailbox, park a placeholder on its handles, add the mailbox again (see [spacers]). */
    private fun moveMailbox() {
        synchronized(this) {
            if (moves >= MAX_MOVES || adding != null || addingSpacer != null) return
            moves++
            lastMoveMs = SystemClock.elapsedRealtime()
        }
        main.postDelayed({
            val s = server ?: return@postDelayed
            val old = synchronized(this) { live.also { live = null } }
            if (old != null) {
                synchronized(this) { badRanges.add(rangeOf(old)) }
                try { s.removeService(old) } catch (e: RuntimeException) { /* gone with the adapter */ }
            }
            val spacer = spacer()
            synchronized(this) { addingSpacer = spacer }
            val ok = try { s.addService(spacer) } catch (e: RuntimeException) { false }
            if (!ok) {
                synchronized(this) { addingSpacer = null }
                log("chat: the stack refused the placeholder; adding the mailbox again as is")
                addCopy()
            }
        }, MOVE_DELAY_MS)
        // Whatever the stack never confirmed: make sure a mailbox is there again.
        main.postDelayed({
            val stuck = synchronized(this) {
                val any = adding != null || addingSpacer != null
                adding = null
                addingSpacer = null
                any && live == null
            }
            if (stuck) {
                log("chat: the stack never confirmed the move; adding the mailbox again")
                addCopy()
            }
        }, MOVE_DELAY_MS + ADD_CONFIRM_MS)
    }

    /** A placeholder exactly the mailbox's size: 1 + 5 x 2 = 11 handles. */
    private fun spacer() = BluetoothGattService(SPACER, BluetoothGattService.SERVICE_TYPE_PRIMARY).apply {
        repeat(5) { i ->
            addCharacteristic(BluetoothGattCharacteristic(UUID(SPACER.mostSignificantBits, i.toLong() + 1), BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ))
        }
    }

    /** A phone set up a link with us: its first read should follow within moments. */
    private fun expectRead(device: BluetoothDevice) {
        val at = SystemClock.elapsedRealtime()
        synchronized(this) { awaitingRead[device.address] = at }
        main.postDelayed({
            val missed = synchronized(this) {
                if (awaitingRead[device.address] != at) return@synchronized false
                awaitingRead.remove(device.address)
                live != null && SystemClock.elapsedRealtime() - lastMoveMs >= MOVE_COOLDOWN_MS && moves < MAX_MOVES
            }
            if (missed) {
                // The phone exchanged MTU and found the service, but its read never reached us: shadowed handles.
                log("chat: a phone nearby set up a link but its read never arrived; moving the mailbox")
                moveMailbox()
            }
        }, READ_EXPECTED_MS)
    }

    private fun heardFrom(device: BluetoothDevice) {
        synchronized(this) { awaitingRead.remove(device.address) }
    }

    private fun service() = BluetoothGattService(SERVICE, BluetoothGattService.SERVICE_TYPE_PRIMARY).apply {
        addCharacteristic(BluetoothGattCharacteristic(INDEX, BluetoothGattCharacteristic.PROPERTY_READ, BluetoothGattCharacteristic.PERMISSION_READ))
        addCharacteristic(BluetoothGattCharacteristic(REQUEST, BluetoothGattCharacteristic.PROPERTY_WRITE, BluetoothGattCharacteristic.PERMISSION_WRITE))
        addCharacteristic(BluetoothGattCharacteristic(DATA, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        })
        // A phone with a chat open keeps its link and subscribes here: told the moment the index changes (spec §5.22).
        addCharacteristic(BluetoothGattCharacteristic(INDEX_CHANGED, BluetoothGattCharacteristic.PROPERTY_NOTIFY, 0).apply {
            addDescriptor(BluetoothGattDescriptor(CCCD, BluetoothGattDescriptor.PERMISSION_READ or BluetoothGattDescriptor.PERMISSION_WRITE))
        })
    }

    private val watchers = HashSet<String>()

    /** Per phone reading the index: the page its next read gets, and the page last served (for long reads). */
    private val nextPage = HashMap<String, Int>()
    private val servedPage = HashMap<String, ByteArray>()
    private var lastAnnounced = -1

    /** Tells phones holding a live link that this phone's index changed; call after anything that bumps it. */
    fun notifyIndexChanged() {
        val s = server ?: return
        val v = box.indexVersion
        val targets = synchronized(this) {
            if (v == lastAnnounced || watchers.isEmpty()) return
            lastAnnounced = v
            watchers.toList()
        }
        val ch = live?.getCharacteristic(INDEX_CHANGED) ?: return
        for (addr in targets) {
            val device = try { manager()?.adapter?.getRemoteDevice(addr) } catch (e: IllegalArgumentException) { null } ?: continue
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    s.notifyCharacteristicChanged(device, ch, false, byteArrayOf(v.toByte()))
                } else {
                    @Suppress("DEPRECATION")
                    ch.value = byteArrayOf(v.toByte())
                    @Suppress("DEPRECATION")
                    s.notifyCharacteristicChanged(device, ch, false)
                }
            } catch (e: RuntimeException) {
                log("chat: index-changed notify failed: ${e.message}")
            }
        }
    }

    /** A chat came on screen or left it; leaving closes any live link. */
    @Volatile
    private var onScreen = false

    fun setOnScreen(visible: Boolean) {
        onScreen = visible
        if (!visible) fetch?.leave()
    }

    private val serverCallback = object : BluetoothGattServerCallback() {
        override fun onConnectionStateChange(device: BluetoothDevice, status: Int, newState: Int) {
            // A new link starts the index from its first page.
            synchronized(this@ChatGatt) {
                nextPage.remove(device.address)
                servedPage.remove(device.address)
            }
            if (newState == BluetoothProfile.STATE_DISCONNECTED) synchronized(this@ChatGatt) {
                awaitingRead.remove(device.address)
                mtus.remove(device.address)
                pending.remove(device.address)
                watchers.remove(device.address)
            }
        }

        override fun onServiceAdded(status: Int, service: BluetoothGattService) {
            onServiceAddedHere(status, service)
        }

        override fun onMtuChanged(device: BluetoothDevice, mtu: Int) {
            synchronized(this@ChatGatt) { mtus[device.address] = mtu }
            // Every chat client exchanges MTU, then discovers and reads the index straight away.
            expectRead(device)
        }

        override fun onCharacteristicReadRequest(device: BluetoothDevice, requestId: Int, offset: Int, ch: BluetoothGattCharacteristic) {
            heardFrom(device)
            val s = server ?: return
            if (ch.uuid != INDEX) {
                s.sendResponse(device, requestId, BluetoothGatt.GATT_READ_NOT_PERMITTED, offset, null)
                return
            }
            val addr = device.address
            val value = if (offset > 0) {
                // The rest of a long read (small MTU): the same page, not the next one.
                synchronized(this@ChatGatt) { servedPage[addr] } ?: box.indexPage(0).first
            } else {
                val (bytes, page, pages) = box.indexPage(synchronized(this@ChatGatt) { nextPage[addr] ?: 0 })
                synchronized(this@ChatGatt) {
                    servedPage[addr] = bytes
                    nextPage[addr] = if (page + 1 < pages) page + 1 else 0
                }
                bytes
            }
            val from = offset.coerceIn(0, value.size)
            s.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, value.copyOfRange(from, value.size))
        }

        override fun onCharacteristicWriteRequest(
            device: BluetoothDevice, requestId: Int, ch: BluetoothGattCharacteristic,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?,
        ) {
            heardFrom(device)
            val s = server ?: return
            val asked = if (ch.uuid == REQUEST && value != null) ChatCodec.parseRequest(value) else null
            if (responseNeeded) s.sendResponse(device, requestId, if (asked != null) BluetoothGatt.GATT_SUCCESS else BluetoothGatt.GATT_FAILURE, offset, null)
            val (id, from) = asked ?: return
            box.findByMsgId(id)?.let { box.onRequested(it.itemId) }
            // Gone (acknowledged, cancelled, expired): say so, so the fetcher moves on instead of waiting it out.
            val pieces = box.item(id)?.let { ChatCodec.chunks(it, mtus[device.address] ?: DEFAULT_MTU, from) } ?: listOf(ChatCodec.GONE)
            // A resumed request replaces what was still queued for this phone.
            synchronized(this@ChatGatt) {
                pending[device.address] = ArrayDeque(pieces)
            }
            sendNext(device)
        }

        override fun onDescriptorWriteRequest(
            device: BluetoothDevice, requestId: Int, descriptor: BluetoothGattDescriptor,
            preparedWrite: Boolean, responseNeeded: Boolean, offset: Int, value: ByteArray?,
        ) {
            heardFrom(device)
            if (descriptor.characteristic?.uuid == INDEX_CHANGED) synchronized(this@ChatGatt) {
                if (value?.contentEquals(BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == true) watchers.add(device.address) else watchers.remove(device.address)
            }
            if (responseNeeded) server?.sendResponse(device, requestId, BluetoothGatt.GATT_SUCCESS, offset, null)
        }

        override fun onNotificationSent(device: BluetoothDevice, status: Int) = sendNext(device)
    }

    /**
     * Sends the next piece once the last one went out (onNotificationSent). A piece the stack
     * refuses (busy) is put back and tried again shortly, rather than lost: a lost piece used to
     * stall the transfer until the fetcher gave up.
     */
    private fun sendNext(device: BluetoothDevice, attempt: Int = 0) {
        val s = server ?: return
        val (queue, chunk) = synchronized(this) {
            val q = pending[device.address] ?: return
            q to (q.removeFirstOrNull() ?: return)
        }
        val data = live?.getCharacteristic(DATA) ?: return
        val queued = try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                s.notifyCharacteristicChanged(device, data, false, chunk) == BluetoothStatusCodes.SUCCESS
            } else {
                @Suppress("DEPRECATION")
                data.value = chunk
                @Suppress("DEPRECATION")
                s.notifyCharacteristicChanged(device, data, false)
            }
        } catch (e: RuntimeException) {
            log("chat: notify failed: ${e.message}")
            false
        }
        if (queued) return
        synchronized(this) {
            // Put back unless a newer request replaced the queue meanwhile.
            if (pending[device.address] !== queue) return
            if (attempt >= NOTIFY_RETRIES) {
                pending.remove(device.address)
                log("chat: gave up sending to a phone nearby; it will resume or fetch again")
                return
            }
            queue.addFirst(chunk)
        }
        main.postDelayed({
            // A newer request for this phone started its own sending meanwhile: leave it to that.
            if (synchronized(this) { pending[device.address] === queue }) sendNext(device, attempt + 1)
        }, NOTIFY_RETRY_MS * (attempt + 1))
    }

    // ------------------------------------------------------------------ client

    /** A beacon heard by the mesh scanner (already parsed: the runtime reads its tags first). */
    fun onBeacon(beacon: Beacon, device: BluetoothDevice?) {
        if (device == null || fetch != null || !permitted()) return
        val why = box.syncDecision(beacon)
        if (why != null) {
            // A beacon with something for this phone that it will not fetch: say why, once in a while per beacon.
            if (why != "no hint" && why != "own beacon" && skipLogged.put(beacon.meshId, why) != why) {
                log("chat: not fetching from ${beacon.meshId} v${beacon.indexVersion}: $why")
            }
            return
        }
        skipLogged.remove(beacon.meshId)
        box.attempted(beacon.meshId)
        fetch = Fetch(device, beacon).also { it.start() }
    }

    private val failedFetches = HashMap<Int, Pair<Int, Long>>()

    private fun noteOutcome(meshId: Int, ok: Boolean) = synchronized(failedFetches) {
        if (ok) failedFetches.remove(meshId) else {
            val (n, _) = failedFetches[meshId] ?: (0 to 0L)
            failedFetches[meshId] = (n + 1) to SystemClock.elapsedRealtime()
        }
    }

    /** Some phone nearby has failed two connections in a row in the last 10 minutes: small items go by advert instead. */
    fun connectionsFailing(): Boolean = synchronized(failedFetches) {
        val t = SystemClock.elapsedRealtime()
        failedFetches.values.any { (n, at) -> n >= 2 && t - at < 600_000L }
    }

    /** The last skip reason logged per beacon, so a beacon heard every second logs once per reason. */
    private val skipLogged = HashMap<Int, String>()

    private inner class Fetch(private val device: BluetoothDevice, private val beacon: Beacon) : BluetoothGattCallback() {
        private var gatt: BluetoothGatt? = null
        private val queue = ArrayDeque<IndexEntry>()
        private var current: IndexEntry? = null
        private val reassembler = Reassembler()
        private var received = 0
        private var reported = 0
        private var done = false
        private var linked = false
        private var subscribed = false

        /** The index came in pages and more are to read once this page's items are in. */
        private var morePages = false

        /** The other phone's index version as of the last index read here: its beacon's at first, then what its
         *  "index changed" notifications say. "Synced" records this, never this phone's own version. */
        private var remoteVersion = beacon.indexVersion

        /** The other phone's index changed while a transfer was running: read it again before settling. */
        private var changeMissed = false
        private var dataSubscribed = false
        private val idle = Runnable { finish(true, "link idle for 2 min") }
        private val timeout = Runnable { finish(false, "timed out") }

        /** The index read went unanswered: the other phone's mailbox is shadowed and moves itself; try a fresh link. */
        private val indexWait = Runnable { finish(false, "no answer to the index read") }

        /** Pieces stopped coming for the message being fetched: ask to resume where they stopped. */
        private val stall = Runnable { gatt?.let { resume(it) } }
        private val stalls = StallPolicy(MAX_RESUMES)
        private val began = SystemClock.elapsedRealtime()

        fun start() {
            log("chat: fetching from ${beacon.meshId}")
            main.postDelayed(timeout, TIMEOUT_MS)
            gatt = try {
                // 2M PHY where both phones have it (twice the air rate); the stack falls back to 1M on its own.
                device.connectGatt(context, false, this, BluetoothDevice.TRANSPORT_LE, BluetoothDevice.PHY_LE_1M_MASK or BluetoothDevice.PHY_LE_2M_MASK)
            } catch (e: RuntimeException) {
                null
            }
            if (gatt == null) finish(false, "could not connect")
        }

        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, newState: Int) {
            when {
                newState == BluetoothProfile.STATE_CONNECTED && status == BluetoothGatt.GATT_SUCCESS -> {
                    // A short connection interval for this short exchange: every round trip below gets quicker.
                    g.requestConnectionPriority(BluetoothGatt.CONNECTION_PRIORITY_HIGH)
                    if (!g.requestMtu(REQUEST_MTU)) g.discoverServices()
                }
                newState == BluetoothProfile.STATE_DISCONNECTED -> finish(queue.isEmpty() && current == null && received >= 0, "disconnected")
            }
        }

        override fun onMtuChanged(g: BluetoothGatt, mtu: Int, status: Int) {
            log("chat: link mtu $mtu")
            g.discoverServices()
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            val index = g.getService(SERVICE)?.getCharacteristic(INDEX)
            if (status != BluetoothGatt.GATT_SUCCESS || index == null) return finish(false, "no mailbox")
            readIndex(g)
        }

        private fun readIndex(g: BluetoothGatt) {
            val index = g.getService(SERVICE)?.getCharacteristic(INDEX)
            if (index == null || !g.readCharacteristic(index)) return finish(false, "no mailbox")
            main.postDelayed(indexWait, INDEX_WAIT_MS)
        }

        override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, value: ByteArray, status: Int) =
            onIndex(g, value, status)

        @Deprecated("Android 12 and below")
        override fun onCharacteristicRead(g: BluetoothGatt, ch: BluetoothGattCharacteristic, status: Int) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                @Suppress("DEPRECATION")
                onIndex(g, ch.value ?: ByteArray(0), status)
            }
        }

        private fun onIndex(g: BluetoothGatt, value: ByteArray, status: Int) {
            main.removeCallbacks(indexWait)
            if (status != BluetoothGatt.GATT_SUCCESS) return finish(false, "index read failed")
            ChatCodec.parseDone(value).forEach { box.acceptDone(it.itemId, it.secret) }
            val page = ChatCodec.parsePage(value)
            morePages = page != null && page.first + 1 < page.second
            queue.addAll(box.wanted(ChatCodec.parseIndex(value)))
            if (queue.isEmpty()) return if (morePages) readIndex(g) else settle(g, "nothing new")
            if (dataSubscribed) return requestNext(g)
            val data = g.getService(SERVICE)?.getCharacteristic(DATA) ?: return finish(false, "no data")
            val cccd = data.getDescriptor(CCCD) ?: return finish(false, "no notify")
            g.setCharacteristicNotification(data, true)
            val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                g.writeDescriptor(cccd, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == BluetoothGatt.GATT_SUCCESS
            } else {
                @Suppress("DEPRECATION")
                cccd.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                @Suppress("DEPRECATION")
                g.writeDescriptor(cccd)
            }
            if (!started) finish(false, "notify refused")
        }

        override fun onDescriptorWrite(g: BluetoothGatt, descriptor: BluetoothGattDescriptor, status: Int) {
            if (descriptor.characteristic?.uuid == INDEX_CHANGED) {
                // Not essential: without it the fetch simply ends as before.
                if (status != BluetoothGatt.GATT_SUCCESS) return finish(true, "no live link")
                subscribed = true
                return settle(g, "live link")
            }
            if (status != BluetoothGatt.GATT_SUCCESS) return finish(false, "notify refused")
            dataSubscribed = true
            requestNext(g)
        }

        /** Nothing left to fetch: close, or, with a chat on screen, keep the link and wait for the index to change. */
        private fun settle(g: BluetoothGatt, why: String) {
            if (changeMissed && subscribed) {
                changeMissed = false
                main.removeCallbacks(idle)
                main.removeCallbacks(timeout)
                main.postDelayed(timeout, TIMEOUT_MS)
                return readIndex(g)
            }
            val changed = g.getService(SERVICE)?.getCharacteristic(INDEX_CHANGED)
            if (!onScreen || changed == null) return finish(true, why)
            main.removeCallbacks(timeout)
            main.removeCallbacks(stall)
            current = null
            if (received > reported) {
                reported = received
                main.post(onReceived)
            }
            if (!subscribed) {
                g.setCharacteristicNotification(changed, true)
                val cccd = changed.getDescriptor(CCCD) ?: return finish(true, "no live link")
                val started = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                    g.writeDescriptor(cccd, BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE) == BluetoothGatt.GATT_SUCCESS
                } else {
                    @Suppress("DEPRECATION")
                    cccd.value = BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                    @Suppress("DEPRECATION")
                    g.writeDescriptor(cccd)
                }
                if (!started) finish(true, "no live link")
                return
            }
            if (!linked) log("chat: live link to ${beacon.meshId} kept open")
            linked = true
            box.synced(beacon.meshId, remoteVersion)
            main.removeCallbacks(idle)
            main.postDelayed(idle, LINK_IDLE_MS)
        }

        /** The chat left the screen: drop the live link (a transfer in progress finishes on its own). */
        fun leave() {
            main.post { if (linked && current == null && queue.isEmpty()) finish(true, "chat left the screen") }
        }

        private fun changedNow(g: BluetoothGatt, version: Int?) {
            if (version != null) remoteVersion = version
            if (done) return
            if (!linked || current != null || queue.isNotEmpty()) {
                changeMissed = true // read again once this transfer settles
                return
            }
            main.removeCallbacks(idle)
            main.postDelayed(timeout, TIMEOUT_MS)
            readIndex(g)
        }

        private fun requestNext(g: BluetoothGatt) {
            val next = queue.removeFirstOrNull()
            current = next
            if (next == null) {
                if (morePages) return readIndex(g)
                if (stalls.clean) return settle(g, "fetched $received")
                return finish(false, "fetched $received, ${stalls.skipped} left for next time")
            }
            reassembler.reset()
            if (!writeRequest(g, ChatCodec.request(next.msgId))) return finish(false, "request refused")
            main.postDelayed(stall, STALL_MS)
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic, value: ByteArray) {
            if (ch.uuid == INDEX_CHANGED) {
                val v = value.firstOrNull()?.toInt()?.and(0xFF)
                main.post { changedNow(g, v) }
                return
            }
            val piece = value.copyOf()
            main.post { onChunk(g, piece) }
        }

        @Deprecated("Android 12 and below")
        override fun onCharacteristicChanged(g: BluetoothGatt, ch: BluetoothGattCharacteristic) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                if (ch.uuid == INDEX_CHANGED) {
                    @Suppress("DEPRECATION")
                    val v = ch.value?.firstOrNull()?.toInt()?.and(0xFF)
                    main.post { changedNow(g, v) }
                    return
                }
                @Suppress("DEPRECATION")
                val piece = ch.value?.copyOf() ?: return
                main.post { onChunk(g, piece) }
            }
        }

        /** On the main thread, in arrival order (posted from the binder thread). */
        private fun onChunk(g: BluetoothGatt, value: ByteArray) {
            if (done) return
            main.removeCallbacks(stall)
            if (ChatCodec.isGone(value)) {
                // Taken off the air since the index was read: nothing to wait for.
                stalls.completed()
                return requestNext(g)
            }
            val whole = reassembler.add(value)
            if (whole == null) {
                // Either more is coming, or one went missing: wait a moment, then resume.
                main.postDelayed(stall, STALL_MS)
                return
            }
            stalls.completed()
            val entry = current ?: return
            if (box.accept(entry, whole)) received++
            requestNext(g)
        }

        private fun resume(g: BluetoothGatt) {
            val entry = current ?: return
            if (done) return
            val from = stalls.stalled(reassembler.expected)
            if (from == null) {
                // Left behind; the fetch then ends unsynced, so it is fetched again later.
                log("chat: a message stalled ${MAX_RESUMES + 1} times; trying it again next time")
                return requestNext(g)
            }
            log("chat: resuming a message from piece $from")
            if (!writeRequest(g, ChatCodec.request(entry.msgId, from))) return finish(false, "resume refused")
            main.postDelayed(stall, STALL_MS)
        }

        private fun writeRequest(g: BluetoothGatt, value: ByteArray): Boolean {
            val request = g.getService(SERVICE)?.getCharacteristic(REQUEST) ?: return false
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                g.writeCharacteristic(request, value, BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT) == BluetoothGatt.GATT_SUCCESS
            } else {
                @Suppress("DEPRECATION")
                request.value = value
                @Suppress("DEPRECATION")
                g.writeCharacteristic(request)
            }
        }

        @Synchronized
        fun finish(ok: Boolean, why: String) {
            if (done) return
            done = true
            main.removeCallbacks(timeout)
            main.removeCallbacks(stall)
            main.removeCallbacks(idle)
            main.removeCallbacks(indexWait)
            if (ok) box.synced(beacon.meshId, remoteVersion)
            try {
                gatt?.disconnect()
                gatt?.close()
            } catch (e: RuntimeException) {
                // already gone
            }
            fetch = null
            noteOutcome(beacon.meshId, ok)
            log("chat: fetch from ${beacon.meshId} ${if (ok) "done" else "stopped"} ($why) in ${SystemClock.elapsedRealtime() - began} ms, $received new")
            if (received > reported) main.post(onReceived)
        }
    }

    companion object {
        val SERVICE: UUID = UUID.fromString("5a410001-7361-6172-7468-690000000001")
        val INDEX: UUID = UUID.fromString("5a410002-7361-6172-7468-690000000001")
        val REQUEST: UUID = UUID.fromString("5a410003-7361-6172-7468-690000000001")
        val DATA: UUID = UUID.fromString("5a410004-7361-6172-7468-690000000001")
        val INDEX_CHANGED: UUID = UUID.fromString("5a410005-7361-6172-7468-690000000001")
        val CCCD: UUID = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
        /** The placeholder parked on suspect handles; nothing reads it. */
        private val SPACER: UUID = UUID.fromString("5a4100ff-7361-6172-7468-690000000001")
        private const val DEFAULT_MTU = 23
        /** The most ATT allows: a notification then carries up to 511 bytes of a message (spec §5.22). */
        private const val REQUEST_MTU = 517
        private const val TIMEOUT_MS = 45_000L

        /** A live link with no traffic for this long is closed. */
        private const val LINK_IDLE_MS = 120_000L

        /** No piece for this long while a message is coming: ask to resume it. */
        private const val STALL_MS = 2_500L
        private const val MAX_RESUMES = 3
        private const val NOTIFY_RETRIES = 5
        private const val NOTIFY_RETRY_MS = 30L

        /** An index read is one round trip; unanswered this long, it never will be (shadowed handles). */
        private const val INDEX_WAIT_MS = 6_000L

        /** A phone that exchanged MTU reads within moments; nothing this long after means its read was dropped. */
        private const val READ_EXPECTED_MS = 6_000L
        private const val MOVE_COOLDOWN_MS = 45_000L
        private const val MAX_MOVES = 4
        private const val MAX_REMEMBERED = 10
        private const val MOVE_DELAY_MS = 300L
        private const val ADD_CONFIRM_MS = 4_000L
        private const val HANDLE_PREFS = "saarthi_chat_gatt"
        private const val K_BOOT = "boot"
        private const val K_RANGES = "ranges"
    }
}
