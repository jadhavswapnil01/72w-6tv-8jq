package com.example.saarthi_core.mesh

import android.content.Context
import android.os.SystemClock
import kotlin.math.abs

/**
 * Server-corrected time for the mesh. [learn] is given the server's clock (an HTTP Date header, 1 s
 * resolution); [now] is the phone's clock plus the learnt offset. The offset is anchored to the
 * monotonic clock, so a manual clock change or a reboot discards it instead of applying a stale one.
 */
class ClockSync(
    context: Context,
    private val wall: () -> Long = System::currentTimeMillis,
    private val elapsed: () -> Long = SystemClock::elapsedRealtime,
) {
    private val prefs = context.applicationContext.getSharedPreferences("saarthi_clock", Context.MODE_PRIVATE)
    private var offsetMs = prefs.getLong("offset", 0L)
    private var wallAt = prefs.getLong("wallAt", 0L)
    private var elapsedAt = prefs.getLong("elapsedAt", 0L)

    @Synchronized
    fun now(): Long {
        val w = wall()
        if (offsetMs != 0L && abs(w - (wallAt + (elapsed() - elapsedAt))) > CLOCK_CHANGED_MS) {
            offsetMs = 0L
            save(w)
        }
        return w + offsetMs
    }

    /** [serverMs]: epoch milliseconds from the server. Absurd values (over 30 days off) are ignored. */
    @Synchronized
    fun learn(serverMs: Long) {
        val w = wall()
        val diff = serverMs - w
        if (abs(diff) > MAX_OFFSET_MS) return
        offsetMs = if (abs(diff) < IGNORE_BELOW_MS) 0L else diff
        save(w)
    }

    private fun save(w: Long) {
        wallAt = w
        elapsedAt = elapsed()
        prefs.edit().putLong("offset", offsetMs).putLong("wallAt", wallAt).putLong("elapsedAt", elapsedAt).apply()
    }

    companion object {
        private const val MAX_OFFSET_MS = 30L * 24 * 3_600_000
        private const val IGNORE_BELOW_MS = 30_000L
        private const val CLOCK_CHANGED_MS = 60_000L
    }
}
