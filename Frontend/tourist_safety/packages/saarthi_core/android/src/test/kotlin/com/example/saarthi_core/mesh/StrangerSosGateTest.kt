package com.example.saarthi_core.mesh

import com.example.saarthi_core.mesh.StrangerSosGate.Verdict
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue
import kotlin.test.Test

class StrangerSosGateTest {
    @Test fun admitsUpToRateThenDrops() {
        val g = StrangerSosGate(maxHeld = 16, newPerWindow = 3, windowMs = 60_000)
        repeat(3) { assertEquals(Verdict.ADMIT, g.admit(1_000L + it, 0)) }
        assertEquals(Verdict.DROP_RATE, g.admit(2_000, 3))
    }

    @Test fun windowSlides() {
        val g = StrangerSosGate(newPerWindow = 1, windowMs = 60_000)
        assertEquals(Verdict.ADMIT, g.admit(0, 0))
        assertEquals(Verdict.DROP_RATE, g.admit(30_000, 1))
        assertEquals(Verdict.ADMIT, g.admit(60_000, 1))
    }

    @Test fun dropsWhenStrangerSlotsFull() {
        val g = StrangerSosGate(maxHeld = 2)
        assertEquals(Verdict.DROP_FULL, g.admit(0, 2))
    }

    @Test fun alertsOncePerCooldown() {
        val g = StrangerSosGate(alertCooldownMs = 300_000)
        assertTrue(g.shouldAlert(0))
        assertFalse(g.shouldAlert(100_000))
        assertTrue(g.shouldAlert(300_000))
    }
}
