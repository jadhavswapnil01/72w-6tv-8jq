package com.example.saarthi_core.mesh

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The node lifecycle of design D3, without radios. */
class MeshEngineTest {
    private var nowMs = 29_400_123L * 60_000
    private val engine = MeshEngine(now = { nowMs })

    private val myKey = ByteArray(16) { 1 }
    private val myRelease = ByteArray(16) { 2 }
    private val friendKey = ByteArray(16) { 3 }
    private val friendRelease = ByteArray(16) { 4 }
    private val strangerKey = ByteArray(16) { 5 }
    private val strangerRelease = ByteArray(16) { 6 }

    init {
        engine.identity = MeshIdentity(meshId = 100, meshKey = myKey, releaseKey = myRelease)
        engine.peers = mapOf(200 to MeshPeer(200, friendKey, "t-friend", "Asha"))
    }

    private fun sid(n: Int) = byteArrayOf(0, 0, (n shr 8).toByte(), n.toByte())
    private fun hexOf(b: ByteArray) = b.joinToString("") { "%02x".format(it) }

    private fun sos(n: Int, meshId: Int = 300, key: ByteArray = strangerKey, release: ByteArray = strangerRelease,
                    hop: Int = 0, minutes: Long = nowMs / 60_000): ByteArray =
        MeshCodec.encodeSos(key, sid(n), ReleaseChain.of(release, sid(n)).c0, meshId, minutes, 18.52, 73.85,
            MeshCodec.KIND_MEDICAL, 80, hop)

    private fun stop(n: Int, subtype: Int, release: ByteArray = strangerRelease, hop: Int = 0): ByteArray {
        val c = ReleaseChain.of(release, sid(n))
        val secret = when (subtype) { MeshCodec.STOP_ACK -> c.s1; MeshCodec.STOP_CANCEL -> c.s2; else -> c.s3 }
        return MeshCodec.encodeStop(subtype, sid(n), secret, hop)
    }

    private fun session(n: Int) = engine.session(hexOf(sid(n)))
    private fun advertised() = engine.advertised(offline = true).map { it.frame }

    @Test
    fun newSosIsStoredRelayedOneHopFurtherAndQueuedForUpload() {
        engine.onPayload(sos(1, hop = 2), rssi = -70)
        val s = assertNotNull(session(1))
        assertEquals(SessionState.ACTIVE, s.state)
        assertNull(s.record, "a stranger's SOS cannot be read")
        assertEquals(listOf(3), advertised().map { MeshCodec.hopOf(it) })
        assertEquals(RadioMode.BALANCED, engine.advertised(offline = true).single().mode)
        assertContentEquals(sos(1, hop = 2), engine.pendingUploads().single())
    }

    @Test
    fun sosAtTheHopLimitIsKeptAndUploadedButNotRelayed() {
        engine.onPayload(sos(1, hop = MeshCodec.MAX_HOPS), rssi = -70)
        assertNotNull(session(1))
        assertTrue(advertised().isEmpty())
        assertEquals(1, engine.pendingUploads().size)
    }

    @Test
    fun groupMembersSosIsDecodedAndForgedOnesAreDropped() {
        engine.onPayload(sos(1, meshId = 200, key = friendKey, release = friendRelease), rssi = -60)
        assertEquals(MeshCodec.KIND_MEDICAL, assertNotNull(session(1)?.record).kind)

        engine.onPayload(sos(2, meshId = 200, key = strangerKey), rssi = -60) // claims the friend's id, wrong key
        assertNull(session(2))
    }

    @Test
    fun ackFromTheServerMakesTheSosQuietButStillVisible() {
        engine.onPayload(sos(1), rssi = -70)
        val frame = engine.pendingUploads().single()
        engine.onUploadResults(listOf(frame), listOf(RelayResult(0, "accepted", stop(1, MeshCodec.STOP_ACK))))
        assertEquals(SessionState.ACKED, session(1)!!.state)
        assertTrue(engine.pendingUploads().isEmpty())
        val ads = engine.advertised(offline = true)
        assertEquals(setOf(MeshCodec.TYPE_SOS, MeshCodec.TYPE_STOP), ads.map { MeshCodec.frameType(it.frame) }.toSet())
        assertTrue(ads.all { it.mode == RadioMode.LOW_POWER })
    }

    @Test
    fun verifiedCancelStopsTheSosAndSpreadsTheCancel() {
        engine.onPayload(sos(1), rssi = -70)
        advertised() // relayed it, so it spreads the cancel
        engine.onPayload(stop(1, MeshCodec.STOP_CANCEL, hop = 1), rssi = -70)
        assertEquals(SessionState.CANCELLED, session(1)!!.state)
        val ad = engine.advertised(offline = true).single()
        assertEquals(MeshCodec.TYPE_STOP, MeshCodec.frameType(ad.frame))
        assertEquals(2, MeshCodec.hopOf(ad.frame))
        assertEquals(RadioMode.BALANCED, ad.mode)
        assertEquals(MeshCodec.TYPE_STOP, MeshCodec.frameType(engine.pendingUploads().single()), "the server must hear the cancel")
    }

    @Test
    fun forgedOrWrongStageStopsAreIgnored() {
        engine.onPayload(sos(1), rssi = -70)
        engine.onPayload(MeshCodec.encodeStop(MeshCodec.STOP_CANCEL, sid(1), ByteArray(8)), rssi = -70)
        engine.onPayload(MeshCodec.encodeStop(MeshCodec.STOP_CANCEL, sid(1), ReleaseChain.of(strangerRelease, sid(1)).s1), rssi = -70)
        assertEquals(SessionState.ACTIVE, session(1)!!.state)
    }

    @Test
    fun aStopHeardBeforeItsSosIsAppliedWhenTheSosArrivesAndForgottenAfterTwoHours() {
        engine.onPayload(stop(1, MeshCodec.STOP_CANCEL), rssi = -70)
        engine.onPayload(sos(1), rssi = -70)
        assertEquals(SessionState.CANCELLED, session(1)!!.state)

        engine.onPayload(stop(2, MeshCodec.STOP_CANCEL), rssi = -70)
        nowMs += 2 * 3_600_000L + 1
        engine.tick()
        engine.onPayload(sos(2, minutes = nowMs / 60_000), rssi = -70)
        assertEquals(SessionState.ACTIVE, session(2)!!.state)
    }

    @Test
    fun aCancelledSosIsNotRevivedByItsOldFrames() {
        engine.onPayload(sos(1), rssi = -70)
        engine.onPayload(stop(1, MeshCodec.STOP_CANCEL), rssi = -70)
        engine.onPayload(sos(1), rssi = -70)
        nowMs += 60_000
        engine.onPayload(sos(1, minutes = nowMs / 60_000), rssi = -70)
        assertEquals(SessionState.CANCELLED, session(1)!!.state)
    }

    @Test
    fun sessionsExpireOnSchedule() {
        engine.onPayload(sos(1), rssi = -70) // others' active SOS: 2 h after it was last heard
        engine.onPayload(sos(2), rssi = -70)
        engine.onPayload(stop(2, MeshCodec.STOP_CANCEL), rssi = -70) // others' cancelled: 5 min after the cancel
        engine.onPayload(sos(3), rssi = -70)
        engine.onPayload(stop(3, MeshCodec.STOP_CANCEL_ACK), rssi = -70)
        val own = engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 80)
        engine.cancelSos() // own cancelled: 2 h after the cancel
        nowMs += 5 * 60_000L + 1
        engine.tick()
        assertNull(session(2))
        assertNull(session(3))
        assertNotNull(session(1))
        assertNotNull(engine.session(own))
        nowMs += 115 * 60_000L
        engine.tick()
        assertNull(session(1))
        assertNull(engine.session(own))
    }

    @Test
    fun aNewerFrameReplacesTheOldOneAndIsUploadedAgain() {
        engine.onPayload(sos(1), rssi = -70)
        engine.onUploadResults(engine.pendingUploads(), listOf(RelayResult(0, "accepted", null)))
        assertTrue(engine.pendingUploads().isEmpty())
        nowMs += 60_000
        val newer = sos(1, minutes = nowMs / 60_000)
        engine.onPayload(newer, rssi = -70)
        assertContentEquals(newer, engine.pendingUploads().single())
    }

    @Test
    fun aFailedUploadIsRetried() {
        engine.onPayload(sos(1), rssi = -70)
        engine.pendingUploads() // taken, then the request failed
        assertEquals(1, engine.pendingUploads().size)
    }

    @Test
    fun ownSosLeadsAtLowLatencyAndCancelRevealsTheCancelSecret() {
        engine.onPayload(sos(1), rssi = -70)
        val sid = engine.triggerSos(MeshCodec.KIND_HARASSMENT, 18.52, 73.85, batteryPct = 50)
        val first = engine.advertised(offline = true).first()
        assertEquals(RadioMode.LOW_LATENCY, first.mode)
        assertEquals(sid, hexOf(first.frame.copyOfRange(2, 6)))
        assertEquals(MeshCodec.KIND_HARASSMENT, MeshCodec.decodeSos(first.frame, myKey, nowMs / 60_000).kind)
        assertEquals(RadioMode.BALANCED, engine.scanMode(), "listens for the server's ACK")

        assertTrue(engine.cancelSos())
        val cancel = MeshCodec.decodeStop(engine.advertised(offline = true).first().frame)
        assertEquals(MeshCodec.STOP_CANCEL, cancel.subtype)
        assertTrue(ReleaseChain.verify(cancel.subtype, cancel.secret, engine.session(sid)!!.c0))
        assertFalse(engine.cancelSos(), "nothing left to cancel")
    }

    @Test
    fun updatingTheOwnLocationReencodesTheSameSos() {
        val sid = engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 50)
        engine.pendingUploads().also { engine.onUploadResults(it, listOf(RelayResult(0, "accepted", null))) }
        nowMs += 20_000
        engine.updateSosLocation(18.60, 73.90, batteryPct = 49)
        val r = MeshCodec.decodeSos(engine.pendingUploads().single(), myKey, nowMs / 60_000)
        assertEquals(sid, hexOf(r.sid))
        assertEquals(18.60, r.lat, 1e-4)
    }

    @Test
    fun ownSosEchoedBackIsNotStoredTwice() {
        val sid = engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 50)
        val own = engine.advertised(offline = true).first().frame
        engine.onPayload(MeshCodec.withHop(own, 3), rssi = -50)
        assertEquals(1, engine.sessions().size)
        assertTrue(engine.session(sid)!!.own)
    }

    @Test
    fun advertisingOrderIsOwnThenGroupThenNewestThenLowestHop() {
        engine.onPayload(sos(1, hop = 1), rssi = -70)
        nowMs += 1_000
        engine.onPayload(sos(2, hop = 4), rssi = -70)
        engine.onPayload(sos(3, hop = 1), rssi = -70)
        nowMs += 1_000
        engine.onPayload(sos(4, meshId = 200, key = friendKey, release = friendRelease), rssi = -70)
        val own = engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 50)
        val order = advertised().map { hexOf(it.copyOfRange(2, 6)) }
        assertEquals(listOf(own, hexOf(sid(4)), hexOf(sid(3)), hexOf(sid(2)), hexOf(sid(1))), order)
    }

    @Test
    fun atMost24StrangersAreKeptDroppingTheOldestStranger() {
        engine.onPayload(sos(1, meshId = 200, key = friendKey, release = friendRelease, hop = 9), rssi = -70)
        // strangers arrive one refill apart, so the spam guard admits each of them
        for (n in 2..64) { nowMs += MeshEngine.STRANGER_REFILL_MS; engine.onPayload(sos(n, hop = 1), rssi = -70) }
        nowMs += MeshEngine.STRANGER_REFILL_MS
        engine.onPayload(sos(65, hop = 2), rssi = -70)
        assertEquals(1 + MeshEngine.MAX_STRANGERS, engine.sessions().size)
        assertNotNull(session(1), "a group member outranks strangers")
        assertNull(session(2), "the oldest stranger goes")
        assertNotNull(session(65))
    }

    @Test
    fun atMost64SessionsAreKeptDroppingTheOldest() {
        for (n in 1..65) {
            nowMs += 1_000
            engine.onPayload(sos(n, meshId = 200, key = friendKey, release = friendRelease), rssi = -70)
        }
        assertEquals(MeshEngine.MAX_SESSIONS, engine.sessions().size)
        assertNull(session(1), "the oldest goes")
        assertNotNull(session(65))
    }

    @Test
    fun stopRelayingTakesTheSessionOffTheAir() {
        engine.onPayload(sos(1), rssi = -70)
        advertised()
        engine.onPayload(stop(1, MeshCodec.STOP_CANCEL), rssi = -70)
        assertEquals(1, advertised().size)
        engine.stopRelaying(hexOf(sid(1)))
        assertTrue(engine.advertised(offline = true).isEmpty())
    }

    @Test
    fun withRelayingPausedOnlyTheOwnSosGoesOnTheAir() {
        engine.onPayload(sos(1), rssi = -70)
        engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 50)
        val own = engine.advertised(includeOthers = false, offline = true)
        assertEquals(1, own.size)
        assertEquals(RadioMode.LOW_LATENCY, own[0].mode)
        assertEquals(2, engine.advertised(offline = true).size)
    }

    @Test
    fun scannerIsQuietUntilAnSosIsHeard() {
        assertEquals(RadioMode.LOW_POWER, engine.scanMode())
        engine.onPayload(sos(1), rssi = -70)
        assertEquals(RadioMode.BALANCED, engine.scanMode())
        nowMs += 10 * 60_000L + 1
        assertEquals(RadioMode.LOW_POWER, engine.scanMode())
        engine.screenVisible = true
        assertEquals(RadioMode.LOW_LATENCY, engine.scanMode())
    }

    @Test
    fun stateSurvivesARestart() {
        engine.onPayload(sos(1, meshId = 200, key = friendKey, release = friendRelease), rssi = -70)
        engine.onPayload(stop(2, MeshCodec.STOP_CANCEL), rssi = -70)
        val own = engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 50)
        val json = MeshStateJson.encode(engine.snapshot())

        val restored = MeshEngine(now = { nowMs }, initial = MeshStateJson.decode(json))
        restored.identity = engine.identity
        restored.peers = engine.peers
        assertEquals(engine.sessions().map { it.sidHex }.toSet(), restored.sessions().map { it.sidHex }.toSet())
        assertTrue(restored.session(own)!!.own)
        assertEquals(MeshCodec.KIND_MEDICAL, restored.session(hexOf(sid(1)))!!.record!!.kind)
        restored.onPayload(sos(2), rssi = -70)
        assertEquals(SessionState.CANCELLED, restored.session(hexOf(sid(2)))!!.state, "pending stops survive too")
        assertTrue(MeshStateJson.decode("{broken").sessions.isEmpty())
    }

    // ---- SOS rules (spec §5.2) ----

    private fun hear(frame: ByteArray, sender: String = "AA:00") = engine.onPayload(frame, rssi = -70, sender = sender)

    /** An own SOS that went on the air while offline. */
    private fun offlineSos(): String {
        val sid = engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 80)
        engine.advertised(offline = true)
        return sid
    }

    private fun ownStop(sidHex: String, subtype: Int, hop: Int = 0): ByteArray {
        val sid = engine.session(sidHex)!!.frame.copyOfRange(2, 6)
        val c = ReleaseChain.of(myRelease, sid)
        val secret = when (subtype) { MeshCodec.STOP_ACK -> c.s1; MeshCodec.STOP_CANCEL -> c.s2; else -> c.s3 }
        return MeshCodec.encodeStop(subtype, sid, secret, hop)
    }

    /** The server answers the own cancel with its CANCEL_ACK, as `POST /mesh/relay` does. */
    private fun serverCancelAck(sidHex: String) {
        val frames = engine.pendingUploads()
        engine.onUploadResults(frames, frames.indices.map { RelayResult(it, "cancelled", ownStop(sidHex, MeshCodec.STOP_CANCEL_ACK)) })
    }

    @Test
    fun `own SOS is silent while online`() {
        engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 80)
        assertTrue(engine.advertised(offline = false).isEmpty())
        assertFalse(engine.sessions().single().wentOverBle)
    }

    @Test
    fun `own SOS goes on air offline and marks wentOverBle`() {
        engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 80)
        val r = engine.advertised(offline = true)
        assertEquals(RadioMode.LOW_LATENCY, r.single().mode)
        assertTrue(engine.sessions().single().wentOverBle)
    }

    @Test
    fun `first time on air is reported so the runtime saves it`() {
        engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 80)
        val events = mutableListOf<MeshEvent>()
        engine.listener = { events += it }
        engine.advertised(offline = true)
        engine.advertised(offline = true)
        assertEquals(1, events.count { it is MeshEvent.Changed })
    }

    @Test
    fun `own SOS that went over Bluetooth stays on air online until the server holds it`() {
        val sid = offlineSos()
        assertEquals(RadioMode.LOW_LATENCY, engine.advertised(offline = false).single().mode, "back online, not confirmed yet")
        val frames = engine.pendingUploads()
        engine.onUploadResults(frames, listOf(RelayResult(0, "accepted", ownStop(sid, MeshCodec.STOP_ACK))))
        assertEquals(SessionState.ACKED, engine.session(sid)!!.state)
        assertTrue(engine.advertised(offline = false).isEmpty())
    }

    @Test
    fun `cancel of an SOS that never went over Bluetooth is never on air`() {
        engine.triggerSos(MeshCodec.KIND_GENERAL, 18.52, 73.85, batteryPct = 80)
        engine.cancelSos()
        assertTrue(engine.advertised(offline = true).isEmpty())
    }

    @Test
    fun `cancel after Bluetooth is on air for at most 10 min`() {
        offlineSos()
        engine.cancelSos()
        nowMs += 599_000
        val cancel = engine.advertised(offline = false).single()
        assertEquals(MeshCodec.STOP_CANCEL, MeshCodec.decodeStop(cancel.frame).subtype)
        assertEquals(RadioMode.BALANCED, cancel.mode)
        nowMs += 2_000
        assertTrue(engine.advertised(offline = false).isEmpty())
    }

    @Test
    fun `own cancel stops early after cancel-ack and an echo`() {
        val sid = offlineSos()
        engine.cancelSos()
        hear(ownStop(sid, MeshCodec.STOP_CANCEL, hop = 1))
        assertTrue(engine.session(sid)!!.echoHeard)
        assertEquals(1, engine.advertised(offline = true).size, "an echo alone is not enough")
        serverCancelAck(sid)
        assertTrue(engine.advertised(offline = true).isEmpty())
    }

    @Test
    fun `a cancel-ack alone does not end the own cancel early`() {
        val sid = offlineSos()
        engine.cancelSos()
        nowMs += 300_000
        serverCancelAck(sid)
        assertEquals(SessionState.CANCEL_ACKED, engine.session(sid)!!.state)
        assertEquals(1, engine.advertised(offline = true).size, "no echo yet")
        nowMs += 300_001
        assertTrue(engine.advertised(offline = true).isEmpty(), "10 min from the cancel, not from the ack")
    }

    @Test
    fun `relayer puts STOP on air for at most 5 min and only if it relayed`() {
        hear(sos(1))
        engine.advertised(offline = true) // relayed it
        hear(stop(1, MeshCodec.STOP_CANCEL, hop = 1))
        nowMs += 299_000
        assertEquals(MeshCodec.TYPE_STOP, MeshCodec.frameType(engine.advertised(offline = false).single().frame))
        nowMs += 2_000
        assertTrue(engine.advertised(offline = false).isEmpty())

        val bystander = MeshEngine(now = { nowMs })
        bystander.identity = MeshIdentity(meshId = 101, meshKey = ByteArray(16) { 7 }, releaseKey = ByteArray(16) { 8 })
        bystander.onPayload(sos(2), rssi = -70)
        bystander.onPayload(stop(2, MeshCodec.STOP_CANCEL, hop = 1), rssi = -70)
        assertTrue(bystander.advertised(offline = true).isEmpty(), "never relayed it, so never spreads its cancel")
    }

    @Test
    fun `relayer drops others' SOS 2 h after last heard`() {
        hear(sos(1))
        nowMs += 3_600_000
        hear(sos(1))
        nowMs += 7_200_000
        engine.tick()
        assertNotNull(session(1), "heard again an hour in: the 2 h count from then")
        nowMs += 1
        engine.tick()
        assertNull(session(1))
    }

    @Test
    fun `nothing of others is on air while online`() {
        hear(sos(1))
        hear(sos(2, meshId = 200, key = friendKey, release = friendRelease))
        assertTrue(engine.advertised(offline = false).isEmpty())
    }

    @Test
    fun `finished SOS is not re-accepted and a zombie gets its STOP for 1 min`() {
        hear(sos(1))
        engine.advertised(offline = true)
        hear(stop(1, MeshCodec.STOP_CANCEL, hop = 1))
        nowMs += 300_001
        engine.tick()
        assertNull(session(1), "dropped 5 min after its cancel")
        assertTrue(engine.advertised(offline = true).isEmpty())

        hear(sos(1)) // a phone that missed the cancel still relays it
        assertNull(session(1))
        val heal = engine.advertised(offline = true).single()
        assertEquals(MeshCodec.STOP_CANCEL, MeshCodec.decodeStop(heal.frame).subtype)
        assertContentEquals(sid(1), heal.frame.copyOfRange(2, 6))
        nowMs += 60_001
        assertTrue(engine.advertised(offline = true).isEmpty())
    }

    @Test
    fun `finished memory survives a restart`() {
        hear(sos(1))
        hear(stop(1, MeshCodec.STOP_CANCEL))
        nowMs += 300_001
        engine.tick()
        val restored = MeshEngine(now = { nowMs }, initial = MeshStateJson.decode(MeshStateJson.encode(engine.snapshot())))
        restored.onPayload(sos(1), rssi = -70)
        assertNull(restored.session(hexOf(sid(1))))
    }

    @Test
    fun `relayer pauses 1 min when 3 others relay the same SOS at equal or lower hop`() {
        hear(sos(1, hop = 1), sender = "A") // we would relay it at hop 2
        hear(sos(1, hop = 1), sender = "B")
        hear(sos(1, hop = 3), sender = "C") // further out than us: does not count
        assertEquals(1, engine.advertised(offline = true).size)
        hear(sos(1, hop = 2), sender = "D")
        assertTrue(engine.advertised(offline = true).isEmpty(), "three phones around already carry it")
        nowMs += 60_001
        assertEquals(RadioMode.BALANCED, engine.advertised(offline = true).single().mode)
    }

    @Test
    fun `own SOS flags survive a restart`() {
        val sid = offlineSos()
        engine.cancelSos()
        hear(ownStop(sid, MeshCodec.STOP_CANCEL, hop = 2))
        val restored = MeshEngine(now = { nowMs }, initial = MeshStateJson.decode(MeshStateJson.encode(engine.snapshot())))
        val s = restored.session(sid)!!
        assertTrue(s.wentOverBle)
        assertTrue(s.echoHeard)
        assertEquals(1, restored.advertised(offline = true).size, "the cancel window carries on")
        nowMs += 601_000
        assertTrue(restored.advertised(offline = true).isEmpty())
    }
}
