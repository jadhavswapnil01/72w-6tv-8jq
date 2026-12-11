package com.example.saarthi_core.guardian

import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.TrackingPrefs
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.Test

class PositionFusionTest {
    private fun cell(lat: Double, lon: Double, acc: Double = 500.0) = CellEntry(lat, lon, acc, 5, 0L)

    private fun ap(lat: Double, lon: Double, acc: Double = 40.0, samples: Int = 5) = WifiEntry(lat, lon, acc, samples, 0L, false)

    @Test
    fun oneKnownCellIsReturnedAsLearned() {
        val f = PositionFusion.fromCells(listOf(CellObservation("a", -80, true))) { if (it == "a") cell(26.9, 75.8) else null }!!
        assertEquals(500.0, f.accuracyM, 0.001)
        assertEquals(1, f.matched)
    }

    @Test
    fun agreeingCellsTightenAccuracy() {
        val map = mapOf("a" to cell(26.9, 75.8), "b" to cell(26.9005, 75.8))
        val f = PositionFusion.fromCells(listOf(CellObservation("a", -80, true), CellObservation("b", -90, false))) { map[it] }!!
        assertEquals(2, f.matched)
        assertTrue(f.accuracyM < 500.0)
    }

    @Test
    fun cellFarFromTheBestOneIsIgnored() {
        val map = mapOf("a" to cell(26.9, 75.8), "far" to cell(27.5, 75.8))
        val f = PositionFusion.fromCells(listOf(CellObservation("a", -70, true), CellObservation("far", -100, false))) { map[it] }!!
        assertEquals(1, f.matched)
        assertEquals(26.9, f.lat, 1e-9)
    }

    @Test
    fun wifiNeedsTwoApsOrOneSeenOften() {
        val one = mapOf("x" to ap(26.9, 75.8, samples = 1))
        assertNull(PositionFusion.fromWifi(listOf(WifiObservation("x", -60))) { one[it] })
        val seen = mapOf("x" to ap(26.9, 75.8, samples = 4))
        assertNotNull(PositionFusion.fromWifi(listOf(WifiObservation("x", -60))) { seen[it] })
    }

    @Test
    fun unreliableAccessPointsNeverCount() {
        val map = mapOf("x" to ap(26.9, 75.8).copy(unreliable = true), "y" to ap(26.9, 75.8).copy(unreliable = true))
        assertNull(PositionFusion.fromWifi(listOf(WifiObservation("x", -50), WifiObservation("y", -55))) { map[it] })
    }

    @Test
    fun wifiThatContradictsTheCellLoses() {
        val cellFix = PositionFusion.Fused(26.9, 75.8, 600.0, PositionFusion.Kind.CELL, 1)
        val farWifi = PositionFusion.Fused(27.5, 75.8, 50.0, PositionFusion.Kind.WIFI, 3)
        assertEquals(cellFix, PositionFusion.combine(cellFix, farWifi))
        val nearWifi = PositionFusion.Fused(26.9003, 75.8, 50.0, PositionFusion.Kind.WIFI, 3)
        assertEquals(PositionFusion.Kind.CELL_WIFI, PositionFusion.combine(cellFix, nearWifi)!!.kind)
    }

    @Test
    fun accessPointSeenInTwoPlacesBecomesUnreliable() {
        val map = WifiMap()
        map.learn("id", 26.9, 75.8, 20.0, 1L)
        map.learn("id", 26.95, 75.8, 20.0, 2L)
        assertTrue(map.lookup("id")!!.unreliable)
    }

    @Test
    fun saverSwitchesOnByItselfWhenLowOrPowerSaving() {
        val low = PowerState(batteryPct = 10, charging = false, powerSave = false)
        assertEquals(SaverReason.LOW_BATTERY, LocationBudget.effective(TrackingMode.PRECISE, low).saverReason)
        assertNull(LocationBudget.effective(TrackingMode.PRECISE, low.copy(charging = true)).saverReason)
        assertEquals(SaverReason.POWER_SAVE, LocationBudget.effective(TrackingMode.BALANCED, PowerState(80, false, true)).saverReason)
        assertEquals(SaverReason.USER, LocationBudget.effective(TrackingMode.BATTERY_SAVER, PowerState(80, false, false)).saverReason)
        val prefs = LocationBudget.effectivePrefs(TrackingPrefs(TrackingMode.PRECISE, 0.5, 0.5), low)
        assertEquals(2.0, prefs.distanceMultiplier, 0.001)
    }

    @Test
    fun saverFixesAreRarerThanBalanced() {
        assertTrue(
            LocationBudget.fixIntervalMs(TrackingMode.BATTERY_SAVER, false) > LocationBudget.fixIntervalMs(TrackingMode.BALANCED, false),
        )
        assertTrue(NetworkFixLimit.allowed(0L, null, false, TrackingMode.BATTERY_SAVER))
        assertTrue(!NetworkFixLimit.allowed(10 * 60_000L, 0L, false, TrackingMode.BATTERY_SAVER))
    }

    @Test
    fun directoryKeysIgnoreLeadingZeros() {
        assertEquals("lte:404:10:1234:5678", CellDirectory.normalise("lte:404:010:1234:5678"))
    }
}
