package com.example.saarthi_core.guardian.cells

import com.example.saarthi_core.guardian.Geo
import kotlin.math.max
import kotlin.math.pow

/**
 * A phone that is sitting still should not appear to wander as cells come and go: while still, the position
 * is held and only the radius shrinks (x0.9 a minute, never below 300 m). Moving, or an estimate that cannot
 * be the same place, replaces it.
 */
class EstimateSmoother {
    private var held: CellEstimator.Estimate? = null
    private var heldAtMs = 0L

    fun update(e: CellEstimator.Estimate, moving: Boolean, nowMs: Long): CellEstimator.Estimate {
        val prev = held
        val out = if (prev == null || moving || differentPlace(prev, e)) {
            e
        } else {
            val minutes = ((nowMs - heldAtMs) / 60_000.0).coerceAtLeast(0.0)
            prev.copy(accuracyM = max(CellEstimator.MIN_RADIUS_M, prev.accuracyM * 0.9.pow(minutes)), cellsUsed = e.cellsUsed)
        }
        held = out
        heldAtMs = nowMs
        return out
    }

    fun reset() {
        held = null
    }

    private fun differentPlace(a: CellEstimator.Estimate, b: CellEstimator.Estimate) =
        Geo.distanceM(a.lat, a.lon, b.lat, b.lon) > a.accuracyM + b.accuracyM
}
