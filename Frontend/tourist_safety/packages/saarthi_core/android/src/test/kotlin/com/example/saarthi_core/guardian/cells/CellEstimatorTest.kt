package com.example.saarthi_core.guardian.cells

import com.example.saarthi_core.guardian.CellKeys
import com.example.saarthi_core.guardian.CellObservation
import com.example.saarthi_core.guardian.Geo
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

class CellEstimatorTest {
    private val a = CellPos(18.500, 73.800, 5_000.0)
    private val b = CellPos(18.510, 73.800, 5_000.0)

    private fun serving(ta: Int? = null, dbm: Int? = -100, key: String = "lte:404:22:1:1") =
        CellObservation(key, dbm, true, ta = ta)

    private fun est(s: CellObservation, n: List<CellObservation> = emptyList(), pos: Map<String, CellPos> = mapOf(s.key to a)) =
        CellEstimator.estimate(s, n, { pos[it] }, { _, _ -> null })

    @Test
    fun `timing advance 22 caps the radius`() {
        assertEquals(1868.6, est(serving(ta = 22))!!.accuracyM, 1.0)
    }

    @Test
    fun `radius never below 300 m`() {
        assertEquals(300.0, est(serving(ta = 0))!!.accuracyM, 0.1)
    }

    @Test
    fun `stronger neighbour pulls the centroid`() {
        val s = serving(dbm = -100)
        val n = CellObservation("lte:404:22:1:2", -70, false)
        val e = est(s, listOf(n), mapOf(s.key to a, n.key to b))!!
        val midpoint = (a.lat + b.lat) / 2
        assertTrue(Geo.distanceM(e.lat, e.lon, b.lat, b.lon) < Geo.distanceM(midpoint, 73.8, b.lat, b.lon))
        assertEquals(2, e.cellsUsed)
    }

    @Test
    fun `unknown serving falls back to TAC centroid`() {
        val s = serving()
        val tac = CellPos(18.52, 73.86, 8_000.0)
        val e = est(s, pos = mapOf("tac:lte:404:22:1" to tac))!!
        assertEquals(18.52, e.lat, 1e-9)
        assertEquals(8_000.0, e.accuracyM, 0.1)
    }

    @Test
    fun `a neighbour known only by pci is found through the serving area`() {
        val s = serving(dbm = -100)
        val n = CellObservation("pci:1300:77", -70, false, pci = 77, earfcn = 1300)
        val e = CellEstimator.estimate(s, listOf(n), { mapOf(s.key to a, "lte:404:22:1:2" to b)[it] }, { pci, earfcn -> if (pci == 77 && earfcn == 1300) "lte:404:22:1:2" else null })
        assertNotNull(e)
        assertEquals(2, e.cellsUsed)
    }

    @Test
    fun `mnc with leading zero matches pack key`() {
        assertEquals("gsm:404:5:123:456", CellKeys.of("gsm", "404", "05", 123, 456))
    }
}

class EstimateSmootherTest {
    private fun at(r: Double) = CellEstimator.Estimate(18.5, 73.8, r, 1)

    @Test
    fun `still phone holds the estimate and shrinks the radius`() {
        val s = EstimateSmoother()
        val first = s.update(at(2_000.0), moving = false, nowMs = 0)
        val second = s.update(CellEstimator.Estimate(18.5004, 73.8004, 1_800.0, 2), moving = false, nowMs = 60_000)
        val third = s.update(CellEstimator.Estimate(18.5006, 73.8002, 1_800.0, 2), moving = false, nowMs = 120_000)
        assertEquals(first.lat, third.lat, 1e-12)
        assertEquals(first.lon, third.lon, 1e-12)
        assertEquals(2_000.0 * 0.9 * 0.9, third.accuracyM, 1.0)
        assertEquals(2_000.0 * 0.9, second.accuracyM, 1.0)
    }

    @Test
    fun `radius floor is 300 m`() {
        val s = EstimateSmoother()
        s.update(at(400.0), false, 0)
        assertEquals(300.0, s.update(at(400.0), false, 60 * 60_000).accuracyM, 0.1)
    }

    @Test
    fun `moving takes the new estimate`() {
        val s = EstimateSmoother()
        s.update(at(1_000.0), false, 0)
        val moved = CellEstimator.Estimate(18.6, 73.9, 900.0, 1)
        assertEquals(moved, s.update(moved, moving = true, nowMs = 60_000))
    }
}
