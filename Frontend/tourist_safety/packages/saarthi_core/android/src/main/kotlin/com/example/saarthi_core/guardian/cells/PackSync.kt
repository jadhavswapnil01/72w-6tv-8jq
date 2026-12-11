package com.example.saarthi_core.guardian.cells

import com.example.saarthi_core.CoreConfig
import com.example.saarthi_core.net.NetWatch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import org.json.JSONObject

/** Which cell packs the phone should hold, and fetching them (online only). */
object PackSync {
    private const val STALE_MS = 30L * 24 * 3600 * 1000
    private const val TIMEOUT_MS = 20_000
    const val PRECISION = 4

    /** The tile you are in, its 8 neighbours, and the tiles of the trip's places. */
    fun wanted(current: String?, trips: List<String>): Set<String> {
        val out = LinkedHashSet<String>()
        if (current != null) {
            out.add(current)
            out.addAll(Geohash.neighbours(current))
        }
        out.addAll(trips)
        return out
    }

    fun stale(versionAgeMs: Long): Boolean = versionAgeMs > STALE_MS

    /** Tiles worth fetching now: missing, or older than 30 days. */
    fun due(wanted: Set<String>, fetchedAt: Map<String, Long>, nowMs: Long): List<String> =
        wanted.filter { t -> fetchedAt[t]?.let { stale(nowMs - it) } ?: true }

    /** Downloads [tiles] into [store]; returns how many were stored. Only called while the server is reachable. */
    suspend fun fetch(config: CoreConfig, store: CellPackStore, tiles: List<String>, nowMs: Long): Int = withContext(Dispatchers.IO) {
        if (tiles.isEmpty() || NetWatch.forcedOffline) return@withContext 0
        var stored = 0
        try {
            val list = get(config, "/cells/packs?tiles=${tiles.joinToString(",")}") ?: return@withContext 0
            val packs = JSONObject(String(list, Charsets.UTF_8)).getJSONArray("packs")
            for (i in 0 until packs.length()) {
                val url = packs.getJSONObject(i).getString("url")
                val bytes = get(config, url) ?: continue
                store.importPack(CellPack.parse(bytes), nowMs)
                stored++
            }
        } catch (_: IOException) {
        } catch (_: IllegalArgumentException) {
        }
        stored
    }

    private fun get(config: CoreConfig, path: String): ByteArray? {
        val c = URL("${config.baseUrl}$path").openConnection() as HttpURLConnection
        return try {
            c.connectTimeout = TIMEOUT_MS
            c.readTimeout = TIMEOUT_MS
            c.setRequestProperty("Authorization", "Bearer ${config.authToken}")
            c.setRequestProperty("ngrok-skip-browser-warning", "true")
            val code = c.responseCode
            NetWatch.report(c, code)
            if (code in 200..299) c.inputStream.use { it.readBytes() } else null
        } finally {
            c.disconnect()
        }
    }
}
