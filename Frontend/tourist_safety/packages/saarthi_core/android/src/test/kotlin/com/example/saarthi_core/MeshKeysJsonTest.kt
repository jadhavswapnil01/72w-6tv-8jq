package com.example.saarthi_core

import com.example.saarthi_core.mesh.MeshIdentity
import com.example.saarthi_core.mesh.MeshPeer
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

class MeshKeysJsonTest {
    @Test
    fun keysSurviveStorageAndBrokenValuesReadAsNoKeys() {
        val id = MeshIdentity(4097, ByteArray(16) { it.toByte() }, ByteArray(32) { (it * 3).toByte() })
        val back = MeshKeysJson.identity(MeshKeysJson.identity(id))!!
        assertEquals(4097, back.meshId)
        assertContentEquals(id.meshKey, back.meshKey)
        assertContentEquals(id.releaseKey, back.releaseKey)

        val peers = listOf(MeshPeer(12, ByteArray(16) { 7 }, "T-1", "Asha"), MeshPeer(13, ByteArray(16) { 9 }, "T-2", "Ravi"))
        val read = MeshKeysJson.peers(MeshKeysJson.peers(peers))
        assertEquals(listOf(12, 13), read.map { it.meshId })
        assertEquals(listOf("T-1" to "Asha", "T-2" to "Ravi"), read.map { it.touristId to it.name })
        assertContentEquals(peers[1].meshKey, read[1].meshKey)

        assertNull(MeshKeysJson.identity(null))
        assertNull(MeshKeysJson.identity("{\"meshId\":1}"))
        assertNull(MeshKeysJson.identity("{\"meshId\":1,\"meshKey\":\"%%%\",\"releaseKey\":\"AA==\"}"))
        assertTrue(MeshKeysJson.peers("not json").isEmpty())
    }
}
