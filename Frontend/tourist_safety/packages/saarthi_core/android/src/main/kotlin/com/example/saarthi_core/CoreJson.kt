package com.example.saarthi_core

import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject

/** JSON codecs for what [CoreStore] persists. Corrupt or missing data decodes to "nothing stored". */
internal object CoreJson {
    fun scoreToJson(s: SafetyScoreSnapshot): String = JSONObject()
        .put("score", s.score)
        .put("risk", s.risk)
        .put("updatedAtMs", s.updatedAtMs)
        .put("source", s.source.name)
        .put("lat", s.lat)
        .put("lon", s.lon)
        .putOpt("accuracyM", s.accuracyM)
        .put("reasons", JSONArray(s.reasons))
        .putOpt("areaName", s.areaName)
        .toString()

    fun scoreFromJson(json: String?): SafetyScoreSnapshot? = decode(json) { o ->
        val reasons = o.optJSONArray("reasons") ?: JSONArray()
        SafetyScoreSnapshot(
            score = o.getLong("score"),
            risk = o.getString("risk"),
            updatedAtMs = o.getLong("updatedAtMs"),
            source = ScoreSource.valueOf(o.getString("source")),
            lat = o.getDouble("lat"),
            lon = o.getDouble("lon"),
            accuracyM = if (o.has("accuracyM")) o.getDouble("accuracyM") else null,
            reasons = List(reasons.length()) { reasons.getString(it) },
            areaName = if (o.has("areaName")) o.getString("areaName") else null,
        )
    }

    fun estimateToJson(e: LocationEstimate): String = JSONObject()
        .put("lat", e.lat)
        .put("lon", e.lon)
        .put("accuracyM", e.accuracyM)
        .put("source", e.source.name)
        .put("atMs", e.atMs)
        .toString()

    fun estimateFromJson(json: String?): LocationEstimate? = decode(json) { o ->
        LocationEstimate(
            lat = o.getDouble("lat"),
            lon = o.getDouble("lon"),
            accuracyM = o.getDouble("accuracyM"),
            source = EstimateSource.valueOf(o.getString("source")),
            atMs = o.getLong("atMs"),
        )
    }

    fun zonesToJson(zones: List<DangerZone>): String = JSONArray(
        zones.map { z ->
            JSONObject()
                .put("id", z.id)
                .put("lat", z.lat)
                .put("lon", z.lon)
                .put("radiusM", z.radiusM)
                .put("severity", z.severity)
        },
    ).toString()

    fun zonesFromJson(json: String?): List<DangerZone> {
        if (json == null) return emptyList()
        return try {
            val a = JSONArray(json)
            List(a.length()) {
                val o = a.getJSONObject(it)
                DangerZone(o.getString("id"), o.getDouble("lat"), o.getDouble("lon"), o.getDouble("radiusM"), o.getDouble("severity"))
            }
        } catch (_: JSONException) {
            emptyList()
        }
    }

    val NO_DEV_FLAGS = DevFlags(actOffline = false, courierMode = false, connectionlessOnly = false, radioOverlay = false)

    fun devFlagsToJson(f: DevFlags): String = JSONObject()
        .put("actOffline", f.actOffline)
        .put("courierMode", f.courierMode)
        .put("connectionlessOnly", f.connectionlessOnly)
        .put("radioOverlay", f.radioOverlay)
        .toString()

    /** Missing keys read as off, so a flag added later starts off on upgraded phones. */
    fun devFlagsFromJson(json: String?): DevFlags = decode(json) { o ->
        DevFlags(
            actOffline = o.optBoolean("actOffline", false),
            courierMode = o.optBoolean("courierMode", false),
            connectionlessOnly = o.optBoolean("connectionlessOnly", false),
            radioOverlay = o.optBoolean("radioOverlay", false),
        )
    } ?: NO_DEV_FLAGS

    private inline fun <T> decode(json: String?, read: (JSONObject) -> T): T? {
        if (json == null) return null
        return try {
            read(JSONObject(json))
        } catch (_: JSONException) {
            null
        } catch (_: IllegalArgumentException) {
            null // an enum name from an older build
        }
    }
}
