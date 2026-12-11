package com.example.saarthi_core

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class CoreJsonTest {
    @Test
    fun scoreRoundTripKeepsEveryField() {
        val s = SafetyScoreSnapshot(
            score = 47, risk = "HIGH", updatedAtMs = 1764720000000, source = ScoreSource.OFFLINE,
            lat = 18.5204, lon = 73.8567, accuracyM = 850.0,
            reasons = listOf("Inside a reported danger zone", "Night time"), areaName = "Pune",
        )
        assertEquals(s, CoreJson.scoreFromJson(CoreJson.scoreToJson(s)))
    }

    @Test
    fun scoreWithoutOptionalFieldsDecodesToNulls() {
        val s = SafetyScoreSnapshot(
            score = 80, risk = "LOW", updatedAtMs = 1, source = ScoreSource.ONLINE,
            lat = 0.0, lon = 0.0, accuracyM = null, reasons = emptyList(), areaName = null,
        )
        val back = CoreJson.scoreFromJson(CoreJson.scoreToJson(s))!!
        assertNull(back.accuracyM)
        assertNull(back.areaName)
        assertEquals(emptyList(), back.reasons)
    }

    @Test
    fun corruptScoreJsonIsTreatedAsNoScore() {
        assertNull(CoreJson.scoreFromJson("{not json"))
        assertNull(CoreJson.scoreFromJson(null))
    }

    @Test
    fun zonesRoundTrip() {
        val zones = listOf(
            DangerZone("g1", 18.5, 73.8, 300.0, 0.8),
            DangerZone("g2", 18.6, 73.9, 120.0, 0.3),
        )
        assertEquals(zones, CoreJson.zonesFromJson(CoreJson.zonesToJson(zones)))
        assertEquals(emptyList(), CoreJson.zonesFromJson(null))
    }

    @Test
    fun estimateRoundTrip() {
        val e = LocationEstimate(18.52, 73.85, 1200.0, EstimateSource.CELL, 1764720000000)
        assertEquals(e, CoreJson.estimateFromJson(CoreJson.estimateToJson(e)))
        assertNull(CoreJson.estimateFromJson(null))
    }

    @Test
    fun `dev flags survive JSON round trip`() {
        val on = DevFlags(actOffline = true, courierMode = true, connectionlessOnly = true, radioOverlay = true)
        assertEquals(on, CoreJson.devFlagsFromJson(CoreJson.devFlagsToJson(on)))
        val off = DevFlags(actOffline = false, courierMode = false, connectionlessOnly = false, radioOverlay = false)
        assertEquals(off, CoreJson.devFlagsFromJson(CoreJson.devFlagsToJson(off)))
    }

    @Test
    fun `missing dev flags read as all off`() {
        assertEquals(DevFlags(false, false, false, false), CoreJson.devFlagsFromJson(null))
        assertEquals(DevFlags(false, false, false, false), CoreJson.devFlagsFromJson("not json"))
    }
}
