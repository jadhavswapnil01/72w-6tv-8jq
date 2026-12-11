package com.example.saarthi_core.guardian

import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.CoreConfig
import com.example.saarthi_core.DangerZone
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** Tiny authenticated JSON client for the guardian (no Flutter engine). Null result = unreachable or signed out. */
internal object ServerHttp {
    data class Result(val code: Int, val body: String)

    suspend fun request(config: CoreConfig, method: String, path: String, json: String? = null, timeoutMs: Int = 10_000): Result? =
        withContext(Dispatchers.IO) {
            if (config.authToken.isBlank() || NetWatch.forcedOffline) return@withContext null
            var connection: HttpURLConnection? = null
            try {
                connection = URL("${config.baseUrl}$path").openConnection() as HttpURLConnection
                connection.requestMethod = method
                connection.connectTimeout = timeoutMs
                connection.readTimeout = timeoutMs
                connection.setRequestProperty("Accept", "application/json")
                connection.setRequestProperty("Authorization", "Bearer ${config.authToken}")
                connection.setRequestProperty("ngrok-skip-browser-warning", "true")
                if (json != null) {
                    connection.doOutput = true
                    connection.setRequestProperty("Content-Type", "application/json")
                    connection.outputStream.use { it.write(json.toByteArray(Charsets.UTF_8)) }
                }
                val code = connection.responseCode
                NetWatch.report(connection, code)
                val stream = if (code in 200..299) connection.inputStream else connection.errorStream
                Result(code, stream?.bufferedReader()?.use { it.readText() }.orEmpty())
            } catch (_: IOException) {
                NetWatch.backendResult(false)
                null
            } finally {
                connection?.disconnect()
            }
        }
}

data class Contribution(val lat: Double, val lon: Double, val accuracyM: Double, val cells: List<String>, val atMs: Long)

/**
 * The shared cell directory on Saarthi's server: where a cell this phone has never seen is, so a new
 * city does not need a network fix first. Endpoints: POST /cells/lookup, POST /cells/contribute
 * (see backend/cell_directory_reference.py). Contributing is opt-in ([com.example.saarthi_core.CoreStore.shareCellData]).
 */
object CellDirectory {
    data class Hit(val key: String, val lat: Double, val lon: Double, val accuracyM: Double, val samples: Int)

    private const val MAX_KEYS = 20
    private const val NEGATIVE_CACHE_MS = 6 * 60 * 60_000L
    private const val UNSUPPORTED_MS = 24 * 60 * 60_000L

    private var unsupportedUntilMs = 0L
    private val asked = object : LinkedHashMap<String, Long>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, Long>?) = size > 500
    }

    /** "lte:404:010:1234:5678" and "lte:404:10:1234:5678" are the same cell: the server keys are normalised. */
    fun normalise(key: String): String {
        val p = key.split(':')
        if (p.size != 5) return key
        return "${p[0]}:${p[1].trimStart('0').ifEmpty { "0" }}:${p[2].trimStart('0').ifEmpty { "0" }}:${p[3]}:${p[4]}"
    }

    suspend fun lookup(config: CoreConfig, keys: List<String>, nowMs: Long): List<Hit> {
        val wanted = synchronized(this) {
            if (nowMs < unsupportedUntilMs) return emptyList()
            keys.filter { (asked[it] ?: 0L) + NEGATIVE_CACHE_MS < nowMs }.take(MAX_KEYS).also { list -> list.forEach { asked[it] = nowMs } }
        }
        if (wanted.isEmpty()) return emptyList()
        val byNormal = wanted.associateBy { normalise(it) }
        val body = JSONObject().put("cells", JSONArray(byNormal.keys.toList())).toString()
        val response = ServerHttp.request(config, "POST", "/cells/lookup", body) ?: return emptyList()
        if (response.code == 404 || response.code == 405) {
            synchronized(this) { unsupportedUntilMs = nowMs + UNSUPPORTED_MS }
            return emptyList()
        }
        if (response.code !in 200..299) return emptyList()
        // Back to the keys this phone uses.
        return parseLookup(response.body).mapNotNull { hit -> byNormal[hit.key]?.let { hit.copy(key = it) } }
    }

    /** {"cells":[{"key","lat","lon","accuracy_m","samples"}]} */
    fun parseLookup(body: String): List<Hit> = try {
        val rows = JSONObject(body).optJSONArray("cells") ?: JSONArray()
        buildList {
            for (i in 0 until rows.length()) {
                val o = rows.optJSONObject(i) ?: continue
                val key = o.optString("key").ifEmpty { continue }
                if (!o.has("lat") || !o.has("lon")) continue
                add(Hit(key, o.getDouble("lat"), o.getDouble("lon"), o.optDouble("accuracy_m", 1000.0), o.optInt("samples", 1)))
            }
        }
    } catch (_: JSONException) {
        emptyList()
    }

    suspend fun contribute(config: CoreConfig, rows: List<Contribution>, nowMs: Long): Boolean {
        if (rows.isEmpty() || nowMs < synchronized(this) { unsupportedUntilMs }) return false
        val fixes = JSONArray(
            rows.map { r ->
                JSONObject()
                    .put("lat", r.lat)
                    .put("lon", r.lon)
                    .put("accuracy_m", r.accuracyM)
                    .put("cells", JSONArray(r.cells.map(::normalise)))
                    .put("at_ms", r.atMs)
            },
        )
        val response = ServerHttp.request(config, "POST", "/cells/contribute", JSONObject().put("fixes", fixes).toString()) ?: return false
        if (response.code == 404 || response.code == 405) synchronized(this) { unsupportedUntilMs = nowMs + UNSUPPORTED_MS }
        return response.code in 200..299
    }
}

/** When and where the danger zones were last fetched around the phone ("atMs:lat:lon"). */
data class ZoneMark(val atMs: Long, val lat: Double, val lon: Double) {
    fun encode() = "$atMs:$lat:$lon"

    companion object {
        fun decode(s: String?): ZoneMark? {
            val p = s?.split(':') ?: return null
            if (p.size != 3) return null
            return ZoneMark(p[0].toLongOrNull() ?: return null, p[1].toDoubleOrNull() ?: return null, p[2].toDoubleOrNull() ?: return null)
        }
    }
}

/**
 * Danger zones around where the phone is, fetched by the guardian itself so the offline score has
 * zones in any city, not only the cities of the itinerary. Endpoint: GET /geofencing/nearby.
 */
object ZoneSync {
    const val RADIUS_M = 25_000
    private const val MOVE_M = 8_000.0
    private const val EVERY_MS = 6 * 60 * 60_000L

    sealed interface Result {
        data class Ok(val zones: List<DangerZone>) : Result

        /** The server has no such endpoint (404/405, or 422 from a /{id} route that swallowed "nearby"). */
        data object Unsupported : Result

        data class Failed(val reason: String) : Result
    }

    fun due(mark: ZoneMark?, lat: Double, lon: Double, nowMs: Long, saver: Boolean): Boolean {
        if (mark == null) return true
        val every = if (saver) EVERY_MS * 2 else EVERY_MS
        return nowMs - mark.atMs >= every || Geo.distanceM(mark.lat, mark.lon, lat, lon) > MOVE_M
    }

    suspend fun fetch(config: CoreConfig, lat: Double, lon: Double): Result {
        val response = ServerHttp.request(config, "GET", "/geofencing/nearby?lat=$lat&lng=$lon&radius_m=$RADIUS_M", timeoutMs = 15_000)
            ?: return Result.Failed("unreachable")
        return when {
            response.code in intArrayOf(404, 405, 422) -> Result.Unsupported
            response.code !in 200..299 -> Result.Failed("HTTP ${response.code}")
            else -> Result.Ok(parse(response.body))
        }
    }

    /** A JSON array, or {"geofences":[...]} / {"zones":[...]}; keys lat|latitude, lng|lon|longitude. */
    fun parse(body: String): List<DangerZone> = try {
        val text = body.trim()
        val rows = if (text.startsWith("[")) {
            JSONArray(text)
        } else {
            JSONObject(text).let { it.optJSONArray("geofences") ?: it.optJSONArray("zones") ?: JSONArray() }
        }
        buildList {
            for (i in 0 until rows.length()) {
                val o = rows.optJSONObject(i) ?: continue
                val lat = number(o, "lat", "latitude") ?: continue
                val lon = number(o, "lng", "lon", "longitude") ?: continue
                if (lat == 0.0 && lon == 0.0) continue
                val radius = (number(o, "radius") ?: 0.0).let { if (it > 0) it else 100.0 }
                val severity = (number(o, "severity_score") ?: 0.5).coerceIn(0.0, 1.0)
                val id = o.opt("id")?.takeIf { it != JSONObject.NULL }?.toString() ?: "$lat,$lon"
                add(DangerZone(id, lat, lon, radius, severity))
            }
        }
    } catch (_: JSONException) {
        emptyList()
    }

    private fun number(o: JSONObject, vararg names: String): Double? =
        names.firstNotNullOfOrNull { n -> if (o.has(n) && !o.isNull(n)) o.optDouble(n).takeIf { !it.isNaN() } else null }
}
