package com.example.saarthi_core.guardian

import com.example.saarthi_core.DangerZone
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.TrackingPrefs
import kotlin.math.acos
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tan

enum class Action {
    /** Nothing to do: the score is fresh for where the user is. */
    NONE,

    /** Get a better position first (the current one is missing or too coarse to judge). */
    ESTIMATE,

    /** Ask the server for a new score at the current position. */
    FETCH,

    /** A new score is due but the server is unreachable: compute one on the device. */
    OFFLINE_ESTIMATE,

    /** The user refreshed with Location off and no fresh position: score the last known place again (Task 14). */
    FETCH_LAST_PLACE,
}

data class Decision(val action: Action, val reason: String)

data class PolicyInput(
    val nowMs: Long,
    val score: SafetyScoreSnapshot?,
    val estimate: LocationEstimate?,
    /** When the user became STILL (activity recognition); null while moving or unknown. */
    val stillSinceMs: Long?,
    val online: Boolean,
    val userRefresh: Boolean = false,
    val prefs: TrackingPrefs = TrackingPrefs(TrackingMode.BALANCED, 1.0, 1.0),
    /** Best accuracy this phone can reach (about 2000 m with approximate-only permission); 0 = unlimited. */
    val bestAccuracyM: Double = 0.0,
    /** Where the last score was taken: what a refresh falls back to when there is no position now. */
    val lastPlace: Pair<Double, Double>? = null,
    /** Accuracy radius of the position the last score was taken at. */
    val lastScoredAccuracyM: Double? = null,
    /** A name for where the phone is now and where the last score was taken (PlaceNamer keys); null = unknown. */
    val placeKey: String? = null,
    val lastPlaceKey: String? = null,
    /** Ids of the danger zones the position touches now and touched at the last score. */
    val zoneTouching: Set<String> = emptySet(),
    val lastZoneTouching: Set<String> = emptySet(),
    /** 0 = day, 1 = twilight, 2 = night (Sun.timeBand), now and at the last score. */
    val timeBand: Int = 0,
    val lastTimeBand: Int = 0,
)

data class OfflineScore(val score: Int, val risk: String, val reasons: List<String>)

/**
 * Decides when the safety score needs refreshing (spec D2, "movement-aware refresh").
 * Pure: no Android calls, so every rule is unit-tested on the JVM.
 */
object ScorePolicy {
    private const val MINUTE = 60_000L
    private val STILL_COUNTS_AFTER = 10 * MINUTE
    private const val BIG_MOVE_M = 500.0
    private const val MOVING_MAX_AGE = 30 * MINUTE
    private const val STILL_MAX_AGE = 120 * MINUTE

    /** Distance the user may move before the score is re-fetched: riskier places refresh sooner. */
    fun distanceThresholdM(score: Int, prefs: TrackingPrefs): Double {
        val base = when {
            score >= 75 -> 1000.0
            score >= 50 -> 500.0
            else -> 250.0
        }
        return base * prefs.distanceMultiplier
    }

    /** How old a score may get before it is re-fetched. */
    fun stalenessMs(score: Int, still: Boolean, prefs: TrackingPrefs): Long {
        val base = when {
            score >= 75 -> 60 * MINUTE
            score >= 50 -> 30 * MINUTE
            else -> 15 * MINUTE
        }
        val stillFactor = if (still) 2.0 else 1.0
        return (base * stillFactor * prefs.stalenessMultiplier).toLong()
    }

    fun riskFor(score: Int): String = NotificationModel.riskLabel(score)

    fun decide(input: PolicyInput): Decision {
        val wanted = wanted(input)
        return if ((wanted.action == Action.FETCH || wanted.action == Action.FETCH_LAST_PLACE) && !input.online) {
            Decision(Action.OFFLINE_ESTIMATE, wanted.reason)
        } else {
            wanted
        }
    }

    private fun wanted(input: PolicyInput): Decision {
        val score = input.score
        val estimate = input.estimate
        if (input.userRefresh) {
            return when {
                estimate != null -> Decision(Action.FETCH, "user")
                input.lastPlace != null -> Decision(Action.FETCH_LAST_PLACE, "refresh at last known place")
                else -> Decision(Action.ESTIMATE, "user, no position")
            }
        }
        if (score == null) return if (estimate == null) Decision(Action.ESTIMATE, "no position") else Decision(Action.FETCH, "no score")
        // A device-side estimate only stands in while the server is unreachable.
        if (score.source == ScoreSource.OFFLINE && input.online) return Decision(Action.FETCH, "back online")

        val value = score.score.toInt()
        val still = input.stillSinceMs != null && input.nowMs - input.stillSinceMs >= STILL_COUNTS_AFTER
        val age = input.nowMs - score.updatedAtMs

        // Order (Task 21): user refresh (above), zones, place, movement, time band, age.
        if (input.zoneTouching != input.lastZoneTouching) return Decision(Action.FETCH, "zone touch changed")
        if (input.placeKey != null && input.lastPlaceKey != null && input.placeKey != input.lastPlaceKey) {
            return Decision(Action.FETCH, "place changed")
        }
        if (estimate != null && input.lastScoredAccuracyM != null) {
            val moved = Geo.distanceM(score.lat, score.lon, estimate.lat, estimate.lon)
            val reach = max(BIG_MOVE_M, input.lastScoredAccuracyM + estimate.accuracyM)
            if (moved > reach) return Decision(Action.FETCH, "moved ${moved.roundToInt()} m beyond ${reach.roundToInt()} m")
        }
        if (input.timeBand != input.lastTimeBand) return Decision(Action.FETCH, "time band ${input.lastTimeBand} -> ${input.timeBand}")

        val dayThen = Sun.isDaylight(score.lat, score.lon, score.updatedAtMs)
        val dayNow = Sun.isDaylight(score.lat, score.lon, input.nowMs)
        if (dayThen != dayNow) return Decision(Action.FETCH, if (dayNow) "sunrise" else "sunset")

        val maxAge = minOf(stalenessMs(value, still, input.prefs), if (still) STILL_MAX_AGE else MOVING_MAX_AGE)
        if (age > maxAge) return Decision(Action.FETCH, "stale ${age / MINUTE} min > ${maxAge / MINUTE} min")

        if (estimate != null) {
            val threshold = max(distanceThresholdM(value, input.prefs), input.bestAccuracyM)
            val moved = Geo.distanceM(score.lat, score.lon, estimate.lat, estimate.lon)
            if (moved > threshold) {
                val what = "moved ${moved.roundToInt()} m > ${threshold.roundToInt()} m"
                return if (estimate.accuracyM <= 2 * threshold) {
                    Decision(Action.FETCH, what)
                } else {
                    Decision(Action.ESTIMATE, "$what, accuracy ${estimate.accuracyM.roundToInt()} m")
                }
            }
        }
        return Decision(Action.NONE, "fresh")
    }

    /** What the server said last still holds for so long and so near: losing the signal makes no place more dangerous. */
    private const val SERVER_HOLDS_MS = 3 * 60 * 60_000L
    private const val SERVER_HOLDS_M = 10_000.0

    /**
     * Score without the server: 80, minus each zone (inside: severity x 40; within 500 m of its
     * edge: severity x 15), minus 10 at night, minus 5 below 15 % battery; clamped to 0..100.
     * With a server score from near here and a short while ago ([last]) it starts from that one, and only the zones that are
     * different here count.
     */
    fun offlineEstimate(
        lat: Double,
        lon: Double,
        zones: List<DangerZone>,
        nowMs: Long,
        batteryPercent: Int,
        last: SafetyScoreSnapshot? = null,
    ): OfflineScore {
        val known = last?.takeIf {
            it.source != ScoreSource.OFFLINE && nowMs - it.updatedAtMs in 0..SERVER_HOLDS_MS &&
                Geo.distanceM(lat, lon, it.lat, it.lon) <= SERVER_HOLDS_M
        }
        if (known != null) {
            val here = penalties(lat, lon, zones)
            val score = (known.score + penalties(known.lat, known.lon, zones).first - here.first).roundToInt().coerceIn(0, 100)
            return OfflineScore(score, riskFor(score), here.second.ifEmpty { known.reasons }.distinct().take(5))
        }
        var score = 80.0
        val reasons = mutableListOf<String>()
        val (minus, why) = penalties(lat, lon, zones)
        score -= minus
        reasons += why
        if (!Sun.isDaylight(lat, lon, nowMs)) {
            score -= 10
            reasons += "Night time"
        }
        if (batteryPercent in 0 until 15) {
            score -= 5
            reasons += "Low battery"
        }
        val clamped = score.roundToInt().coerceIn(0, 100)
        return OfflineScore(clamped, riskFor(clamped), reasons.distinct().take(5))
    }

    /** What the zones of the offline map take off the score at a point, and why. */
    private fun penalties(lat: Double, lon: Double, zones: List<DangerZone>): Pair<Double, List<String>> {
        var minus = 0.0
        val reasons = mutableListOf<String>()
        for (zone in zones) {
            val edge = Geo.distanceM(lat, lon, zone.lat, zone.lon) - zone.radiusM
            when {
                edge <= 0 -> {
                    minus += zone.severity * 40
                    reasons += "Inside a reported danger zone"
                }
                edge <= 500 -> {
                    minus += zone.severity * 15
                    reasons += "Near a reported danger zone (${edge.roundToInt()} m)"
                }
            }
        }
        return minus to reasons
    }
}

/** Great-circle distance (haversine, mean Earth radius). */
object Geo {
    private const val EARTH_RADIUS_M = 6_371_008.8

    fun distanceM(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
        val dLat = Math.toRadians(lat2 - lat1)
        val dLon = Math.toRadians(lon2 - lon1)
        val a = sin(dLat / 2).let { it * it } +
            cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) * sin(dLon / 2).let { it * it }
        return 2 * EARTH_RADIUS_M * atan2(sqrt(a), sqrt(1 - a))
    }
}

/** Day or night at a place and time, from the NOAA solar position approximation. */
object Sun {
    /** Zenith of the sun's upper limb at sunrise/sunset, with atmospheric refraction. */
    private const val HORIZON_ZENITH_DEG = 90.833

    fun isDaylight(lat: Double, lon: Double, timeMs: Long): Boolean = zenithDeg(lat, lon, timeMs) < HORIZON_ZENITH_DEG

    /** 0 = day, 1 = twilight (sun up to 6 degrees below the horizon: dusk or dawn), 2 = night. */
    fun timeBand(lat: Double, lon: Double, timeMs: Long): Int {
        val z = zenithDeg(lat, lon, timeMs)
        return when {
            z < HORIZON_ZENITH_DEG -> 0
            z < 96.0 -> 1
            else -> 2
        }
    }

    fun zenithDeg(lat: Double, lon: Double, timeMs: Long): Double {
        val julianDay = timeMs / 86_400_000.0 + 2_440_587.5
        val t = (julianDay - 2_451_545.0) / 36_525.0 // Julian centuries since J2000

        val meanLong = (280.46646 + t * (36_000.76983 + t * 0.0003032)).mod(360.0)
        val meanAnomaly = 357.52911 + t * (35_999.05029 - 0.0001537 * t)
        val eccentricity = 0.016708634 - t * (0.000042037 + 0.0000001267 * t)
        val m = Math.toRadians(meanAnomaly)
        val center = sin(m) * (1.914602 - t * (0.004817 + 0.000014 * t)) +
            sin(2 * m) * (0.019993 - 0.000101 * t) +
            sin(3 * m) * 0.000289
        val omega = Math.toRadians(125.04 - 1934.136 * t)
        val apparentLong = Math.toRadians(meanLong + center - 0.00569 - 0.00478 * sin(omega))
        val meanObliquity = 23 + (26 + (21.448 - t * (46.815 + t * (0.00059 - t * 0.001813))) / 60) / 60
        val obliquity = Math.toRadians(meanObliquity + 0.00256 * cos(omega))
        val declination = asin(sin(obliquity) * sin(apparentLong))

        val y = tan(obliquity / 2).let { it * it }
        val l0 = Math.toRadians(meanLong)
        val equationOfTimeMin = 4 * Math.toDegrees(
            y * sin(2 * l0) - 2 * eccentricity * sin(m) +
                4 * eccentricity * y * sin(m) * cos(2 * l0) -
                0.5 * y * y * sin(4 * l0) - 1.25 * eccentricity * eccentricity * sin(2 * m),
        )
        val utcMinutes = timeMs.mod(86_400_000L) / 60_000.0
        val trueSolarMin = (utcMinutes + equationOfTimeMin + 4 * lon).mod(1440.0)
        val hourAngle = Math.toRadians(trueSolarMin / 4 - 180)

        val phi = Math.toRadians(lat)
        val cosZenith = sin(phi) * sin(declination) + cos(phi) * cos(declination) * cos(hourAngle)
        return Math.toDegrees(acos(cosZenith.coerceIn(-1.0, 1.0)))
    }
}
