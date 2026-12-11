package com.example.saarthi_core.mesh

/**
 * Admission control for SOS frames from people this phone cannot verify (not in a shared group).
 * Anyone can broadcast a well-formed frame, so without limits random frames could fill the 64
 * relay slots, evict genuine SOS, drain the battery (relaying + uploads) and flood the user with
 * max-importance notifications.
 *
 * Pure and clock-injected so it is unit-tested. Call [admit] before storing a stranger SOS and
 * [shouldAlert] before raising a notification. Group members' SOS bypass the gate entirely.
 *
 * Suggested policy in MeshEngine:
 *  - reserve at least half of the 64 slots for group members; strangers share the rest ([maxHeld])
 *  - loud "Someone nearby needs help" only once the backend confirmed the SOS (ACK received) or the
 *    same sid was seen twice >= 30 s apart; first sighting = silent, low-importance entry
 */
class StrangerSosGate(
    private val maxHeld: Int = 16,
    private val newPerWindow: Int = 3,
    private val windowMs: Long = 60_000,
    private val alertCooldownMs: Long = 5 * 60_000,
) {
    enum class Verdict { ADMIT, DROP_FULL, DROP_RATE }

    private val arrivals = ArrayDeque<Long>()
    private var lastAlertMs: Long? = null

    @Synchronized
    fun admit(nowMs: Long, heldStrangers: Int): Verdict {
        while (arrivals.isNotEmpty() && nowMs - arrivals.first() >= windowMs) arrivals.removeFirst()
        if (heldStrangers >= maxHeld) return Verdict.DROP_FULL
        if (arrivals.size >= newPerWindow) return Verdict.DROP_RATE
        arrivals.addLast(nowMs)
        return Verdict.ADMIT
    }

    /** At most one loud alert per cooldown, however many strangers appear. */
    @Synchronized
    fun shouldAlert(nowMs: Long): Boolean {
        val last = lastAlertMs
        if (last != null && nowMs - last < alertCooldownMs) return false
        lastAlertMs = nowMs
        return true
    }
}
