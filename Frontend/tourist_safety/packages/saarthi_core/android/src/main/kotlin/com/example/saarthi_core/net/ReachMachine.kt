package com.example.saarthi_core.net

/** Whether the phone can reach the Saarthi server (spec §5.1). Bluetooth carries items only when [OFFLINE]. */
enum class Reach { ONLINE, OFFLINE }

/**
 * The reach rules of spec §5.1, without Android.
 *
 * - Start: ONLINE on the first validated network; OFFLINE when none arrives within [START_GRACE_MS].
 *   Until then the state is unknown and reads as ONLINE, so no Bluetooth work starts on a guess.
 * - ONLINE → OFFLINE at once: validation lost, a captive portal, or 2 backend failures within [FAIL_WINDOW_MS].
 * - OFFLINE → ONLINE only after the network has been validated for [PROMOTE_MS] **and** the backend answered
 *   inside that window, so a flapping link never bounces the radios.
 * - Forced offline (the developer "Act offline" switch) overrides everything while it is on.
 */
class ReachMachine(private val now: () -> Long) {
    private enum class State { UNKNOWN, ONLINE, OFFLINE }

    private val startedMs = now()
    private var state = State.UNKNOWN
    private var validatedSinceMs: Long? = null
    private var lastBackendOkMs: Long? = null
    private val failures = ArrayDeque<Long>()
    private var forced = false

    val reach: Reach get() = if (forced || state == State.OFFLINE) Reach.OFFLINE else Reach.ONLINE

    /** A periodic [tick] can change the state only during the start grace or a pending promotion. */
    val needsTick: Boolean get() = state == State.UNKNOWN || (state == State.OFFLINE && validatedSinceMs != null)

    /**
     * Offline on a validated network: a backend probe could supply the success that promotion needs
     * (everything else stops calling the server while offline).
     */
    val wantsProbe: Boolean get() = !forced && state == State.OFFLINE && validatedSinceMs != null

    fun onNetwork(validated: Boolean, captive: Boolean) {
        val usable = validated && !captive
        val t = now()
        if (usable) {
            if (state == State.UNKNOWN) {
                state = State.ONLINE
                validatedSinceMs = t
            } else if (validatedSinceMs == null) {
                validatedSinceMs = t
            }
            promoteIfDue(t)
            return
        }
        validatedSinceMs = null
        // Unknown with a not-yet-validated network waits for validation or the grace period.
        if (state == State.ONLINE || captive) state = State.OFFLINE
    }

    fun onBackendResult(ok: Boolean) {
        val t = now()
        if (ok) {
            lastBackendOkMs = t
            failures.clear()
            promoteIfDue(t)
            return
        }
        failures.addLast(t)
        while (failures.isNotEmpty() && t - failures.first() > FAIL_WINDOW_MS) failures.removeFirst()
        if (failures.size >= 2 && state != State.OFFLINE) {
            state = State.OFFLINE
            failures.clear()
            lastBackendOkMs = null
            // The link may still be validated: the 10 s window restarts now, so coming back needs a fresh success.
            if (validatedSinceMs != null) validatedSinceMs = t
        }
    }

    fun setForcedOffline(on: Boolean) {
        forced = on
    }

    fun tick() {
        val t = now()
        if (state == State.UNKNOWN && t - startedMs >= START_GRACE_MS) {
            state = State.OFFLINE
            return
        }
        promoteIfDue(t)
    }

    private fun promoteIfDue(t: Long) {
        if (state != State.OFFLINE) return
        val since = validatedSinceMs ?: return
        val ok = lastBackendOkMs ?: return
        if (t - since >= PROMOTE_MS && ok >= since) {
            state = State.ONLINE
            failures.clear()
        }
    }

    companion object {
        const val PROMOTE_MS = 10_000L
        const val FAIL_WINDOW_MS = 30_000L
        const val START_GRACE_MS = 3_000L
    }
}
