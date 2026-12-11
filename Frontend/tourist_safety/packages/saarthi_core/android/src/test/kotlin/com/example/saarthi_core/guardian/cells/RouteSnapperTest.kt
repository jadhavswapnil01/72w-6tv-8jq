package com.example.saarthi_core.guardian.cells

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class RouteSnapperTest {
    // A straight leg due north, 1 degree (about 111 km).
    private val line = listOf(LatLon(18.0, 73.8), LatLon(18.5, 73.8), LatLon(19.0, 73.8))
    private fun snapper() = RouteSnapper("Pune", "Nashik", line)

    @Test
    fun `point within accuracy snaps onto the line`() {
        val s = snapper().snap(18.25, 73.81, 1500.0, 0)
        assertNotNull(s)
        assertEquals(73.8, s.lon, 1e-6)
        assertEquals(27.8, s.kmFromStart, 1.0)
    }

    @Test
    fun `point outside the corridor is not snapped`() = assertNull(snapper().snap(18.25, 74.3, 500.0, 0))

    @Test
    fun `progress never goes backwards`() {
        val r = snapper()
        val first = r.snap(18.5, 73.8, 500.0, 0)!!
        val back = r.snap(18.45, 73.8, 500.0, 60_000)!!
        assertTrue(back.kmFromStart >= first.kmFromStart - 0.2 - 1e-6)
    }

    @Test
    fun `label format`() = assertEquals("Between Pune and Nashik · about 28 km from Pune", snapper().snap(18.25, 73.8, 500.0, 0)!!.label)

    @Test
    fun `encoded polyline decodes`() {
        val pts = RouteSnapper.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@") // the format's published example
        assertEquals(3, pts.size)
        assertEquals(38.5, pts[0].lat, 1e-5)
        assertEquals(-120.2, pts[0].lon, 1e-5)
    }
}
