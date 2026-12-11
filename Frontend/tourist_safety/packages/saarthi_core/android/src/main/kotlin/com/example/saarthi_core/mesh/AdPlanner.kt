package com.example.saarthi_core.mesh

enum class AdPhy { LEGACY, EXTENDED_1M, CODED }

/** What this phone's Bluetooth controller can do. */
class AdCaps(val extended: Boolean, val coded: Boolean, val maxSets: Int)

/** One advertising set's content; the chat beacon is the only connectable one. */
class AdSlot(val payload: ByteArray, val phy: AdPhy, val mode: RadioMode, val connectable: Boolean = false)

/**
 * Spreads [AdRecord]s over the advertising sets (design D3): a legacy set that every phone can
 * hear (one record, rotating through all of them), a Coded-PHY set for range carrying the most
 * important bundle, and extended 1M sets carrying bundles of up to 9 SOS records, rotating every
 * few seconds when more bundles exist than sets.
 */
object AdPlanner {
    fun plan(records: List<AdRecord>, caps: AdCaps, rotation: Int): List<AdSlot> {
        if (records.isEmpty() || caps.maxSets < 1) return emptyList()
        val legacy = records[Math.floorMod(rotation, records.size)]
        val out = mutableListOf(AdSlot(legacy.frame, AdPhy.LEGACY, legacy.mode))
        if (!caps.extended || caps.maxSets < 2) return out
        val bundles = bundles(records)
        var free = caps.maxSets - 1
        if (caps.coded) {
            out += AdSlot(bundles[0].first, AdPhy.CODED, bundles[0].second)
            free--
        }
        if (records.size == 1 || free <= 0) return out
        val start = if (bundles.size <= free) 0 else Math.floorMod(rotation * free, bundles.size)
        repeat(minOf(free, bundles.size)) { i ->
            val (payload, mode) = bundles[(start + i) % bundles.size]
            out += AdSlot(payload, AdPhy.EXTENDED_1M, mode)
        }
        return out
    }

    /**
     * [plan] plus the chat mailbox beacon, which only ever takes a set no SOS needs: with one set
     * and something to relay, the SOS keeps it and chat waits.
     */
    fun planWithBeacon(records: List<AdRecord>, caps: AdCaps, rotation: Int, beacon: AdSlot?, beaconTurn: Boolean = false): List<AdSlot> {
        if (beacon == null) return plan(records, caps, rotation)
        if (records.isEmpty()) return if (caps.maxSets >= 1) listOf(beacon) else emptyList()
        // One set only: SOS and chat take turns ([beaconTurn], decided by the AirtimeScheduler), not SOS always.
        if (caps.maxSets < 2) return if (beaconTurn) listOf(beacon) else plan(records, caps, rotation)
        return plan(records, AdCaps(caps.extended, caps.coded, caps.maxSets - 1), rotation) + beacon
    }

    private fun bundles(records: List<AdRecord>): List<Pair<ByteArray, RadioMode>> {
        val out = ArrayList<Pair<ByteArray, RadioMode>>()
        var chunk = ArrayList<AdRecord>()
        var size = 2
        fun flush() {
            if (chunk.isEmpty()) return
            out += MeshCodec.encodeBundle(chunk.map { it.frame }) to chunk.maxOf { it.mode }
            chunk = ArrayList()
            size = 2
        }
        for (r in records) {
            if (size + r.frame.size > MeshCodec.EXTENDED_MAX_PAYLOAD) flush()
            chunk += r
            size += r.frame.size
        }
        flush()
        return out
    }
}

/** Android allows 5 scan starts per 30 s per app; stay at 4 so a burst never gets the scanner blocked. */
class ScanThrottle(private val max: Int = 4, private val windowMs: Long = 30_000) {
    private val starts = ArrayDeque<Long>()

    @Synchronized
    fun tryRestart(nowMs: Long): Boolean {
        while (starts.isNotEmpty() && nowMs - starts.first() >= windowMs) starts.removeFirst()
        if (starts.size >= max) return false
        starts.addLast(nowMs)
        return true
    }
}
