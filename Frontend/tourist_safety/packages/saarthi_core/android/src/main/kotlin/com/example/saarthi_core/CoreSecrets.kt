package com.example.saarthi_core

import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Log
import java.security.KeyStore
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * AES-256-GCM with a key that lives in the Android Keystore and never leaves it. Secrets stored
 * in SharedPreferences (session token, mesh keys, release key) are "v1:" + base64(iv || ciphertext).
 * A copy of the prefs file on another device (or after a restore) cannot be decrypted: [open]
 * returns null and the app behaves as signed out.
 *
 * Used directly instead of androidx.security:security-crypto, which Google deprecated.
 */
internal object CoreSecrets {
    private const val ALIAS = "saarthi_core_secrets_v1"
    private const val PREFIX = "v1:"
    private const val TAG = "CoreSecrets"
    private const val IV_BYTES = 12

    fun isSealed(value: String): Boolean = value.startsWith(PREFIX)

    @Synchronized
    fun seal(plain: String): String = try {
        sealOnce(plain)
    } catch (e: Exception) {
        // A broken key entry (seen on some OEM builds): recreate it once and retry.
        Log.w(TAG, "seal failed, recreating key", e)
        resetKey()
        sealOnce(plain)
    }

    @Synchronized
    fun open(sealed: String): String? = try {
        val raw = Base64.getDecoder().decode(sealed.removePrefix(PREFIX))
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, raw, 0, IV_BYTES))
        String(cipher.doFinal(raw, IV_BYTES, raw.size - IV_BYTES), Charsets.UTF_8)
    } catch (e: Exception) {
        Log.w(TAG, "cannot open secret (key lost, or data came from another device)")
        null
    }

    private fun sealOnce(plain: String): String {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val ct = cipher.doFinal(plain.toByteArray(Charsets.UTF_8))
        return PREFIX + Base64.getEncoder().encodeToString(cipher.iv + ct)
    }

    private fun key(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return gen.generateKey()
    }

    private fun resetKey() {
        runCatching { KeyStore.getInstance("AndroidKeyStore").apply { load(null) }.deleteEntry(ALIAS) }
    }
}
