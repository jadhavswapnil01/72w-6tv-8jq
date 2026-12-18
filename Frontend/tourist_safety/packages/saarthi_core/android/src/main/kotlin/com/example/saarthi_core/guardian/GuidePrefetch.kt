package com.example.saarthi_core.guardian

import android.content.Context
import android.location.Location
import android.util.Log
import com.example.saarthi_core.CoreConfig
import com.example.saarthi_core.TripPlace
import com.example.saarthi_core.net.NetWatch
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.File
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.net.URLEncoder

/**
 * City guides fetched by the guardian while the app is closed: the guide of the city the traveller is in, and
 * of the next stop of the trip once it is within reach (the server decides: 150 km or 3 days). Asks the server
 * at most every 30 minutes, sooner after moving 10 km, and only while it answers.
 *
 * The app and the guardian share `files/guides`: the app writes `state.json` (the guides it has, the trip with
 * dates); the guardian saves each guide it fetches into `inbox/`, and the app takes them in when it next runs.
 */
object GuidePrefetch {
    private const val TAG = "GuidePrefetch"
    private const val EVERY_MS = 30 * 60_000L
    private const val MIN_GAP_MS = 5 * 60_000L
    private const val MOVED_M = 10_000f
    private const val TIMEOUT_MS = 20_000

    @Volatile private var lastRunMs = 0L
    @Volatile private var lastLat = Double.NaN
    @Volatile private var lastLon = Double.NaN
    @Volatile private var running = false

    fun maybeRun(
        context: Context,
        scope: CoroutineScope,
        config: () -> CoreConfig?,
        trips: () -> List<TripPlace>,
        lat: Double,
        lon: Double,
        online: Boolean,
    ) {
        if (!online || running || NetWatch.forcedOffline) return
        val now = System.currentTimeMillis()
        if (now - lastRunMs < MIN_GAP_MS) return
        val moved = lastLat.isNaN() || distance(lastLat, lastLon, lat, lon) > MOVED_M
        if (!moved && now - lastRunMs < EVERY_MS) return
        val cfg = config() ?: return
        running = true
        lastRunMs = now
        lastLat = lat
        lastLon = lon
        scope.launch(Dispatchers.IO) {
            try {
                val got = run(context.applicationContext, cfg, trips(), lat, lon)
                if (got > 0) Log.i(TAG, "$got city guide(s) saved for the app")
            } catch (e: IOException) {
                Log.i(TAG, "guides: ${e.message}")
            } catch (e: JSONException) {
                Log.w(TAG, "guides: unexpected answer: ${e.message}")
            } catch (e: Exception) {
                // Never let a guide download take the guardian down.
                Log.w(TAG, "guides: ${e.javaClass.simpleName}: ${e.message}")
            } finally {
                running = false
            }
        }
    }

    private fun distance(aLat: Double, aLon: Double, bLat: Double, bLon: Double): Float {
        val out = FloatArray(1)
        Location.distanceBetween(aLat, aLon, bLat, bLon, out)
        return out[0]
    }

    private fun run(context: Context, config: CoreConfig, trips: List<TripPlace>, lat: Double, lon: Double): Int {
        val dir = File(context.filesDir, "guides")
        val inbox = File(dir, "inbox")
        val state = try {
            JSONObject(File(dir, "state.json").readText())
        } catch (_: Exception) {
            JSONObject()
        }
        val have = state.optJSONObject("have") ?: JSONObject()
        // The app's copy of the trip has dates; without it, the stops the app last gave the guardian, in order.
        val trip = state.optJSONArray("trip") ?: JSONArray().also { a ->
            trips.sortedBy { it.order }.forEach { a.put(JSONObject().put("name", it.name).put("lat", it.lat).put("lng", it.lon)) }
        }
        val body = JSONObject().put("lat", lat).put("lng", lon).put("trip", trip).put("have", JSONObject())
        val plan = request(config, "/v2/kb/prefetch", body.toString()) ?: return 0
        val cities = JSONObject(String(plan, Charsets.UTF_8)).optJSONArray("cities") ?: return 0
        var saved = 0
        for (i in 0 until cities.length()) {
            val c = cities.getJSONObject(i)
            if (c.optString("download") != "now") continue
            val legacy = c.optJSONObject("legacy_guide") ?: continue
            val name = legacy.optString("name").takeIf { it.isNotBlank() } ?: continue
            val version = legacy.optInt("version", 0)
            if (have.optInt(name, 0) >= version) continue
            val file = File(inbox, slug(name) + ".json")
            if (file.exists() && waiting(file) >= version) continue
            val path = "/knowledge-base/get-kb-json/" + URLEncoder.encode(name, "UTF-8").replace("+", "%20")
            val guide = request(config, path, null) ?: continue
            inbox.mkdirs()
            val tmp = File(inbox, slug(name) + ".tmp")
            tmp.writeBytes(guide)
            if (tmp.renameTo(file)) saved++ else tmp.delete()
        }
        return saved
    }

    /** Version of a guide already waiting in the inbox for the app. */
    private fun waiting(file: File): Int = try {
        JSONObject(file.readText()).optInt("version", 0)
    } catch (_: Exception) {
        0
    }

    private fun slug(name: String): String = name.lowercase().replace(Regex("[^a-z0-9]"), "_")

    private fun request(config: CoreConfig, path: String, json: String?): ByteArray? {
        val c = URL("${config.baseUrl}$path").openConnection() as HttpURLConnection
        return try {
            c.connectTimeout = TIMEOUT_MS
            c.readTimeout = TIMEOUT_MS
            c.setRequestProperty("Authorization", "Bearer ${config.authToken}")
            c.setRequestProperty("ngrok-skip-browser-warning", "true")
            if (json != null) {
                c.requestMethod = "POST"
                c.doOutput = true
                c.setRequestProperty("Content-Type", "application/json")
                c.outputStream.use { it.write(json.toByteArray(Charsets.UTF_8)) }
            }
            val code = c.responseCode
            NetWatch.report(c, code)
            if (code in 200..299) c.inputStream.use { it.readBytes() } else null
        } finally {
            c.disconnect()
        }
    }
}
