package com.example.saarthi_core.guardian

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private const val LAT = 18.5204
private const val LON = 73.8567

class CellMapTest {
    @Test
    fun aSingleFixIsTrustedOnlyToAKilometre() {
        val map = CellMap()
        map.learn("lte:404:45:1001:77", LAT, LON, fixAccuracyM = 40.0, nowMs = 1)
        val e = assertNotNull(map.lookup("lte:404:45:1001:77"))
        assertEquals(LAT, e.lat, 1e-9)
        assertEquals(1000.0, e.accuracyM)
        assertEquals(1, e.samples)
    }

    @Test
    fun moreFixesAverageThePositionAndSizeTheCell() {
        val map = CellMap()
        val key = "lte:404:45:1001:77"
        map.learn(key, LAT, LON, 40.0, 1)
        map.learn(key, LAT + 0.01, LON, 40.0, 2) // ~1.1 km north
        val e = map.lookup(key)!!
        assertEquals(LAT + 0.005, e.lat, 1e-9)
        assertEquals(2, e.samples)
        // spread from the new mean (~556 m) + fix accuracy (40 m)
        assertEquals(596.0, e.accuracyM, 2.0)
    }

    @Test
    fun accuracyNeverDropsBelow500m() {
        val map = CellMap()
        repeat(5) { map.learn("k", LAT, LON, 10.0, it.toLong()) }
        assertEquals(500.0, map.lookup("k")!!.accuracyM)
    }

    @Test
    fun coarseFixesAreNotLearned() {
        val map = CellMap()
        map.learn("k", LAT, LON, fixAccuracyM = 1500.0, nowMs = 1)
        assertNull(map.lookup("k"))
    }

    @Test
    fun leastRecentlyUsedIsEvictedPast2000() {
        val map = CellMap()
        repeat(2000) { map.learn("c$it", LAT, LON, 50.0, it.toLong()) }
        map.lookup("c0") // touch: now most recent
        map.learn("new", LAT, LON, 50.0, 3000)
        assertEquals(2000, map.size)
        assertNotNull(map.lookup("c0"))
        assertNull(map.lookup("c1"))
        assertNotNull(map.lookup("new"))
    }

    @Test
    fun jsonRoundTripKeepsEntriesAndRecency() {
        val map = CellMap()
        map.learn("a", LAT, LON, 50.0, 1)
        map.learn("b", LAT + 0.1, LON, 50.0, 2)
        map.lookup("a")
        val back = CellMap.fromJson(map.toJson())
        assertEquals(listOf("b", "a"), back.keysOldestFirst())
        assertEquals(LAT + 0.1, back.lookup("b")!!.lat, 1e-9)
        assertEquals(0, CellMap.fromJson("garbage").size)
        assertEquals(0, CellMap.fromJson(null).size)
    }
}

class CellKeyTest {
    @Test
    fun keyIsTypeMccMncAreaCell() {
        assertEquals("lte:404:45:1001:77", CellKeys.of("lte", "404", "45", 1001, 77))
    }

    @Test
    fun unavailableFieldsGiveNoKey() {
        assertNull(CellKeys.of("lte", null, "45", 1001, 77))
        assertNull(CellKeys.of("lte", "404", "45", Int.MAX_VALUE.toLong(), 77))
        assertNull(CellKeys.of("nr", "404", "45", 1001, Long.MAX_VALUE))
        assertNull(CellKeys.of("lte", "404", "45", 1001, -1))
    }
}

class MotionStateTest {
    @Test
    fun enteringStillStartsTheStillClock() {
        val s = MotionState()
        s.onTransition(Motion.STILL, entered = true, atMs = 100)
        assertEquals(100L, s.stillSinceMs)
        assertFalse(s.inVehicle)
    }

    @Test
    fun leavingTheCurrentActivityMakesItUnknown() {
        val s = MotionState()
        s.onTransition(Motion.IN_VEHICLE, entered = true, atMs = 100)
        assertTrue(s.inVehicle)
        s.onTransition(Motion.IN_VEHICLE, entered = false, atMs = 200)
        assertEquals(Motion.UNKNOWN, s.current)
        assertNull(s.stillSinceMs)
    }

    @Test
    fun anExitForAnotherActivityIsIgnored() {
        val s = MotionState()
        s.onTransition(Motion.STILL, entered = true, atMs = 100)
        s.onTransition(Motion.WALKING, entered = false, atMs = 150) // late exit of an older activity
        assertEquals(100L, s.stillSinceMs)
    }

    @Test
    fun playServicesActivityCodesMap() {
        // DetectedActivity: IN_VEHICLE 0, ON_BICYCLE 1, STILL 3, WALKING 7, RUNNING 8.
        assertEquals(Motion.IN_VEHICLE, Motion.fromDetected(0))
        assertEquals(Motion.ON_BICYCLE, Motion.fromDetected(1))
        assertEquals(Motion.STILL, Motion.fromDetected(3))
        assertEquals(Motion.WALKING, Motion.fromDetected(7))
        assertEquals(Motion.RUNNING, Motion.fromDetected(8))
        assertEquals(Motion.UNKNOWN, Motion.fromDetected(4))
    }

    @Test
    fun stateSurvivesSaveAndRestore() {
        val s = MotionState()
        s.onTransition(Motion.STILL, entered = true, atMs = 1234)
        val back = MotionState.restore(s.save())
        assertEquals(Motion.STILL, back.current)
        assertEquals(1234L, back.stillSinceMs)
        assertEquals(Motion.UNKNOWN, MotionState.restore("nonsense").current)
    }
}

class NetworkFixLimitTest {
    @Test
    fun atMostEveryFiveMinutesOnFootAndTwoInAVehicle() {
        assertTrue(NetworkFixLimit.allowed(nowMs = 1_000_000, lastRequestMs = null, inVehicle = false))
        assertFalse(NetworkFixLimit.allowed(nowMs = 1_000_000, lastRequestMs = 1_000_000 - 299_000, inVehicle = false))
        assertTrue(NetworkFixLimit.allowed(nowMs = 1_000_000, lastRequestMs = 1_000_000 - 300_000, inVehicle = false))
        assertTrue(NetworkFixLimit.allowed(nowMs = 1_000_000, lastRequestMs = 1_000_000 - 120_000, inVehicle = true))
        assertFalse(NetworkFixLimit.allowed(nowMs = 1_000_000, lastRequestMs = 1_000_000 - 119_000, inVehicle = true))
    }

    @Test
    fun locationOffIsReportedBeforeTheLimitSoItNeverUsesASlot() {
        assertEquals(FixGate.LOCATION_OFF, NetworkFixLimit.gate(1_000_000, lastRequestMs = null, inVehicle = false, force = false, locationOn = false))
        assertEquals(FixGate.LOCATION_OFF, NetworkFixLimit.gate(1_000_000, lastRequestMs = 999_000, inVehicle = false, force = true, locationOn = false))
        assertEquals(FixGate.RATE_LIMITED, NetworkFixLimit.gate(1_000_000, lastRequestMs = 999_000, inVehicle = false, force = false, locationOn = true))
        assertEquals(FixGate.REQUEST, NetworkFixLimit.gate(1_000_000, lastRequestMs = 999_000, inVehicle = false, force = true, locationOn = true))
        assertEquals(FixGate.REQUEST, NetworkFixLimit.gate(1_000_000, lastRequestMs = null, inVehicle = false, force = false, locationOn = true))
    }

    @Test
    fun aClockThatWentBackwardsDoesNotBlockForever() {
        assertTrue(NetworkFixLimit.allowed(nowMs = 1_000, lastRequestMs = 9_000_000, inVehicle = false))
    }
}
