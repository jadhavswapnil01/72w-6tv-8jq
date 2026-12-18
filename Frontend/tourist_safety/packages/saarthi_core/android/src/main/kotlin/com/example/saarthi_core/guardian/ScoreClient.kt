package com.example.saarthi_core.guardian

import kotlin.math.roundToInt
import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.CoreConfig
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

sealed interface FetchResult {
    data class Ok(val score: SafetyScoreSnapshot) : FetchResult

    /** The stored token was rejected: the user must open the app (which re-configures the core). */
    data object Unauthorized : FetchResult

    data class Failed(val reason: String) : FetchResult
}

/** POST {baseUrl}/safety-scores/calculate, without the Flutter engine. */
object ScoreClient {
    private const val TIMEOUT_MS = 15_000
    private const val MAX_REASONS = 6
    private val LEADING_SYMBOLS = Regex("^[^\\p{L}\\p{N}]+")

    suspend fun fetch(config: CoreConfig, at: LocationEstimate, nowMs: Long): FetchResult = withContext(Dispatchers.IO) {
        if (NetWatch.forcedOffline) return@withContext FetchResult.Failed("act offline")
        val connection = try {
            URL("${config.baseUrl}/safety-scores/calculate").openConnection() as HttpURLConnection
        } catch (e: IOException) {
            return@withContext FetchResult.Failed(e.message ?: "bad url")
        }
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.doOutput = true
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("Accept", "application/json")
            connection.setRequestProperty("Authorization", "Bearer ${config.authToken}")
            connection.setRequestProperty("ngrok-skip-browser-warning", "true")
            val body = JSONObject().put("latitude", at.lat).put("longitude", at.lon).toString()
            connection.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            val code = connection.responseCode
            NetWatch.report(connection, code)
            when (code) {
                401, 403 -> FetchResult.Unauthorized
                in 200..299 -> {
                    val text = connection.inputStream.bufferedReader().use { it.readText() }
                    parse(text, at, nowMs)?.let { FetchResult.Ok(it) } ?: FetchResult.Failed("unexpected response")
                }
                else -> FetchResult.Failed("HTTP $code")
            }
        } catch (e: IOException) {
            NetWatch.backendResult(false)
            FetchResult.Failed(e.message ?: e.javaClass.simpleName)
        } finally {
            connection.disconnect()
        }
    }

    /** The server's CombinedSafetyScoreResponse as a snapshot; null when it is not one. */
    fun parse(body: String, at: LocationEstimate, nowMs: Long): SafetyScoreSnapshot? = try {
        val o = JSONObject(body)
        if (!o.has("safety_score")) {
            null
        } else {
            val score = o.getInt("safety_score").coerceIn(0, 100)
            // Zone reasons first: they are about where the user is standing. Then what changes soon
            // ("Drops to 58 after 9 pm"), the weather, and health (servers before v2 send only zones and health).
            val later = o.optString("later", "").takeIf { it.isNotBlank() && it != "null" }
            val reasons = (strings(o.optJSONArray("geofence_reasons")) + listOfNotNull(later) +
                strings(o.optJSONArray("weather_reasons")) + strings(o.optJSONArray("health_reasons")))
                .map(::cleanReason)
                .filter { it.isNotEmpty() }
                .distinct()
                .take(MAX_REASONS)
            SafetyScoreSnapshot(
                score = score.toLong(),
                risk = ScorePolicy.riskFor(score), // from the score band, never the server's category word
                updatedAtMs = nowMs,
                source = ScoreSource.ONLINE,
                lat = at.lat,
                lon = at.lon,
                accuracyM = at.accuracyM,
                reasons = reasons,
                areaName = null,
            )
        }
    } catch (_: JSONException) {
        null
    }

    /** The server prefixes reasons with emoji; the app shows plain text. */
    fun cleanReason(reason: String): String {
        val plain = reason.replace(LEADING_SYMBOLS, "").trim()
        // Older servers: "MEDIUM: Analyzed: land slide (20.8m away) - LLM error (BERT prediction used)".
        val m = ZONE_REASON.matchEntire(plain) ?: return plain
        val level = m.groupValues[1].lowercase().replaceFirstChar { it.uppercase() }
        val what = m.groupValues[2].trim().replace(Regex("\\s+"), " ").let { if (it.length > 60) it.take(57).trimEnd() + "…" else it }
        val metres = m.groupValues[3].toDoubleOrNull()
        val away = when {
            metres == null -> ""
            metres < 1000 -> " (${maxOf(10, (metres / 10).roundToInt() * 10)} m away)"
            else -> " (${String.format(java.util.Locale.US, "%.1f", metres / 1000)} km away)"
        }
        return "$level risk zone: $what$away"
    }

    private val ZONE_REASON =
        Regex("""(?i)(critical|high|medium|low)\s*:\s*(?:analy[sz]ed\s*:\s*)?(.+?)\s*\(([\d.]+)\s*m away\)(?:\s*-.*)?""")

    private fun strings(a: JSONArray?): List<String> =
        if (a == null) emptyList() else List(a.length()) { a.optString(it) }
}
