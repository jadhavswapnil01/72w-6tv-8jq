package com.example.saarthi_core.guardian

import com.example.saarthi_core.DangerZone
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.TrackingPrefs
import com.example.saarthi_core.mesh.SessionState
import kotlin.test.assertFalse
import kotlinx.coroutines.runBlocking
import java.time.Instant
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val LAT = 18.5204
private const val LON = 73.8567
private val NOON_IST = Instant.parse("2026-12-03T06:30:00Z").toEpochMilli()
private val here = LocationEstimate(LAT, LON, 80.0, EstimateSource.NETWORK, NOON_IST)

class ScoreClientParseTest {
    private val body = """
        {"success":true,"location":{"latitude":18.52,"longitude":73.85},
         "health_score":88,"health_reasons":["⚠️ Poor air quality (AQI: 160) significantly impacts health score","❤️ Cardiovascular conditions increase vulnerability"],
         "in_geofence":true,"geofence_severity":0.6,"affected_geofences":[],
         "geofence_reasons":["🚨 HIGH: Night market (120m away) - pickpocketing reported"],
         "safety_score":58,"safety_category":"Poor","safety_emoji":"🔴","calculation_breakdown":{},"overall_recommendations":[]}
    """.trimIndent()

    @Test
    fun parsesScoreAndPutsZoneReasonsFirst() {
        val s = assertNotNull(ScoreClient.parse(body, here, NOON_IST))
        assertEquals(58L, s.score)
        assertEquals("High risk", s.risk)
        assertEquals(ScoreSource.ONLINE, s.source)
        assertEquals(LAT, s.lat)
        assertEquals(80.0, s.accuracyM)
        assertEquals(NOON_IST, s.updatedAtMs)
        assertEquals(
            listOf(
                "High risk zone: Night market (120 m away)",
                "Poor air quality (AQI: 160) significantly impacts health score",
                "Cardiovascular conditions increase vulnerability",
            ),
            s.reasons,
        )
    }

    @Test
    fun atMostSixReasons() {
        val many = """{"safety_score":90,"geofence_reasons":["a","b","c"],"health_reasons":["d","e","f","g"]}"""
        assertEquals(listOf("a", "b", "c", "d", "e", "f"), ScoreClient.parse(many, here, NOON_IST)!!.reasons)
    }

    @Test
    fun laterAndWeatherComeBetweenZonesAndHealth() {
        val v2 = """{"safety_score":94,"geofence_reasons":["No active danger zones near you"],
            "later":"Drops to 58 after 9 pm: Avoid zone (Night market)","weather_reasons":["Feels like 4°C: very cold, wear layers"],
            "health_reasons":["High altitude (2240 m): less oxygen, take it slow"]}"""
        assertEquals(
            listOf(
                "No active danger zones near you",
                "Drops to 58 after 9 pm: Avoid zone (Night market)",
                "Feels like 4°C: very cold, wear layers",
                "High altitude (2240 m): less oxygen, take it slow",
            ),
            ScoreClient.parse(v2, here, NOON_IST)!!.reasons,
        )
        // A null later (JSON null) is not a line.
        val none = """{"safety_score":80,"geofence_reasons":["a"],"later":null,"health_reasons":["b"]}"""
        assertEquals(listOf("a", "b"), ScoreClient.parse(none, here, NOON_IST)!!.reasons)
    }

    @Test
    fun missingScoreOrBadJsonIsNull() {
        assertNull(ScoreClient.parse("""{"success":false}""", here, NOON_IST))
        assertNull(ScoreClient.parse("<html>ngrok error</html>", here, NOON_IST))
    }

    @Test
    fun cleanReasonDropsLeadingSymbols() {
        assertEquals("Good fitness level maintains health score", ScoreClient.cleanReason("✅ Good fitness level maintains health score"))
        assertEquals("Low temperature (8°C) may affect vulnerable groups", ScoreClient.cleanReason("🥶 Low temperature (8°C) may affect vulnerable groups"))
        assertEquals("", ScoreClient.cleanReason("  ✅  "))
    }
}

class GuardianTextTest {
    private fun snap(score: Long, source: ScoreSource = ScoreSource.ONLINE, reasons: List<String> = emptyList()) =
        SafetyScoreSnapshot(score, ScorePolicy.riskFor(score.toInt()), NOON_IST, source, LAT, LON, null, reasons, null)

    @Test
    fun titleShowsScoreAndRisk() {
        assertEquals("Safety 82 · Moderate risk", GuardianText.title(snap(82)))
        assertEquals("Checking your safety", GuardianText.title(null))
    }

    @Test
    fun textShowsTheTopReasonAndTheScanner() {
        assertEquals(
            "Crowded market · Listening for SOS nearby",
            GuardianText.text(
                snap(60, reasons = listOf("Crowded market", "Evening")),
                GuardianText.scannerLine(available = true, enabled = true, bluetoothOn = true),
            ),
        )
        assertEquals("No reported dangers here", GuardianText.text(snap(90), scannerLine = null))
    }

    @Test
    fun offlineEstimatesSayWhatTheyAre() {
        assertEquals("Offline estimate · Night time", GuardianText.text(snap(65, ScoreSource.OFFLINE, listOf("Night time")), null))
    }

    @Test
    fun noScoreYet() {
        assertEquals("Waiting for your location", GuardianText.text(null, null))
    }

    @Test
    fun problemsComeBeforeTheScore() {
        assertEquals("Location is off. Turn it on for live safety scores", GuardianText.problem(locationOn = false, authExpired = false))
        assertEquals("Open Saarthi to sign in again", GuardianText.problem(locationOn = true, authExpired = true))
        assertEquals("Location is off. Turn it on for live safety scores", GuardianText.problem(locationOn = false, authExpired = true))
        assertNull(GuardianText.problem(locationOn = true, authExpired = false))
    }

    @Test
    fun scannerLineOnlyWhenAScannerExists() {
        assertNull(GuardianText.scannerLine(available = false, enabled = true, bluetoothOn = true))
        assertEquals("SOS scanner paused", GuardianText.scannerLine(available = true, enabled = false, bluetoothOn = true))
        assertEquals("SOS scanner paused", GuardianText.scannerLine(available = true, enabled = false, bluetoothOn = false))
        assertEquals(
            "Turn on Bluetooth to hear SOS nearby",
            GuardianText.scannerLine(available = true, enabled = true, bluetoothOn = false),
            "never claim to listen while Bluetooth is off",
        )
    }

    @Test
    fun anOwnSosReplacesTheScoreWithAQuickCancelForTheFirstMinute() {
        val sent = NOON_IST
        val fresh = assertNotNull(GuardianText.ownSos(SessionState.ACTIVE, sent, sent + 10_000))
        assertEquals("SOS is on", fresh.title)
        assertEquals("Phones nearby are passing it on. Tap for status.", fresh.text)
        assertTrue(fresh.quickCancel)
        assertFalse(GuardianText.ownSos(SessionState.ACTIVE, sent, sent + 60_000)!!.quickCancel, "after 60 s cancelling asks first")
        val acked = assertNotNull(GuardianText.ownSos(SessionState.ACKED, sent, sent + 5_000))
        assertEquals("Saarthi has your alert. Authorities are told.", acked.text)
        assertTrue(acked.quickCancel)
    }

    @Test
    fun aCancelledSosSaysSoUntilTheServerConfirms() {
        val cancelling = assertNotNull(GuardianText.ownSos(SessionState.CANCELLED, NOON_IST, NOON_IST + 5_000))
        assertEquals("Cancelling your SOS", cancelling.title)
        assertEquals("Telling phones nearby you are safe.", cancelling.text)
        assertFalse(cancelling.quickCancel)
        assertNull(GuardianText.ownSos(SessionState.CANCEL_ACKED, NOON_IST, NOON_IST + 5_000))
    }

    @Test
    fun theQuickCancelEndsExactlyOneMinuteAfterSending() {
        assertEquals(50_000L, GuardianText.quickCancelLeftMs(NOON_IST, NOON_IST + 10_000))
        assertEquals(0L, GuardianText.quickCancelLeftMs(NOON_IST, NOON_IST + 90_000))
    }
}

private class FakeIo(
    var nowMs: Long = NOON_IST,
    var isOnline: Boolean = true,
    override var score: SafetyScoreSnapshot? = null,
    override var estimate: LocationEstimate? = null,
    var fix: LocationEstimate? = here,
    var fetchResult: (LocationEstimate) -> FetchResult = { at -> FetchResult.Ok(ScoreClient.parse("""{"safety_score":82,"geofence_reasons":["Clear"]}""", at, NOON_IST)!!) },
    var cellEstimates: Map<String, LocationEstimate> = emptyMap(),
    override var zones: List<DangerZone> = emptyList(),
) : EngineIo {
    val log = mutableListOf<String>()
    var fixes = 0
    var forcedFixes = 0
    var fetches = 0
    var authExpired = false
    override var said: SafetyScoreSnapshot? = null

    override fun now() = nowMs
    override fun online() = isOnline
    override fun batteryPercent() = 60
    override val prefs = TrackingPrefs(TrackingMode.BALANCED, 1.0, 1.0)
    override fun motion() = MotionState()
    override fun cellEstimate(cell: String) = cellEstimates[cell]

    override suspend fun networkFix(force: Boolean): LocationEstimate? {
        fixes++
        if (force) forcedFixes++
        return fix
    }

    override suspend fun fetchScore(at: LocationEstimate): FetchResult {
        fetches++
        return fetchResult(at)
    }

    override fun onAuthExpired() {
        authExpired = true
    }

    override fun log(line: String) {
        log += line
    }
}

class GuardianEngineTest {
    @Test
    fun firstRunGetsAPositionThenAScore() = runBlocking {
        val io = FakeIo()
        val s = GuardianEngine(io).evaluate("start")
        assertEquals(82L, s!!.score)
        assertEquals(1, io.fixes)
        assertEquals(1, io.fetches)
        assertEquals(here, io.estimate)
        assertEquals(io.score, s)
        assertTrue(io.log.first().startsWith("ScorePolicy: ESTIMATE reason=no position"), io.log.toString())
        assertTrue(io.log[1].startsWith("ScorePolicy: FETCH reason=no score"), io.log.toString())
    }

    @Test
    fun freshScoreDoesNothing() = runBlocking {
        val io = FakeIo(estimate = here)
        val engine = GuardianEngine(io)
        engine.evaluate("start")
        io.nowMs += 60_000
        engine.evaluate("tick")
        assertEquals(1, io.fetches)
        assertTrue(io.log.last().startsWith("ScorePolicy: NONE"), io.log.toString())
    }

    @Test
    fun serverFailureFallsBackToTheOfflineEstimate() = runBlocking {
        val io = FakeIo(estimate = here, fetchResult = { FetchResult.Failed("timeout") })
        val s = GuardianEngine(io).evaluate("start")!!
        assertEquals(ScoreSource.OFFLINE, s.source)
        assertEquals(80L, s.score) // daytime, no zones, battery fine
    }

    @Test
    fun noNetworkSkipsTheServer() = runBlocking {
        val io = FakeIo(estimate = here, isOnline = false)
        val s = GuardianEngine(io).evaluate("start")!!
        assertEquals(0, io.fetches)
        assertEquals(ScoreSource.OFFLINE, s.source)
    }

    @Test
    fun expiredSignInIsReportedAndEstimatedOffline() = runBlocking {
        val io = FakeIo(estimate = here, fetchResult = { FetchResult.Unauthorized })
        val s = GuardianEngine(io).evaluate("start")!!
        assertTrue(io.authExpired)
        assertEquals(ScoreSource.OFFLINE, s.source)
    }

    @Test
    fun aKnownCellPlacesTheUserWithoutAFix() = runBlocking {
        val far = LocationEstimate(LAT + 0.02, LON, 600.0, EstimateSource.CELL, NOON_IST) // ~2.2 km away
        val io = FakeIo(estimate = here, cellEstimates = mapOf("lte:1" to far))
        val engine = GuardianEngine(io)
        engine.evaluate("start")
        io.nowMs += 60_000
        engine.onCellChanged("lte:1")
        assertEquals(far.lat, io.estimate!!.lat)
        assertEquals(2, io.fetches) // moved 2.2 km > 1000 m with accuracy 600 m <= 2000 m
        assertEquals(0, io.fixes)
    }

    @Test
    fun anExactPositionSurvivesATowerChange() = runBlocking {
        val exact = LocationEstimate(LAT, LON, 12.0, EstimateSource.GPS, NOON_IST)
        val tower = LocationEstimate(LAT + 0.003, LON, 800.0, EstimateSource.CELL, NOON_IST) // 330 m away
        val io = FakeIo(cellEstimates = mapOf("lte:1" to tower))
        val engine = GuardianEngine(io)
        engine.onExternalFix(exact, refresh = true)
        io.nowMs += 60_000
        engine.onCellChanged("lte:1")
        assertEquals(LAT, io.estimate!!.lat)
        assertTrue(io.estimate!!.accuracyM < 150, "${io.estimate}")
    }

    @Test
    fun anUnknownCellAsksForAFix() = runBlocking {
        val moved = LocationEstimate(LAT + 0.02, LON, 50.0, EstimateSource.NETWORK, NOON_IST)
        val io = FakeIo(estimate = here)
        val engine = GuardianEngine(io)
        engine.evaluate("start")
        io.fix = moved
        engine.onCellChanged("lte:unknown")
        assertEquals(1, io.fixes)
        assertEquals(moved, io.estimate)
        assertEquals(2, io.fetches)
    }

    @Test
    fun userRefreshForcesAFreshFixAndFetch() = runBlocking {
        val io = FakeIo(estimate = here)
        val engine = GuardianEngine(io)
        engine.evaluate("start")
        engine.evaluate("user", userRefresh = true)
        assertEquals(2, io.fetches)
        assertEquals(1, io.forcedFixes)
    }

    @Test
    fun staleScoreWithoutAnyPositionUsesTheLastScoredPlace() = runBlocking {
        val old = SafetyScoreSnapshot(82, "Low risk", NOON_IST - 3 * 3_600_000, ScoreSource.ONLINE, LAT, LON, 50.0, emptyList(), null)
        val io = FakeIo(score = old, estimate = null, fix = null)
        val s = GuardianEngine(io).evaluate("tick")!!
        assertEquals(1, io.fetches)
        assertEquals(LAT, s.lat)
    }
}
