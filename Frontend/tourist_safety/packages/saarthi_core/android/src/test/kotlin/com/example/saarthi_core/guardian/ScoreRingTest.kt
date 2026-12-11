package com.example.saarthi_core.guardian

import kotlin.math.PI
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

/** The notification's ring fades like the app's (lib/features/home/safety_card.dart ringGradient). */
class ScoreRingTest {
    private val stroke = 7.0
    private val diameter = 76.0
    private val capDeg = Math.toDegrees((stroke / 2) / ((diameter - stroke) / 2))

    @Test
    fun `the fade starts at the top, under the start cap`() {
        val f = ScoreRing.fade(0.5, stroke, diameter)
        assertEquals(-90.0 - capDeg, f.rotationDeg.toDouble(), 1e-3)
    }

    @Test
    fun `it ends under the end cap, where the score reaches`() {
        val f = ScoreRing.fade(0.5, stroke, diameter)
        assertEquals(180.0 + 2 * capDeg, f.spanDeg.toDouble(), 1e-3)
    }

    @Test
    fun `nearly full, it covers one turn and no more`() {
        assertTrue(ScoreRing.fade(0.99, stroke, diameter).spanDeg <= 360f)
        assertEquals(360.0, Math.toDegrees(2 * PI), 1e-9)
    }
}
