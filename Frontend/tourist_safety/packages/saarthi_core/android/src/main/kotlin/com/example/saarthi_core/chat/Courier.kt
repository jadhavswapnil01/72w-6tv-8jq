package com.example.saarthi_core.chat

/** What this phone has taken on as a courier (developer switch, spec §5.22 "Courier mode"). */
class CourierStats {
    var storedBytes: Long = 0
    var storedItems: Int = 0
    var sessionTaken: Int = 0
    val hourTaken: ArrayDeque<Long> = ArrayDeque()
}

/**
 * Any Saarthi phone may carry sealed items for others, within hard limits (it cannot read them and the sender
 * decides how many copies may exist: the item's budget). Members-only stays the default: none of this runs unless the
 * switch is on.
 */
object Courier {
    const val MAX_ITEM_BYTES = 24 * 1024
    const val MAX_STORE_BYTES = 2L * 1024 * 1024
    const val MAX_ITEMS = 100
    const val MAX_PER_SESSION = 16
    const val MAX_PER_HOUR = 64
    private const val HOUR_MS = 3_600_000L

    /** Hands over ⌊b/2⌋ copies and keeps ⌈b/2⌉. */
    fun split(budget: Int): Pair<Int, Int> = (budget / 2) to (budget - budget / 2)

    /** A courier takes an item that is small enough, still has copies to spare, and within the session and hourly caps. */
    fun mayTake(item: IndexEntry, stats: CourierStats, nowMs: Long): Boolean {
        if (item.size !in 1..MAX_ITEM_BYTES || item.remainingMin <= 0) return false
        if (item.hops <= 1) return false // the last copy goes to the conversation's own members only
        if (stats.sessionTaken >= MAX_PER_SESSION) return false
        while (stats.hourTaken.isNotEmpty() && nowMs - stats.hourTaken.first() >= HOUR_MS) stats.hourTaken.removeFirst()
        return stats.hourTaken.size < MAX_PER_HOUR
    }

    /** A holder with [budget] copies gives one on to a courier only while it has more than one; a member always gets it. */
    fun mayHandTo(budget: Int, peerIsMember: Boolean): Boolean = budget > 1 || peerIsMember

    fun noteTaken(stats: CourierStats, nowMs: Long) {
        stats.sessionTaken++
        stats.hourTaken.addLast(nowMs)
    }

    /** Drops the oldest couriered items until [incomingBytes] more fits the store; returns the ones to drop. */
    fun evictFor(held: List<MailItem>, incomingBytes: Int): List<MailItem> {
        val byAge = held.sortedBy { it.addedMs }
        var bytes = held.sumOf { it.envelope.size.toLong() }
        var count = held.size
        val drop = ArrayList<MailItem>()
        for (item in byAge) {
            if (count < MAX_ITEMS && bytes + incomingBytes <= MAX_STORE_BYTES) break
            drop += item
            bytes -= item.envelope.size
            count--
        }
        return drop
    }
}
