package com.example.saarthi_core.guardian

import com.example.saarthi_core.DangerZone
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.TrackingPrefs
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

// Pune, India (UTC+5:30). 06:30Z = 12:00 IST; sunset there on 3 Dec 2026 is ~17:59 IST (12:29Z).
private const val LAT = 18.5204
private const val LON = 73.8567
private const val MIN = 60_000L
private val NOON_IST = Instant.parse("2026-12-03T06:30:00Z").toEpochMilli()

/** A point [meters] north of Pune. */
private fun north(meters: Double) = LAT + meters / 111_195.0

private fun score(value: Long, atMs: Long) = SafetyScoreSnapshot(
    score = value, risk = ScorePolicy.riskFor(value.toInt()), updatedAtMs = atMs, source = ScoreSource.ONLINE,
    lat = LAT, lon = LON, accuracyM = 50.0, reasons = emptyList(), areaName = null,
)

private fun estimate(lat: Double = LAT, accuracy: Double = 100.0, atMs: Long) =
    LocationEstimate(lat = lat, lon = LON, accuracyM = accuracy, source = EstimateSource.NETWORK, atMs = atMs)

private val balanced = TrackingPrefs(TrackingMode.BALANCED, 1.0, 1.0)

private fun input(
    now: Long,
    score: SafetyScoreSnapshot?,
    estimate: LocationEstimate?,
    stillSinceMs: Long? = null,
    online: Boolean = true,
    userRefresh: Boolean = false,
    prefs: TrackingPrefs = balanced,
) = PolicyInput(now, score, estimate, stillSinceMs, online, userRefresh, prefs)

class ScorePolicyTest {
    @Test
    fun fetchWhenNoScore() {
        val d = ScorePolicy.decide(input(NOON_IST, score = null, estimate = estimate(atMs = NOON_IST)))
        assertEquals(Action.FETCH, d.action)
    }

    @Test
    fun noScoreAndNoPositionAsksForAnEstimate() {
        assertEquals(Action.ESTIMATE, ScorePolicy.decide(input(NOON_IST, score = null, estimate = null)).action)
    }

    @Test
    fun skipWhenMovedLessThanThreshold() {
        val now = NOON_IST + 10 * MIN
        val d = ScorePolicy.decide(input(now, score(80, NOON_IST), estimate(north(600.0), atMs = now)))
        assertEquals(Action.NONE, d.action, d.reason)
    }

    @Test
    fun fetchWhenMovedBeyondRiskThreshold() {
        val now = NOON_IST + 5 * MIN
        val d = ScorePolicy.decide(input(now, score(45, NOON_IST), estimate(north(300.0), atMs = now)))
        assertEquals(Action.FETCH, d.action)
        assertTrue(d.reason.startsWith("moved"), d.reason)
    }

    @Test
    fun estimateFirstWhenAccuracyPoor() {
        // Score 80 -> D = 1000 m. A 3 km-accurate cell fix 1.5 km away cannot be trusted (> 2·D).
        val now = NOON_IST + 10 * MIN
        val d = ScorePolicy.decide(input(now, score(80, NOON_IST), estimate(north(1500.0), accuracy = 3000.0, atMs = now)))
        assertEquals(Action.ESTIMATE, d.action)
        val good = ScorePolicy.decide(input(now, score(80, NOON_IST), estimate(north(1500.0), accuracy = 1500.0, atMs = now)))
        assertEquals(Action.FETCH, good.action)
    }

    @Test
    fun stillDoublesStaleness() {
        // Score 80 -> T = 60 min; still for 10+ min doubles it to 120 min. 12:00 -> 14:01 IST, all daylight.
        val now = NOON_IST + 120 * MIN
        val still = now - 30 * MIN
        val at90 = ScorePolicy.decide(input(now, score(80, now - 90 * MIN), estimate(atMs = now), stillSinceMs = still))
        assertEquals(Action.NONE, at90.action, at90.reason)
        val at121 = ScorePolicy.decide(input(now, score(80, now - 121 * MIN), estimate(atMs = now), stillSinceMs = still))
        assertEquals(Action.FETCH, at121.action)
        val moving = ScorePolicy.decide(input(now, score(80, now - 90 * MIN), estimate(atMs = now)))
        assertEquals(Action.FETCH, moving.action)
    }

    @Test
    fun stillForUnderTenMinutesDoesNotCount() {
        val now = NOON_IST + 120 * MIN
        val d = ScorePolicy.decide(input(now, score(80, now - 90 * MIN), estimate(atMs = now), stillSinceMs = now - 5 * MIN))
        assertEquals(Action.FETCH, d.action)
    }

    @Test
    fun sunsetCrossingTriggersFetch() {
        val before = Instant.parse("2026-12-03T12:00:00Z").toEpochMilli() // 17:30 IST
        val after = Instant.parse("2026-12-03T12:50:00Z").toEpochMilli() // 18:20 IST, 50 min < T
        val d = ScorePolicy.decide(input(after, score(80, before), estimate(atMs = after)))
        assertEquals(Action.FETCH, d.action)
        assertEquals("sunset", d.reason)
    }

    @Test
    fun offlineGivesEstimate() {
        val d = ScorePolicy.decide(input(NOON_IST, score = null, estimate = estimate(atMs = NOON_IST), online = false))
        assertEquals(Action.OFFLINE_ESTIMATE, d.action)
        val fresh = ScorePolicy.decide(input(NOON_IST + MIN, score(80, NOON_IST), estimate(atMs = NOON_IST), online = false))
        assertEquals(Action.NONE, fresh.action)
    }

    @Test
    fun offlineScoreIsReplacedWhenBackOnline() {
        val offline = score(70, NOON_IST).copy(source = ScoreSource.OFFLINE)
        val d = ScorePolicy.decide(input(NOON_IST + MIN, offline, estimate(atMs = NOON_IST)))
        assertEquals(Action.FETCH, d.action)
        assertEquals("back online", d.reason)
        val stillOffline = ScorePolicy.decide(input(NOON_IST + MIN, offline, estimate(atMs = NOON_IST), online = false))
        assertEquals(Action.NONE, stillOffline.action)
    }

    @Test
    fun userRefreshAlwaysFetches() {
        val d = ScorePolicy.decide(input(NOON_IST + MIN, score(80, NOON_IST), estimate(atMs = NOON_IST), userRefresh = true))
        assertEquals(Action.FETCH, d.action)
        assertEquals("user", d.reason)
    }

    @Test
    fun trackingModeScalesTheThresholds() {
        val saver = TrackingPrefs(TrackingMode.BATTERY_SAVER, 2.0, 2.0)
        val precise = TrackingPrefs(TrackingMode.PRECISE, 0.5, 0.5)
        assertEquals(2000.0, ScorePolicy.distanceThresholdM(80, saver))
        assertEquals(125.0, ScorePolicy.distanceThresholdM(45, precise))
        assertEquals(30 * MIN, ScorePolicy.stalenessMs(60, still = false, prefs = balanced))
        assertEquals(15 * MIN * 2 * 2, ScorePolicy.stalenessMs(30, still = true, prefs = saver))
    }

    @Test
    fun offlineEstimateSubtractsZonePenalties() {
        val zones = listOf(
            DangerZone("inside", LAT, LON, 300.0, 0.5), // inside: 0.5 * 40 = 20
            DangerZone("near", north(600.0), LON, 200.0, 0.4), // 400 m beyond its edge: 0.4 * 15 = 6
            DangerZone("far", north(5000.0), LON, 200.0, 1.0), // too far: 0
        )
        val day = ScorePolicy.offlineEstimate(LAT, LON, zones, NOON_IST, batteryPercent = 60)
        assertEquals(54, day.score)
        assertEquals("High risk", day.risk)
        assertTrue(day.reasons.size <= 5)

        val night = Instant.parse("2026-12-03T17:00:00Z").toEpochMilli() // 22:30 IST
        assertEquals(80 - 10 - 5, ScorePolicy.offlineEstimate(LAT, LON, emptyList(), night, batteryPercent = 10).score)
    }

    @Test
    fun losingTheSignalMakesNoPlaceMoreDangerous() {
        val night = Instant.parse("2026-12-03T17:00:00Z").toEpochMilli()
        val said = SafetyScoreSnapshot(96, "Low risk", night - 20 * MIN, ScoreSource.ONLINE, LAT, LON, 20.0, listOf("Good air"), null)
        assertEquals(96, ScorePolicy.offlineEstimate(LAT, LON, emptyList(), night, batteryPercent = 60, last = said).score)
        // Into a zone from there: that counts. Too long ago or too far away: what the server said is no help.
        val zone = listOf(DangerZone("ahead", north(3000.0), LON, 300.0, 0.5))
        assertEquals(76, ScorePolicy.offlineEstimate(north(3000.0), LON, zone, night, batteryPercent = 60, last = said).score)
        assertEquals(70, ScorePolicy.offlineEstimate(LAT, LON, emptyList(), night + 4 * 60 * MIN, batteryPercent = 60, last = said).score)
        assertEquals(70, ScorePolicy.offlineEstimate(north(30_000.0), LON, emptyList(), night, batteryPercent = 60, last = said).score)
    }

    @Test
    fun offlineEstimateIsClampedToZero() {
        val zones = List(4) { DangerZone("z$it", LAT, LON, 500.0, 1.0) }
        assertEquals(0, ScorePolicy.offlineEstimate(LAT, LON, zones, NOON_IST, batteryPercent = 50).score)
    }

    @Test
    fun riskBandsMatchTheDistanceBands() {
        assertEquals("Moderate risk", ScorePolicy.riskFor(75))
        assertEquals("High risk", ScorePolicy.riskFor(50))
        assertEquals("Very high risk", ScorePolicy.riskFor(49))
    }
}

class SunTest {
    @Test
    fun noonIsDayAndLateEveningIsNight() {
        assertTrue(Sun.isDaylight(LAT, LON, NOON_IST))
        assertFalse(Sun.isDaylight(LAT, LON, Instant.parse("2026-12-03T17:00:00Z").toEpochMilli()))
    }

    @Test
    fun puneSunsetFallsBetween1750And1810Ist() {
        assertTrue(Sun.isDaylight(LAT, LON, Instant.parse("2026-12-03T12:20:00Z").toEpochMilli())) // 17:50 IST
        assertFalse(Sun.isDaylight(LAT, LON, Instant.parse("2026-12-03T12:40:00Z").toEpochMilli())) // 18:10 IST
    }

    @Test
    fun londonMidsummerSunriseIsBefore0500Utc() {
        val london = 51.5074 to -0.1278
        assertFalse(Sun.isDaylight(london.first, london.second, Instant.parse("2026-06-21T03:30:00Z").toEpochMilli()))
        assertTrue(Sun.isDaylight(london.first, london.second, Instant.parse("2026-06-21T04:00:00Z").toEpochMilli()))
    }
}

class GeoTest {
    @Test
    fun oneDegreeOfLatitudeIsAbout111Km() {
        assertEquals(111_195.0, Geo.distanceM(0.0, 0.0, 1.0, 0.0), 50.0)
        assertEquals(0.0, Geo.distanceM(LAT, LON, LAT, LON), 1e-6)
    }
}

class RescoreTriggersTest {
    private val now = NOON_IST + 10 * MIN
    private fun base(estimate: LocationEstimate? = estimate(atMs = now)) = input(now, score(80, NOON_IST), estimate).copy(lastScoredAccuracyM = 100.0)

    @Test
    fun movedBeyondFiveHundredMetresOrBothRadiiReScores() {
        assertEquals(Action.FETCH, ScorePolicy.decide(base(estimate(north(600.0), 100.0, now))).action)
        assertEquals(Action.NONE, ScorePolicy.decide(base(estimate(north(600.0), 400.0, now)).copy(lastScoredAccuracyM = 400.0)).action)
    }

    @Test
    fun placeChangeReScores() =
        assertEquals("place changed", ScorePolicy.decide(base().copy(placeKey = "loc:A", lastPlaceKey = "loc:B")).reason)

    @Test
    fun zoneTouchChangeReScores() =
        assertEquals("zone touch changed", ScorePolicy.decide(base().copy(zoneTouching = setOf("z1"))).reason)

    @Test
    fun timeBandChangeReScores() = assertEquals(Action.FETCH, ScorePolicy.decide(base().copy(timeBand = 2, lastTimeBand = 0)).action)

    @Test
    fun thirtyMinutesMovingOrTwoHoursStillReScores() {
        val moving = input(NOON_IST + 31 * MIN, score(80, NOON_IST), estimate(atMs = NOON_IST))
        assertEquals(Action.FETCH, ScorePolicy.decide(moving).action)
        val stillSince = NOON_IST - 30 * MIN
        assertEquals(Action.NONE, ScorePolicy.decide(input(NOON_IST + 100 * MIN, score(80, NOON_IST), estimate(atMs = NOON_IST), stillSinceMs = stillSince)).action)
        assertEquals(Action.FETCH, ScorePolicy.decide(input(NOON_IST + 125 * MIN, score(80, NOON_IST), estimate(atMs = NOON_IST), stillSinceMs = stillSince)).action)
    }
}
