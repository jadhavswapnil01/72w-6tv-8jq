package com.example.saarthi_core.fences

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class FenceModelTest {
    // A square around (11.410, 76.700), about 600 m a side, encoded as the server sends it (shapes.encode_polyline).
    private val square = encode(listOf(11.407 to 76.697, 11.407 to 76.703, 11.413 to 76.703, 11.413 to 76.697, 11.407 to 76.697))

    private fun json(schedule: String, hourly: String = "null", validUntil: String = "2026-12-18T00:00:00+00:00") = """
        {"fences":[{"id":"z7","zone_id":7,"lat":11.41,"lng":76.7,"radius_m":430,"kind":"checking","level":"avoid",
          "title":"Protest march","advice":"Use Upper Bazaar Road.","category_label":"Protest",
          "schedule":$schedule,"hourly":$hourly,"valid_until":"$validUntil","rings":[["$square"]]}],
         "refresh":{"lat":11.41,"lng":76.7,"radius_m":5000}}
    """.trimIndent()

    private val noon = FenceModel.millis("2026-12-17T12:00:00+05:30")!!

    @Test
    fun `arrival and place fences keep their type, ids and text`() {
        val set = FenceModel.parse(
            """
            {"fences":[
              {"id":"a4","type":"arrival","city_id":4,"title":"Welcome to Ooty","body":"Getting around.","lat":11.41,"lng":76.7,"radius_m":12000},
              {"id":"p12","type":"place","place_id":12,"city_id":4,"title":"Botanical Garden","body":"Watch out: fake guides","lat":11.42,"lng":76.71,"radius_m":250}
            ],"refresh":{"lat":11.41,"lng":76.7,"radius_m":2400}}
            """.trimIndent(),
        )!!
        val (arrival, place) = set.fences
        assertEquals(Fence.TYPE_ARRIVAL, arrival.type)
        assertEquals(4L, arrival.cityId)
        assertEquals("Getting around.", arrival.body)
        assertEquals(Fence.TYPE_PLACE, place.type)
        assertEquals(12L, place.placeId)
        assertEquals(0L, place.zoneId)
        // Zone fences from the server without a type stay zones.
        assertEquals(Fence.TYPE_ZONE, FenceModel.parse(json("[]"))!!.fences.single().type)
    }

    @Test
    fun `place tips stay quiet at night, within 3 a day and once a week per place`() {
        assertTrue(FenceModel.tipAllowed(noon, toldToday = 0, lastForPlaceMs = null))
        assertFalse(FenceModel.tipAllowed(noon, toldToday = 3, lastForPlaceMs = null))
        assertFalse(FenceModel.tipAllowed(noon, toldToday = 0, lastForPlaceMs = noon - 2 * 86_400_000L))
        assertTrue(FenceModel.tipAllowed(noon, toldToday = 0, lastForPlaceMs = noon - 8 * 86_400_000L))
        val late = FenceModel.millis("2026-12-17T22:00:00+05:30")!!
        val early = FenceModel.millis("2026-12-18T06:30:00+05:30")!!
        assertFalse(FenceModel.tipAllowed(late, toldToday = 0, lastForPlaceMs = null))
        assertFalse(FenceModel.tipAllowed(early, toldToday = 0, lastForPlaceMs = null))
    }

    @Test
    fun `in force only during its schedule`() {
        val f = FenceModel.parse(json("""[{"from":"2026-12-17T11:00:00+05:30","to":"2026-12-17T13:00:00+05:30","level":"avoid"}]"""))!!.fences.single()
        assertEquals("avoid", FenceModel.levelAt(f, noon))
        assertNull(FenceModel.levelAt(f, noon + 2 * 3_600_000L))
        assertNull(FenceModel.levelAt(f, noon - 2 * 3_600_000L))
    }

    @Test
    fun `an hourly pattern follows India time until the zone expires`() {
        val hourly = (0 until 24).joinToString(",", "[", "]") { if (it >= 21) "\"caution\"" else "null" }
        val f = FenceModel.parse(json("[]", hourly))!!.fences.single()
        assertNull(FenceModel.levelAt(f, noon))
        assertEquals("caution", FenceModel.levelAt(f, FenceModel.millis("2026-12-17T22:00:00+05:30")!!))
        assertNull(FenceModel.levelAt(f, FenceModel.millis("2026-12-18T22:00:00+05:30")!!))
    }

    @Test
    fun `warns inside the real shape, not in the circle's corners, unless the fix is rough`() {
        val f = FenceModel.parse(json("""[{"from":"2026-12-17T11:00:00+05:30","to":"2026-12-17T13:00:00+05:30","level":"avoid"}]"""))!!.fences.single()
        assertNotNull(FenceModel.warnLevel(f, noon, 11.410, 76.700, 20f))
        assertNull(FenceModel.warnLevel(f, noon, 11.4135, 76.7035, 20f))
        assertNotNull(FenceModel.warnLevel(f, noon, 11.4135, 76.7035, 300f))
        assertTrue(FenceModel.body(f).endsWith("Not confirmed yet."))
        assertEquals("Avoid: Protest march", FenceModel.title(f, "avoid"))
    }

    @Test
    fun `decodes what the server encodes`() {
        val pts = FenceModel.decode(square)
        assertEquals(5, pts.size)
        assertEquals(11.407, pts[0][0], 1e-6)
        assertEquals(76.703, pts[1][1], 1e-6)
        assertFalse(FenceModel.inRing(pts, 11.42, 76.70))
    }

    private fun encode(points: List<Pair<Double, Double>>): String {
        val out = StringBuilder()
        var pLat = 0
        var pLon = 0
        for ((lat, lon) in points) {
            val iLat = Math.round(lat * 1e5).toInt()
            val iLon = Math.round(lon * 1e5).toInt()
            for (d in intArrayOf(iLat - pLat, iLon - pLon)) {
                var v = if (d < 0) (d shl 1).inv() else d shl 1
                while (v >= 0x20) {
                    out.append(((0x20 or (v and 0x1f)) + 63).toChar())
                    v = v shr 5
                }
                out.append((v + 63).toChar())
            }
            pLat = iLat
            pLon = iLon
        }
        return out.toString()
    }
}
