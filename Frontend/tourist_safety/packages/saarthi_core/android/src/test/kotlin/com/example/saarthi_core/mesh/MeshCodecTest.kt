package com.example.saarthi_core.mesh

import org.json.JSONObject
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** Kotlin side of the mesh protocol (design D3), held to the vectors the Python codec writes. */
class MeshCodecTest {
    private val vectors = JSONObject(
        javaClass.classLoader!!.getResource("mesh_vectors.json")!!.readText(),
    )

    private fun hex(s: String) = s.chunked(2).map { it.toInt(16).toByte() }.toByteArray()
    private fun ByteArray.hex() = joinToString("") { "%02x".format(it) }
    private fun objects(name: String) = vectors.getJSONArray(name).let { a -> (0 until a.length()).map { a.getJSONObject(it) } }

    private val meshKey = hex("000102030405060708090a0b0c0d0e0f")
    private val releaseKey = hex("101112131415161718191a1b1c1d1e1f")
    private val sid = hex("0a0b0c0d")
    private fun sos(hop: Int = 0): ByteArray {
        val c0 = ReleaseChain.of(releaseKey, sid).c0
        return MeshCodec.encodeSos(meshKey, sid, c0, meshId = 1223476, minutes = 29400123, lat = 18.9219841,
            lon = 72.8346543, kind = MeshCodec.KIND_MEDICAL, batteryPct = 64, hop = hop)
    }

    @Test
    fun encodesVectorExactly() {
        for (v in objects("sos")) {
            val frame = MeshCodec.encodeSos(
                hex(v.getString("mesh_key")), hex(v.getString("sid")), hex(v.getString("c0")),
                meshId = v.getInt("mesh_id"), minutes = v.getLong("minutes"), lat = v.getDouble("lat"),
                lon = v.getDouble("lon"), kind = v.getInt("kind"), batteryPct = v.getInt("battery_pct"), hop = v.getInt("hop"),
            )
            assertEquals(v.getString("frame"), frame.hex())
        }
        for (v in objects("stop")) {
            val frame = MeshCodec.encodeStop(v.getInt("subtype"), hex(v.getString("sid")), hex(v.getString("secret")), v.getInt("hop"))
            assertEquals(v.getString("frame"), frame.hex())
        }
        for (v in objects("chain")) {
            val chain = ReleaseChain.of(hex(v.getString("release_key")), hex(v.getString("sid")))
            assertEquals(listOf(v.getString("s1"), v.getString("s2"), v.getString("s3"), v.getString("c0")),
                listOf(chain.s1.hex(), chain.s2.hex(), chain.s3.hex(), chain.c0.hex()))
        }
    }

    @Test
    fun decodesVector() {
        for (v in objects("sos")) {
            val minutes = v.getLong("minutes")
            val r = MeshCodec.decodeSos(hex(v.getString("frame")), hex(v.getString("mesh_key")), nowMinutes = minutes)
            val decoded = v.getJSONObject("decoded")
            assertContentEquals(hex(v.getString("sid")), r.sid)
            assertContentEquals(hex(v.getString("c0")), r.c0)
            assertEquals(v.getInt("mesh_id"), r.meshId)
            assertEquals(minutes, r.minutes)
            assertEquals(decoded.getDouble("lat"), r.lat, 1e-9)
            assertEquals(decoded.getDouble("lon"), r.lon, 1e-9)
            assertEquals(v.getInt("kind"), r.kind)
            assertEquals(decoded.getInt("battery_pct"), r.batteryPct)
            assertEquals(v.getInt("hop"), r.hop)
        }
        for (v in objects("stop")) {
            val s = MeshCodec.decodeStop(hex(v.getString("frame")))
            assertEquals(v.getInt("subtype"), s.subtype)
            assertContentEquals(hex(v.getString("secret")), s.secret)
            assertEquals(v.getInt("hop"), s.hop)
            assertTrue(ReleaseChain.verify(s.subtype, s.secret, hex(v.getString("c0"))))
        }
        // A relay bumps the hop count; the MIC must still verify.
        assertEquals(7, MeshCodec.decodeSos(MeshCodec.withHop(sos(), 7), meshKey, 29400123).hop)
    }

    @Test
    fun rejectsBadMic() {
        val tampered = sos().also { it[18] = (it[18].toInt() xor 1).toByte() }
        assertFailsWith<MeshException> { MeshCodec.decodeSos(tampered, meshKey, 29400123) }
        assertFailsWith<MeshException> { MeshCodec.decodeSos(sos(), ByteArray(16), 29400123) }
        assertFailsWith<MeshException> { MeshCodec.decodeSos(sos().copyOf(26), meshKey, 29400123) }
        assertFailsWith<MeshException> { MeshCodec.frameType(byteArrayOf(0x12)) }
    }

    @Test
    fun rejectsForgedCancel() {
        val c = ReleaseChain.of(releaseKey, sid)
        assertTrue(ReleaseChain.verify(MeshCodec.STOP_CANCEL, c.s2, c.c0))
        assertFalse(ReleaseChain.verify(MeshCodec.STOP_CANCEL, ByteArray(8), c.c0))
        assertFalse(ReleaseChain.verify(MeshCodec.STOP_CANCEL, c.s1, c.c0), "an ACK secret cannot cancel")
        assertFalse(ReleaseChain.verify(MeshCodec.STOP_CANCEL, c.s2.copyOf(7), c.c0))
        assertFalse(ReleaseChain.verify(9, c.s2, c.c0))
        assertTrue(ReleaseChain.verify(MeshCodec.STOP_ACK, c.s1, c.c0))
        assertTrue(ReleaseChain.verify(MeshCodec.STOP_CANCEL_ACK, c.s3, c.c0))
    }

    @Test
    fun timeWrapReconstruct() {
        val now = 65536L * 3 + 10
        assertEquals(65536L * 2 + 65530, MeshCodec.reconstructMinutes(65530, now))
        assertEquals(65536L * 3 + 12, MeshCodec.reconstructMinutes(12, now), "within the +5 min skew")
    }

    @Test
    fun bundlePacksNineSos() {
        val frames = List(10) { sos(hop = it % 16) }
        val bundle = MeshCodec.encodeBundle(frames)
        assertEquals(0xAB, bundle[0].toInt() and 0xFF)
        assertEquals(9, bundle[1].toInt())
        assertEquals(2 + 9 * 27, bundle.size)
        assertTrue(bundle.size <= MeshCodec.EXTENDED_MAX_PAYLOAD)
        val back = MeshCodec.splitFrames(bundle)
        assertEquals(9, back.size)
        back.forEachIndexed { i, f -> assertContentEquals(frames[i], f) }

        val v = vectors.getJSONArray("bundle").getJSONObject(0)
        val records = v.getJSONArray("records").let { a -> (0 until a.length()).map { hex(a.getString(it)) } }
        assertEquals(v.getString("frame"), MeshCodec.encodeBundle(records).hex())
        assertFailsWith<MeshException> { MeshCodec.splitFrames(MeshCodec.encodeBundle(records).copyOf(30)) }
    }
}
