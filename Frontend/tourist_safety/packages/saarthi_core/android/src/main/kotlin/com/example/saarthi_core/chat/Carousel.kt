package com.example.saarthi_core.chat

/**
 * The connectionless path (spec §5.22 "Next"): small items go out as extended advertisements, one at a time in
 * turn, so a phone that cannot or will not connect still gets them. Frame, at most 245 bytes:
 *
 *   `[0xD4][itemId 8][msgId 8][hint 4][hops][remainingMin u16][kind][fragIndex][fragCount][doneCommit 16][envelope]`
 *
 * and a DONE frame `[0xD5][n][itemId 8 + secret 16] x n` so a finished item leaves the air at phones that never connect.
 */
class Carousel(private val now: () -> Long) {
    private class Entry(val item: MailItem, val untilMs: Long)

    private val entries = ArrayList<Entry>()
    private var turn = 0
    private var turnSinceMs = now()

    /** Takes a small item for [STAY_MS]; false for one over [MAX_ENVELOPE] bytes (those go by connection only). */
    @Synchronized
    fun offer(item: MailItem): Boolean {
        if (item.envelope.size > MAX_ENVELOPE) return false
        entries.removeAll { it.item.msgId.contentEquals(item.msgId) }
        entries += Entry(item, now() + STAY_MS)
        return true
    }

    @Synchronized
    fun drop(itemId: ByteArray) {
        entries.removeAll { it.item.itemId.contentEquals(itemId) }
    }

    @Synchronized
    fun tick() {
        val t = now()
        entries.removeAll { it.untilMs <= t }
        if (entries.isEmpty()) return
        val steps = ((t - turnSinceMs) / ROTATE_MS).toInt()
        if (steps > 0) {
            turn = Math.floorMod(turn + steps, entries.size)
            turnSinceMs += steps * ROTATE_MS
        }
    }

    /** The frame to advertise right now; null when nothing is in the carousel. */
    @Synchronized
    fun current(): ByteArray? {
        tick()
        if (entries.isEmpty()) return null
        return frame(entries[Math.floorMod(turn, entries.size)].item, now())
    }

    @Synchronized
    fun size(): Int {
        tick()
        return entries.size
    }

    companion object {
        const val MAGIC_ITEM = 0xD4
        const val MAGIC_DONE = 0xD5
        const val MAX_ENVELOPE = 200
        const val STAY_MS = 10 * 60_000L
        const val ROTATE_MS = 3_000L

        fun frame(item: MailItem, nowMs: Long): ByteArray {
            val remaining = ((item.expiresMs - nowMs) / 60_000L).coerceIn(0L, 0xFFFFL).toInt()
            val out = ByteArray(43 + item.envelope.size)
            out[0] = MAGIC_ITEM.toByte()
            item.itemId.copyInto(out, 1, 0, 8)
            item.msgId.copyInto(out, 9, 0, 8)
            item.hint.copyInto(out, 17, 0, 4)
            out[21] = item.hops.toByte()
            out[22] = (remaining shr 8).toByte()
            out[23] = remaining.toByte()
            out[24] = item.kind.toByte()
            out[25] = item.fragIndex.toByte()
            out[26] = item.fragCount.toByte()
            if (item.doneCommit.size >= 16) item.doneCommit.copyInto(out, 27, 0, 16)
            item.envelope.copyInto(out, 43)
            return out
        }

        /** An item frame back into an index entry and its envelope; null when it is not one. */
        fun parse(frame: ByteArray): Pair<IndexEntry, ByteArray>? {
            if (frame.size < 44 || (frame[0].toInt() and 0xFF) != MAGIC_ITEM) return null
            val envelope = frame.copyOfRange(43, frame.size)
            val commit = frame.copyOfRange(27, 43)
            val entry = IndexEntry(
                msgId = frame.copyOfRange(9, 17),
                itemId = frame.copyOfRange(1, 9),
                hint = frame.copyOfRange(17, 21),
                size = envelope.size,
                hops = frame[21].toInt() and 0xFF,
                remainingMin = ((frame[22].toInt() and 0xFF) shl 8) or (frame[23].toInt() and 0xFF),
                kind = frame[24].toInt() and 0xFF,
                fragIndex = frame[25].toInt() and 0xFF,
                fragCount = frame[26].toInt() and 0xFF,
                doneCommit = if (commit.all { it == 0.toByte() }) ByteArray(0) else commit,
            )
            return entry to envelope
        }

        /** Up to 9 DONE records in one frame. */
        fun doneFrame(records: List<DoneRecord>): ByteArray? {
            val use = records.take(9)
            if (use.isEmpty()) return null
            val out = ByteArray(2 + use.size * 24)
            out[0] = MAGIC_DONE.toByte()
            out[1] = use.size.toByte()
            use.forEachIndexed { i, r ->
                r.itemId.copyInto(out, 2 + i * 24, 0, 8)
                r.secret.copyInto(out, 10 + i * 24, 0, 16)
            }
            return out
        }

        fun parseDone(frame: ByteArray): List<DoneRecord> {
            if (frame.size < 2 || (frame[0].toInt() and 0xFF) != MAGIC_DONE) return emptyList()
            val n = frame[1].toInt() and 0xFF
            if (frame.size < 2 + n * 24) return emptyList()
            return (0 until n).map { i ->
                DoneRecord(frame.copyOfRange(2 + i * 24, 10 + i * 24), frame.copyOfRange(10 + i * 24, 26 + i * 24))
            }
        }
    }
}
