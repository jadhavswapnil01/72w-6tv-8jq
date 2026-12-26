package com.example.saarthi_core

import android.content.Context
import androidx.core.content.edit
import com.example.saarthi_core.guardian.ZoneMark

/** Persistent native state (SharedPreferences "saarthi_core"), shared by the plugin and the guardian. */
internal class CoreStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences(NAME, Context.MODE_PRIVATE)

    init {
        try { migrateLegacySecrets() } catch (e: Exception) { android.util.Log.w("CoreStore", "secret migration skipped", e) }
    }

    /** Sealed value, or null when absent or unreadable (key lost / prefs copied from another device). */
    private fun secret(key: String): String? {
        val raw = prefs.getString(key, null) ?: return null
        return if (CoreSecrets.isSealed(raw)) CoreSecrets.open(raw) else raw
    }

    /** Values written by older builds are plaintext: seal them once. */
    private fun migrateLegacySecrets() {
        val editor = prefs.edit()
        var dirty = false
        for (k in listOf(K_TOKEN, K_MESH_IDENTITY, K_MESH_PEERS)) {
            val raw = prefs.getString(k, null) ?: continue
            if (!CoreSecrets.isSealed(raw)) { editor.putString(k, CoreSecrets.seal(raw)); dirty = true }
        }
        if (dirty) editor.commit()
    }

    /** Sign-out: forget the user, keep the device-level tracking mode. */
    fun wipeUserData() {
        val mode = prefs.getInt(K_MODE, TrackingMode.BALANCED.raw)
        val dist = prefs.getFloat(K_DIST_MULT, 1f)
        val stale = prefs.getFloat(K_STALE_MULT, 1f)
        val devFlags = prefs.getString(K_DEV_FLAGS, null) // device-level developer switches outlive the account
        prefs.edit(commit = true) {
            clear()
            putInt(K_MODE, mode); putFloat(K_DIST_MULT, dist); putFloat(K_STALE_MULT, stale)
            if (devFlags != null) putString(K_DEV_FLAGS, devFlags)
        }
    }

    var config: CoreConfig?
        get() {
            val baseUrl = prefs.getString(K_BASE_URL, null) ?: return null
            val token = secret(K_TOKEN)?.takeIf { it.isNotBlank() } ?: return null
            val userId = prefs.getString(K_USER, null) ?: return null
            return CoreConfig(baseUrl, token, userId)
        }
        set(value) = prefs.edit {
            if (value == null) {
                remove(K_BASE_URL); remove(K_TOKEN); remove(K_USER)
            } else {
                putString(K_BASE_URL, value.baseUrl.trimEnd('/'))
                putString(K_TOKEN, CoreSecrets.seal(value.authToken))
                putString(K_USER, value.userId)
            }
        }

    var guardianEnabled: Boolean
        get() = prefs.getBoolean(K_GUARDIAN, false)
        set(value) = prefs.edit { putBoolean(K_GUARDIAN, value) }

    var scannerEnabled: Boolean
        get() = prefs.getBoolean(K_SCANNER, true)
        set(value) = prefs.edit { putBoolean(K_SCANNER, value) }

    /** The app asked the radio to keep listening for chat (offline, in conversations): survives a killed process. */
    var chatListening: Boolean
        get() = prefs.getBoolean(K_CHAT_LISTENING, false)
        set(value) = prefs.edit { putBoolean(K_CHAT_LISTENING, value) }

    /** "Turn off" on the offline-chat notification: chat no longer keeps the service until the app opens again. */
    var chatPaused: Boolean
        get() = prefs.getBoolean(K_CHAT_PAUSED, false)
        set(value) = prefs.edit { putBoolean(K_CHAT_PAUSED, value) }

    /** Itinerary places as [[name, lat, lon, order], ...], for fetching their cell packs ahead of the trip. */
    var tripPlaces: List<TripPlace>
        get() = try {
            val a = org.json.JSONArray(prefs.getString(K_TRIP, "[]"))
            (0 until a.length()).map { val r = a.getJSONArray(it); TripPlace(r.getString(0), r.getDouble(1), r.getDouble(2), r.getLong(3)) }
        } catch (_: org.json.JSONException) {
            emptyList()
        }
        set(value) = prefs.edit {
            putString(K_TRIP, org.json.JSONArray(value.map { org.json.JSONArray(listOf(it.name, it.lat, it.lon, it.order)) }).toString())
        }

    /** The trip's lines for the always-on notification (the next steps, or the place being toured), in order. */
    var tripLines: List<TripLine>
        get() = try {
            val a = org.json.JSONArray(prefs.getString(K_TRIP_LINE, "[]"))
            (0 until a.length()).map {
                val o = a.getJSONObject(it)
                TripLine(o.getString("kind"), o.getString("text"), o.getString("route"), o.getLong("from"), o.getLong("until"))
            }
        } catch (_: org.json.JSONException) {
            emptyList()
        }
        set(value) = prefs.edit {
            putString(
                K_TRIP_LINE,
                org.json.JSONArray(
                    value.map {
                        org.json.JSONObject().put("kind", it.kind).put("text", it.text).put("route", it.route)
                            .put("from", it.fromMs).put("until", it.untilMs)
                    },
                ).toString(),
            )
        }

    /** The trip line whose time has come, if any. */
    fun tripLine(nowMs: Long): TripLine? = tripLines.firstOrNull { nowMs >= it.fromMs && nowMs < it.untilMs }

    var trackingPrefs: TrackingPrefs
        get() = TrackingPrefs(
            mode = TrackingMode.ofRaw(prefs.getInt(K_MODE, TrackingMode.BALANCED.raw)) ?: TrackingMode.BALANCED,
            distanceMultiplier = prefs.getFloat(K_DIST_MULT, 1f).toDouble(),
            stalenessMultiplier = prefs.getFloat(K_STALE_MULT, 1f).toDouble(),
        )
        set(value) = prefs.edit {
            putInt(K_MODE, value.mode.raw)
            putFloat(K_DIST_MULT, value.distanceMultiplier.toFloat())
            putFloat(K_STALE_MULT, value.stalenessMultiplier.toFloat())
        }

    /** The server rejected the stored token; cleared when the app configures a new one. */
    var authExpired: Boolean
        get() = prefs.getBoolean(K_AUTH_EXPIRED, false)
        set(value) = prefs.edit { putBoolean(K_AUTH_EXPIRED, value) }

    /** Why the guardian could not start (e.g. no permission for any foreground service type). */
    var blockedReason: String?
        get() = prefs.getString(K_BLOCKED, null)
        set(value) = prefs.edit { if (value == null) remove(K_BLOCKED) else putString(K_BLOCKED, value) }

    var dangerZones: List<DangerZone>
        get() = CoreJson.zonesFromJson(prefs.getString(K_ZONES, null))
        set(value) = prefs.edit { putString(K_ZONES, CoreJson.zonesToJson(value)) }

    /** Developer switches (Settings > Developer); all off unless set. */
    var devFlags: DevFlags
        get() = CoreJson.devFlagsFromJson(prefs.getString(K_DEV_FLAGS, null))
        set(value) = prefs.edit { putString(K_DEV_FLAGS, CoreJson.devFlagsToJson(value)) }

    var lastScore: SafetyScoreSnapshot?
        get() = CoreJson.scoreFromJson(prefs.getString(K_SCORE, null))
        set(value) = prefs.edit {
            if (value == null) remove(K_SCORE) else putString(K_SCORE, CoreJson.scoreToJson(value))
        }

    /** The last score the server gave; [lastScore] holds the phone's own once the signal is gone. */
    var serverScore: SafetyScoreSnapshot?
        get() = CoreJson.scoreFromJson(prefs.getString(K_SERVER_SCORE, null))
        set(value) = prefs.edit {
            if (value == null) remove(K_SERVER_SCORE) else putString(K_SERVER_SCORE, CoreJson.scoreToJson(value))
        }

    var lastEstimate: LocationEstimate?
        get() = CoreJson.estimateFromJson(prefs.getString(K_ESTIMATE, null))
        set(value) = prefs.edit {
            if (value == null) remove(K_ESTIMATE) else putString(K_ESTIMATE, CoreJson.estimateToJson(value))
        }

    /** This phone's mesh keys (Task 5.3 syncs them from `GET /mesh/identity`). */
    var meshIdentity: com.example.saarthi_core.mesh.MeshIdentity?
        get() = MeshKeysJson.identity(secret(K_MESH_IDENTITY))
        set(value) = prefs.edit {
            if (value == null) remove(K_MESH_IDENTITY)
            else putString(K_MESH_IDENTITY, CoreSecrets.seal(MeshKeysJson.identity(value)))
        }

    /** Group members whose SOS this phone can read (Task 5.3 syncs them from `GET /mesh/peers`). */
    var meshPeers: List<com.example.saarthi_core.mesh.MeshPeer>
        get() = MeshKeysJson.peers(secret(K_MESH_PEERS))
        set(value) = prefs.edit { putString(K_MESH_PEERS, CoreSecrets.seal(MeshKeysJson.peers(value))) }

    /** Opt-in: share anonymous cell-tower fixes with Saarthi's directory. Off by default. */
    var shareCellData: Boolean
        get() = prefs.getBoolean(K_SHARE_CELLS, false)
        set(value) = prefs.edit { putBoolean(K_SHARE_CELLS, value) }

    /** This account has "Saarthi understands your day": the phone notes where it was (me/Outbox). */
    var understanding: Boolean
        get() = prefs.getBoolean(K_UNDERSTANDING, false)
        set(value) = prefs.edit { putBoolean(K_UNDERSTANDING, value) }

    /** The watchdog found the guardian dead and Android would not let it restart (see GuardianService.RESTART_HINT). */
    var restartBlocked: Boolean
        get() = prefs.getBoolean(K_RESTART_BLOCKED, false)
        set(value) = prefs.edit { putBoolean(K_RESTART_BLOCKED, value) }

    /** Danger zones the guardian fetched around the phone itself (separate from the ones the app cached). */
    var nearbyZones: List<DangerZone>
        get() = CoreJson.zonesFromJson(prefs.getString(K_NEARBY_ZONES, null))
        set(value) = prefs.edit { putString(K_NEARBY_ZONES, CoreJson.zonesToJson(value)) }

    /** When and where [nearbyZones] were fetched. */
    var zonesMark: ZoneMark?
        get() = ZoneMark.decode(prefs.getString(K_ZONES_MARK, null))
        set(value) = prefs.edit { if (value == null) remove(K_ZONES_MARK) else putString(K_ZONES_MARK, value.encode()) }

    private companion object {
        const val NAME = "saarthi_core"
        const val K_BASE_URL = "baseUrl"
        const val K_TOKEN = "authToken"
        const val K_USER = "userId"
        const val K_GUARDIAN = "guardianEnabled"
        const val K_SCANNER = "scannerEnabled"
        const val K_CHAT_LISTENING = "chatListening"
        const val K_CHAT_PAUSED = "chatPaused"
        const val K_TRIP = "tripPlaces"
        const val K_TRIP_LINE = "tripLines"
        const val K_MODE = "trackingMode"
        const val K_DIST_MULT = "distanceMultiplier"
        const val K_STALE_MULT = "stalenessMultiplier"
        const val K_ZONES = "dangerZones"
        const val K_SCORE = "lastScore"
        const val K_SERVER_SCORE = "serverScore"
        const val K_ESTIMATE = "lastEstimate"
        const val K_AUTH_EXPIRED = "authExpired"
        const val K_BLOCKED = "blockedReason"
        const val K_MESH_IDENTITY = "meshIdentity"
        const val K_MESH_PEERS = "meshPeers"
        const val K_SHARE_CELLS = "shareCellData"
        const val K_RESTART_BLOCKED = "restartBlocked"
        const val K_NEARBY_ZONES = "nearbyZones"
        const val K_ZONES_MARK = "zonesMark"
        const val K_DEV_FLAGS = "devFlags"
        const val K_UNDERSTANDING = "understanding"
    }
}
