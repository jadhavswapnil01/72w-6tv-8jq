package com.example.saarthi_core.mesh

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class NeighbourWatchTest {
    private var clock = 1_000_000L
    private val w = NeighbourWatch { clock }

    @Test
    fun `idle after 10 min, burst on a new phone, crowd at 20 per minute`() {
        assertFalse(w.idle)
        clock += 10 * 60_000
        assertTrue(w.idle)
        w.heard(1)
        assertFalse(w.idle)
        assertEquals(clock + 30_000, w.burstUntilMs())
        clock += 5_000
        w.heard(1)
        assertEquals(clock - 5_000 + 30_000, w.burstUntilMs(), "the same phone again is not a new one")
        assertFalse(w.crowd)
        (100..120).forEach { w.heard(it) }
        assertTrue(w.crowd)
        clock += 61_000
        assertFalse(w.crowd)
    }
}
