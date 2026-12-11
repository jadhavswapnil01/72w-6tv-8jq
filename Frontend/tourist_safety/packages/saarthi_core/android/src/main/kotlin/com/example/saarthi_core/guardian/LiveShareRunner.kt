package com.example.saarthi_core.guardian

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.os.BatteryManager
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import com.example.saarthi_core.CoreEvents
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LiveShareSpec
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.net.NetWatch
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** The pure parts of live sharing: what goes to the server and when it ends. */
object LiveShareRunner {
    /** `POST {baseUrl}/tracking/location/update`, the server's field names. */
    fun body(sessionId: String, lat: Double, lon: Double, accuracyM: Double?, batteryPct: Int?): String = JSONObject()
        .put("session_id", sessionId)
        .put("lat", lat)
        .put("lon", lon)
        .put("accuracy", accuracyM ?: JSONObject.NULL)
        .put("battery_level", batteryPct ?: JSONObject.NULL)
        .toString()

    fun due(nowMs: Long, endsAtMs: Long?): Boolean = endsAtMs == null || nowMs < endsAtMs
}

/**
 * Cleans a live track before anyone sees it: a one-state Kalman filter over position, with the fix's
 * accuracy as its noise. Jitter while standing still averages out instead of drawing a scribble, a coarse
 * fix shortly after good ones barely moves the point, and an impossible jump (a stray Wi-Fi/cell fix
 * hundreds of metres away) is dropped. Movement still comes through: uncertainty grows with time and speed.
 */
class TrackFilter {
    class Point(val lat: Double, val lon: Double, val accuracyM: Double, val timeMs: Long)

    private var lat = 0.0
    private var lon = 0.0
    private var variance = -1.0 // m², < 0 until the first fix
    private var timeMs = 0L

    fun reset() {
        variance = -1.0
    }

    /** The smoothed point, or null when this fix is noise to ignore. */
    fun accept(fLat: Double, fLon: Double, accuracyM: Double?, fixMs: Long, speedMps: Double?): Point? {
        val acc = (accuracyM ?: 50.0).coerceIn(3.0, 2_000.0)
        if (variance < 0 || fixMs - timeMs > RESTART_MS) {
            lat = fLat; lon = fLon; variance = acc * acc; timeMs = fixMs
            return Point(lat, lon, acc, fixMs)
        }
        val dt = ((fixMs - timeMs).coerceAtLeast(0)) / 1000.0
        val moved = Geo.distanceM(lat, lon, fLat, fLon)
        val known = kotlin.math.sqrt(variance)
        // Out of reach for the time that passed, and not a precise fix: a stray, not the person.
        if (dt > 0 && (moved - acc - known) / dt > MAX_SPEED_MPS && acc > PRECISE_M) return null
        // A coarse fix while recent ones were good adds nothing but a wobble.
        if (acc > COARSE_M && known < GOOD_M && dt < 60) return null
        val q = maxOf(WALK_Q, (speedMps ?: 0.0).let { it * it })
        variance += dt * q
        val k = variance / (variance + acc * acc)
        lat += k * (fLat - lat)
        lon += k * (fLon - lon)
        variance *= (1 - k)
        timeMs = fixMs
        return Point(lat, lon, kotlin.math.sqrt(variance), fixMs)
    }

    private companion object {
        const val RESTART_MS = 5 * 60_000L // a long gap: start again from the next fix
        const val MAX_SPEED_MPS = 70.0 // faster than any road trip
        const val PRECISE_M = 25.0
        const val COARSE_M = 80.0
        const val GOOD_M = 40.0
        const val WALK_Q = 3.0 // m²/s: how far a walker's position can drift per second, as variance
    }
}

/**
 * Live sharing inside the core service (spec §5.7, F12): fused high-accuracy fixes at the share's interval,
 * uploaded from native so sharing survives the app being swiped away. The spec is kept on disk, so a
 * restarted service picks it up. [GuardianService] keeps the process alive and shows mode 5.
 */
class LiveShare private constructor(context: Context) {
    private val app = context.applicationContext
    private val prefs = app.getSharedPreferences("saarthi_live_share", Context.MODE_PRIVATE)
    private val fused by lazy { LocationServices.getFusedLocationProviderClient(app) }
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var callback: LocationCallback? = null
    private var endJob: Job? = null
    private var lastUploadMs = 0L
    private var uploading = false
    private val filter = TrackFilter()

    val spec: LiveShareSpec?
        get() {
            val id = prefs.getString(K_ID, null) ?: return null
            return LiveShareSpec(id, prefs.getString(K_LABEL, null) ?: "your group", prefs.getLong(K_ENDS, 0), prefs.getLong(K_EVERY, 15_000))
        }

    fun active(): Boolean = spec?.let { LiveShareRunner.due(System.currentTimeMillis(), it.endsAtMs) } == true

    fun start(s: LiveShareSpec) {
        prefs.edit().putString(K_ID, s.sessionId).putString(K_LABEL, s.label).putLong(K_ENDS, s.endsAtMs)
            .putLong(K_EVERY, s.intervalMs.coerceAtLeast(5_000)).apply()
        stopUpdates()
        lastUploadMs = 0L
        filter.reset()
        begin()
    }

    /** Idempotent: (re)starts fixes for the saved share; ends it if its time is up. */
    @SuppressLint("MissingPermission")
    fun begin() {
        val s = spec ?: return
        if (!LiveShareRunner.due(System.currentTimeMillis(), s.endsAtMs)) {
            stop(tellServer = true)
            return
        }
        if (callback == null && permitted()) {
            val cb = object : LocationCallback() {
                override fun onLocationResult(result: LocationResult) {
                    result.lastLocation?.let { onFix(it) }
                }
            }
            val request = LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, s.intervalMs)
                .setMinUpdateIntervalMillis(s.intervalMs / 2)
                .build()
            try {
                fused.requestLocationUpdates(request, cb, Looper.getMainLooper())
                callback = cb
            } catch (e: SecurityException) {
                Log.w(TAG, "live share: no location permission")
            }
        }
        endJob?.cancel()
        endJob = scope.launch {
            delay((s.endsAtMs - System.currentTimeMillis()).coerceAtLeast(0))
            stop(tellServer = true)
        }
    }

    /** Ends the share here; [tellServer] closes the session there too (the server also times it out). */
    fun stop(tellServer: Boolean) {
        val s = spec
        stopUpdates()
        endJob?.cancel()
        endJob = null
        prefs.edit().clear().apply()
        if (s != null) {
            CoreEvents.liveShare("ended")
            if (tellServer) scope.launch { post("/alerts/live-session/${s.sessionId}/stop", "{}") }
        }
        GuardianService.send(app, GuardianService.ACTION_UPDATE) // re-render, or shut down if nothing else needs it
    }

    private fun stopUpdates() {
        callback?.let { fused.removeLocationUpdates(it) }
        callback = null
    }

    private fun onFix(location: Location) {
        val s = spec ?: return
        val raw = if (location.hasAccuracy()) location.accuracy.toDouble() else null
        val speed = if (location.hasSpeed()) location.speed.toDouble() else null
        val p = filter.accept(location.latitude, location.longitude, raw, location.time, speed) ?: return
        val accuracy = p.accuracyM
        CoreEvents.estimate(LocationEstimate(p.lat, p.lon, accuracy, EstimateSource.GPS, location.time))
        val now = System.currentTimeMillis()
        if (uploading || now - lastUploadMs < s.intervalMs / 2) return
        uploading = true
        lastUploadMs = now
        scope.launch {
            val code = post(
                "/tracking/location/update",
                LiveShareRunner.body(s.sessionId, p.lat, p.lon, accuracy, battery()),
            )
            uploading = false
            when (code) {
                in 200..299 -> CoreEvents.liveShare("sent")
                404, 410 -> stop(tellServer = false) // the server ended this session
                else -> CoreEvents.liveShare("failed")
            }
        }
    }

    /** HTTP status, or -1 when the server could not be reached. */
    private suspend fun post(path: String, body: String): Int = withContext(Dispatchers.IO) {
        val config = GuardianRuntime.get(app).store.config ?: return@withContext -1
        if (NetWatch.forcedOffline) return@withContext -1
        val c = try {
            URL("${config.baseUrl}$path").openConnection() as HttpURLConnection
        } catch (e: IOException) {
            return@withContext -1
        }
        try {
            c.requestMethod = "POST"
            c.connectTimeout = 15_000
            c.readTimeout = 15_000
            c.doOutput = true
            c.setRequestProperty("Content-Type", "application/json")
            c.setRequestProperty("Authorization", "Bearer ${config.authToken}")
            c.setRequestProperty("ngrok-skip-browser-warning", "true")
            c.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            c.responseCode.also { NetWatch.report(c, it) }
        } catch (e: IOException) {
            NetWatch.backendResult(false)
            -1
        } finally {
            c.disconnect()
        }
    }

    private fun battery(): Int? = app.getSystemService(BatteryManager::class.java)
        ?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)?.takeIf { it in 0..100 }

    private fun permitted(): Boolean =
        ContextCompat.checkSelfPermission(app, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED ||
            ContextCompat.checkSelfPermission(app, Manifest.permission.ACCESS_COARSE_LOCATION) == PackageManager.PERMISSION_GRANTED

    companion object {
        private const val TAG = "SaarthiLiveShare"
        private const val K_ID = "id"
        private const val K_LABEL = "label"
        private const val K_ENDS = "ends"
        private const val K_EVERY = "every"

        @Volatile
        private var instance: LiveShare? = null

        fun get(context: Context): LiveShare =
            instance ?: synchronized(this) { instance ?: LiveShare(context).also { instance = it } }
    }
}
