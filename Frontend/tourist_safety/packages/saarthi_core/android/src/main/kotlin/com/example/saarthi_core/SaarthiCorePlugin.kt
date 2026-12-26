package com.example.saarthi_core

import com.example.saarthi_core.fences.ZoneFences
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding

import com.example.saarthi_core.chat.ChatHeadless

import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.net.toPigeon
import android.bluetooth.BluetoothAdapter
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.location.LocationManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.os.VibratorManager
import android.telephony.TelephonyManager
import androidx.core.content.ContextCompat
import com.example.saarthi_core.guardian.ActivityWatcher
import com.example.saarthi_core.guardian.GuardianRuntime
import com.example.saarthi_core.guardian.GuardianService
import com.example.saarthi_core.guardian.GuardianStartPolicy
import com.example.saarthi_core.mesh.MeshIdentity
import com.example.saarthi_core.mesh.MeshPeer
import com.example.saarthi_core.mesh.MeshRuntime
import com.example.saarthi_core.mesh.SosChannel
import com.example.saarthi_core.me.Outbox
import com.example.saarthi_core.media.MediaChannel
import com.example.saarthi_core.quick.QuickSosPrefs
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodChannel
import java.util.Locale
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import com.example.saarthi_core.reminders.PlaceReminders

/**
 * Bridges the Dart [SaarthiCoreHostApi] to the native core. All state lives in [CoreStore]
 * so the guardian service can run without any Flutter engine attached.
 */
class SaarthiCorePlugin : FlutterPlugin, ActivityAware, SaarthiCoreHostApi {
    private lateinit var context: Context
    private lateinit var store: CoreStore
    private var locationChannel: MethodChannel? = null
    private var memoryChannel: MethodChannel? = null
    private var remindersChannel: MethodChannel? = null
    private val remindersChanged: () -> Unit = { meScope.launch { remindersChannel?.invokeMethod("changed", null) } }
    private var meChannel: MethodChannel? = null
    private var payChannel: MethodChannel? = null
    private var mediaChannel: MediaChannel? = null

    /** Location switched on or off changes what blocks live scores: tell the app at once. */
    private val locationModeReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) = CoreEvents.status(getStatus())
    }

    /** Bluetooth switched on or off: publish the mesh state so every card and the SOS screen tell the truth at once. */
    private val bluetoothReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            when (intent.getIntExtra(BluetoothAdapter.EXTRA_STATE, BluetoothAdapter.ERROR)) {
                BluetoothAdapter.STATE_ON, BluetoothAdapter.STATE_OFF -> CoreEvents.mesh(MeshRuntime.get(context).info())
            }
        }
    }

    private val meScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)

    /** This engine's event handler (see CoreEvents.forEngine). */
    private var events: CoreEventsStreamHandler? = null

    /** This engine drives the app's screen (not the headless chat engine or a notification-action engine). */
    private var hadActivity = false

    // The app's screen came up: the headless chat engine (if running) hands chat back to it.
    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        hadActivity = true
        mediaChannel?.activity = binding.activity
        ChatHeadless.stop()
    }

    override fun onDetachedFromActivityForConfigChanges() {
        mediaChannel?.activity = null
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        hadActivity = true
        mediaChannel?.activity = binding.activity
    }

    override fun onDetachedFromActivity() {
        mediaChannel?.activity = null
    }

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        CoreEvents.attach(context)
        NetWatch.start(context)
        SosChannel.ensure(context)
        store = GuardianRuntime.get(context).store
        SaarthiCoreHostApi.setUp(binding.binaryMessenger, this)
        events = CoreEvents.forEngine().also { CoreEventsStreamHandler.register(binding.binaryMessenger, it) }
        ContextCompat.registerReceiver(
            context, locationModeReceiver, IntentFilter(LocationManager.MODE_CHANGED_ACTION), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        ContextCompat.registerReceiver(
            context, bluetoothReceiver, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED), ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        // Place reminders ("remind me when I reach ..."): kept and watched natively, so they fire with the app closed.
        remindersChannel = MethodChannel(binding.binaryMessenger, "saarthi_core/reminders").also { channel ->
            channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "status" -> result.success(PlaceReminders.statusJson(context))
                        "put" -> result.success(PlaceReminders.put(context, call.arguments as String))
                        "remove" -> {
                            PlaceReminders.remove(context, call.arguments as String)
                            result.success(null)
                        }
                        "done" -> {
                            PlaceReminders.done(context, call.arguments as String)
                            result.success(null)
                        }
                        "clear" -> {
                            PlaceReminders.clear(context)
                            result.success(null)
                        }
                        "rewatch" -> {
                            PlaceReminders.registerSoon(context)
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (e: Exception) {
                    result.error("reminders", e.message, null)
                }
            }
        }
        PlaceReminders.onChange.add(remindersChanged)
        // What the phone saw of the traveller's day (me/Outbox), for accounts that have it.
        meChannel = MethodChannel(binding.binaryMessenger, "saarthi_core/me").also { channel ->
            channel.setMethodCallHandler { call, result ->
                val outbox = Outbox.get(context)
                when (call.method) {
                    "switch" -> {
                        val on = call.arguments as? Boolean ?: false
                        val begins = on && !outbox.on
                        outbox.switch(on)
                        if (begins) {
                            ActivityWatcher.state(context).let { outbox.motion(it.current, maxOf(it.sinceMs, System.currentTimeMillis() - 3600_000L)) }
                            store.lastEstimate?.let(outbox::position)
                        }
                        result.success(null)
                    }
                    "note" -> {
                        outbox.note(call.arguments as String)
                        result.success(null)
                    }
                    "since" -> meScope.launch { result.success(outbox.since((call.arguments as Number).toLong())) }
                    "send" -> meScope.launch {
                        outbox.sendIfDue(System.currentTimeMillis(), now = true)
                        result.success(outbox.on)
                    }
                    else -> result.notImplemented()
                }
            }
        }
        mediaChannel = MediaChannel(context, binding.binaryMessenger)
        payChannel = MethodChannel(binding.binaryMessenger, "saarthi_core/pay").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "apps" -> meScope.launch {
                        try {
                            result.success(withContext(Dispatchers.IO) { PayApps.list(context) })
                        } catch (e: Exception) {
                            result.error("pay", e.message, null)
                        }
                    }
                    "open" -> result.success(PayApps.open(context, call.arguments as String))
                    else -> result.notImplemented()
                }
            }
        }
        memoryChannel = MethodChannel(binding.binaryMessenger, "saarthi_core/memory").also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "ranOut" -> result.success(runCatching { LastEnding.ranOut(context) }.getOrDefault(false))
                    else -> result.notImplemented()
                }
            }
        }
        locationChannel = MethodChannel(binding.binaryMessenger, "saarthi_core/location").also { channel ->
            channel.setMethodCallHandler { call, result ->
                val runtime = GuardianRuntime.get(context)
                when (call.method) {
                    "capabilities" -> result.success(runtime.capabilities())
                    "setShareCellData" -> {
                        store.shareCellData = call.arguments as? Boolean ?: false
                        result.success(null)
                    }
                    "injectFix" -> {
                        val lat = call.argument<Double>("lat")
                        val lon = call.argument<Double>("lon")
                        if (lat == null || lon == null) {
                            result.error("bad-args", "lat and lon are required", null)
                        } else {
                            runtime.injectFix(
                                lat, lon, call.argument<Double>("accuracyM"),
                                call.argument<Number>("atMs")?.toLong(), call.argument<Boolean>("refresh") ?: true,
                            )
                            result.success(null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        SaarthiCoreHostApi.setUp(binding.binaryMessenger, null)
        CoreEventsEventChannel(binding.binaryMessenger).setStreamHandler(null)
        events?.let { CoreEvents.release(it) }
        events = null
        // The screen was swiped away while chat listens offline: keep chat running without it.
        if (hadActivity && !CoreEvents.listening && MeshRuntime.get(context).chatListeningNow()) {
            ChatHeadless.start(context)
        }
        hadActivity = false
        PlaceReminders.onChange.remove(remindersChanged)
        remindersChannel?.setMethodCallHandler(null)
        remindersChannel = null
        locationChannel?.setMethodCallHandler(null)
        locationChannel = null
        memoryChannel?.setMethodCallHandler(null)
        memoryChannel = null
        meChannel?.setMethodCallHandler(null)
        meChannel = null
        mediaChannel?.close()
        mediaChannel = null
        payChannel?.setMethodCallHandler(null)
        payChannel = null
        context.unregisterReceiver(locationModeReceiver)
        context.unregisterReceiver(bluetoothReceiver)
    }

    override fun configure(config: CoreConfig) {
        val change = ConfigChange.of(store.config, config)
        store.config = config
        if (change.newUser) {
            Outbox.get(context).switch(false)
            store.lastScore = null
            store.serverScore = null
            store.lastEstimate = null
            store.nearbyZones = emptyList()
            store.zonesMark = null
            CoreEvents.emit(CoreEvent(type = CoreEventType.SCORE)) // no score: the UI clears it
        }
        if (change.newCredentials && store.authExpired) store.authExpired = false
        if (change.newUser || change.newCredentials) GuardianService.send(context, GuardianService.ACTION_UPDATE)
    }

    override fun startGuardian(scanner: Boolean) {
        store.guardianEnabled = true
        store.scannerEnabled = scanner
        // SKIPPED leaves the reason the policy gave (e.g. what to allow); reapplied after permissions change.
        if (GuardianService.start(context) == GuardianService.StartResult.REFUSED) {
            store.blockedReason = GuardianStartPolicy.NEEDS_APP
        }
        CoreEvents.status(getStatus())
    }

    override fun stopGuardian() {
        store.guardianEnabled = false
        GuardianService.stop(context)
        CoreEvents.status(getStatus())
    }

    override fun startLiveShare(spec: LiveShareSpec) {
        com.example.saarthi_core.guardian.LiveShare.get(context).start(spec)
        GuardianService.start(context) // runs it, in share-only mode when protection is off
    }

    override fun stopLiveShare() {
        com.example.saarthi_core.guardian.LiveShare.get(context).stop(tellServer = false) // Dart tells the server
    }

    override fun liveShare(): LiveShareSpec? =
        com.example.saarthi_core.guardian.LiveShare.get(context).let { if (it.active()) it.spec else null }

    override fun isLocationOn(): Boolean = LocationOnActivity.isOn(context)

    override suspend fun requestLocationOn(): Boolean {
        val on = kotlinx.coroutines.suspendCancellableCoroutine { cont ->
            LocationOnActivity.ask(context) { answer -> if (cont.isActive) cont.resumeWith(Result.success(answer)) }
        }
        CoreEvents.status(getStatus()) // every card sees the switch at once
        return on
    }

    override fun wipeUserData() {
        GuardianService.stop(context)
        Outbox.get(context).run {
            switch(false)
            clear()
        }
        store.guardianEnabled = false
        store.meshIdentity = null
        store.meshPeers = emptyList()
        MeshRuntime.get(context).reloadKeys()
        store.wipeUserData()
        context.getSharedPreferences("saarthi_cellmap", Context.MODE_PRIVATE).edit().clear().commit()
        PlaceReminders.clear(context)
        listOf("mesh.json", "chat_mailbox.json").forEach { java.io.File(context.filesDir, it).delete() }
        context.deleteDatabase("mesh.db")
        CoreEvents.status(getStatus())
        CoreEvents.emit(CoreEvent(type = CoreEventType.SCORE))
    }

    override fun setScannerEnabled(enabled: Boolean) {
        store.scannerEnabled = enabled
        MeshRuntime.peek()?.refreshRadios() // start or stop listening now, not at the next tick
        GuardianService.send(context, GuardianService.ACTION_UPDATE)
        CoreEvents.status(getStatus())
    }

    override fun getStatus(): GuardianStatus = GuardianService.status(context)

    override fun getScore(): SafetyScoreSnapshot? = store.lastScore

    /** A user refresh: fresh position and score now, whether or not the service is running. */
    override suspend fun refreshScore(): SafetyScoreSnapshot? {
        val score = GuardianRuntime.get(context).engine.evaluate("user", userRefresh = true)
        GuardianService.send(context, GuardianService.ACTION_UPDATE)
        return score
    }

    override fun getDeviceStats(): DeviceStats = DeviceStatsReader.read(context)

    override fun getLastEstimate(): LocationEstimate? = store.lastEstimate

    override fun setTrackingPrefs(prefs: TrackingPrefs) {
        store.trackingPrefs = prefs
    }

    override fun getTrackingPrefs(): TrackingPrefs = store.trackingPrefs

    override fun setTripPlaces(places: List<TripPlace>) {
        store.tripPlaces = places
    }

    override fun setTripLines(lines: List<TripLine>) {
        if (store.tripLines == lines) return
        store.tripLines = lines
        com.example.saarthi_core.guardian.GuardianService.send(context, com.example.saarthi_core.guardian.GuardianService.ACTION_UPDATE)
    }

    override fun setDangerZones(zones: List<DangerZone>) {
        store.dangerZones = zones
    }

    override fun setZoneFences(enabled: Boolean): ZoneFenceStatus = ZoneFences.setEnabled(context, enabled)

    override fun getZoneFenceStatus(): ZoneFenceStatus = ZoneFences.status(context)

    override fun setFenceTips(enabled: Boolean): ZoneFenceStatus = ZoneFences.setTips(context, enabled)

    override fun openSystemSettings(setting: SystemSetting): Boolean =
        SystemSettingsLauncher.open(context, setting)

    override fun setMeshPeers(identity: MeshIdentityKeys?, peers: List<MeshPeerKeys>) {
        store.meshIdentity = identity?.let { MeshIdentity(it.meshId.toInt(), it.meshKey, it.releaseKey) }
        store.meshPeers = peers.map { MeshPeer(it.meshId.toInt(), it.meshKey, it.touristId, it.name) }
        MeshRuntime.get(context).reloadKeys()
    }

    override fun triggerSos(kind: Long, lat: Double, lon: Double, batteryPct: Long): String = try {
        MeshRuntime.get(context).triggerSos(kind.toInt(), lat, lon, batteryPct.toInt())
    } catch (e: IllegalStateException) {
        throw FlutterError("no-mesh-keys", "The SOS mesh is not set up yet. Connect to the internet once while signed in.")
    }

    override fun updateSosLocation(lat: Double, lon: Double, batteryPct: Long): Boolean =
        MeshRuntime.get(context).updateSosLocation(lat, lon, batteryPct.toInt())

    override fun cancelSos(): Boolean = MeshRuntime.get(context).cancelSos()

    override fun getMeshState(): MeshInfo = MeshRuntime.get(context).info()

    override fun stopRelaying(sid: String) = MeshRuntime.get(context).stopRelaying(sid)

    override fun setMeshScreenVisible(visible: Boolean) = MeshRuntime.get(context).setScreenVisible(visible)

    override fun queueChatEnvelope(envelope: ByteArray, hint: ByteArray, ttlSeconds: Long, hops: Long): String = try {
        MeshRuntime.get(context).queueChatEnvelope(envelope, hint, ttlSeconds * 1000, hops.toInt())
    } catch (e: IllegalArgumentException) {
        throw FlutterError("bad-envelope", e.message, null)
    } catch (e: IllegalStateException) {
        throw FlutterError("radio-unavailable", e.message, null)
    }

    override fun queueChatItem(envelope: ByteArray, meta: ChatItemMeta): String = try {
        MeshRuntime.get(context).queueChatItem(envelope, meta)
    } catch (e: IllegalArgumentException) {
        throw FlutterError("bad-envelope", e.message, null)
    } catch (e: IllegalStateException) {
        throw FlutterError("radio-unavailable", e.message, null)
    }

    override fun setChatDuty(duties: List<ChatDuty>) = MeshRuntime.get(context).setChatDuty(duties.map { it.itemId to it.active })

    override fun publishDone(itemId: ByteArray, secret: ByteArray) = MeshRuntime.get(context).publishDone(itemId, secret)

    override fun cancelChatEnvelopes(ids: List<String>) = MeshRuntime.get(context).cancelChatEnvelopes(ids)

    override fun setChatListening(active: Boolean) = MeshRuntime.get(context).setChatListening(active)

    override fun drainChatInbox(): List<ChatEnvelope> =
        MeshRuntime.get(context).drainChatInbox().map { ChatEnvelope(it.envelope, it.hint, it.receivedMs, it.itemId, it.fragIndex.toLong(), it.fragCount.toLong(), it.doneCommit) }

    override fun setChatHints(hints: List<ByteArray>) = MeshRuntime.get(context).setChatHints(hints)

    override fun setChatTyping(tag: ByteArray?) = MeshRuntime.get(context).setChatTyping(tag)

    override fun setPresenceTags(tags: List<ByteArray>) = MeshRuntime.get(context).setPresenceTags(tags)

    override fun setChatOnScreen(visible: Boolean) = MeshRuntime.get(context).setChatOnScreen(visible)

    override fun noteChatTyping() = MeshRuntime.get(context).noteChatTyping()

    override fun setChatReceipt(tag: ByteArray) = MeshRuntime.get(context).setChatReceipt(tag)

    override fun setServerTime(serverMs: Long) = MeshRuntime.get(context).clock.learn(serverMs)

    override fun getNetworkCountryIso(): String? {
        val tm = context.getSystemService(TelephonyManager::class.java) ?: return null
        return listOf(tm.networkCountryIso, tm.simCountryIso).firstOrNull { !it.isNullOrBlank() }?.uppercase(Locale.US)
    }

    override fun setShakeSos(enabled: Boolean) {
        QuickSosPrefs.setShake(context, enabled)
        GuardianService.send(context, GuardianService.ACTION_QUICK_PREFS) // the service starts or stops listening now
    }

    override fun getShakeSos(): Boolean = QuickSosPrefs.shake(context)

    override fun setDevFlags(flags: DevFlags) {
        store.devFlags = flags
        NetWatch.setForcedOffline(flags.actOffline)
    }

    override fun getDevFlags(): DevFlags = store.devFlags

    override fun getReach(): ReachState = NetWatch.reach.toPigeon()

    override fun vibrateWaveform(timingsMs: List<Long>, amplitudes: List<Long>) {
        if (timingsMs.isEmpty() || timingsMs.size != amplitudes.size) return
        val effect = VibrationEffect.createWaveform(
            timingsMs.toLongArray(),
            amplitudes.map { it.toInt().coerceIn(0, 255) }.toIntArray(),
            -1,
        )
        vibrator()?.vibrate(effect)
    }

    override fun stopVibration() {
        vibrator()?.cancel()
    }

    private fun vibrator(): Vibrator? = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
        context.getSystemService(VibratorManager::class.java)?.defaultVibrator
    } else {
        @Suppress("DEPRECATION")
        context.getSystemService(Vibrator::class.java)
    }
}
