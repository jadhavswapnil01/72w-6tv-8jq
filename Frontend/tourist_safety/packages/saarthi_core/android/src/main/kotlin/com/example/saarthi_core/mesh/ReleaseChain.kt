package com.example.saarthi_core.mesh

/**
 * The SOS release chain (design D3). Only the owner and the backend know `releaseKey`:
 * s3 = HMAC(releaseKey, "saarthi/release/v1" || sid)[:8], s2 = H(s3)[:8], s1 = H(s2)[:8], c0 = H(s1)[:6].
 * The SOS carries c0. ACK reveals s1, CANCEL reveals s2, CANCEL_ACK reveals s3; anyone can check a
 * revealed secret by hashing it forward to c0, and nobody can go backwards, so a relay cannot forge a stop.
 */
object ReleaseChain {
    class Chain(val s1: ByteArray, val s2: ByteArray, val s3: ByteArray, val c0: ByteArray)

    fun of(releaseKey: ByteArray, sid: ByteArray): Chain {
        val s3 = MeshCrypto.hmac(releaseKey, "saarthi/release/v1".toByteArray() + sid).copyOf(8)
        val s2 = MeshCrypto.sha256(s3).copyOf(8)
        val s1 = MeshCrypto.sha256(s2).copyOf(8)
        return Chain(s1, s2, s3, MeshCrypto.sha256(s1).copyOf(6))
    }

    /** True when [secret] is the chain value a STOP of [subtype] must reveal for the SOS whose commitment is [c0]. */
    fun verify(subtype: Int, secret: ByteArray, c0: ByteArray): Boolean {
        val rounds = when (subtype) {
            MeshCodec.STOP_ACK -> 1
            MeshCodec.STOP_CANCEL -> 2
            MeshCodec.STOP_CANCEL_ACK -> 3
            else -> return false
        }
        if (secret.size != 8 || c0.size != 6) return false
        var value = secret
        repeat(rounds - 1) { value = MeshCrypto.sha256(value).copyOf(8) }
        return MeshCrypto.same(MeshCrypto.sha256(value).copyOf(6), c0)
    }
}
