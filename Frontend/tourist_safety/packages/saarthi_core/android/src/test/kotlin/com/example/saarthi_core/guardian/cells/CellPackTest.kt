package com.example.saarthi_core.guardian.cells

import kotlin.math.abs
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class GeohashTest {
    @Test
    fun knownVector() = assertEquals("u4pr", Geohash.encode(57.64911, 10.40744, 4))

    @Test
    fun neighboursAreEightAndAdjacent() {
        val n = Geohash.neighbours("tek9")
        assertEquals(8, n.size)
        assertEquals(8, n.toSet().size)
        val b = Geohash.bounds("tek9")
        val w = b[3] - b[2]
        val h = b[1] - b[0]
        for (t in n) {
            val nb = Geohash.bounds(t)
            assertTrue(abs((nb[2] + nb[3]) / 2 - (b[2] + b[3]) / 2) < 2 * w)
            assertTrue(abs((nb[0] + nb[1]) / 2 - (b[0] + b[1]) / 2) < 2 * h)
        }
    }
}

class CellPackTest {
    private val fixture = javaClass.classLoader!!.getResourceAsStream("pack_fixture.bin")!!.readBytes()

    @Test
    fun parseMatchesTheServerLayout() {
        val p = CellPack.parse(fixture)
        assertEquals("tek9", p.tile)
        assertEquals(3, p.version)
        assertEquals(3, p.cells.size) // two towers and a tracking-area centroid
        assertEquals(CellPack.key64("lte:404:22:65010:63461449"), p.cells[0].key64)
        assertEquals(18.5204, p.cells[0].lat, 1e-6)
        assertEquals(1200.0, p.cells[0].radiusM)
        assertEquals(Locality("Shivajinagar", "Pune", 18.53, 73.85, 5000), p.localities.single())
    }

    @Test
    fun key64MatchesServer() = assertEquals(4007759101856983285L, CellPack.key64("lte:404:22:65010:63461449"))

    @Test
    fun wantedIsCurrentPlusEightPlusTrips() {
        val w = PackSync.wanted("tek9", listOf("u4pr", "tek9"))
        assertEquals(1 + 8 + 1, w.size)
        assertTrue("u4pr" in w && "tek9" in w)
    }

    @Test
    fun staleAfterThirtyDays() {
        assertTrue(PackSync.stale(31L * 24 * 3600 * 1000))
        assertTrue(!PackSync.stale(29L * 24 * 3600 * 1000))
    }
}
