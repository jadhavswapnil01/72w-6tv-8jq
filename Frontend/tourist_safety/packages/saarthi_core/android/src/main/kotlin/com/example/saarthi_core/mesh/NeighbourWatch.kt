package com.example.saarthi_core.mesh

/**
 * What the beacons around say about how busy the air is, so the radio can rest when nobody is near and work
 * harder for a few seconds when someone new appears. Pure: the caller feeds [heard] with each chat beacon's id.
 */
class NeighbourWatch(private val now: () -> Long) {
    private val started = now()
    private var lastHeardMs = started
    private val lastSeen = LinkedHashMap<Int, Long>()
    private var burstUntil = 0L

    @Synchronized
    fun heard(beaconId: Int) {
        val t = now()
        lastHeardMs = t
        val known = lastSeen[beaconId]
        // A beacon id rotates every 30 min, so one not heard for a while is a phone arriving as far as we can tell.
        if (known == null || t - known > REAPPEAR_MS) burstUntil = t + BURST_MS
        lastSeen.remove(beaconId)
        lastSeen[beaconId] = t
        while (lastSeen.size > 256) lastSeen.remove(lastSeen.keys.first())
    }

    /** Nothing heard for 10 minutes: scan gently. */
    @get:Synchronized
    val idle: Boolean get() = now() - lastHeardMs >= IDLE_MS

    /** Until when to work harder (a new phone showed up); 0 when no burst has happened. */
    @Synchronized
    fun burstUntilMs(): Long = burstUntil

    /** At least 20 different ids in the last minute: a crowd, where connecting to everyone is pointless. */
    @get:Synchronized
    val crowd: Boolean get() = lastSeen.values.count { now() - it <= CROWD_WINDOW_MS } >= CROWD_IDS

    companion object {
        const val IDLE_MS = 10 * 60_000L
        const val BURST_MS = 30_000L
        const val REAPPEAR_MS = 5 * 60_000L
        const val CROWD_WINDOW_MS = 60_000L
        const val CROWD_IDS = 20
    }
}
