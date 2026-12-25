package com.example.saarthi_core.guardian

import com.example.saarthi_core.DangerZone
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.TrackingPrefs
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock

/** Everything the engine touches outside itself; Android-backed in the app, faked in tests. */
interface EngineIo {
    fun now(): Long
    fun online(): Boolean
    fun batteryPercent(): Int
    var score: SafetyScoreSnapshot?
    var estimate: LocationEstimate?
    val zones: List<DangerZone>
    val prefs: TrackingPrefs
    fun motion(): MotionState
    fun cellEstimate(cell: String): LocationEstimate?
    /** Shared-directory lookup of a cell this phone has never seen (server, no GPS); null when unknown or unreachable. */
    suspend fun directoryEstimate(cell: String): LocationEstimate? = null

    /** The best accuracy reachable right now: about 2000 m when only approximate location is allowed, 0 when unlimited. */
    fun bestAccuracyM(): Double = 0.0

    /** A stable name for a position (PlaceNamer key), so moving into another locality or district re-scores; null = unknown. */
    fun placeKey(lat: Double, lon: Double): String? = null
    suspend fun networkFix(force: Boolean): LocationEstimate?
    suspend fun fetchScore(at: LocationEstimate): FetchResult
    fun onAuthExpired()
    fun log(line: String)
}

/**
 * Runs [ScorePolicy] decisions to completion: get a position when needed, fetch the score, fall
 * back to the on-device estimate. One evaluation at a time.
 */
class GuardianEngine(private val io: EngineIo) {
    private val mutex = Mutex()

    suspend fun evaluate(trigger: String, userRefresh: Boolean = false): SafetyScoreSnapshot? =
        mutex.withLock { decideAndAct(trigger, userRefresh) }

    /** The serving cell changed: place the user from learned cells/Wi-Fi, else the shared directory, else ask for a fix. */
    suspend fun onCellChanged(cell: String): SafetyScoreSnapshot? = mutex.withLock {
        val known = io.cellEstimate(cell) ?: io.directoryEstimate(cell)
        (known?.copy(atMs = io.now()) ?: io.networkFix(force = false))?.let(::adopt)
        decideAndAct("cell", userRefresh = false)
    }

    /** A fresher position arrived by itself (a fix another app made, a nearby phone's position): judge it like a cell change. */
    suspend fun onPositionHint(fix: LocationEstimate): SafetyScoreSnapshot? = mutex.withLock {
        adopt(fix)
        decideAndAct("position", userRefresh = false)
    }

    /** Where are they now that they began to move, or stopped? */
    suspend fun locate() = mutex.withLock { io.networkFix(force = false)?.let(::adopt) }

    /** An exact fix the user asked for in the app: adopt it and, with [refresh], re-score now. */
    suspend fun onExternalFix(fix: LocationEstimate, refresh: Boolean): SafetyScoreSnapshot? = mutex.withLock {
        adopt(fix)
        decideAndAct("exact", userRefresh = refresh, refreshPosition = false)
    }

    /** The one place a position is taken over: the better of this one and what is known ([BestFix]). */
    private fun adopt(fix: LocationEstimate) {
        io.estimate = BestFix.best(fix, io.estimate, io.now(), io.motion().current)
    }

    private suspend fun decideAndAct(
        trigger: String,
        userRefresh: Boolean,
        refreshPosition: Boolean = userRefresh,
    ): SafetyScoreSnapshot? {
        if (refreshPosition) io.networkFix(force = true)?.let(::adopt)
        repeat(MAX_STEPS) {
            val score = io.score
            val estimate = io.estimate
            val now = io.now()
            val decision = ScorePolicy.decide(
                PolicyInput(
                    now, score, estimate, io.motion().stillSinceMs, io.online(), userRefresh, io.prefs,
                    bestAccuracyM = io.bestAccuracyM(),
                    lastPlace = score?.let { it.lat to it.lon },
                    lastScoredAccuracyM = score?.accuracyM,
                    placeKey = estimate?.let { io.placeKey(it.lat, it.lon) },
                    lastPlaceKey = score?.let { io.placeKey(it.lat, it.lon) },
                    zoneTouching = estimate?.let { zonesAt(it.lat, it.lon) }.orEmpty(),
                    lastZoneTouching = score?.let { zonesAt(it.lat, it.lon) }.orEmpty(),
                    timeBand = (estimate ?: score)?.let { Sun.timeBand(it.latOf(), it.lonOf(), now) } ?: 0,
                    lastTimeBand = score?.let { Sun.timeBand(it.lat, it.lon, it.updatedAtMs) } ?: 0,
                ),
            )
            io.log("ScorePolicy: ${decision.action} reason=${decision.reason} trigger=$trigger")
            when (decision.action) {
                Action.NONE -> return io.score
                Action.ESTIMATE -> adopt(io.networkFix(force = false) ?: return io.score)
                // Location is off: a fix is tried first (a cell fix may still come), else the last place is re-scored.
                Action.FETCH_LAST_PLACE -> return fetch(position())
                Action.FETCH -> return fetch(position())
                Action.OFFLINE_ESTIMATE -> return offline(position())
            }
        }
        return io.score
    }

    private fun zonesAt(lat: Double, lon: Double): Set<String> =
        io.zones.filter { Geo.distanceM(lat, lon, it.lat, it.lon) <= it.radiusM }.map { it.id }.toSet()

    private fun Any.latOf(): Double = if (this is LocationEstimate) lat else (this as SafetyScoreSnapshot).lat
    private fun Any.lonOf(): Double = if (this is LocationEstimate) lon else (this as SafetyScoreSnapshot).lon

    /** Best known position: the estimate, a fresh fix, or where the last score was taken. */
    private suspend fun position(): LocationEstimate? {
        io.estimate?.let { return it }
        io.networkFix(force = false)?.let { adopt(it); return io.estimate }
        val last = io.score ?: return null
        return LocationEstimate(last.lat, last.lon, last.accuracyM ?: 1000.0, EstimateSource.NETWORK, last.updatedAtMs)
    }

    /** The last score of the server; [GuardianIo.score] holds the phone's own once the signal is gone. */
    private var said: SafetyScoreSnapshot? = null

    private suspend fun fetch(at: LocationEstimate?): SafetyScoreSnapshot? {
        if (at == null) return io.score
        return when (val result = io.fetchScore(at)) {
            is FetchResult.Ok -> result.score.also {
                io.score = it
                said = it
            }
            FetchResult.Unauthorized -> {
                io.log("ScoreClient: unauthorized, estimating offline")
                io.onAuthExpired()
                offline(at)
            }
            is FetchResult.Failed -> {
                io.log("ScoreClient: failed (${result.reason}), estimating offline")
                offline(at)
            }
        }
    }

    private fun offline(at: LocationEstimate?): SafetyScoreSnapshot? {
        if (at == null) return io.score
        val now = io.now()
        val estimate = ScorePolicy.offlineEstimate(
            at.lat, at.lon, io.zones, now, io.batteryPercent(),
            last = said ?: io.score?.takeIf { it.source != ScoreSource.OFFLINE },
        )
        val snapshot = SafetyScoreSnapshot(
            score = estimate.score.toLong(),
            risk = estimate.risk,
            updatedAtMs = now,
            source = ScoreSource.OFFLINE,
            lat = at.lat,
            lon = at.lon,
            accuracyM = at.accuracyM,
            reasons = estimate.reasons,
            areaName = null,
        )
        io.score = snapshot
        return snapshot
    }

    private companion object {
        /** ESTIMATE can lead to FETCH; three steps cover every chain the policy produces. */
        const val MAX_STEPS = 3
    }
}
