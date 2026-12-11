package com.example.saarthi_core.mesh

import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import org.json.JSONObject
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Advertising plan, scan throttle, relay upload format and alert text. */
class MeshRadioTest {
    private val beacon = AdSlot(byteArrayOf(0xA8.toByte(), 1), AdPhy.LEGACY, RadioMode.LOW_POWER, connectable = true)

    @Test
    fun `the chat beacon takes a spare set and never one an SOS needs`() {
        val caps = AdCaps(extended = true, coded = true, maxSets = 4)
        val withBeacon = AdPlanner.planWithBeacon(ads(40), caps, rotation = 0, beacon = beacon)
        assertEquals(4, withBeacon.size, "never more sets than the phone has")
        assertTrue(withBeacon.last().connectable)
        assertEquals(1, withBeacon.count { it.connectable })

        assertEquals(listOf(true), AdPlanner.planWithBeacon(emptyList(), caps, 0, beacon).map { it.connectable },
            "no SOS: only the beacon")
        val oneSet = AdCaps(extended = false, coded = false, maxSets = 1)
        assertTrue(AdPlanner.planWithBeacon(ads(2), oneSet, 0, beacon).none { it.connectable },
            "one set and an SOS to carry: the SOS keeps it")
        assertEquals(AdPlanner.plan(ads(3), caps, 2).size, AdPlanner.planWithBeacon(ads(3), caps, 2, null).size)
    }

    private fun sosFrame(n: Int, hop: Int = 0) = MeshCodec.encodeSos(ByteArray(16), byteArrayOf(0, 0, 0, n.toByte()),
        ByteArray(6), 300, 1000, 18.5, 73.8, 0, 50, hop)

    private fun ads(count: Int, mode: RadioMode = RadioMode.BALANCED) = List(count) { AdRecord(sosFrame(it), mode) }

    @Test
    fun oneRecordGoesOutLegacyAndOnCodedPhyWhenSupported() {
        val plan = AdPlanner.plan(ads(1), AdCaps(extended = true, coded = true, maxSets = 4), rotation = 0)
        assertEquals(listOf(AdPhy.LEGACY, AdPhy.CODED), plan.map { it.phy })
        assertContentEquals(sosFrame(0), plan[0].payload)
        assertEquals(listOf(sosFrame(0).toList()), MeshCodec.splitFrames(plan[1].payload).map { it.toList() })
        assertTrue(AdPlanner.plan(emptyList(), AdCaps(true, true, 4), 0).isEmpty())
    }

    @Test
    fun manyRecordsFillBundlesOfNineAndRotate() {
        val caps = AdCaps(extended = true, coded = true, maxSets = 4)
        val first = AdPlanner.plan(ads(40), caps, rotation = 0)
        assertEquals(4, first.size)
        assertEquals(AdPhy.LEGACY, first[0].phy)
        val extended = first.drop(1)
        assertTrue(extended.all { it.payload.size <= MeshCodec.EXTENDED_MAX_PAYLOAD })
        assertEquals(9, MeshCodec.splitFrames(extended.first { it.phy == AdPhy.CODED }.payload).size)
        val next = AdPlanner.plan(ads(40), caps, rotation = 1)
        assertFalse(first[0].payload.contentEquals(next[0].payload), "the legacy set rotates through the records")
        val heard = (0 until 5).flatMap { r -> AdPlanner.plan(ads(40), caps, r).drop(1).flatMap { MeshCodec.splitFrames(it.payload) } }
        assertEquals(40, heard.map { it.toList() }.toSet().size, "every record goes out within a few rotations")
    }

    @Test
    fun withoutExtendedAdvertisingOnlyTheLegacySetRotates() {
        val plan = AdPlanner.plan(ads(3), AdCaps(extended = false, coded = false, maxSets = 4), rotation = 4)
        assertEquals(1, plan.size)
        assertContentEquals(sosFrame(1), plan[0].payload)
    }

    @Test
    fun aSetTakesItsMostUrgentRecordsMode() {
        val records = listOf(AdRecord(sosFrame(0), RadioMode.LOW_LATENCY)) + ads(3, RadioMode.LOW_POWER)
        val plan = AdPlanner.plan(records, AdCaps(extended = true, coded = false, maxSets = 2), rotation = 0)
        assertEquals(RadioMode.LOW_LATENCY, plan[0].mode)
        assertEquals(RadioMode.LOW_LATENCY, plan[1].mode)
    }

    @Test
    fun scanRestartsAreThrottledToFourPer30Seconds() {
        val throttle = ScanThrottle()
        repeat(4) { assertTrue(throttle.tryRestart(nowMs = 1_000L + it)) }
        assertFalse(throttle.tryRestart(nowMs = 2_000))
        assertTrue(throttle.tryRestart(nowMs = 31_001))
    }

    @Test
    fun relayRequestAndResponse() {
        val at = LocationEstimate(18.5, 73.8, 900.0, EstimateSource.CELL, 1L)
        val body = JSONObject(RelayUploader.body(listOf(byteArrayOf(1, 2, 3)), at))
        assertEquals("AQID", body.getJSONArray("packets").getString(0))
        assertEquals(18.5, body.getDouble("relay_lat"))
        assertFalse(JSONObject(RelayUploader.body(listOf(byteArrayOf(1)), null)).has("relay_lat"))

        val results = RelayUploader.parse("""{"results":[{"index":0,"status":"accepted","stop":"qgE="},{"index":1,"status":"unknown","stop":null}]}""")!!
        assertEquals(listOf("accepted", "unknown"), results.map { it.status })
        assertContentEquals(byteArrayOf(0xAA.toByte(), 1), results[0].stop)
        assertNull(results[1].stop)
        assertNull(RelayUploader.parse("<html>"))
    }

    @Test
    fun strangersStayAnonymousAndGroupMembersAreNamed() {
        assertEquals("Within about 10 m", MeshText.distance(rssi = -55))
        assertEquals("Within about 30 m", MeshText.distance(rssi = -78))
        assertEquals("Nearby", MeshText.distance(rssi = -95))
        assertEquals("Nearby", MeshText.distance(rssi = null))

        val stranger = MeshText.alert(name = null, kind = null, rssi = -55, metres = null)
        assertEquals("Someone nearby needs help", stranger.title)
        assertTrue(stranger.body.startsWith("Within about 10 m"))

        val friend = MeshText.alert(name = "Asha", kind = MeshCodec.KIND_MEDICAL, rssi = -90, metres = 420.0)
        assertEquals("Asha needs help", friend.title)
        assertEquals("Medical emergency, 420 m away", friend.body)
        assertEquals("Medical emergency, 1.3 km away", MeshText.alert("Asha", MeshCodec.KIND_MEDICAL, null, 1260.0).body)
        val all = listOf(stranger, friend, MeshText.cancelled("Asha"), MeshText.cancelled(null))
        assertTrue(all.flatMap { listOf(it.title, it.body) }.none { s -> s.codePoints().anyMatch { it > 0x2000 } }, "plain text, no emojis")
    }
}
