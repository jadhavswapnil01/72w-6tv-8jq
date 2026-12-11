package com.example.saarthi_core.mesh

import java.security.SecureRandom

/** This phone's mesh identity (from `GET /mesh/identity`). */
class MeshIdentity(val meshId: Int, val meshKey: ByteArray, val releaseKey: ByteArray)

/** A group member whose SOS this phone can read (from `GET /mesh/peers`). */
class MeshPeer(val meshId: Int, val meshKey: ByteArray, val touristId: String, val name: String)

/** In order: a session only moves forward. */
enum class SessionState {
    ACTIVE, ACKED, CANCELLED, CANCEL_ACKED;

    /** The SOS is still on: sent, or confirmed by the server (ACKED is not "over"). */
    val live: Boolean get() = this == ACTIVE || this == ACKED
}

/** In order of urgency (and battery cost). */
enum class RadioMode { LOW_POWER, BALANCED, LOW_LATENCY }

/** One record to put on the air, at the urgency of its session. */
class AdRecord(val frame: ByteArray, val mode: RadioMode)

/** One answer from `POST /mesh/relay`; [stop] is a STOP frame to spread (ACK / CANCEL_ACK). */
class RelayResult(val index: Int, val status: String, val stop: ByteArray?)

/** An SOS this phone carries: its own, a group member's (readable) or a stranger's (opaque). */
class SosSession(
    val sidHex: String,
    var frame: ByteArray,
    val c0: ByteArray,
    val meshId: Int,
    var minutes: Long,
    var hop: Int,
    val own: Boolean,
    var state: SessionState,
    val firstSeenMs: Long,
    var lastHeardMs: Long,
    var stateSinceMs: Long,
    var rssi: Int?,
    var record: SosRecord?,
    var stop: ByteArray?,
    var uploaded: Boolean,
    var relaying: Boolean,
    /** Its SOS frame has been on the air; only then do its STOPs go out over Bluetooth (spec §5.2). */
    var wentOverBle: Boolean = false,
    /** Own SOS: a phone nearby repeated our cancel (heard at hop 1 or more). */
    var echoHeard: Boolean = false,
    /** Relayer: enough phones around already carry it; off the air until then. */
    var pausedUntilMs: Long = 0L,
    /** When it was first cancelled. The STOP windows count from here; stateSinceMs moves on CANCEL_ACK. */
    var cancelSinceMs: Long = 0L,
)

/** A STOP heard before its SOS: kept for a while and verified if the SOS turns up. */
class PendingStop(val frame: ByteArray, val heardMs: Long)

/** An SOS that is over (cancelled, then dropped). Its STOP keeps it from coming back, and heals phones still carrying it. */
class FinishedSos(val sidHex: String, val stop: ByteArray, val finishedMs: Long, var healUntilMs: Long = 0L)

class MeshState(
    val sessions: List<SosSession>,
    val stops: List<PendingStop>,
    val lastSosHeardMs: Long,
    val finished: List<FinishedSos> = emptyList(),
) {
    companion object {
        val EMPTY = MeshState(emptyList(), emptyList(), 0)
    }
}

sealed interface MeshEvent {
    /** An SOS this phone had not heard before. */
    class NewSos(val session: SosSession) : MeshEvent

    class Changed(val session: SosSession) : MeshEvent
}

/** Allows [capacity] events at once, then one more per [refillMs]. */
class TokenBucket(private val capacity: Int, private val refillMs: Long) {
    private var tokens = capacity.toDouble()
    private var lastMs: Long? = null

    @Synchronized
    fun tryTake(nowMs: Long): Boolean {
        val last = lastMs
        if (last != null) tokens = minOf(capacity.toDouble(), tokens + (nowMs - last).coerceAtLeast(0) / refillMs.toDouble())
        lastMs = nowMs
        if (tokens < 1.0) return false
        tokens -= 1.0
        return true
    }
}

/**
 * A node of the Saarthi SOS mesh (design D3), without radios: what it heard, what it carries,
 * what it should put on the air and what it still has to tell the server.
 *
 * - NEW SOS: stored, relayed one hop further (up to 15), uploaded when online.
 * - ACK (server got it): advertised quietly (LOW_POWER) until it expires, 6 h after its last frame.
 * - CANCEL (owner cancelled, proven by the release chain): the SOS goes off the air and the CANCEL
 *   spreads (BALANCED) until the server's CANCEL_ACK, 2 h, or the user stops relaying it.
 * - CANCEL_ACK: spread quietly for 30 min, then forgotten.
 * STOPs that do not verify against the SOS's commitment c0 are ignored, so nobody but the owner
 * (or the server) can stop an SOS.
 */
class MeshEngine(
    private val now: () -> Long,
    initial: MeshState = MeshState.EMPTY,
    private val random: SecureRandom = SecureRandom(),
) {
    @Volatile
    var identity: MeshIdentity? = null

    @Volatile
    var peers: Map<Int, MeshPeer> = emptyMap()

    /** The mesh screen is open: scan hard. */
    @Volatile
    var screenVisible = false

    var listener: ((MeshEvent) -> Unit)? = null

    private val sessions = LinkedHashMap<String, SosSession>()
    private val unverified = ArrayList<PendingStop>()
    /** New strangers' SOS are accepted at a limited rate: a burst, then one every 90 s. */
    private val strangerGate = TokenBucket(STRANGER_BURST, STRANGER_REFILL_MS)
    /** Strangers' sids the server said are not real: ignored if heard again. */
    private val rejected = LinkedHashSet<String>()
    private var lastSosHeardMs = initial.lastSosHeardMs
    /** SOS that are over, by sid (spec §5.2). */
    private val finished = LinkedHashMap<String, FinishedSos>()
    /** Per SOS: the phones heard carrying it at our relay hop or closer, and when (the crowd pause). */
    private val crowd = HashMap<String, HashMap<String, Long>>()

    init {
        initial.sessions.forEach { sessions[it.sidHex] = it }
        unverified += initial.stops
        initial.finished.forEach { finished[it.sidHex] = it }
    }

    @Synchronized
    fun session(sidHex: String): SosSession? = sessions[sidHex]

    @Synchronized
    fun sessions(): List<SosSession> = sessions.values.toList()

    @Synchronized
    fun snapshot() = MeshState(sessions.values.toList(), unverified.toList(), lastSosHeardMs, finished.values.toList())

    /** A manufacturer-data payload heard by the scanner (one record or a bundle); [sender] is the advertiser's address. */
    @Synchronized
    fun onPayload(payload: ByteArray, rssi: Int?, sender: String? = null) {
        val frames = try {
            MeshCodec.splitFrames(payload)
        } catch (e: MeshException) {
            return
        }
        for (frame in frames) {
            try {
                when (MeshCodec.frameType(frame)) {
                    MeshCodec.TYPE_SOS -> onSos(frame, rssi, sender)
                    MeshCodec.TYPE_STOP -> onStop(MeshCodec.decodeStop(frame), frame)
                }
            } catch (e: MeshException) {
                // malformed record: skip it, keep the rest of the bundle
            }
        }
    }

    private fun onSos(frame: ByteArray, rssi: Int?, sender: String?) {
        val meshId = MeshCodec.sosMeshId(frame)
        val sidHex = hex(frame, 2, 6)
        if (sidHex in rejected) return
        val c0 = frame.copyOfRange(6, 12)
        val hop = MeshCodec.hopOf(frame)
        val t = now()
        finished[sidHex]?.let {
            it.healUntilMs = t + ZOMBIE_HEAL_MS // a phone still carries an SOS that is over: tell it again
            return
        }
        val nowMinutes = t / 60_000
        val minutes = MeshCodec.reconstructMinutes(
            ((frame[15].toInt() and 0xFF) shl 8) or (frame[16].toInt() and 0xFF), nowMinutes,
        )
        val existing = sessions[sidHex]
        if (existing != null) {
            if (existing.own || !existing.c0.contentEquals(c0)) return
            lastSosHeardMs = t
            existing.lastHeardMs = t
            if (rssi != null) existing.rssi = rssi
            if (existing.state == SessionState.CANCELLED || existing.state == SessionState.CANCEL_ACKED) return
            if (minutes > existing.minutes) {
                val record = readable(meshId, frame, nowMinutes) ?: return
                existing.frame = frame
                existing.minutes = minutes
                existing.hop = hop
                existing.record = record.value
                existing.uploaded = false
                listener?.invoke(MeshEvent.Changed(existing))
            } else if (minutes == existing.minutes && hop < existing.hop) {
                existing.hop = hop
                existing.frame = frame
            }
            noteCarrier(existing, sender, hop, t)
            return
        }
        if (identity?.meshId == meshId) return // our own id with an unknown sid: an old SOS of ours
        if (t - minutes * 60_000 > SOS_TTL_MS) return
        val record = readable(meshId, frame, nowMinutes) ?: return
        if (record.value == null && !strangerGate.tryTake(t)) return // spam guard: unverifiable frames are rate-limited
        val session = SosSession(
            sidHex, frame, c0, meshId, minutes, hop, own = false, state = SessionState.ACTIVE,
            firstSeenMs = t, lastHeardMs = t, stateSinceMs = t, rssi = rssi, record = record.value,
            stop = null, uploaded = false, relaying = true,
        )
        sessions[sidHex] = session
        lastSosHeardMs = t
        enforceCap()
        if (sessions[sidHex] == null) return
        noteCarrier(session, sender, hop, t)
        listener?.invoke(MeshEvent.NewSos(session))
        val early = unverified.filter { hex(it.frame, 2, 6) == sidHex }
        unverified.removeAll(early.toSet())
        early.sortedBy { it.frame[1].toInt() and 0x0F }.forEach { applyStop(session, MeshCodec.decodeStop(it.frame), it.frame) }
    }

    /** Three phones carrying it at our relay hop or closer within a minute: we pause relaying it for a minute (spec §5.6). */
    private fun noteCarrier(s: SosSession, sender: String?, heardHop: Int, t: Long) {
        if (sender == null || s.own) return
        val seen = crowd.getOrPut(s.sidHex) { HashMap() }
        seen.entries.removeAll { t - it.value > SUPPRESS_MS }
        if (heardHop <= s.hop + 1) seen[sender] = t
        if (seen.size >= CROWD_RELAYERS) s.pausedUntilMs = t + SUPPRESS_MS
    }

    private class Readable(val value: SosRecord?)

    /** The decoded record when we hold the sender's key; Readable(null) for strangers; null for a forgery. */
    private fun readable(meshId: Int, frame: ByteArray, nowMinutes: Long): Readable? {
        val key = peers[meshId]?.meshKey ?: return Readable(null)
        return try {
            Readable(MeshCodec.decodeSos(frame, key, nowMinutes))
        } catch (e: MeshException) {
            null
        }
    }

    private fun onStop(stop: StopRecord, frame: ByteArray) {
        val sidHex = hex(stop.sid, 0, 4)
        val session = sessions[sidHex]
        if (session == null) {
            val duplicate = unverified.any { hex(it.frame, 2, 6) == sidHex && it.frame[1].toInt() and 0x0F == stop.subtype }
            if (!duplicate) {
                unverified += PendingStop(frame, now())
                if (unverified.size > MAX_UNVERIFIED) unverified.removeAt(0)
            }
            return
        }
        applyStop(session, stop, frame)
    }

    private fun applyStop(session: SosSession, stop: StopRecord, frame: ByteArray) {
        if (!ReleaseChain.verify(stop.subtype, stop.secret, session.c0)) return
        if (session.own && !session.echoHeard && stop.subtype != MeshCodec.STOP_ACK && MeshCodec.hopOf(frame) >= 1) {
            session.echoHeard = true // a phone nearby repeated our cancel
            listener?.invoke(MeshEvent.Changed(session))
        }
        val next = when (stop.subtype) {
            MeshCodec.STOP_ACK -> SessionState.ACKED
            MeshCodec.STOP_CANCEL -> SessionState.CANCELLED
            else -> SessionState.CANCEL_ACKED
        }
        if (next.ordinal <= session.state.ordinal) {
            val current = session.stop
            if (next == session.state && current != null && MeshCodec.hopOf(frame) < MeshCodec.hopOf(current)) session.stop = frame
            return
        }
        session.state = next
        session.stateSinceMs = now()
        if (next != SessionState.ACKED && session.cancelSinceMs == 0L) session.cancelSinceMs = session.stateSinceMs
        session.stop = frame
        session.uploaded = next != SessionState.CANCELLED // a cancel must still reach the server
        listener?.invoke(MeshEvent.Changed(session))
    }

    /** Starts this phone's own SOS (or refreshes it if one is running). Returns its sid. */
    @Synchronized
    fun triggerSos(kind: Int, lat: Double, lon: Double, batteryPct: Int): String {
        val id = identity ?: throw IllegalStateException("no mesh identity yet")
        ownLive()?.let {
            refreshOwn(it, id, lat, lon, batteryPct, kind)
            return it.sidHex
        }
        val sid = ByteArray(4).also(random::nextBytes)
        val chain = ReleaseChain.of(id.releaseKey, sid)
        val t = now()
        val minutes = t / 60_000
        val frame = MeshCodec.encodeSos(id.meshKey, sid, chain.c0, id.meshId, minutes, lat, lon, kind, batteryPct, 0)
        val session = SosSession(
            hex(sid, 0, 4), frame, chain.c0, id.meshId, minutes, 0, own = true, state = SessionState.ACTIVE,
            firstSeenMs = t, lastHeardMs = t, stateSinceMs = t, rssi = null,
            record = MeshCodec.decodeSos(frame, id.meshKey, minutes), stop = null, uploaded = false, relaying = true,
        )
        sessions[session.sidHex] = session
        enforceCap()
        listener?.invoke(MeshEvent.Changed(session))
        return session.sidHex
    }

    /** New position for the running own SOS: same sid, fresh frame. False when none is running. */
    @Synchronized
    fun updateSosLocation(lat: Double, lon: Double, batteryPct: Int, kind: Int? = null): Boolean {
        val id = identity ?: return false
        val session = ownLive() ?: return false
        refreshOwn(session, id, lat, lon, batteryPct, kind)
        return true
    }

    private fun refreshOwn(s: SosSession, id: MeshIdentity, lat: Double, lon: Double, batteryPct: Int, kind: Int?) {
        val minutes = now() / 60_000
        val k = kind ?: s.record?.kind ?: MeshCodec.KIND_GENERAL
        s.frame = MeshCodec.encodeSos(id.meshKey, s.frame.copyOfRange(2, 6), s.c0, id.meshId, minutes, lat, lon, k, batteryPct, 0)
        s.minutes = minutes
        s.record = MeshCodec.decodeSos(s.frame, id.meshKey, minutes)
        s.lastHeardMs = now()
        s.uploaded = false
        listener?.invoke(MeshEvent.Changed(s))
    }

    /** Cancels the own SOS by revealing s2. False when there is none to cancel. */
    @Synchronized
    fun cancelSos(): Boolean {
        val id = identity ?: return false
        val session = ownLive() ?: return false
        val sid = session.frame.copyOfRange(2, 6)
        session.state = SessionState.CANCELLED
        session.stop = MeshCodec.encodeStop(MeshCodec.STOP_CANCEL, sid, ReleaseChain.of(id.releaseKey, sid).s2)
        session.stateSinceMs = now()
        session.cancelSinceMs = session.stateSinceMs
        session.uploaded = false
        listener?.invoke(MeshEvent.Changed(session))
        return true
    }

    private fun ownLive() = sessions.values.firstOrNull {
        it.own && (it.state == SessionState.ACTIVE || it.state == SessionState.ACKED)
    }

    /** The user tapped "Stop relaying" on a cancelled SOS. */
    @Synchronized
    fun stopRelaying(sidHex: String) {
        val s = sessions[sidHex] ?: return
        s.relaying = false
        listener?.invoke(MeshEvent.Changed(s))
    }

    /** Frames the server has not heard yet (SOS records, and cancels), most important first. */
    @Synchronized
    fun pendingUploads(): List<ByteArray> = sessions.values
        .filter { !it.uploaded }
        .sortedWith(byImportance)
        .mapNotNull {
            when (it.state) {
                SessionState.ACTIVE, SessionState.ACKED -> it.frame
                SessionState.CANCELLED -> it.stop
                SessionState.CANCEL_ACKED -> null
            }
        }
        .take(MAX_SESSIONS)

    @Synchronized
    fun onUploadResults(frames: List<ByteArray>, results: List<RelayResult>) {
        for (r in results) {
            val frame = frames.getOrNull(r.index) ?: continue
            if (frame.size < 6) continue
            val sidHex = hex(frame, 2, 6)
            val known = sessions[sidHex]
            // The server can read every sender's key: a stranger's frame it rejects is a forgery.
            if (known != null && !known.own && known.record == null && r.status in REJECTED_STATUSES) {
                sessions.remove(sidHex)
                rejected += sidHex
                while (rejected.size > 256) rejected.remove(rejected.first())
                continue
            }
            known?.let { s ->
                val current = if (MeshCodec.frameType(frame) == MeshCodec.TYPE_SOS) s.frame else s.stop
                if (current != null && current.contentEquals(frame)) s.uploaded = true
            }
            r.stop?.let { stopFrame ->
                try {
                    onStop(MeshCodec.decodeStop(stopFrame), stopFrame)
                } catch (e: MeshException) {
                    // not a STOP: ignore
                }
            }
        }
    }

    /**
     * What to put on the air, most important first (spec §5.2). [includeOthers] is false while the user has paused relaying.
     * - SOS frames only while [offline]; an own SOS that already went out stays until the server holds it (ACK).
     * - STOPs only for an SOS whose frame went over Bluetooth, inside their window: own cancel 10 min (ended early
     *   by the server's CANCEL_ACK plus an echo), a relayer's 5 min. Plus 1 min heals for finished SOS heard again.
     */
    @Synchronized
    fun advertised(includeOthers: Boolean = true, offline: Boolean): List<AdRecord> {
        val t = now()
        val out = ArrayList<AdRecord>()
        sessions.values.filter { it.relaying && (includeOthers || it.own) }.sortedWith(byImportance).forEach { s ->
            val records = recordsFor(s, offline, t)
            if (!s.wentOverBle && records.any { MeshCodec.frameType(it.frame) == MeshCodec.TYPE_SOS }) {
                s.wentOverBle = true
                listener?.invoke(MeshEvent.Changed(s)) // the runtime saves it: the cancel rules depend on it
            }
            out += records
        }
        if (includeOthers) finished.values.filter { it.healUntilMs > t }.forEach { out += AdRecord(it.stop, RadioMode.BALANCED) }
        return out
    }

    private fun recordsFor(s: SosSession, offline: Boolean, t: Long): List<AdRecord> {
        val sosHop = if (s.own) 0 else s.hop + 1
        val stop = s.stop
        val stopHop = if (stop == null || s.own) 0 else MeshCodec.hopOf(stop) + 1
        fun sos(mode: RadioMode) =
            if (sosHop <= MeshCodec.MAX_HOPS && (s.own || s.pausedUntilMs <= t)) {
                listOf(AdRecord(MeshCodec.withHop(s.frame, sosHop), mode))
            } else {
                emptyList()
            }
        fun stop(mode: RadioMode) =
            if (stop != null && stopHop <= MeshCodec.MAX_HOPS) listOf(AdRecord(MeshCodec.withHop(stop, stopHop), mode)) else emptyList()
        return when (s.state) {
            SessionState.ACTIVE -> when {
                s.own -> if (offline || s.wentOverBle) sos(RadioMode.LOW_LATENCY) else emptyList()
                offline -> sos(RadioMode.BALANCED)
                else -> emptyList()
            }
            SessionState.ACKED -> if (offline) sos(RadioMode.LOW_POWER) + stop(RadioMode.LOW_POWER) else emptyList()
            SessionState.CANCELLED, SessionState.CANCEL_ACKED -> when {
                !s.wentOverBle -> emptyList()
                s.own -> {
                    val done = s.state == SessionState.CANCEL_ACKED && s.echoHeard
                    if (t - s.cancelSinceMs < OWN_CANCEL_AIR_MS && !done) stop(RadioMode.BALANCED) else emptyList()
                }
                t - s.cancelSinceMs < RELAY_STOP_AIR_MS ->
                    stop(if (s.state == SessionState.CANCELLED) RadioMode.BALANCED else RadioMode.LOW_POWER)
                else -> emptyList()
            }
        }
    }

    /** LOW_LATENCY while the mesh screen is open; BALANCED during an own SOS and for 10 min after hearing one. */
    @Synchronized
    fun scanMode(): RadioMode = when {
        screenVisible -> RadioMode.LOW_LATENCY
        sessions.values.any { it.own && it.state != SessionState.CANCEL_ACKED } -> RadioMode.BALANCED
        now() - lastSosHeardMs < SEEN_BOOST_MS -> RadioMode.BALANCED
        else -> RadioMode.LOW_POWER
    }

    /**
     * Drops what has expired. True when anything changed.
     * Others' SOS: 2 h after last heard (6 h at most); their cancels 5 min after the cancel, into the finished memory.
     * Own SOS: 6 h; cancelled 2 h; cancel-acked 30 min.
     */
    @Synchronized
    fun tick(): Boolean {
        val t = now()
        val expired = sessions.values.filter {
            when (it.state) {
                SessionState.ACTIVE, SessionState.ACKED ->
                    t - it.minutes * 60_000 > SOS_TTL_MS || (!it.own && t - it.lastHeardMs > RELAY_STALE_MS)
                SessionState.CANCELLED ->
                    if (it.own) t - it.stateSinceMs > CANCEL_TTL_MS else t - it.cancelSinceMs > RELAY_STOP_AIR_MS
                SessionState.CANCEL_ACKED ->
                    if (it.own) t - it.stateSinceMs > CANCEL_ACK_TTL_MS else t - it.cancelSinceMs > RELAY_STOP_AIR_MS
            }
        }
        expired.forEach { s ->
            sessions.remove(s.sidHex)
            val stop = s.stop
            if (stop != null && s.state.ordinal >= SessionState.CANCELLED.ordinal) remember(s.sidHex, stop, t)
        }
        crowd.keys.retainAll(sessions.keys)
        val old = unverified.filter { t - it.heardMs > UNVERIFIED_TTL_MS }
        unverified.removeAll(old.toSet())
        val forgotten = finished.values.filter { t - it.finishedMs > FINISHED_TTL_MS }
        forgotten.forEach { finished.remove(it.sidHex) }
        return expired.isNotEmpty() || old.isNotEmpty() || forgotten.isNotEmpty()
    }

    private fun remember(sidHex: String, stop: ByteArray, t: Long) {
        finished.remove(sidHex)
        finished[sidHex] = FinishedSos(sidHex, stop, t)
        while (finished.size > FINISHED_CAP) finished.remove(finished.keys.first())
    }

    /** Keeps at most 64 sessions, and at most MAX_STRANGERS unverifiable ones. Never the own SOS, and strangers never push out group members. */
    private fun enforceCap() {
        while (sessions.values.count { !it.own && it.record == null } > MAX_STRANGERS) {
            val victim = sessions.values.filter { !it.own && it.record == null }.sortedWith(evictionOrder).firstOrNull() ?: break
            sessions.remove(victim.sidHex)
        }
        while (sessions.size > MAX_SESSIONS) {
            val victim = sessions.values.filter { !it.own }.sortedWith(evictionOrder).firstOrNull() ?: return
            sessions.remove(victim.sidHex)
        }
    }

    companion object {
        const val MAX_SESSIONS = 64
        const val MAX_STRANGERS = 24
        const val STRANGER_BURST = 6
        const val STRANGER_REFILL_MS = 90_000L

        /** Status strings Backend/server/mesh/service.py returns for frames it rejects. */
        val REJECTED_STATUSES = setOf("invalid", "unknown", "stale", "ignored")
        const val SOS_TTL_MS = 6 * 3_600_000L
        const val CANCEL_TTL_MS = 2 * 3_600_000L
        const val CANCEL_ACK_TTL_MS = 30 * 60_000L
        const val UNVERIFIED_TTL_MS = 2 * 3_600_000L
        const val SEEN_BOOST_MS = 10 * 60_000L
        const val OWN_CANCEL_AIR_MS = 600_000L
        const val RELAY_STOP_AIR_MS = 300_000L
        const val RELAY_STALE_MS = 7_200_000L
        const val ZOMBIE_HEAL_MS = 60_000L
        const val CROWD_RELAYERS = 3
        const val SUPPRESS_MS = 60_000L
        const val FINISHED_CAP = 256
        const val FINISHED_TTL_MS = 21_600_000L
        private const val MAX_UNVERIFIED = 128

        /** Own > group members > newest > lowest hop. */
        val byImportance: Comparator<SosSession> = compareByDescending<SosSession> { it.own }
            .thenByDescending { it.record != null }
            .thenByDescending { it.firstSeenMs }
            .thenBy { it.hop }

        private val evictionOrder: Comparator<SosSession> =
            compareByDescending<SosSession> { it.state.ordinal }.then(byImportance.reversed())

        fun hex(b: ByteArray, from: Int, to: Int) = (from until to).joinToString("") { "%02x".format(b[it]) }
    }
}
