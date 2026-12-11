package com.example.saarthi_core.mesh

import com.example.saarthi_core.MeshInfo
import com.example.saarthi_core.MeshSessionState
import com.example.saarthi_core.MeshSos

/** What the radios can do right now. Read live, never remembered. */
class RadioSnapshot(
    val bluetoothOn: Boolean,
    val bleSupported: Boolean,
    val scanPermitted: Boolean,
    val advertisePermitted: Boolean,
    val advertising: Boolean,
    val advertiseFailed: Boolean,
    val serviceRunning: Boolean,
    val blockedReason: String?,
    val slots: List<String> = emptyList(),
    val dutyItems: Int = 0,
)

/** The engine's sessions as the app sees them: strangers anonymous, group members named. */
object MeshInfoMapper {
    fun info(
        sessions: List<SosSession>,
        peers: Map<Int, MeshPeer>,
        hasIdentity: Boolean,
        scanning: Boolean,
        radio: RadioSnapshot,
    ) = MeshInfo(
        hasIdentity = hasIdentity,
        scanning = scanning,
        sessions = sessions.sortedWith(MeshEngine.byImportance).map { sos(it, peers) },
        bluetoothOn = radio.bluetoothOn,
        bleSupported = radio.bleSupported,
        scanPermitted = radio.scanPermitted,
        advertisePermitted = radio.advertisePermitted,
        advertising = radio.advertising,
        advertiseFailed = radio.advertiseFailed,
        serviceRunning = radio.serviceRunning,
        blockedReason = radio.blockedReason,
        slots = radio.slots,
        dutyItems = radio.dutyItems.toLong(),
    )

    private fun sos(s: SosSession, peers: Map<Int, MeshPeer>): MeshSos {
        val r = s.record
        val peer = if (r != null && !s.own) peers[s.meshId] else null
        return MeshSos(
            sid = s.sidHex,
            own = s.own,
            state = when (s.state) {
                SessionState.ACTIVE -> MeshSessionState.ACTIVE
                SessionState.ACKED -> MeshSessionState.ACKED
                SessionState.CANCELLED -> MeshSessionState.CANCELLED
                SessionState.CANCEL_ACKED -> MeshSessionState.CANCEL_ACKED
            },
            hop = s.hop.toLong(),
            rssi = s.rssi?.toLong(),
            touristId = peer?.touristId,
            name = peer?.name,
            lat = r?.lat,
            lon = r?.lon,
            kind = r?.kind?.toLong(),
            batteryPct = r?.batteryPct?.toLong(),
            sentAtMs = s.minutes * 60_000,
            lastHeardMs = s.lastHeardMs,
            relaying = s.relaying,
        )
    }
}
