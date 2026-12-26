package com.example.saarthi_core.guardian

import com.example.saarthi_core.LocationEstimate
import kotlin.math.max

/**
 * One rule for which position to keep: the one that says more *now*. A position is worth its accuracy plus how
 * far the person may have gone since, so a change of tower cannot throw away an exact fix, and an old fix cannot
 * stay for ever. Pure.
 */
object BestFix {
    /** Up to here a fix is worth calling exact. */
    private const val EXACT_M = 100.0

    /** Nobody is faster than an airliner. */
    private const val TOP_MPS = 250.0

    /** A tower in open country is heard this far away: up to here it may be right. */
    private const val TOWER_REACH_M = 20_000.0

    /** Metres a second a person may have covered unseen, by what the phone says they are doing. */
    private fun driftMps(motion: Motion): Double = when (motion) {
        Motion.STILL -> 0.03 // a phone on a table: still exact after 20 minutes, no longer after an hour
        Motion.WALKING, Motion.UNKNOWN -> 1.5
        Motion.RUNNING -> 3.0
        Motion.ON_BICYCLE -> 5.0
        Motion.IN_VEHICLE -> 15.0
    }

    /** Metres the person may be away from [fix] by [now]. */
    fun uncertainty(fix: LocationEstimate, now: Long, motion: Motion): Double =
        fix.accuracyM + driftMps(motion) * max(0L, now - fix.atMs) / 1000.0

    /** Whether [new] says more than [old]: it is sharper by now, or the person is plainly somewhere else. */
    fun replaces(new: LocationEstimate, old: LocationEstimate?, now: Long, motion: Motion): Boolean {
        if (old == null) return true
        val doubt = uncertainty(old, now, motion)
        if (outOfReach(new, old, doubt)) return false
        if (uncertainty(new, now, motion) <= doubt) return true
        if (new.atMs < old.atMs) return false
        // Towers are often off by more than they claim: a phone lying still needs a clearer sign that it moved.
        val slack = if (motion == Motion.STILL) 3.0 else 1.5
        return Geo.distanceM(new.lat, new.lon, old.lat, old.lon) > slack * new.accuracyM + doubt
    }

    /**
     * A tower 80 km away, seconds after an exact fix: the list of towers is wrong there, not the fix. Counted from the
     * exact fix, so a real flight, or a fix that was wrong itself, gives way after some minutes.
     */
    private fun outOfReach(new: LocationEstimate, old: LocationEstimate, doubt: Double): Boolean =
        old.accuracyM <= EXACT_M && new.accuracyM > EXACT_M &&
            Geo.distanceM(new.lat, new.lon, old.lat, old.lon) >
            max(TOWER_REACH_M, 3 * new.accuracyM) + doubt + TOP_MPS * max(0L, new.atMs - old.atMs) / 1000.0

    /**
     * What is known after [new] arrived. An [old] fix that stays is confirmed: it is as fresh as the news that did
     * not contradict it, with the doubt it has gathered since.
     */
    fun best(new: LocationEstimate, old: LocationEstimate?, now: Long, motion: Motion): LocationEstimate {
        if (old == null || replaces(new, old, now, motion)) return new
        if (outOfReach(new, old, uncertainty(old, now, motion))) return old // no news about it at all
        val at = max(old.atMs, new.atMs)
        val accuracy = uncertainty(old, at, motion)
        return old.copy(accuracyM = accuracy, source = if (accuracy <= EXACT_M) old.source else new.source, atMs = at)
    }
}
