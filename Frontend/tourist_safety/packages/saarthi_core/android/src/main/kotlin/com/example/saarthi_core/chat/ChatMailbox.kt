package com.example.saarthi_core.chat

import org.json.JSONArray
import org.json.JSONObject
import java.security.MessageDigest
import java.security.SecureRandom
import java.util.Base64

/**
 * Wire formats of the chat mailbox (design D3, protocol v3; v2 beacons and indexes are still read).
 * v3: the beacon `ver` byte keeps the version in its low 6 bits and flags in the top two (bit 7 = courier items,
 * bit 6 = connectionless capable). The INDEX is `[0xD3][3][n]`, n x 47-byte entries (the last 16 bytes are the item's done commitment, so a relay can check a DONE), then DONE records. Envelopes are opaque here: Dart encrypts them.
 * - BEACON (legacy, connectable): `[0] 0xA8 [1] ver=2 [2..4] beaconId [5] indexVersion [6] n [7..] n x 4-byte hints`,
 *   then up to [MAX_TAGS] 4-byte tags (spec §5.21/§5.22: typing, receipts, the newest item's id prefix; presence
 *   later). Tags take hint room (hints + tags <= 4, so a legacy advert still fits); a parser that predates tags reads
 *   n hints and ignores the rest.
 *   indexVersion counts ADDITIONS only: taking items off the air gives a neighbour nothing to fetch.
 *   beaconId is a random 24-bit id that ROTATES (30 min): it only lets a neighbour remember "I already read this
 *   index"; it is no longer the stable mesh id, so a beacon cannot be used to follow a phone around.
 * - INDEX (GATT read): n x `[msgId 8][hint 4][size u16][hops u8][remainingMin u16]`, newest first.
 *   hops = how many receptions in a chain the item may still make; remainingMin = life left.
 * - DATA (GATT notify): `[seq u16][last 1][bytes]`, each at most MTU - 3. [GONE] (`seq 0xFFFF`, flag 2) answers a request
 *   for an item this phone no longer holds, so the fetcher moves on at once instead of waiting it out.
 */
object ChatCodec {
    const val MAGIC_BEACON = 0xA8
    const val VERSION = 3
    const val FLAG_COURIER = 0x80
    const val FLAG_CONNECTIONLESS = 0x40
    /** The phone is typing (or just stopped): a message is likely seconds away. Lets a phone nearby scan fast at
     *  once, natively, even with no Dart running to read the typing tag itself. */
    const val FLAG_TYPING = 0x20
    private const val FLAGS = 0xE0
    private const val VERSION_MASK = 0x1F
    private const val INDEX_MAGIC = 0xD3
    private const val DONE_MAGIC = 0xD0
    private const val ENTRY_V3 = 47
    const val DONE_RECORD = 25
    private const val MAX_ATTRIBUTE = 512
    const val MAX_HINTS = 4
    const val MAX_ITEMS = 50
    const val MAX_ENVELOPE = 24 * 1024
    const val MAX_HOPS = 6
    const val MAX_TAGS = 3
    private const val ENTRY = 17

    /** The answer to a request for an item that is gone (cancelled, acknowledged, expired). */
    val GONE: ByteArray get() = byteArrayOf(0xFF.toByte(), 0xFF.toByte(), 2)

    fun isGone(piece: ByteArray): Boolean =
        piece.size == 3 && piece[0] == 0xFF.toByte() && piece[1] == 0xFF.toByte() && piece[2].toInt() == 2

    /**
     * [tags] (typing, receipts) take hint room; [spare] (the newest item's id prefix) only rides in room left
     * over, so it never pushes out a hint a neighbour needs to know there is something for it.
     */
    fun beacon(
        beaconId: Int,
        indexVersion: Int,
        hints: List<ByteArray>,
        tags: List<ByteArray> = emptyList(),
        spare: ByteArray? = null,
        flags: Int = 0,
    ): ByteArray {
        val urgent = tags.filter { it.size >= 4 }.take(MAX_TAGS)
        val use = hints.take(MAX_HINTS - urgent.size)
        val marks = if (spare != null && spare.size >= 4 && urgent.size < MAX_TAGS && use.size + urgent.size < MAX_HINTS) {
            urgent + spare
        } else {
            urgent
        }
        val out = ByteArray(7 + (use.size + marks.size) * 4)
        out[0] = MAGIC_BEACON.toByte()
        out[1] = (VERSION or (flags and FLAGS)).toByte()
        out[2] = (beaconId shr 16).toByte()
        out[3] = (beaconId shr 8).toByte()
        out[4] = beaconId.toByte()
        out[5] = indexVersion.toByte()
        out[6] = use.size.toByte()
        use.forEachIndexed { i, h -> h.copyInto(out, 7 + i * 4, 0, 4) }
        marks.forEachIndexed { i, t -> t.copyInto(out, 7 + (use.size + i) * 4, 0, 4) }
        return out
    }

    fun parseBeacon(frame: ByteArray): Beacon? {
        if (frame.size < 7 || (frame[0].toInt() and 0xFF) != MAGIC_BEACON) return null
        val ver = frame[1].toInt() and VERSION_MASK
        if (ver != 2 && ver != VERSION) return null
        val flags = if (ver >= 3) frame[1].toInt() and FLAGS else 0
        val n = frame[6].toInt() and 0xFF
        if (n > MAX_HINTS || frame.size < 7 + n * 4) return null
        val id = ((frame[2].toInt() and 0xFF) shl 16) or ((frame[3].toInt() and 0xFF) shl 8) or (frame[4].toInt() and 0xFF)
        val from = 7 + n * 4
        val t = ((frame.size - from) / 4).coerceIn(0, minOf(MAX_TAGS, MAX_HINTS - n))
        return Beacon(
            id,
            frame[5].toInt() and 0xFF,
            (0 until n).map { frame.copyOfRange(7 + it * 4, 11 + it * 4) },
            (0 until t).map { frame.copyOfRange(from + it * 4, from + 4 + it * 4) },
            flags,
        )
    }

    /** v3 index: header, entries (newest first), then a DONE record `[0xD0][itemId 8][secret 16]` per finished item. */
    fun index(entries: List<IndexEntry>, dones: List<DoneRecord> = emptyList()): ByteArray {
        val n = entries.size.coerceAtMost(255)
        val out = ByteArray(3 + n * ENTRY_V3 + dones.size * DONE_RECORD)
        out[0] = INDEX_MAGIC.toByte()
        out[1] = VERSION.toByte()
        out[2] = n.toByte()
        entries.take(n).forEachIndexed { i, e ->
            val at = 3 + i * ENTRY_V3
            e.msgId.copyInto(out, at, 0, 8)
            e.itemId.copyInto(out, at + 8, 0, 8)
            e.hint.copyInto(out, at + 16, 0, 4)
            out[at + 20] = (e.size ushr 24).toByte()
            out[at + 21] = (e.size ushr 16).toByte()
            out[at + 22] = (e.size ushr 8).toByte()
            out[at + 23] = e.size.toByte()
            out[at + 24] = e.hops.coerceIn(0, MAX_HOPS).toByte()
            out[at + 25] = (e.remainingMin shr 8).toByte()
            out[at + 26] = e.remainingMin.toByte()
            out[at + 27] = e.kind.toByte()
            out[at + 28] = e.fragIndex.toByte()
            out[at + 29] = e.fragCount.toByte()
            out[at + 30] = e.flags.toByte()
            e.doneCommit.copyInto(out, at + 31, 0, minOf(16, e.doneCommit.size))
        }
        dones.forEachIndexed { i, d ->
            val at = 3 + n * ENTRY_V3 + i * DONE_RECORD
            out[at] = DONE_MAGIC.toByte()
            d.itemId.copyInto(out, at + 1, 0, 8)
            d.secret.copyInto(out, at + 9, 0, 16)
        }
        return out
    }

    /** Items and DONE records per index page: header 3 + 8 x 47 + 5 x 25 + page trailer 3 = 507, inside one 512-byte read. */
    const val PAGE_ENTRIES = 8
    const val PAGE_DONES = 5
    private const val PAGE_MAGIC = 0xD1

    /**
     * Page [page] of the index, ending in `[0xD1][page][pages]`. One read returns at most 512 bytes, so a whole index
     * of a busy mailbox used to be cut off: its oldest items (and the DONE records after them) were never seen.
     * Returns the bytes, the page actually served and how many pages there are.
     */
    fun indexPage(entries: List<IndexEntry>, dones: List<DoneRecord>, page: Int): Triple<ByteArray, Int, Int> {
        val pages = maxOf(1, (entries.size + PAGE_ENTRIES - 1) / PAGE_ENTRIES, (dones.size + PAGE_DONES - 1) / PAGE_DONES).coerceAtMost(255)
        val p = page.coerceIn(0, pages - 1)
        val body = index(entries.drop(p * PAGE_ENTRIES).take(PAGE_ENTRIES), dones.drop(p * PAGE_DONES).take(PAGE_DONES))
        return Triple(body + byteArrayOf(PAGE_MAGIC.toByte(), p.toByte(), pages.toByte()), p, pages)
    }

    /** (page, pages) of a paged index; null for an index sent whole. */
    fun parsePage(data: ByteArray): Pair<Int, Int>? {
        if (!isV3(data)) return null
        val n = minOf(data[2].toInt() and 0xFF, (data.size - 3) / ENTRY_V3)
        val rest = data.size - (3 + n * ENTRY_V3)
        if (rest < 3 || rest % DONE_RECORD != 3) return null
        val at = data.size - 3
        if ((data[at].toInt() and 0xFF) != PAGE_MAGIC) return null
        return (data[at + 1].toInt() and 0xFF) to (data[at + 2].toInt() and 0xFF)
    }

    private fun isV3(data: ByteArray) =
        data.size >= 3 && (data[0].toInt() and 0xFF) == INDEX_MAGIC && (data[1].toInt() and 0xFF) == VERSION

    fun parseIndex(data: ByteArray): List<IndexEntry> {
        if (!isV3(data)) return parseIndexV2(data)
        val n = minOf(data[2].toInt() and 0xFF, (data.size - 3) / ENTRY_V3)
        return (0 until n).map { i ->
            val at = 3 + i * ENTRY_V3
            fun u8(o: Int) = data[at + o].toInt() and 0xFF
            val msgId = data.copyOfRange(at, at + 8)
            IndexEntry(
                msgId,
                data.copyOfRange(at + 16, at + 20),
                (u8(20) shl 24) or (u8(21) shl 16) or (u8(22) shl 8) or u8(23),
                u8(24).coerceAtMost(MAX_HOPS),
                (u8(25) shl 8) or u8(26),
                itemId = data.copyOfRange(at + 8, at + 16),
                kind = u8(27), fragIndex = u8(28), fragCount = u8(29).coerceAtLeast(1), flags = u8(30),
                doneCommit = data.copyOfRange(at + 31, at + 47).takeIf { c -> c.any { b -> b.toInt() != 0 } } ?: ByteArray(0),
            )
        }
    }

    /** The DONE records after the entries; none from a v2 index. */
    fun parseDone(data: ByteArray): List<DoneRecord> {
        if (!isV3(data)) return emptyList()
        val n = minOf(data[2].toInt() and 0xFF, (data.size - 3) / ENTRY_V3)
        val from = 3 + n * ENTRY_V3
        return (0 until (data.size - from) / DONE_RECORD).mapNotNull { i ->
            val at = from + i * DONE_RECORD
            if ((data[at].toInt() and 0xFF) != DONE_MAGIC) null
            else DoneRecord(data.copyOfRange(at + 1, at + 9), data.copyOfRange(at + 9, at + 25))
        }
    }

    private fun parseIndexV2(data: ByteArray): List<IndexEntry> = (0 until data.size / ENTRY).map { i ->
        val at = i * ENTRY
        IndexEntry(
            data.copyOfRange(at, at + 8),
            data.copyOfRange(at + 8, at + 12),
            ((data[at + 12].toInt() and 0xFF) shl 8) or (data[at + 13].toInt() and 0xFF),
            (data[at + 14].toInt() and 0xFF).coerceAtMost(MAX_HOPS),
            ((data[at + 15].toInt() and 0xFF) shl 8) or (data[at + 16].toInt() and 0xFF),
        )
    }

    /** What an item's `doneCommit` is: the first 16 bytes of SHA-256 of the secret the receiver reveals. */
    fun commitOf(secret: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(secret).copyOf(16)

    /** Notification-sized pieces of an envelope, from piece [from] on when a transfer resumes. */
    fun chunks(envelope: ByteArray, mtu: Int, from: Int = 0): List<ByteArray> {
        // A notification carries at most MTU - 3 bytes and never more than 512 (the longest attribute value;
        // Android 14+ refuses a longer one outright), 3 of them for the piece header.
        val room = (minOf(mtu - 3, MAX_ATTRIBUTE) - 3).coerceAtLeast(1)
        val count = maxOf(1, (envelope.size + room - 1) / room)
        return (from.coerceIn(0, count) until count).map { seq ->
            val start = seq * room
            val to = minOf(envelope.size, start + room)
            byteArrayOf((seq shr 8).toByte(), seq.toByte(), if (seq == count - 1) 1 else 0) + envelope.copyOfRange(start, to)
        }
    }

    fun msgId(envelope: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(envelope).copyOf(8)

    fun request(msgId: ByteArray, from: Int = 0): ByteArray =
        if (from <= 0) msgId.copyOf(8) else msgId.copyOf(8) + byteArrayOf((from shr 8).toByte(), from.toByte())

    fun parseRequest(value: ByteArray): Pair<ByteArray, Int>? = when (value.size) {
        8 -> value.copyOf() to 0
        10 -> value.copyOf(8) to (((value[8].toInt() and 0xFF) shl 8) or (value[9].toInt() and 0xFF))
        else -> null
    }
}

fun ByteArray.hex(): String = joinToString("") { "%02x".format(it) }

/** [meshId] is the beacon's rotating id (the name is kept so ChatGatt needs no change); [tags] are 4-byte signals. */
class Beacon(
    val meshId: Int,
    val indexVersion: Int,
    val hints: List<ByteArray>,
    val tags: List<ByteArray> = emptyList(),
    /** [ChatCodec.FLAG_COURIER] / [ChatCodec.FLAG_CONNECTIONLESS] / [ChatCodec.FLAG_TYPING]; 0 from a v2 phone. */
    val flags: Int = 0,
) {
    fun copy(indexVersion: Int = this.indexVersion) = Beacon(meshId, indexVersion, hints, tags, flags)
}

/** A finished item: its id and the secret that proves the receiver has it (see [ChatMailbox.acceptDone]). */
class DoneRecord(val itemId: ByteArray, val secret: ByteArray)

class IndexEntry(
    val msgId: ByteArray,
    val hint: ByteArray,
    val size: Int,
    val hops: Int = 0,
    val remainingMin: Int = 0,
    /** Names the logical item (all of a fragmented item's pieces share it); a single-piece item's id is its msgId. */
    val itemId: ByteArray = msgId,
    val kind: Int = 0,
    val fragIndex: Int = 0,
    val fragCount: Int = 1,
    val flags: Int = 0,
    val doneCommit: ByteArray = ByteArray(0),
)

class Reassembler {
    private val parts = java.io.ByteArrayOutputStream()
    var expected = 0
        private set
    var stalled = false
        private set

    fun add(chunk: ByteArray): ByteArray? {
        if (chunk.size < 3) return null
        val seq = ((chunk[0].toInt() and 0xFF) shl 8) or (chunk[1].toInt() and 0xFF)
        if (seq < expected) return null
        if (seq > expected) {
            stalled = true
            return null
        }
        stalled = false
        parts.write(chunk, 3, chunk.size - 3)
        expected++
        if (parts.size() > ChatCodec.MAX_ENVELOPE) {
            reset()
            return null
        }
        if (chunk[2].toInt() == 0) return null
        val whole = parts.toByteArray()
        reset()
        return whole
    }

    fun reset() {
        parts.reset()
        expected = 0
        stalled = false
    }
}

class StallPolicy(private val maxResumes: Int = 3) {
    private var resumes = 0

    var skipped = 0
        private set

    val clean: Boolean get() = skipped == 0

    fun stalled(expected: Int): Int? {
        if (++resumes <= maxResumes) return expected
        resumes = 0
        skipped++
        return null
    }

    fun completed() {
        resumes = 0
    }
}

class MailItem(
    val msgId: ByteArray,
    val hint: ByteArray,
    val envelope: ByteArray,
    val addedMs: Long,
    /** Absolute end of life: relays inherit the sender's remaining life, they never get a fresh one. */
    val expiresMs: Long,
    /** Further receptions in a chain this item may still make. */
    val hops: Int,
    /** Written on this phone (queued by the app), not carried for someone else. */
    val own: Boolean = false,
    val itemId: ByteArray = msgId,
    /** [ChatCodec.commitOf] of the secret whose reveal ends this item; empty = the item cannot be ended that way. */
    val doneCommit: ByteArray = ByteArray(0),
    val kind: Int = 0,
    /** Copies the sender allows a courier to carry onward. */
    val budget: Int = 0,
    val fragIndex: Int = 0,
    val fragCount: Int = 1,
    /** Duty: an active item rides in the beacon; a passive one is only served to a phone that connects. */
    var active: Boolean = true,
    var activeSinceMs: Long = addedMs,
    var lastProgressMs: Long = addedMs,
)

/** What to remember of a finished item: its secret (so it can be spread for a while) and until when. */
class DoneEntry(val itemId: ByteArray, val secret: ByteArray, val spreadUntilMs: Long)

class InboxItem(
    val envelope: ByteArray,
    val hint: ByteArray,
    val receivedMs: Long,
    val itemId: ByteArray = ByteArray(0),
    val fragIndex: Int = 0,
    val fragCount: Int = 1,
    val doneCommit: ByteArray = ByteArray(0),
)

class ChatMailboxState(
    val items: List<MailItem> = emptyList(),
    val seen: Map<String, Long> = emptyMap(),
    val inbox: List<InboxItem> = emptyList(),
    val synced: Map<Int, Int> = emptyMap(),
    val indexVersion: Int = 0,
    val myHints: Set<List<Byte>> = emptySet(),
    /** Items that were finished (DONE accepted), by item id hex: never accepted again until they would have expired. */
    val done: Map<String, DoneEntry> = emptyMap(),
)

/**
 * Messages this phone serves to phones nearby (its own, and what it passes on) and messages it fetched for
 * Dart to open.
 *
 * Termination rules (what stops an item):
 *  - its own life ends (own items: up to 24 h as the sender chose; relayed items: at most the sender's
 *    remaining life and never more than 3 h on a relay);
 *  - its hop budget is spent (a receiver re-serves it only while hops > 1, with hops - 1);
 *  - Dart cancels it (DM acknowledged, every group member acknowledged, or the server confirmed delivery).
 * Relaying is done here, natively, so it keeps working while the UI process is dead.
 */
class ChatMailbox(private val now: () -> Long, state: ChatMailboxState = ChatMailboxState()) {
    private val random = SecureRandom()
    private val items = LinkedHashMap<String, MailItem>().apply { state.items.forEach { put(it.msgId.hex(), it) } }
    private val seen = HashMap(state.seen)
    private val inbox = state.inbox.toMutableList()
    private val synced = LinkedHashMap<Int, Int>(state.synced)
    private val attempts = HashMap<Int, Long>()
    private val done = LinkedHashMap<String, DoneEntry>(state.done)

    /** Attempts since the last clean fetch, per beacon: the wait before the next one doubles from 3 s to 30 s. */
    private val failures = HashMap<Int, Int>()
    private val ownIds = ArrayDeque<Int>()
    private var idSince = 0L

    var indexVersion = state.indexVersion
        private set

    /** Hints of this phone's conversations for yesterday, today and tomorrow (set by Dart). */
    var myHints: Set<List<Byte>> = state.myHints

    val hasInbox: Boolean get() = inbox.isNotEmpty()

    @Synchronized
    fun hasLive(): Boolean = items.values.any { it.expiresMs > now() }

    /** Any item on duty (worth a beacon and a running radio); passive ones wait to be asked for. */
    @Synchronized
    fun hasActive(): Boolean {
        tick()
        return items.values.any { it.active && it.expiresMs > now() }
    }

    /** Own and relayed items that are on duty, for the carousel to pick small ones from. */
    @Synchronized
    fun activeItems(): List<MailItem> {
        tick()
        return items.values.filter { it.active && it.expiresMs > now() }
    }

    /** Items on duty right now. */
    @Synchronized
    fun activeCount(): Int {
        tick()
        return items.values.count { it.active && it.doneCommit.isNotEmpty() && it.expiresMs > now() }
    }

    @Synchronized
    fun findByMsgId(msgId: ByteArray): MailItem? = items[msgId.hex()]

    @Synchronized
    fun find(itemId: ByteArray): MailItem? = items.values.firstOrNull { it.itemId.contentEquals(itemId) }

    /** Ends duty by the clock: 2 h after it began, or 30 min without a peer asking for the item. */
    @Synchronized
    fun tick() {
        val t = now()
        for (it in items.values) {
            if (it.active && (t - it.activeSinceMs > DUTY_MAX_MS || t - it.lastProgressMs > DUTY_IDLE_MS)) it.active = false
            // Acks and other items no DONE can end: on the air for 10 minutes, then only served on request.
            if (it.active && it.doneCommit.isEmpty() && t - it.addedMs > SMALL_DUTY_MS) it.active = false
        }
    }

    /** A peer asked for this item: it is making progress, so duty continues. */
    @Synchronized
    fun onRequested(itemId: ByteArray) {
        val t = now()
        items.values.filter { it.itemId.contentEquals(itemId) }.forEach { it.lastProgressMs = t }
    }

    /** Dart's view of who still needs what: items it names inactive go passive, active ones begin a fresh duty. */
    @Synchronized
    fun setDuty(duties: List<Pair<ByteArray, Boolean>>) {
        val t = now()
        for ((id, on) in duties) {
            for (item in items.values.filter { it.itemId.contentEquals(id) }) {
                if (on && !item.active) { item.activeSinceMs = t; item.lastProgressMs = t }
                item.active = on
            }
        }
    }

    /**
     * Takes a fully formed item (own or relayed). False when it was already seen or its item was finished.
     * Used by [queue] and tests; relays go through [accept].
     */
    @Synchronized
    fun add(item: MailItem): Boolean {
        val key = item.msgId.hex()
        if (items.containsKey(key) || done.containsKey(item.itemId.hex())) return false
        items[key] = item
        seen[key] = item.addedMs
        prune()
        bump()
        return true
    }

    /** A courier keeps what it cannot open: the budget is split with the next carrier, the oldest goes when full. */
    private fun carry(entry: IndexEntry, envelope: ByteArray, t: Long): Boolean {
        Courier.noteTaken(courierStats, t)
        val (_, kept) = Courier.split(entry.hops)
        val ttlLeft = (entry.remainingMin * 60_000L).coerceAtMost(RELAY_TTL_CAP_MS)
        val couriered = items.values.filter { !it.own && it.hint.toList() !in myHints }
        Courier.evictFor(couriered, envelope.size).forEach { items.remove(it.msgId.hex()) }
        items[entry.msgId.hex()] = MailItem(
            entry.msgId, entry.hint.copyOf(4), envelope, t, t + ttlLeft, kept.coerceAtLeast(1),
            itemId = entry.itemId, doneCommit = entry.doneCommit, kind = entry.kind,
            fragIndex = entry.fragIndex, fragCount = entry.fragCount, budget = kept,
        )
        val now = items.values.filter { !it.own && it.hint.toList() !in myHints }
        courierStats.storedItems = now.size
        courierStats.storedBytes = now.sumOf { it.envelope.size.toLong() }
        prune()
        bump()
        return true
    }

    /**
     * A phone that has the item revealed [secret]: if it matches the commitment the sender attached, the item
     * (all its pieces) leaves the air and is refused from then on. The record is spread for 10 minutes so
     * the phones around hear it too. False when the item is not held here or the secret is wrong.
     */
    @Synchronized
    fun acceptDone(itemId: ByteArray, secret: ByteArray): Boolean {
        if (secret.size != 16) return false
        val held = items.values.filter { it.itemId.contentEquals(itemId) }
        if (held.isEmpty()) return false
        val commit = ChatCodec.commitOf(secret)
        if (held.none { it.doneCommit.isNotEmpty() && it.doneCommit.contentEquals(commit) }) return false
        held.forEach { items.remove(it.msgId.hex()) }
        val t = now()
        done[itemId.hex()] = DoneEntry(itemId.copyOf(8), secret.copyOf(16), t + DONE_SPREAD_MS)
        return true
    }

    /** Finished items still worth telling neighbours about. */
    @Synchronized
    fun doneToSpread(nowMs: Long): List<DoneRecord> =
        done.values.filter { it.spreadUntilMs > nowMs }.map { DoneRecord(it.itemId, it.secret) }

    /** The user's own messages still waiting for their people to come near (relayed ones are not counted). */
    @Synchronized
    fun ownWaiting(): Int = items.values.count { it.own && it.doneCommit.isNotEmpty() && it.expiresMs > now() }

    /** This phone's beacon id; a new random one every 30 minutes. */
    @Synchronized
    fun beaconId(): Int {
        val t = now()
        if (ownIds.isEmpty() || t - idSince >= BEACON_ROTATE_MS) {
            ownIds.addLast(random.nextInt(1 shl 24))
            while (ownIds.size > 3) ownIds.removeFirst()
            idSince = t
        }
        return ownIds.last()
    }

    @Synchronized
    fun isOwnBeacon(id: Int): Boolean = id in ownIds

    @Synchronized
    fun queue(
        envelope: ByteArray,
        hint: ByteArray,
        ttlMs: Long = DEFAULT_TTL_MS,
        hops: Int = DEFAULT_HOPS,
        itemId: ByteArray? = null,
        doneCommit: ByteArray = ByteArray(0),
        kind: Int = 0,
        budget: Int = 0,
        fragIndex: Int = 0,
        fragCount: Int = 1,
    ): String {
        val id = ChatCodec.msgId(envelope)
        val key = id.hex()
        if (items.containsKey(key)) return key
        val t = now()
        items[key] = MailItem(
            id, hint.copyOf(4), envelope, t, t + ttlMs.coerceIn(MIN_TTL_MS, MAX_TTL_MS), hops.coerceIn(0, ChatCodec.MAX_HOPS),
            own = true, itemId = itemId?.copyOf(8) ?: id, doneCommit = doneCommit.copyOf(), kind = kind, budget = budget,
            fragIndex = fragIndex, fragCount = fragCount.coerceAtLeast(1),
        )
        seen[key] = t
        prune()
        bump()
        return key
    }

    /**
     * Takes items off the air (acknowledged / delivered / cancelled). Returns how many were held. No version bump:
     * a neighbour has nothing new to fetch when items go.
     */
    @Synchronized
    fun cancel(ids: List<String>): Int {
        var n = 0
        for (raw in ids) {
            val id = raw.lowercase()
            if (items.remove(id) != null) n++
            // A v3 message is cancelled by its item id: every piece goes.
            val pieces = items.values.filter { it.itemId.hex() == id }
            pieces.forEach { items.remove(it.msgId.hex()); n++ }
        }
        return n
    }

    @Synchronized
    fun index(): ByteArray {
        val t = now()
        return ChatCodec.index(
            newest().filter { it.expiresMs > t }.map {
                IndexEntry(
                    it.msgId, it.hint, it.envelope.size, it.hops, ((it.expiresMs - t) / 60_000).coerceIn(1, 65_535).toInt(),
                    it.itemId, it.kind, it.fragIndex, it.fragCount, if (it.active) 1 else 0, it.doneCommit,
                )
            },
            doneToSpread(t),
        )
    }

    /** Page [page] of the index (see [ChatCodec.indexPage]): this phone's own messages first, each group newest first. */
    @Synchronized
    fun indexPage(page: Int): Triple<ByteArray, Int, Int> {
        val t = now()
        val live = newest().filter { it.expiresMs > t }.sortedByDescending { it.own }
        return ChatCodec.indexPage(
            live.map {
                IndexEntry(
                    it.msgId, it.hint, it.envelope.size, it.hops, ((it.expiresMs - t) / 60_000).coerceIn(1, 65_535).toInt(),
                    it.itemId, it.kind, it.fragIndex, it.fragCount, if (it.active) 1 else 0, it.doneCommit,
                )
            },
            doneToSpread(t),
            page,
        )
    }

    @Synchronized
    fun item(msgId: ByteArray): ByteArray? = items[msgId.hex()]?.takeIf { it.expiresMs > now() }?.envelope

    /**
     * The first 4 bytes of the id of the item added last (null when nothing is live). In the beacon it lets a
     * neighbour that already holds that item skip the connection (spec §5.22): a group message re-served by
     * the phone it reached is otherwise fetched again by the phone that wrote it.
     */
    @Synchronized
    fun newestTag(): ByteArray? {
        val t = now()
        tick()
        return items.values.filter { it.active && it.expiresMs > t }.maxByOrNull { it.addedMs }?.msgId?.copyOf(4)
    }

    @Synchronized
    fun beaconHints(): List<ByteArray> {
        val out = ArrayList<ByteArray>()
        tick()
        for (item in newest().filter { it.active }) {
            if (out.none { it.contentEquals(item.hint) }) out.add(item.hint)
            if (out.size == ChatCodec.MAX_HINTS) break
        }
        return out
    }

    private fun newest() = items.values.sortedByDescending { it.addedMs }

    private fun bump() {
        indexVersion = (indexVersion + 1) and 0xFF
    }

    @Synchronized
    fun wantsSync(b: Beacon): Boolean = syncDecision(b) == null

    /** Null: connect and fetch. Otherwise why not, for the log ("no hint" is the common, silent case). */
    @Synchronized
    fun syncDecision(b: Beacon): String? {
        if (isOwnBeacon(b.meshId)) return "own beacon"
        val courierBeacon = courierMode && (b.flags and ChatCodec.FLAG_COURIER) != 0
        if (!courierBeacon && b.hints.none { it.toList() in myHints }) return "no hint"
        val last = synced[b.meshId]
        if (last == b.indexVersion) return "already synced at v$last"
        // One addition since the last clean fetch, and the beacon names it as an item this phone already holds
        // (its own message re-served, or one fetched from another phone): nothing to connect for.
        if (last != null && ((last + 1) and 0xFF) == b.indexVersion && b.tags.any { holds(it) }) {
            synced[b.meshId] = b.indexVersion
            return "v$last->v${b.indexVersion} names an item held here"
        }
        val tried = attempts[b.meshId]
        val wait = retryMs(failures[b.meshId] ?: 0)
        return if (tried == null || now() - tried >= wait) null else "retry in ${wait - (now() - tried)} ms"
    }

    private fun holds(prefix: ByteArray): Boolean {
        if (prefix.size < 4) return false
        val p = prefix.copyOf(4).hex()
        return seen.keys.any { it.startsWith(p) }
    }

    /** A phone this one chats with: its beacon names one of my conversations, or this phone has fetched from it. */
    @Synchronized
    fun isPeer(b: Beacon): Boolean = !isOwnBeacon(b.meshId) && (b.hints.any { it.toList() in myHints } || synced.containsKey(b.meshId))

    @Synchronized
    fun attempted(beaconId: Int) {
        attempts[beaconId] = now()
        failures[beaconId] = (failures[beaconId] ?: 0) + 1
        if (attempts.size > 256) attempts.remove(attempts.keys.first())
        if (failures.size > 256) failures.remove(failures.keys.first())
    }

    @Synchronized
    fun synced(beaconId: Int, indexVersion: Int) {
        synced[beaconId] = indexVersion
        attempts.remove(beaconId)
        failures.remove(beaconId)
        if (synced.size > 256) synced.remove(synced.keys.first())
    }

    @Synchronized
    fun wanted(index: List<IndexEntry>): List<IndexEntry> = index.filter {
        !seen.containsKey(it.msgId.hex()) && it.size in 1..ChatCodec.MAX_ENVELOPE && it.remainingMin > 0 &&
            (it.hint.toList() in myHints || (courierMode && Courier.mayTake(it, courierStats, now())))
    }

    /** Developer switch: also carry sealed items for conversations this phone is not in. Off by default. */
    @Volatile
    var courierMode = false
    val courierStats = CourierStats()

    /**
     * Keeps a fetched envelope for Dart and, while its hop budget allows, serves it onward with the life it
     * had left (capped for relays). False when it does not match its id or was seen before.
     */
    @Synchronized
    fun accept(entry: IndexEntry, envelope: ByteArray): Boolean {
        if (!ChatCodec.msgId(envelope).contentEquals(entry.msgId)) return false
        val key = entry.msgId.hex()
        if (seen.containsKey(key) || done.containsKey(entry.itemId.hex())) return false
        val t = now()
        seen[key] = t
        val mine = entry.hint.toList() in myHints
        if (!mine) return carry(entry, envelope, t)
        inbox.add(InboxItem(envelope, entry.hint.copyOf(4), t, entry.itemId, entry.fragIndex, entry.fragCount, entry.doneCommit))
        val ttlLeft = (entry.remainingMin * 60_000L).coerceAtMost(RELAY_TTL_CAP_MS)
        if (entry.hops > 1 && ttlLeft > 0) {
            items[key] = MailItem(
                entry.msgId, entry.hint.copyOf(4), envelope, t, t + ttlLeft, entry.hops - 1,
                itemId = entry.itemId, doneCommit = entry.doneCommit, kind = entry.kind,
                fragIndex = entry.fragIndex, fragCount = entry.fragCount,
            )
            prune()
            bump()
        }
        return true
    }

    @Synchronized
    fun drain(): List<InboxItem> = inbox.toList().also { inbox.clear() }

    @Synchronized
    fun prune() {
        val t = now()
        // Removals give neighbours nothing to fetch: no version bump here.
        items.values.removeAll { it.expiresMs <= t }
        while (items.size > ChatCodec.MAX_ITEMS) items.remove(items.minByOrNull { it.value.addedMs }!!.key)
        // Remembered longer than any item can live, so an expired envelope is never accepted a second time.
        seen.values.removeAll { it < t - SEEN_TTL_MS }
        done.values.removeAll { it.spreadUntilMs < t - SEEN_TTL_MS }
    }

    @Synchronized
    fun snapshot() = ChatMailboxState(items.values.toList(), HashMap(seen), inbox.toList(), HashMap(synced), indexVersion, myHints, LinkedHashMap(done))

    companion object {
        const val MAX_TTL_MS = 24 * 3_600_000L
        const val DEFAULT_TTL_MS = MAX_TTL_MS
        const val MIN_TTL_MS = 60_000L
        const val SMALL_DUTY_MS = 10 * 60_000L
        const val RELAY_TTL_CAP_MS = 3 * 3_600_000L
        const val SEEN_TTL_MS = 48 * 3_600_000L
        const val DUTY_MAX_MS = 2 * 3_600_000L
        const val DUTY_IDLE_MS = 30 * 60_000L
        const val DONE_SPREAD_MS = 10 * 60_000L
        const val DEFAULT_HOPS = 4
        const val BEACON_ROTATE_MS = 30 * 60_000L
        const val RETRY_MS = 30_000L
        const val RETRY_FIRST_MS = 3_000L

        /** 3 s after one unfinished attempt, then 6, 12, 24 and at most [RETRY_MS]. */
        fun retryMs(failed: Int): Long = if (failed <= 0) 0L else minOf(RETRY_MS, RETRY_FIRST_MS shl (failed - 1).coerceAtMost(4))
    }
}

object ChatMailboxJson {
    private val b64 = Base64.getEncoder()
    private val unb64 = Base64.getDecoder()

    fun encode(s: ChatMailboxState): String = JSONObject()
        .put("v", s.indexVersion)
        .put("items", JSONArray(s.items.map {
            JSONObject().put("id", b64.encodeToString(it.msgId)).put("h", b64.encodeToString(it.hint))
                .put("e", b64.encodeToString(it.envelope)).put("t", it.addedMs).put("x", it.expiresMs).put("p", it.hops).put("o", it.own)
                .put("i", b64.encodeToString(it.itemId)).put("c", b64.encodeToString(it.doneCommit)).put("k", it.kind).put("b", it.budget)
                .put("fi", it.fragIndex).put("fc", it.fragCount).put("a", it.active).put("as", it.activeSinceMs).put("lp", it.lastProgressMs)
        }))
        .put("done", JSONObject(s.done.mapValues {
            JSONObject().put("s", b64.encodeToString(it.value.secret)).put("u", it.value.spreadUntilMs)
        } as Map<*, *>))
        .put("seen", JSONObject(s.seen as Map<*, *>))
        .put("inbox", JSONArray(s.inbox.map {
            JSONObject().put("h", b64.encodeToString(it.hint)).put("e", b64.encodeToString(it.envelope)).put("t", it.receivedMs)
                .put("i", b64.encodeToString(it.itemId)).put("fi", it.fragIndex).put("fc", it.fragCount).put("c", b64.encodeToString(it.doneCommit))
        }))
        .put("synced", JSONObject(s.synced.mapKeys { it.key.toString() } as Map<*, *>))
        .put("hints", JSONArray(s.myHints.map { b64.encodeToString(it.toByteArray()) }))
        .toString()

    fun decode(json: String): ChatMailboxState = try {
        val o = JSONObject(json)
        fun arr(name: String) = o.optJSONArray(name) ?: JSONArray()
        val items = arr("items").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }.map {
            val added = it.getLong("t")
            MailItem(
                unb64.decode(it.getString("id")), unb64.decode(it.getString("h")), unb64.decode(it.getString("e")),
                added, it.optLong("x", added + ChatMailbox.DEFAULT_TTL_MS), it.optInt("p", ChatMailbox.DEFAULT_HOPS),
                it.optBoolean("o", false),
                itemId = it.optString("i").takeIf { s -> s.isNotEmpty() }?.let(unb64::decode) ?: unb64.decode(it.getString("id")),
                doneCommit = it.optString("c").takeIf { s -> s.isNotEmpty() }?.let(unb64::decode) ?: ByteArray(0),
                kind = it.optInt("k"), budget = it.optInt("b"), fragIndex = it.optInt("fi"), fragCount = it.optInt("fc", 1),
                active = it.optBoolean("a", true), activeSinceMs = it.optLong("as", added), lastProgressMs = it.optLong("lp", added),
            )
        }
        val inbox = arr("inbox").let { a -> (0 until a.length()).map { a.getJSONObject(it) } }.map {
            InboxItem(
                unb64.decode(it.getString("e")), unb64.decode(it.getString("h")), it.getLong("t"),
                unb64.decode(it.optString("i")), it.optInt("fi"), it.optInt("fc", 1), unb64.decode(it.optString("c")),
            )
        }
        val seen = o.optJSONObject("seen")?.let { s -> s.keys().asSequence().associateWith { s.getLong(it) } } ?: emptyMap()
        val synced = o.optJSONObject("synced")?.let { s -> s.keys().asSequence().associate { it.toInt() to s.getInt(it) } } ?: emptyMap()
        val hints = arr("hints").let { a -> (0 until a.length()).map { unb64.decode(a.getString(it)).toList() }.toSet() }
        val done = o.optJSONObject("done")?.let { d ->
            d.keys().asSequence().associateWith { k ->
                val e = d.getJSONObject(k)
                DoneEntry(k.chunked(2).map { h -> h.toInt(16).toByte() }.toByteArray(), unb64.decode(e.getString("s")), e.getLong("u"))
            }
        } ?: emptyMap()
        ChatMailboxState(items, seen, inbox, synced, o.optInt("v"), hints, done)
    } catch (e: Exception) {
        ChatMailboxState()
    }
}
