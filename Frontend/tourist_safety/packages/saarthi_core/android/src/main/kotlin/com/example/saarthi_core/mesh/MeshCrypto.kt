package com.example.saarthi_core.mesh

import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** The primitives behind mesh protocol v1 (design D3): HMAC-SHA256, SHA-256 and AES-128-CTR. */
internal object MeshCrypto {
    fun hmac(key: ByteArray, data: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec(key, "HmacSHA256"))
            doFinal(data)
        }

    fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)

    fun aesCtr(key: ByteArray, iv: ByteArray, data: ByteArray): ByteArray =
        Cipher.getInstance("AES/CTR/NoPadding").run {
            init(Cipher.ENCRYPT_MODE, SecretKeySpec(key, "AES"), IvParameterSpec(iv))
            doFinal(data)
        }

    /** Per-sender keys derived from the 16-byte mesh key: (encKey 16 B, macKey 32 B). */
    fun keys(meshKey: ByteArray): Pair<ByteArray, ByteArray> =
        hmac(meshKey, "saarthi/enc/v1".toByteArray()).copyOf(16) to hmac(meshKey, "saarthi/mac/v1".toByteArray())

    /** Constant-time comparison, so a forger learns nothing from timing. */
    fun same(a: ByteArray, b: ByteArray): Boolean = MessageDigest.isEqual(a, b)
}
