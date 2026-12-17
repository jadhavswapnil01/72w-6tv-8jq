package com.example.saarthi_core.net

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import com.example.saarthi_core.CoreEvents
import com.example.saarthi_core.CoreStore
import com.example.saarthi_core.ReachState
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors

/**
 * The phone's reach (spec §5.1) for everything native: the radios, uploads and the guardian.
 * Android tells us about validation and captive portals; the HTTP call sites tell us whether the
 * Saarthi server answers ([report]). [ReachMachine] turns both into ONLINE / OFFLINE with hysteresis.
 */
object NetWatch {
    private const val TAG = "SaarthiNet"
    private const val TICK_MS = 1_000L
    private const val PROBE_EVERY_MS = 5_000L
    /** Probes that keep failing on a working network back off to this (the server is down, not the phone's link). */
    private const val PROBE_MAX_MS = 60_000L
    private const val PROBE_TIMEOUT_MS = 4_000

    private val machine = ReachMachine(now = { SystemClock.elapsedRealtime() })
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "saarthi-netwatch").apply { isDaemon = true } }
    private val listeners = CopyOnWriteArrayList<(Reach) -> Unit>()
    private var app: Context? = null
    private var tickPosted = false
    private var lastProbeMs = 0L
    private var probeGapMs = PROBE_EVERY_MS
    private var lastNetwork: Network? = null
    private var probing = false

    /** The developer "Act offline" switch: native HTTP call sites refuse the server while it is on. */
    @Volatile var forcedOffline = false
        private set

    val reach: Reach get() = synchronized(this) { machine.reach }

    fun start(context: Context) {
        synchronized(this) {
            if (app != null) return
            app = context.applicationContext
        }
        val appContext = context.applicationContext
        setForcedOffline(CoreStore(appContext).devFlags.actOffline)
        val cm = appContext.getSystemService(ConnectivityManager::class.java)
        try {
            cm?.registerDefaultNetworkCallback(object : ConnectivityManager.NetworkCallback() {
                override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                    // A different network (not a signal-strength update of the same one): try the server again soon.
                    if (network != lastNetwork) probeGapMs = PROBE_EVERY_MS
                    lastNetwork = network
                    update {
                        onNetwork(
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
                            caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_CAPTIVE_PORTAL),
                        )
                    }
                }

                override fun onLost(network: Network) = update { onNetwork(validated = false, captive = false) }
            }, main)
        } catch (e: RuntimeException) {
            Log.w(TAG, "network callback unavailable", e) // reach then follows backend results only
        }
        main.post { scheduleTick() }
    }

    fun listen(listener: (Reach) -> Unit) {
        listeners += listener
    }

    fun setForcedOffline(on: Boolean) {
        forcedOffline = on
        update { setForcedOffline(on) }
    }

    fun backendResult(ok: Boolean) = update { onBackendResult(ok) }

    /** Reports an HTTP answer: below 500 means the server answered, unless ngrok answered for an offline tunnel. */
    fun report(connection: HttpURLConnection, code: Int) {
        backendResult(code < 500 && connection.getHeaderField("ngrok-error-code") == null)
    }

    private fun update(change: ReachMachine.() -> Unit) {
        val before: Reach
        val after: Reach
        synchronized(this) {
            before = machine.reach
            machine.change()
            after = machine.reach
        }
        if (before != after) main.post { announce(after) }
        main.post { scheduleTick() }
    }

    private fun announce(reach: Reach) {
        Log.i(TAG, "reach ${reach.name.lowercase()}${if (forcedOffline) " (act offline)" else ""}")
        CoreEvents.reach(reach.toPigeon())
        listeners.forEach { l ->
            try { l(reach) } catch (e: RuntimeException) { Log.w(TAG, "reach listener failed", e) }
        }
    }

    /** Main thread only. Ticks run only while the start grace or a promotion is pending. */
    private fun scheduleTick() {
        val wanted = synchronized(this) { machine.needsTick || machine.wantsProbe }
        if (!wanted || tickPosted) return
        tickPosted = true
        main.postDelayed({
            tickPosted = false
            update { tick() }
            maybeProbe()
        }, TICK_MS)
    }

    private fun maybeProbe() {
        val now = SystemClock.elapsedRealtime()
        val wants = synchronized(this) { machine.wantsProbe }
        if (!wants || probing || now - lastProbeMs < probeGapMs) return
        val baseUrl = app?.let { CoreStore(it).config?.baseUrl }?.takeIf { it.isNotBlank() } ?: return
        probing = true
        lastProbeMs = now
        io.execute {
            var connection: HttpURLConnection? = null
            var answered = false
            try {
                connection = URL("$baseUrl/health").openConnection() as HttpURLConnection
                connection.connectTimeout = PROBE_TIMEOUT_MS
                connection.readTimeout = PROBE_TIMEOUT_MS
                connection.setRequestProperty("ngrok-skip-browser-warning", "true")
                val code = connection.responseCode
                report(connection, code)
                answered = code < 500 && connection.getHeaderField("ngrok-error-code") == null
            } catch (_: Exception) {
                backendResult(false)
            } finally {
                connection?.disconnect()
                // Every 5 s at first; while the server keeps not answering, 10, 20, 40, then once a minute, so a long
                // outage does not keep the phone's radio awake (each probe holds mobile data on for several seconds).
                main.post {
                    probing = false
                    probeGapMs = if (answered) PROBE_EVERY_MS else (probeGapMs * 2).coerceAtMost(PROBE_MAX_MS)
                }
            }
        }
    }
}

fun Reach.toPigeon(): ReachState = if (this == Reach.ONLINE) ReachState.ONLINE else ReachState.OFFLINE
