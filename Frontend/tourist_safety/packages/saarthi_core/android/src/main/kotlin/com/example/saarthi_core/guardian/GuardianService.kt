package com.example.saarthi_core.guardian

import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.net.Reach
import com.example.saarthi_core.mesh.SessionState
import android.Manifest
import android.app.ActivityManager
import android.app.Service
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.location.LocationManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.example.saarthi_core.CoreEvents
import com.example.saarthi_core.GuardianStatus
import com.example.saarthi_core.mesh.MeshRuntime
import com.example.saarthi_core.mesh.SosChannel
import com.example.saarthi_core.quick.QuickSos
import com.example.saarthi_core.quick.QuickSosPrefs
import com.example.saarthi_core.quick.ShakeSensor
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch

/**
 * The always-on guardian: a foreground service that keeps the safety score current from movement
 * signals (cell changes, activity transitions, significant motion) instead of polling GPS.
 * Runs without the Flutter engine; restarted by [BootReceiver] and [GuardianWatchdogWorker].
 */
class GuardianService : Service() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private lateinit var runtime: GuardianRuntime
    private lateinit var notification: GuardianNotification
    private var cellWatcher: CellWatcher? = null
    private var motionTrigger: MotionTrigger? = null
    private var ticker: Job? = null
    private var watching = false
    private var shake: ShakeSensor? = null
    private lateinit var quick: QuickSos
    private var passive: PassiveLocationSource? = null

    /** Mode 2 of the notification: what set it off, and the zones the user was inside at the last score. */
    private var riskAlert: RiskAlert? = null
    private var riskZone: String? = null
    private var seenScore: com.example.saarthi_core.SafetyScoreSnapshot? = null
    private var insideZones: Set<String> = emptySet()

    /** Re-renders when a timed line (quick cancel, risk alert, gateway) runs out. */
    private var expiry: Job? = null

    /** Battery saver / power saver / charger changes: the effective tracking mode may have changed. */
    private val powerReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            Log.i(TAG, "power state: ${intent.action}")
            CoreEvents.status(status(context)) // the app re-reads its battery-saver note
            evaluate("power")
        }
    }
    /** Running only for chat over Bluetooth: radios yes, score/location watchers no. */
    private var meshOnly = false

    /** Location switched on or off: update the notification and, if on, place the user now. */
    private val locationModeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            if (locationOn(context)) {
                cellWatcher?.let { if (it.start()) it.refresh() }
                evaluate("location on")
            } else {
                updateNotification()
                // GPS just went away: re-estimate from towers at once, where the phone still reports them, so the
                // approximate position (and its ± tile) shows now rather than at the next cell change.
                cellWatcher?.refresh()
                evaluate("location off")
            }
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        CoreEvents.attach(this)
        NetWatch.start(this)
        SosChannel.ensure(this)
        runtime = GuardianRuntime.get(this)
        notification = GuardianNotification(this).also { it.ensureChannel() }
        quick = QuickSos(this, scope)
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action ?: ACTION_START // null: restarted after the process was killed
        val mesh = MeshRuntime.get(this)
        val share = LiveShare.get(this)
        if (action == ACTION_STOP) {
            runtime.store.guardianEnabled = false
            if (!mesh.needsService() && !share.active()) {
                shutDown()
                return START_NOT_STICKY
            }
            // Something still needs the service. Chat or a share only? Drop the watchers, keep what is needed.
            if (mesh.ownSos() == null) {
                stopWatching(stopMesh = !mesh.needsService())
                if (mesh.needsService()) meshOnly = true
            }
            updateNotification()
            CoreEvents.status(status(this))
            return START_STICKY
        }
        if (action == ACTION_STOP_SHARE) share.stop(tellServer = true)
        // "Turn off" on the offline-chat notification: chat stops keeping the service until the app is opened again.
        if (action == ACTION_CHAT_OFF) mesh.pauseChatBackground()
        if (!(runtime.store.guardianEnabled || mesh.needsService() || share.active()) || !promote()) {
            shutDown()
            return START_NOT_STICKY
        }
        when (action) {
            ACTION_START -> {
                if (runtime.store.guardianEnabled || mesh.ownSos() != null) {
                    startWatching()
                    evaluate("start")
                } else if (mesh.needsService()) {
                    startMeshOnly()
                }
                share.begin() // live sharing, if one is running (also after a restart)
            }
            ACTION_REFRESH -> evaluate("user", userRefresh = true)
            ACTION_TICK -> evaluate("watchdog")
            ACTION_TOGGLE_SCANNER -> {
                runtime.store.scannerEnabled = !runtime.store.scannerEnabled
                MeshRuntime.get(this).refreshRadios()
                updateNotification()
                CoreEvents.status(status(this))
            }
            ACTION_UPDATE, ACTION_REPOST -> updateNotification() // REPOST: swiped away, put it back at once
            ACTION_STOP_SHARE, ACTION_CHAT_OFF -> updateNotification()
            ACTION_DISMISS_ALERT -> {
                riskAlert = null
                riskZone = null
                androidx.core.app.NotificationManagerCompat.from(this).cancel(GuardianNotification.ALERT_ID)
                updateNotification()
            }
            ACTION_DISMISS_NEARBY -> {
                mesh.dismissNearbySos()
                updateNotification()
            }
            ACTION_IM_SAFE -> {
                // Only offered in the first minute after sending (design D7); the phone was unlocked to tap it.
                if (mesh.cancelSos()) Log.i(TAG, "own SOS cancelled from the notification")
                updateNotification()
            }
            ACTION_QUICK_CANCEL -> quick.cancel()
            ACTION_QUICK_PREFS -> applyQuickPrefs()
        }
        return START_STICKY
    }

    /** startForeground with only the service types whose permissions are granted right now. */
    private fun promote(): Boolean {
        val types = permittedTypes(this)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && types == 0) {
            runtime.store.blockedReason = GuardianStartPolicy.NEEDS_PERMISSION
            return false
        }
        val built = buildNotification()
        return try {
            ServiceCompat.startForeground(this, GuardianNotification.NOTIFICATION_ID, built, types)
            markRunning()
            true
        } catch (e: SecurityException) {
            // Location is "while in use" only and we are starting from the background (boot, watchdog).
            val withoutLocation = types and ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION.inv()
            if (withoutLocation == 0) {
                fail("foreground service refused: ${e.message}")
            } else {
                try {
                    ServiceCompat.startForeground(this, GuardianNotification.NOTIFICATION_ID, built, withoutLocation)
                    markRunning()
                    true
                } catch (e2: RuntimeException) {
                    fail("foreground service refused: ${e2.message}")
                }
            }
        } catch (e: IllegalStateException) {
            fail("foreground service start not allowed: ${e.message}")
        }
    }

    private fun markRunning() {
        runtime.store.blockedReason = null
        runtime.store.restartBlocked = false
        if (!running) {
            running = true
            CoreEvents.status(status(this))
            MeshRuntime.peek()?.publishNow() // the mesh state carries serviceRunning
        }
    }

    private fun fail(message: String): Boolean {
        Log.w(TAG, message)
        runtime.store.blockedReason = "Saarthi could not start its protection. Open the app to restart it."
        return false
    }

    private fun startWatching() {
        if (watching) {
            // Started again (e.g. after the user allowed a permission): retry what was refused.
            val cells = cellWatcher?.start()?.also { if (it) cellWatcher?.refresh() } ?: false
            val activity = ActivityWatcher.start(this)
            if (passive?.start() == false) Log.i(TAG, "passive location still unavailable")
            Log.i(TAG, "watchers retried: cells $cells, activity $activity")
            MeshRuntime.get(this).refreshRadios() // e.g. Nearby devices was just allowed
            applyQuickPrefs()
            return
        }
        watching = true
        meshOnly = false
        runtime.observationSource = { cellWatcher?.observations.orEmpty() }
        cellWatcher = CellWatcher(this) { cell ->
            Log.i(TAG, "serving cell $cell")
            runtime.servingCell = cell
            scope.launch {
                runtime.engine.onCellChanged(cell)
                afterEvaluation()
            }
        }.also { if (!it.start()) Log.i(TAG, "cell updates unavailable (location permission)") }
        ActivityWatcher.listener = {
            runtime.movementChanged()
            evaluate("activity")
        }
        if (!ActivityWatcher.start(this)) Log.i(TAG, "activity transitions unavailable (permission)")
        passive = PassiveLocationSource(this) { location ->
            scope.launch {
                runtime.handlePassiveFix(location)
                updateNotification()
            }
        }.also { if (!it.start()) Log.i(TAG, "passive location unavailable (permission)") }
        motionTrigger = MotionTrigger(this) {
            cellWatcher?.refresh()
            evaluate("motion")
        }.also { if (!it.arm()) Log.i(TAG, "significant motion sensor unavailable") }
        ticker = scope.launch {
            while (isActive) {
                delay(nextCheckDelayMs())
                runtime.engine.evaluate("timer")
                afterEvaluation()
            }
        }
        MeshRuntime.get(this).start()
        ContextCompat.registerReceiver(
            this, locationModeReceiver, IntentFilter(LocationManager.MODE_CHANGED_ACTION), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        ContextCompat.registerReceiver(
            this,
            powerReceiver,
            IntentFilter().apply {
                addAction(PowerManager.ACTION_POWER_SAVE_MODE_CHANGED)
                addAction(Intent.ACTION_BATTERY_LOW)
                addAction(Intent.ACTION_BATTERY_OKAY)
                addAction(Intent.ACTION_POWER_CONNECTED)
                addAction(Intent.ACTION_POWER_DISCONNECTED)
            },
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        GuardianWatchdogWorker.schedule(this)
        applyQuickPrefs()
    }

    /** Shake-to-SOS follows the user's switch; only while the guardian runs. */
    private fun applyQuickPrefs() {
        if (QuickSosPrefs.shake(this)) {
            if (shake == null) shake = ShakeSensor(this) { quick.arm() }.also { if (!it.start()) Log.i(TAG, "no accelerometer") }
        } else {
            shake?.stop()
            shake = null
        }
    }

    /** Wake again when the score goes stale; the bounds widen in battery saver (5 to 30 min). */
    private fun nextCheckDelayMs(): Long {
        val (minTick, maxTick) = LocationBudget.tickBoundsMs(runtime.effectiveMode().mode)
        val score = runtime.store.lastScore ?: return minTick
        val still = ActivityWatcher.state(this).stillSinceMs?.let { System.currentTimeMillis() - it >= 10 * 60_000L } ?: false
        val dueIn = ScorePolicy.stalenessMs(score.score.toInt(), still, runtime.effectivePrefs()) -
            (System.currentTimeMillis() - score.updatedAtMs)
        return dueIn.coerceIn(minTick, maxTick)
    }

    private fun evaluate(trigger: String, userRefresh: Boolean = false) {
        scope.launch {
            runtime.engine.evaluate(trigger, userRefresh)
            afterEvaluation()
        }
    }

    /** Notification first (instant), then the slow housekeeping: nearby danger zones, shared cell data. */
    private suspend fun afterEvaluation() {
        checkRisk()
        updateNotification()
        runtime.afterEvaluation()
    }

    /** Every update renders the one notification from the current state (spec §5.7); nothing swaps it out. */
    private fun buildNotification(): android.app.Notification {
        val mesh = MeshRuntime.peek()
        val own = mesh?.ownSos()
        val now = mesh?.clock?.now() ?: System.currentTimeMillis() // the mesh's clock stamped the SOS times
        val store = runtime.store
        // Cached scores may hold an older server's raw reason text.
        val score = store.lastScore?.let { it.copy(reasons = it.reasons.map(ScoreClient::cleanReason)) }
        val input = NotiInput(
            nowMs = now,
            score = score,
            place = score?.areaName,
            estimate = store.lastEstimate,
            locationOn = locationOn(this),
            bluetoothOn = MeshRuntime.bluetoothOn(this) && (own == null || mesh.relayHealthy()),
            offline = NetWatch.reach != Reach.ONLINE,
            ownSos = own,
            ownSosServerHas = own != null && (own.uploaded || own.state == SessionState.ACKED),
            contactsTold = 0,
            phonesHeard = if (own?.echoHeard == true) 1 else 0,
            riskAlert = riskAlert,
            nearbySos = mesh?.nearbySosCount() ?: 0,
            sharing = LiveShare.get(this).takeIf { it.active() }?.spec?.let { ShareInfo(it.label, it.endsAtMs) },
            chatDuty = mesh?.chatWaiting() ?: 0,
            gpsReason = null,
            gatewayUploads = mesh?.gatewayUploads ?: 0,
            gatewayAtMs = mesh?.gatewayAtMs,
            trip = store.tripLine(now),
        )
        var view = NotificationModel.of(input)
        if (!store.guardianEnabled && own == null && input.sharing != null) {
            // Share-only (protection off): only mode 5, no score (spec §5.7).
            view = view.copy(
                mode = NotiMode.SHARING, title = "Sharing your live location",
                line = "With ${input.sharing.label} · until " +
                    java.text.SimpleDateFormat("h:mm a", java.util.Locale.US).format(java.util.Date(input.sharing.endsAtMs ?: now)),
                extra = emptyList(), badge = null, tone = Tone.GOOD, actions = listOf(NotiAction("stop_share", "Stop sharing")),
            )
        }
        if (!store.guardianEnabled && own == null && input.sharing == null) {
            // Protection was stopped; only offline chat keeps the service (Android needs a notification for that).
            // Say so, plainly, instead of showing the safety score as if protection were on.
            view = view.copy(
                mode = NotiMode.CHAT_DUTY, title = "Protection is off",
                line = "Offline chat keeps Bluetooth ready for your messages",
                extra = emptyList(), extraIcons = emptyList(), badge = null, tone = Tone.NEUTRAL,
                actions = listOf(NotiAction("open_chat", "Open"), NotiAction("chat_off", "Turn off")),
            )
        }
        val notes = listOfNotNull(
            if (store.authExpired) "Open Saarthi to sign in again" else null,
            GuardianText.scannerLine(MeshRuntime.available(this), store.scannerEnabled, MeshRuntime.bluetoothOn(this))
                ?.takeIf { !it.startsWith("Listening") && view.mode != NotiMode.OWN_SOS },
        )
        if (notes.isNotEmpty()) view = view.copy(extra = (notes + view.extra).distinct().take(4))
        val quick = own != null && own.state.live && GuardianText.quickCancelLeftMs(own.firstSeenMs, now) > 0
        scheduleExpiry(input, own, now)
        return notification.render(view, quickCancel = quick)
    }

    /** One timer for the next line that runs out: quick cancel, the risk alert, the gateway line, the cancel countdown. */
    private fun scheduleExpiry(i: NotiInput, own: com.example.saarthi_core.mesh.SosSession?, now: Long) {
        val ends = listOfNotNull(
            own?.takeIf { it.state.live }?.let { it.firstSeenMs + GuardianText.QUICK_CANCEL_MS },
            i.riskAlert?.untilMs,
            i.gatewayAtMs?.let { it + 61_000 },
            own?.takeIf { it.wentOverBle && !it.state.live }?.let { now + 60_000 }, // "N min left" ticks down
        ).filter { it > now }
        expiry?.cancel()
        val next = ends.minOrNull() ?: return
        expiry = scope.launch {
            delay(next - now + 500)
            updateNotification()
        }
    }

    /** After each score: a sharp drop, a fall below 50 or walking into a serious zone switches on mode 2 once. */
    private fun checkRisk() {
        val score = runtime.store.lastScore ?: return
        val now = System.currentTimeMillis()
        val zones = (runtime.store.dangerZones + runtime.store.nearbyZones).distinctBy { it.id }
        val inside = zones.filter { Geo.distanceM(score.lat, score.lon, it.lat, it.lon) <= it.radiusM }
            .associate { it.id to it.severity }
        riskAlert?.let { a ->
            // Held for 10 min, or for as long as the user stays inside the zone that raised it.
            if (riskZone != null && riskZone in inside) {
                riskAlert = a.copy(untilMs = maxOf(a.untilMs, now + 60_000))
            } else if (a.untilMs <= now) {
                riskAlert = null
                riskZone = null
            }
        }
        if (seenScore == null) {
            // First score since the service started: a baseline, not news. Restarts must not raise alerts.
            seenScore = score
            insideZones = inside.keys
            return
        }
        if (score.updatedAtMs != seenScore?.updatedAtMs || inside.keys != insideZones) {
            val found = RiskAlerts.detect(seenScore, score, insideZones, inside, emptyMap(), now)
            if (found != null && riskAlert == null) {
                riskAlert = found
                riskZone = inside.filterKeys { it !in insideZones }.filterValues { it >= 0.5 }.maxByOrNull { it.value }?.key
                notification.postRiskHeadsUp(found)
            }
            seenScore = score
            insideZones = inside.keys
        }
    }

    private fun updateNotification() {
        if (!running) return
        try {
            androidx.core.app.NotificationManagerCompat.from(this).notify(GuardianNotification.NOTIFICATION_ID, buildNotification())
        } catch (e: SecurityException) {
            Log.w(TAG, "notification refused: ${e.message}") // POST_NOTIFICATIONS denied: the service keeps working
        }
    }

    private fun startMeshOnly() {
        if (!watching && !meshOnly) {
            meshOnly = true
            MeshRuntime.get(this).start()
        } else {
            MeshRuntime.get(this).refreshRadios()
        }
    }

    private fun stopMeshOnly() {
        if (!meshOnly) return
        meshOnly = false
        MeshRuntime.get(this).stop()
    }

    private fun stopWatching(stopMesh: Boolean = true) {
        if (!watching) return
        watching = false
        shake?.stop()
        shake = null
        quick.cancel()
        cellWatcher?.stop()
        cellWatcher = null
        ActivityWatcher.listener = null
        ActivityWatcher.stop(this)
        motionTrigger?.disarm()
        motionTrigger = null
        passive?.stop()
        passive = null
        runtime.observationSource = null
        ticker?.cancel()
        ticker = null
        unregisterReceiver(locationModeReceiver)
        unregisterReceiver(powerReceiver)
        if (stopMesh) MeshRuntime.get(this).stop()
        runtime.flushCells()
    }

    private fun shutDown() {
        stopMeshOnly()
        stopWatching()
        if (!runtime.store.guardianEnabled) GuardianWatchdogWorker.cancel(this)
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
        if (running) {
            running = false
            CoreEvents.status(status(this))
            MeshRuntime.peek()?.publishNow()
        }
    }

    override fun onDestroy() {
        stopMeshOnly()
        stopWatching()
        scope.cancel()
        if (running) {
            running = false
            CoreEvents.status(status(this))
            MeshRuntime.peek()?.publishNow()
        }
        super.onDestroy()
    }

    enum class StartResult { STARTED, SKIPPED, REFUSED }

    companion object {
        private const val TAG = "SaarthiGuardian"

        /** Shown when the watchdog found the guardian dead and Android would not let it restart. */
        const val RESTART_HINT = "Android may stop Saarthi in the background. Allow it to run unrestricted"

        const val ACTION_START = "com.example.saarthi_core.guardian.START"
        const val ACTION_REFRESH = "com.example.saarthi_core.guardian.REFRESH"
        const val ACTION_TOGGLE_SCANNER = "com.example.saarthi_core.guardian.TOGGLE_SCANNER"
        const val ACTION_STOP = "com.example.saarthi_core.guardian.STOP"
        const val ACTION_TICK = "com.example.saarthi_core.guardian.TICK"
        const val ACTION_UPDATE = "com.example.saarthi_core.guardian.UPDATE"
        const val ACTION_IM_SAFE = "com.example.saarthi_core.guardian.IM_SAFE"
        const val ACTION_QUICK_CANCEL = "com.example.saarthi_core.guardian.QUICK_CANCEL"
        const val ACTION_QUICK_PREFS = "com.example.saarthi_core.guardian.QUICK_PREFS"
        const val ACTION_REPOST = "com.example.saarthi_core.guardian.REPOST"
        const val ACTION_STOP_SHARE = "com.example.saarthi_core.guardian.STOP_SHARE"
        const val ACTION_DISMISS_ALERT = "com.example.saarthi_core.guardian.DISMISS_ALERT"
        const val ACTION_DISMISS_NEARBY = "com.example.saarthi_core.guardian.DISMISS_NEARBY"
        const val ACTION_CHAT_OFF = "com.example.saarthi_core.guardian.CHAT_OFF"

        @Volatile
        var running = false
            private set

        /**
         * Starts (or re-starts) the service. SKIPPED when it could not go foreground now (no
         * permission yet, or protection off): it is then not started at all, because a service
         * started for the foreground that never gets there takes the whole app down. REFUSED when
         * Android refuses a background start.
         */
        fun start(context: Context): StartResult {
            if (running) {
                send(context, ACTION_START) // already foreground: re-apply what is allowed now
                return StartResult.STARTED
            }
            val store = GuardianRuntime.get(context).store
            val decision = GuardianStartPolicy.decide(
                wanted = store.guardianEnabled || MeshRuntime.peek()?.needsService() == true || LiveShare.get(context).active(),
                types = permittedTypes(context),
                sdk = Build.VERSION.SDK_INT,
                foreground = appOnScreen(),
                backgroundLocation = ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
                    PackageManager.PERMISSION_GRANTED,
            )
            if (decision is GuardianStartPolicy.Decision.Skip) {
                decision.reason?.let { store.blockedReason = it }
                Log.i(TAG, "not started: ${decision.reason ?: "nothing to do"}")
                return StartResult.SKIPPED
            }
            return try {
                ContextCompat.startForegroundService(context, Intent(context, GuardianService::class.java).setAction(ACTION_START))
                StartResult.STARTED
            } catch (e: IllegalStateException) { // ForegroundServiceStartNotAllowedException on 31+
                Log.w(TAG, "start refused: ${e.message}")
                StartResult.REFUSED
            }
        }

        private fun appOnScreen(): Boolean {
            val info = ActivityManager.RunningAppProcessInfo()
            ActivityManager.getMyMemoryState(info)
            return info.importance <= ActivityManager.RunningAppProcessInfo.IMPORTANCE_VISIBLE
        }

        /** Sends an action to the running service; no-op when it is not running. */
        fun send(context: Context, action: String) {
            if (!running) return
            try {
                context.startService(Intent(context, GuardianService::class.java).setAction(action))
            } catch (e: IllegalStateException) {
                Log.w(TAG, "send $action refused: ${e.message}")
            }
        }

        fun stop(context: Context) {
            if (running) send(context, ACTION_STOP) else context.stopService(Intent(context, GuardianService::class.java))
        }

        fun locationOn(context: Context): Boolean =
            context.getSystemService(LocationManager::class.java)?.let { LocationManagerCompat.isLocationEnabled(it) } ?: false

        /** Foreground service types we may use now: location and/or connected device. */
        fun permittedTypes(context: Context): Int {
            fun granted(p: String) = ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED
            var types = 0
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return 0 // types do not exist; manifest applies
            if (granted(Manifest.permission.ACCESS_FINE_LOCATION) || granted(Manifest.permission.ACCESS_COARSE_LOCATION)) {
                types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
            }
            val nearby = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                granted(Manifest.permission.BLUETOOTH_SCAN) || granted(Manifest.permission.BLUETOOTH_CONNECT) ||
                    granted(Manifest.permission.BLUETOOTH_ADVERTISE)
            } else {
                true // normal (install-time) Bluetooth permissions below Android 12
            }
            if (nearby) types = types or ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE
            return types
        }

        fun status(context: Context): GuardianStatus {
            val store = GuardianRuntime.get(context).store
            return GuardianStatus(
                enabled = store.guardianEnabled,
                running = running,
                scannerEnabled = store.scannerEnabled,
                scannerActive = MeshRuntime.peek()?.scanning ?: false,
                lastScoreAtMs = store.lastScore?.updatedAtMs,
                blockedReason = store.blockedReason
                    ?: GuardianText.problem(locationOn(context), store.authExpired)
                    ?: if (store.guardianEnabled && store.restartBlocked) RESTART_HINT else null,
            )
        }
    }
}
