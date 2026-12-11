package com.example.saarthi_core.mesh

import com.example.saarthi_core.MeshSessionState
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** What the app is told about the SOS this phone carries. */
class MeshInfoTest {
    private fun record(meshId: Int) = SosRecord(ByteArray(4), ByteArray(6), meshId, 100, 18.5, 73.8, MeshCodec.KIND_MEDICAL, 80, 2)

    private fun session(sid: String, meshId: Int, own: Boolean = false, readable: Boolean = false, firstSeenMs: Long = 1_000,
                        state: SessionState = SessionState.ACTIVE) =
        SosSession(sid, ByteArray(27), ByteArray(6), meshId, minutes = 100, hop = 2, own = own, state = state,
            firstSeenMs = firstSeenMs, lastHeardMs = 5_000, stateSinceMs = 0, rssi = -70,
            record = if (readable || own) record(meshId) else null, stop = null, uploaded = false, relaying = true)

    private fun radio() = RadioSnapshot(
        bluetoothOn = true, bleSupported = true, scanPermitted = true, advertisePermitted = true,
        advertising = true, advertiseFailed = false, serviceRunning = true, blockedReason = null,
    )

    @Test
    fun strangersStayAnonymousGroupMembersAreNamedAndTheOwnSosComesFirst() {
        val peers = mapOf(200 to MeshPeer(200, ByteArray(16), "t-asha", "Asha"))
        val sessions = listOf(
            session("0000000a", 300, firstSeenMs = 9_000),
            session("0000000b", 200, readable = true, state = SessionState.CANCEL_ACKED),
            session("0000000c", 100, own = true, state = SessionState.ACKED),
        )
        val info = MeshInfoMapper.info(sessions, peers, hasIdentity = true, scanning = true, radio = radio())
        assertTrue(info.hasIdentity && info.scanning)
        assertEquals(listOf("0000000c", "0000000b", "0000000a"), info.sessions.map { it.sid })

        val (own, friend, stranger) = info.sessions
        assertTrue(own.own)
        assertEquals(MeshSessionState.ACKED, own.state)
        assertEquals(18.5, own.lat)

        assertEquals("Asha", friend.name)
        assertEquals("t-asha", friend.touristId)
        assertEquals(MeshSessionState.CANCEL_ACKED, friend.state)
        assertEquals(1L, friend.kind)
        assertEquals(80L, friend.batteryPct)
        assertEquals(73.8, friend.lon)

        assertNull(stranger.name)
        assertNull(stranger.touristId)
        assertNull(stranger.lat)
        assertNull(stranger.kind)
        assertNull(stranger.batteryPct)
        assertEquals(-70L, stranger.rssi)
        assertEquals(2L, stranger.hop)
        assertEquals(100 * 60_000L, stranger.sentAtMs)
        assertEquals(5_000L, stranger.lastHeardMs)
    }

    @Test
    fun aMemberWhoLeftTheGroupIsNoLongerNamed() {
        val info = MeshInfoMapper.info(listOf(session("0000000b", 200, readable = true)), emptyMap(), hasIdentity = false, scanning = false, radio = radio())
        assertNull(info.sessions.single().name)
        assertEquals(18.5, info.sessions.single().lat)
    }
}
