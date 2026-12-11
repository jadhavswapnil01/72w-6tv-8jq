package com.example.saarthi_core.mesh

/** Something that wants air time: [base] is its importance (an SOS 4, chat 2); [createdMs] makes it fresh for a while. */
data class AirItem(val id: String, val base: Int, val createdMs: Long)

/**
 * Shares one advertising set between items that all want it. Weighted round-robin in proportion to weight
 * (base, times 4 for the first two minutes of an item's life, so a message just written is heard quickly), with a
 * guard: no item waits more than [GUARD] slots, so an SOS storm cannot starve chat and chat cannot starve an SOS.
 */
class AirtimeScheduler(private val now: () -> Long) {
    private var items = emptyList<AirItem>()
    private val credit = HashMap<String, Int>()
    private val waited = HashMap<String, Int>()

    @Synchronized
    fun set(next: List<AirItem>) {
        items = next
        credit.keys.retainAll(next.map { it.id }.toSet())
        waited.keys.retainAll(next.map { it.id }.toSet())
    }

    private fun weight(i: AirItem) = i.base * (if (now() - i.createdMs < FRESH_MS) 4 else 1)

    /** The id that owns the next slot; null when nothing wants one. */
    @Synchronized
    fun next(): String? {
        if (items.isEmpty()) return null
        if (items.size == 1) return items[0].id
        val total = items.sumOf { weight(it) }
        items.forEach { credit[it.id] = (credit[it.id] ?: 0) + weight(it) }
        // Earliest-deadline check: the item that has waited most must go now if, counting those queued behind it
        // with deadlines too, there is no slack left to keep every wait within GUARD.
        val byWait = items.sortedByDescending { waited[it.id] ?: 0 }
        val due = byWait.withIndex().any { (rank, it) -> GUARD - 1 - (waited[it.id] ?: 0) <= rank }
        val starved = if (due) byWait.first() else null
        val pick = starved ?: items.maxBy { credit[it.id] ?: 0 }
        credit[pick.id] = (credit[pick.id] ?: 0) - total
        items.forEach { waited[it.id] = if (it.id == pick.id) 0 else (waited[it.id] ?: 0) + 1 }
        return pick.id
    }

    companion object {
        const val FRESH_MS = 120_000L
        const val GUARD = 4
    }
}
