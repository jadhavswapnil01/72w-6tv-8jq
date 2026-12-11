package com.example.saarthi_core.mesh

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.util.Base64

/** The engine's state as JSON, for [MeshStore]. A corrupt file reads as an empty mesh. */
object MeshStateJson {
    private val b64 = Base64.getEncoder()
    private val unb64 = Base64.getDecoder()

    fun encode(state: MeshState): String = JSONObject()
        .put("v", 2)
        .put("lastSosHeardMs", state.lastSosHeardMs)
        .put("sessions", JSONArray(state.sessions.map(::session)))
        .put("stops", JSONArray(state.stops.map { JSONObject().put("frame", b64.encodeToString(it.frame)).put("heardMs", it.heardMs) }))
        .put("finished", JSONArray(state.finished.map {
            JSONObject().put("sid", it.sidHex).put("stop", b64.encodeToString(it.stop))
                .put("finishedMs", it.finishedMs).put("healUntilMs", it.healUntilMs)
        }))
        .toString()

    fun decode(text: String?): MeshState {
        if (text.isNullOrBlank()) return MeshState.EMPTY
        return try {
            val o = JSONObject(text)
            val sessions = o.getJSONArray("sessions").let { a -> (0 until a.length()).map { session(a.getJSONObject(it)) } }
            val stops = o.optJSONArray("stops")?.let { a ->
                (0 until a.length()).map { a.getJSONObject(it) }.map { PendingStop(unb64.decode(it.getString("frame")), it.getLong("heardMs")) }
            } ?: emptyList()
            val finished = o.optJSONArray("finished")?.let { a ->
                (0 until a.length()).map { a.getJSONObject(it) }.map {
                    FinishedSos(it.getString("sid"), unb64.decode(it.getString("stop")), it.getLong("finishedMs"), it.optLong("healUntilMs", 0))
                }
            } ?: emptyList()
            MeshState(sessions, stops, o.optLong("lastSosHeardMs", 0), finished)
        } catch (e: JSONException) {
            MeshState.EMPTY
        } catch (e: IllegalArgumentException) {
            MeshState.EMPTY
        }
    }

    private fun session(s: SosSession): JSONObject = JSONObject()
        .put("sid", s.sidHex)
        .put("frame", b64.encodeToString(s.frame))
        .put("c0", b64.encodeToString(s.c0))
        .put("meshId", s.meshId)
        .put("minutes", s.minutes)
        .put("hop", s.hop)
        .put("own", s.own)
        .put("state", s.state.name)
        .put("firstSeenMs", s.firstSeenMs)
        .put("lastHeardMs", s.lastHeardMs)
        .put("stateSinceMs", s.stateSinceMs)
        .put("rssi", s.rssi ?: JSONObject.NULL)
        .put("stop", s.stop?.let { b64.encodeToString(it) } ?: JSONObject.NULL)
        .put("uploaded", s.uploaded)
        .put("relaying", s.relaying)
        .put("wentOverBle", s.wentOverBle)
        .put("echoHeard", s.echoHeard)
        .put("pausedUntilMs", s.pausedUntilMs)
        .put("cancelSinceMs", s.cancelSinceMs)
        .put("record", s.record?.let {
            JSONObject().put("lat", it.lat).put("lon", it.lon).put("kind", it.kind).put("battery", it.batteryPct)
        } ?: JSONObject.NULL)

    private fun session(o: JSONObject): SosSession {
        val frame = unb64.decode(o.getString("frame"))
        val c0 = unb64.decode(o.getString("c0"))
        val minutes = o.getLong("minutes")
        val record = o.optJSONObject("record")?.let {
            SosRecord(frame.copyOfRange(2, 6), c0, o.getInt("meshId"), minutes, it.getDouble("lat"), it.getDouble("lon"),
                it.getInt("kind"), it.getInt("battery"), MeshCodec.hopOf(frame))
        }
        val state = SessionState.valueOf(o.getString("state"))
        val since = o.getLong("stateSinceMs")
        val cancelled = state == SessionState.CANCELLED || state == SessionState.CANCEL_ACKED
        return SosSession(
            sidHex = o.getString("sid"), frame = frame, c0 = c0, meshId = o.getInt("meshId"), minutes = minutes,
            hop = o.getInt("hop"), own = o.getBoolean("own"), state = state,
            firstSeenMs = o.getLong("firstSeenMs"), lastHeardMs = o.getLong("lastHeardMs"),
            stateSinceMs = since, rssi = if (o.isNull("rssi")) null else o.getInt("rssi"),
            record = record, stop = if (o.isNull("stop")) null else unb64.decode(o.getString("stop")),
            uploaded = o.getBoolean("uploaded"), relaying = o.getBoolean("relaying"),
            wentOverBle = o.optBoolean("wentOverBle", false), echoHeard = o.optBoolean("echoHeard", false),
            pausedUntilMs = o.optLong("pausedUntilMs", 0),
            cancelSinceMs = o.optLong("cancelSinceMs", if (cancelled) since else 0),
        )
    }
}
