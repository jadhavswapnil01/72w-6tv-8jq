package com.example.saarthi_core.guardian

import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class BestFixTest {
    private val now = 1_800_000_000_000L
    private val minute = 60_000L

    /** [northM] metres north of the starting point. */
    private fun fix(accuracyM: Double, minutesAgo: Int = 0, northM: Double = 0.0, source: EstimateSource = EstimateSource.CELL) =
        LocationEstimate(11.41 + northM / 111_195.0, 76.7, accuracyM, source, now - minutesAgo * minute)

    private fun exact(minutesAgo: Int, accuracyM: Double = 12.0) = fix(accuracyM, minutesAgo, source = EstimateSource.GPS)

    @Test
    fun cellChangeDoesNotReplaceAnExactFixWhileStill() {
        assertFalse(BestFix.replaces(fix(800.0, northM = 500.0), exact(20), now, Motion.STILL))
    }

    @Test
    fun inAVehicleTheCellEstimateWinsAfterAWhile() {
        assertTrue(BestFix.replaces(fix(800.0, northM = 500.0), exact(10), now, Motion.IN_VEHICLE)) // 12 + 9000 m by now
        assertFalse(BestFix.replaces(fix(800.0, northM = 500.0), exact(0), now, Motion.IN_VEHICLE))
    }

    @Test
    fun aBetterFixAlwaysWinsAndTheFirstIsAlwaysTaken() {
        assertTrue(BestFix.replaces(exact(0, 8.0), exact(0, 12.0), now, Motion.STILL))
        assertTrue(BestFix.replaces(fix(2000.0), null, now, Motion.UNKNOWN))
    }

    @Test
    fun aPlaceTooFarAwayMeansThePersonMoved() {
        // Nobody noticed the ride (no activity permission): the tower 5 km on says it.
        assertTrue(BestFix.replaces(fix(800.0, northM = 5000.0), exact(3), now, Motion.UNKNOWN))
        // A tower 80 km away a moment after an exact fix is wrong; ten minutes later it may be right.
        val far = fix(800.0, northM = 80_000.0)
        assertEquals(exact(0), BestFix.best(far, exact(0), now, Motion.UNKNOWN))
        assertEquals(exact(1), BestFix.best(far, exact(1), now, Motion.IN_VEHICLE), "and does not make the old fix fresher")
        assertTrue(BestFix.replaces(far, exact(10), now, Motion.UNKNOWN))
        // Lying still, one far tower alone does not move the person.
        assertFalse(BestFix.replaces(fix(800.0, northM = 2000.0), exact(3), now, Motion.STILL))
        // An older report never proves a move.
        assertFalse(BestFix.replaces(fix(800.0, minutesAgo = 5, northM = 5000.0), exact(3), now, Motion.UNKNOWN))
    }

    @Test
    fun aKeptFixIsConfirmedWithTheDoubtItGathered() {
        val kept = BestFix.best(fix(800.0, northM = 300.0), exact(10), now, Motion.STILL)
        assertEquals(exact(10).lat, kept.lat)
        assertEquals(now, kept.atMs)
        assertEquals(30.0, kept.accuracyM, 0.01) // 12 m and 600 s at 0.03 m/s
        assertEquals(EstimateSource.GPS, kept.source)

        val worn = BestFix.best(fix(800.0, northM = 300.0), exact(60), now, Motion.STILL)
        assertEquals(120.0, worn.accuracyM, 0.01)
        assertEquals(EstimateSource.CELL, worn.source, "no longer exact: what is known now comes from the towers")
    }
}
