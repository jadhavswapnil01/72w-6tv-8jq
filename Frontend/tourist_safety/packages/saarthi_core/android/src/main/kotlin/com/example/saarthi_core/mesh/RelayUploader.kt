package com.example.saarthi_core.mesh

import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.CoreConfig
import com.example.saarthi_core.LocationEstimate
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.util.Base64

sealed interface UploadOutcome {
    class Ok(val results: List<RelayResult>, val serverMs: Long = 0) : UploadOutcome
    data object Unauthorized : UploadOutcome
    class Failed(val reason: String) : UploadOutcome
}

/** `POST {baseUrl}/mesh/relay`: frames heard nearby go up, ACK / CANCEL_ACK frames come back. */
object RelayUploader {
    private const val TIMEOUT_MS = 15_000

    fun body(frames: List<ByteArray>, at: LocationEstimate?): String {
        val o = JSONObject().put("packets", JSONArray(frames.map { Base64.getEncoder().encodeToString(it) }))
        if (at != null) o.put("relay_lat", at.lat).put("relay_lon", at.lon)
        return o.toString()
    }

    fun parse(body: String): List<RelayResult>? = try {
        val a = JSONObject(body).getJSONArray("results")
        (0 until a.length()).map { i ->
            val r = a.getJSONObject(i)
            RelayResult(
                index = r.getInt("index"),
                status = r.getString("status"),
                stop = if (r.isNull("stop")) null else Base64.getDecoder().decode(r.getString("stop")),
            )
        }
    } catch (e: JSONException) {
        null
    } catch (e: IllegalArgumentException) {
        null
    }

    suspend fun upload(config: CoreConfig, frames: List<ByteArray>, at: LocationEstimate?): UploadOutcome =
        withContext(Dispatchers.IO) {
            if (NetWatch.forcedOffline) return@withContext UploadOutcome.Failed("act offline")
            val connection = try {
                URL("${config.baseUrl}/mesh/relay").openConnection() as HttpURLConnection
            } catch (e: IOException) {
                return@withContext UploadOutcome.Failed(e.message ?: "bad url")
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
                connection.outputStream.use { it.write(body(frames, at).toByteArray(Charsets.UTF_8)) }
                val code = connection.responseCode
                NetWatch.report(connection, code)
                when (code) {
                    401, 403 -> UploadOutcome.Unauthorized
                    in 200..299 -> parse(connection.inputStream.bufferedReader().use { it.readText() })
                        ?.let { UploadOutcome.Ok(it, connection.date) } ?: UploadOutcome.Failed("unexpected response")
                    else -> UploadOutcome.Failed("HTTP $code")
                }
            } catch (e: IOException) {
                NetWatch.backendResult(false)
                UploadOutcome.Failed(e.message ?: e.javaClass.simpleName)
            } finally {
                connection.disconnect()
            }
        }
}
