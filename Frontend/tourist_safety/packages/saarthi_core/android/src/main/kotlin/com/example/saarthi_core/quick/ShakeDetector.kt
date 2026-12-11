package com.example.saarthi_core.quick

import kotlin.math.sqrt

/** Feeds on accelerometer samples (m/s², with gravity) and calls [onShake] after a deliberate hard shake. */
class ShakeDetector(private val cooldownMs: Long = 60_000L, private val onShake: () -> Unit) {
    private var gx = 0f
    private var gy = 0f
    private var gz = 0f
    private var primed = false
    private val peaks = ArrayDeque<Long>()
    private var lastPeakAt = Long.MIN_VALUE / 2
    private var firedAt = Long.MIN_VALUE / 2
    private var px = 0f
    private var py = 0f
    private var pz = 0f

    fun onSample(x: Float, y: Float, z: Float, tMs: Long) {
        if (!primed) {
            gx = x; gy = y; gz = z
            primed = true
            return
        }
        gx += GRAVITY_ALPHA * (x - gx)
        gy += GRAVITY_ALPHA * (y - gy)
        gz += GRAVITY_ALPHA * (z - gz)
        val lx = x - gx
        val ly = y - gy
        val lz = z - gz
        if (sqrt(lx * lx + ly * ly + lz * lz) < PEAK_MS2) return
        if (tMs - lastPeakAt < MIN_GAP_MS) return // one jolt is one peak
        val flips = peaks.isNotEmpty() && (lx * px + ly * py + lz * pz) < 0f
        if (!flips) peaks.clear() // not back and forth: steps, bumps, a dropped phone
        lastPeakAt = tMs
        px = lx; py = ly; pz = lz
        peaks.addLast(tMs)
        while (peaks.isNotEmpty() && tMs - peaks.first() > WINDOW_MS) peaks.removeFirst()
        if (peaks.size >= PEAKS && tMs - firedAt >= cooldownMs) {
            firedAt = tMs
            peaks.clear()
            onShake()
        }
    }

    companion object {
        const val PEAK_MS2 = 15f // about 1.5 g beyond gravity
        const val PEAKS = 6
        const val WINDOW_MS = 3_000L
        const val MIN_GAP_MS = 100L
        private const val GRAVITY_ALPHA = 0.05f
    }
}
