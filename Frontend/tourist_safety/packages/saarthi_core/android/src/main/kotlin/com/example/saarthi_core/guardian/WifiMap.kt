package com.example.saarthi_core.guardian

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.net.wifi.ScanResult
import android.net.wifi.WifiManager
import android.os.SystemClock
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import org.json.JSONArray
import org.json.JSONException
import java.security.MessageDigest
import kotlin.math.max
import kotlin.math.min

data class WifiEntry(
    val lat: Double,
    val lon: Double,
    val accuracyM: Double,
    val samples: Int,
    val seenAtMs: Long,
    /** Seen in two far-apart places: a hotspot, a train's router. Never used for positioning. */
    val unreliable: Boolean,
)

/**
 * Where each Wi-Fi access point is, learned on this phone from good fixes (<= 100 m). Lets the
 * guardian place the user from the OS's cached scan alone: no GPS, no network, no extra radio use.
 * Keys are hashes of the BSSID. LRU-bounded at [MAX_APS]; thread-safe.
 */
class WifiMap {
    private val aps = object : LinkedHashMap<String, WifiEntry>(128, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, WifiEntry>?) = size > MAX_APS
    }

    @Volatile
    private var dirty = false

    val size: Int
        @Synchronized get() = aps.size

    @Synchronized
    fun lookup(id: String): WifiEntry? = aps[id]

    @Synchronized
    fun learn(id: String, lat: Double, lon: Double, fixAccuracyM: Double, nowMs: Long) {
        if (fixAccuracyM > MAX_LEARN_ACCURACY_M) return
        val old = aps[id]
        dirty = true
        if (old == null) {
            aps[id] = WifiEntry(lat, lon, max(MIN_ACCURACY_M, fixAccuracyM), 1, nowMs, false)
            return
        }
        if (old.unreliable) return
        if (Geo.distanceM(old.lat, old.lon, lat, lon) > MOVING_AP_M) {
            aps[id] = old.copy(unreliable = true, seenAtMs = nowMs)
            return
        }
        val n = min(old.samples, MAX_WEIGHT).toDouble() // capped so the mean can still follow a moved router
        val meanLat = (old.lat * n + lat) / (n + 1)
        val meanLon = (old.lon * n + lon) / (n + 1)
        val spread = Geo.distanceM(meanLat, meanLon, lat, lon) + fixAccuracyM * 0.5
        val accuracy = max(MIN_ACCURACY_M, 0.7 * old.accuracyM + 0.3 * spread)
        aps[id] = WifiEntry(meanLat, meanLon, accuracy, old.samples + 1, nowMs, false)
    }

    /** True once since the last call if anything was learned (so unchanged maps are not rewritten). */
    @Synchronized
    fun consumeDirty(): Boolean = dirty.also { dirty = false }

    /** [[id, lat, lon, accuracyM, samples, seenAtMs, unreliable(0|1)], ...] oldest first. */
    @Synchronized
    fun toJson(): String = JSONArray(
        aps.map { (k, e) -> JSONArray(listOf(k, e.lat, e.lon, e.accuracyM, e.samples, e.seenAtMs, if (e.unreliable) 1 else 0)) },
    ).toString()

    companion object {
        const val MAX_APS = 3000
        private const val MAX_LEARN_ACCURACY_M = 100.0
        private const val MIN_ACCURACY_M = 40.0
        private const val MOVING_AP_M = 500.0
        private const val MAX_WEIGHT = 10

        fun fromJson(json: String?): WifiMap {
            val map = WifiMap()
            if (json == null) return map
            try {
                val rows = JSONArray(json)
                for (i in 0 until rows.length()) {
                    val r = rows.getJSONArray(i)
                    map.aps[r.getString(0)] = WifiEntry(
                        r.getDouble(1), r.getDouble(2), r.getDouble(3), r.getInt(4), r.getLong(5), r.optInt(6, 0) == 1,
                    )
                }
            } catch (_: JSONException) {
                return WifiMap()
            }
            map.dirty = false
            return map
        }
    }
}

/** Persists the [WifiMap] in its own prefs file. */
class WifiMapStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("saarthi_wifimap", Context.MODE_PRIVATE)

    fun load(): WifiMap = WifiMap.fromJson(prefs.getString(KEY, null))

    fun save(map: WifiMap) = prefs.edit { putString(KEY, map.toJson()) }

    private companion object {
        const val KEY = "aps"
    }
}

/**
 * The access points the OS has already scanned. Reading the cache costs nothing (the OS scans on its
 * own schedule and throttles apps that ask for scans), so this never calls startScan.
 * Needs ACCESS_FINE_LOCATION and location switched on; otherwise it returns nothing.
 */
class WifiScanner(context: Context) {
    private val context = context.applicationContext
    private val wifi = this.context.getSystemService(WifiManager::class.java)

    @SuppressLint("MissingPermission")
    fun observations(maxAgeMs: Long = 5 * 60_000L): List<WifiObservation> {
        val manager = wifi ?: return emptyList()
        if (ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) != PackageManager.PERMISSION_GRANTED) {
            return emptyList()
        }
        val nowUs = SystemClock.elapsedRealtime() * 1000 // ScanResult.timestamp: microseconds since boot
        val results = try {
            manager.scanResults.orEmpty()
        } catch (_: SecurityException) {
            return emptyList()
        }
        return results.asSequence()
            .filter { nowUs - it.timestamp <= maxAgeMs * 1000 }
            .filter { usable(it) }
            .map { WifiObservation(idOf(it.BSSID), it.level) }
            .sortedByDescending { it.rssi }
            .take(MAX_OBSERVATIONS)
            .toList()
    }

    private fun usable(r: ScanResult): Boolean {
        val bssid = r.BSSID ?: return false
        if (r.level < MIN_RSSI) return false
        // Locally administered MAC (bit 1 of the first octet): phones' hotspots and virtual APs move.
        val first = bssid.take(2).toIntOrNull(16) ?: return false
        if (first and 0x02 != 0) return false
        @Suppress("DEPRECATION")
        val ssid = r.SSID.orEmpty()
        return !ssid.endsWith("_nomap", ignoreCase = true) // the owner's opt-out from location databases
    }

    private companion object {
        const val MAX_OBSERVATIONS = 20
        const val MIN_RSSI = -90

        fun idOf(bssid: String): String {
            val digest = MessageDigest.getInstance("SHA-256").digest(bssid.lowercase().toByteArray(Charsets.UTF_8))
            return digest.take(8).joinToString("") { "%02x".format(it) }
        }
    }
}
