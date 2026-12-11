package com.example.saarthi_core.mesh

import kotlin.math.round

class MeshException(message: String) : Exception(message)

class SosRecord(
    val sid: ByteArray,
    val c0: ByteArray,
    val meshId: Int,
    val minutes: Long,
    val lat: Double,
    val lon: Double,
    val kind: Int,
    val batteryPct: Int,
    val hop: Int,
)

class StopRecord(val subtype: Int, val sid: ByteArray, val secret: ByteArray, val hop: Int)

/**
 * Saarthi mesh protocol v1 (design D3), byte for byte the same as `Backend/server/mesh/codec.py`
 * (both are tested against `mesh_vectors.json`).
 *
 * Frame byte 0 is magic 0b10101 (high 5 bits) | type (low 3 bits).
 * - SOS (27 B, fits a legacy advertisement): `[0] 0xA9 [1] hop<<4|ver [2..5] sid [6..11] c0
 *   [12..14] meshId [15..16] minutes mod 65536 [17..23] AES-CTR(lat24, lon24, kind<<4|battery4) [24..26] MIC`.
 * - STOP (14 B): `[0] 0xAA [1] hop<<4|subtype [2..5] sid [6..13] chain secret`.
 * - BUNDLE (extended advertising): `[0] 0xAB [1] count` then records back to back.
 */
object MeshCodec {
    const val MAGIC = 0xA8
    const val TYPE_BEACON = 0
    const val TYPE_SOS = 1
    const val TYPE_STOP = 2
    const val TYPE_BUNDLE = 3
    const val VERSION = 1
    const val SOS_LEN = 27
    const val STOP_LEN = 14
    const val EXTENDED_MAX_PAYLOAD = 245
    const val MAX_HOPS = 15

    const val STOP_ACK = 1
    const val STOP_CANCEL = 2
    const val STOP_CANCEL_ACK = 3

    const val KIND_GENERAL = 0
    const val KIND_MEDICAL = 1
    const val KIND_ACCIDENT = 2
    const val KIND_HARASSMENT = 3
    const val KIND_LOST = 4
    const val KIND_FIRE = 5
    const val KIND_DISASTER = 6

    private const val Q24 = (1 shl 24) - 1

    fun frameType(frame: ByteArray): Int {
        if (frame.isEmpty() || (frame[0].toInt() and 0xF8) != MAGIC) throw MeshException("not a Saarthi mesh frame")
        return frame[0].toInt() and 0x07
    }

    // kotlin.math.round ties to even, like Python's round(), so frames match the backend's exactly.
    fun quantize(lat: Double, lon: Double): Pair<Int, Int> =
        round((lat.coerceIn(-90.0, 90.0) + 90) / 180 * Q24).toInt() to
            round((lon.coerceIn(-180.0, 180.0) + 180) / 360 * Q24).toInt()

    fun encodeSos(
        meshKey: ByteArray,
        sid: ByteArray,
        c0: ByteArray,
        meshId: Int,
        minutes: Long,
        lat: Double,
        lon: Double,
        kind: Int = KIND_GENERAL,
        batteryPct: Int = 100,
        hop: Int = 0,
    ): ByteArray {
        if (sid.size != 4 || c0.size != 6 || meshId !in 0..Q24) throw MeshException("bad sid / c0 / meshId")
        val (lat24, lon24) = quantize(lat, lon)
        val battery4 = round(batteryPct.coerceIn(0, 100) / 100.0 * 15).toInt()
        val plain = int24(lat24) + int24(lon24) + byteArrayOf((((kind and 0x0F) shl 4) or battery4).toByte())
        val minutes16 = byteArrayOf(((minutes shr 8) and 0xFF).toByte(), (minutes and 0xFF).toByte())
        val meshId3 = int24(meshId)
        val header = byteArrayOf((MAGIC or TYPE_SOS).toByte(), (((hop and 0x0F) shl 4) or VERSION).toByte()) +
            sid + c0 + meshId3 + minutes16
        val (encKey, macKey) = MeshCrypto.keys(meshKey)
        val ciphertext = MeshCrypto.aesCtr(encKey, iv(sid, minutes16, meshId3, TYPE_SOS), plain)
        return header + ciphertext + mic(macKey, header, ciphertext)
    }

    /** The sender's clear-text mesh id: which key to try before decrypting. */
    fun sosMeshId(frame: ByteArray): Int {
        if (frame.size != SOS_LEN || frameType(frame) != TYPE_SOS) throw MeshException("not an SOS frame")
        return uint(frame, 12, 3).toInt()
    }

    fun decodeSos(frame: ByteArray, meshKey: ByteArray, nowMinutes: Long): SosRecord {
        val meshId = sosMeshId(frame)
        if ((frame[1].toInt() and 0x0F) != VERSION) throw MeshException("unsupported version")
        val header = frame.copyOfRange(0, 17)
        val ciphertext = frame.copyOfRange(17, 24)
        val (encKey, macKey) = MeshCrypto.keys(meshKey)
        if (!MeshCrypto.same(mic(macKey, header, ciphertext), frame.copyOfRange(24, 27))) throw MeshException("bad MIC")
        val sid = frame.copyOfRange(2, 6)
        val minutes16 = frame.copyOfRange(15, 17)
        val plain = MeshCrypto.aesCtr(encKey, iv(sid, minutes16, frame.copyOfRange(12, 15), TYPE_SOS), ciphertext)
        return SosRecord(
            sid = sid,
            c0 = frame.copyOfRange(6, 12),
            meshId = meshId,
            minutes = reconstructMinutes(uint(minutes16, 0, 2).toInt(), nowMinutes),
            lat = uint(plain, 0, 3).toDouble() / Q24 * 180 - 90,
            lon = uint(plain, 3, 3).toDouble() / Q24 * 360 - 180,
            kind = (plain[6].toInt() and 0xFF) shr 4,
            batteryPct = round((plain[6].toInt() and 0x0F) / 15.0 * 100).toInt(),
            hop = (frame[1].toInt() and 0xFF) shr 4,
        )
    }

    /** A copy of an SOS or STOP record with its hop count set (the MIC leaves the hop out). */
    fun withHop(frame: ByteArray, hop: Int): ByteArray = frame.copyOf().also {
        it[1] = (((hop.coerceIn(0, MAX_HOPS)) shl 4) or (it[1].toInt() and 0x0F)).toByte()
    }

    fun hopOf(frame: ByteArray): Int = (frame[1].toInt() and 0xFF) shr 4

    /** Largest t <= now + skew with t mod 65536 == minutes16. */
    fun reconstructMinutes(minutes16: Int, nowMinutes: Long, skew: Int = 5): Long {
        val limit = nowMinutes + skew
        return limit - Math.floorMod(limit - minutes16, 65536L)
    }

    fun encodeStop(subtype: Int, sid: ByteArray, secret: ByteArray, hop: Int = 0): ByteArray {
        if (subtype !in STOP_ACK..STOP_CANCEL_ACK || sid.size != 4 || secret.size != 8) throw MeshException("bad stop record")
        return byteArrayOf((MAGIC or TYPE_STOP).toByte(), (((hop and 0x0F) shl 4) or subtype).toByte()) + sid + secret
    }

    fun decodeStop(frame: ByteArray): StopRecord {
        if (frame.size != STOP_LEN || frameType(frame) != TYPE_STOP) throw MeshException("not a STOP frame")
        val subtype = frame[1].toInt() and 0x0F
        if (subtype !in STOP_ACK..STOP_CANCEL_ACK) throw MeshException("unknown STOP subtype")
        return StopRecord(subtype, frame.copyOfRange(2, 6), frame.copyOfRange(6, 14), (frame[1].toInt() and 0xFF) shr 4)
    }

    /** Packs as many [records] as fit in [maxPayload] (9 SOS records in one extended advertising set). */
    fun encodeBundle(records: List<ByteArray>, maxPayload: Int = EXTENDED_MAX_PAYLOAD): ByteArray {
        val out = java.io.ByteArrayOutputStream()
        out.write(MAGIC or TYPE_BUNDLE)
        out.write(0)
        var count = 0
        for (r in records) {
            if (out.size() + r.size > maxPayload || count == 255) break
            out.write(r)
            count++
        }
        return out.toByteArray().also { it[1] = count.toByte() }
    }

    fun splitBundle(bundle: ByteArray): List<ByteArray> {
        if (frameType(bundle) != TYPE_BUNDLE || bundle.size < 2) throw MeshException("not a BUNDLE frame")
        val records = ArrayList<ByteArray>()
        var i = 2
        repeat(bundle[1].toInt() and 0xFF) {
            if (i >= bundle.size) throw MeshException("corrupt bundle")
            val size = when (frameType(bundle.copyOfRange(i, i + 1))) {
                TYPE_SOS -> SOS_LEN
                TYPE_STOP -> STOP_LEN
                else -> throw MeshException("corrupt bundle")
            }
            if (i + size > bundle.size) throw MeshException("corrupt bundle")
            records += bundle.copyOfRange(i, i + size)
            i += size
        }
        return records
    }

    /** A manufacturer-data payload is either one record or a bundle of records. */
    fun splitFrames(payload: ByteArray): List<ByteArray> =
        if (frameType(payload) == TYPE_BUNDLE) splitBundle(payload) else listOf(payload)

    private fun iv(sid: ByteArray, minutes16: ByteArray, meshId3: ByteArray, type: Int) =
        sid + minutes16 + meshId3 + byteArrayOf(type.toByte()) + ByteArray(6)

    private fun mic(macKey: ByteArray, header: ByteArray, ciphertext: ByteArray): ByteArray {
        val aad = header.copyOf()
        aad[1] = (aad[1].toInt() and 0x0F).toByte()
        return MeshCrypto.hmac(macKey, aad + ciphertext).copyOf(3)
    }

    private fun int24(v: Int) = byteArrayOf((v shr 16).toByte(), (v shr 8).toByte(), v.toByte())

    private fun uint(b: ByteArray, from: Int, len: Int): Long {
        var v = 0L
        for (i in from until from + len) v = (v shl 8) or (b[i].toLong() and 0xFF)
        return v
    }
}
