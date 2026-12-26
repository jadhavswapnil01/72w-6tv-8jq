package com.example.saarthi_core.guardian

import com.example.saarthi_core.fences.ZoneFences
import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.net.Reach
import android.content.Context
import android.location.Location
import android.location.LocationManager
import android.os.BatteryManager
import android.os.PowerManager
import android.util.Log
import com.example.saarthi_core.CoreEvents
import com.example.saarthi_core.CoreStore
import com.example.saarthi_core.DangerZone
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.TrackingPrefs
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlin.math.max
import com.example.saarthi_core.me.Outbox
import com.example.saarthi_core.reminders.PlaceReminders

/**
 * Process-wide guardian state shared by the service, the plugin (user Refresh and exact fixes from
 * the app) and the watchdog: one engine, one set of learned maps, one store.
 */
class GuardianRuntime private constructor(context: Context) {
    private val appContext = context.applicationContext
    internal val store = CoreStore(appContext)
    private val cellStore = CellMapStore(appContext)
    private val cells = cellStore.load()
    private val wifiStore = WifiMapStore(appContext)
    private val wifi = wifiStore.load()
    private val scanner = WifiScanner(appContext)
    private val estimator = LocationEstimator(appContext, cells, wifi, scanner, com.example.saarthi_core.guardian.cells.CellPackStore(appContext))
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
    private var mapsSavedAtMs = 0L
    private val packStore = com.example.saarthi_core.guardian.cells.CellPackStore(appContext)
    private var packsCheckedAtMs = 0L

    /** Offline cell packs for where the user is (tile + neighbours) and the trip's places, fetched while online, at most every 6 h. */
    private fun syncPacksSoon(lat: Double, lon: Double) {
        val now = System.currentTimeMillis()
        if (now - packsCheckedAtMs < 6 * 3600_000L) return
        val config = store.config ?: return
        packsCheckedAtMs = now
        scope.launch {
            val trips = store.tripPlaces.map { com.example.saarthi_core.guardian.cells.Geohash.encode(it.lat, it.lon, com.example.saarthi_core.guardian.cells.PackSync.PRECISION) }
            val here = com.example.saarthi_core.guardian.cells.Geohash.encode(lat, lon, com.example.saarthi_core.guardian.cells.PackSync.PRECISION)
            val due = com.example.saarthi_core.guardian.cells.PackSync.due(
                com.example.saarthi_core.guardian.cells.PackSync.wanted(here, trips), packStore.fetchedAt(), now,
            )
            val stored = com.example.saarthi_core.guardian.cells.PackSync.fetch(config, packStore, due, now)
            Log.i(TAG, "cell packs: $stored of ${due.size} fetched")
        }
    }
    private val contributions = ArrayList<Contribution>()
    internal val outbox = Outbox.get(appContext)

    @Volatile
    private var locatedAtMs = 0L

    /** They began to move or stopped: a position now tells when they left and where they arrived. Only for accounts that have [Outbox]. */
    fun movementChanged() {
        val now = System.currentTimeMillis()
        if (!outbox.on || now - locatedAtMs < LOCATE_GAP_MS || now - (store.lastEstimate?.atMs ?: 0) < LOCATE_FRESH_MS) return
        locatedAtMs = now
        scope.launch { engine.locate() }
    }

    @Volatile
    private var zonesSyncing = false

    @Volatile
    private var lastPassiveEvalMs = 0L

    /** Updated by the service's CellWatcher; used to teach the cell map. */
    @Volatile
    var servingCell: String? = null

    /** Set by the service: the cells the watcher saw last (serving first, neighbours when the modem shows them). */
    @Volatile
    var observationSource: (() -> List<CellObservation>)? = null

    val cellObservations: List<CellObservation> get() = observationSource?.invoke().orEmpty()

    fun power(): PowerState {
        val bm = appContext.getSystemService(BatteryManager::class.java)
        val pm = appContext.getSystemService(PowerManager::class.java)
        val pct = bm?.let {
            com.example.saarthi_core.DeviceStatsMath.batteryPercent(it.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY), -1, -1)
        } ?: -1
        return PowerState(pct, bm?.isCharging ?: false, pm?.isPowerSaveMode ?: false)
    }

    fun effectiveMode(): EffectiveMode = LocationBudget.effective(store.trackingPrefs.mode, power())

    fun effectivePrefs(): TrackingPrefs = LocationBudget.effectivePrefs(store.trackingPrefs, power())

    private val io = object : EngineIo {
        override fun now() = System.currentTimeMillis()

        /** Spec §5.1 reach (validated network + the server answering, with hysteresis; "Act offline" forces it off). */
        override fun online(): Boolean = NetWatch.reach == Reach.ONLINE

        override fun batteryPercent(): Int = power().batteryPct

        override var score: SafetyScoreSnapshot?
            get() = store.lastScore
            set(value) {
                store.lastScore = value
                value?.let { CoreEvents.score(it) }
            }

        override var said: SafetyScoreSnapshot?
            get() = store.serverScore
            set(value) {
                store.serverScore = value
            }

        override var estimate: LocationEstimate?
            get() = store.lastEstimate
            set(value) {
                store.lastEstimate = value
                value?.let {
                    CoreEvents.estimate(it)
                    outbox.position(it)
                    // City guides for here and the next stop, while the app may be closed (throttled inside).
                    GuidePrefetch.maybeRun(appContext, scope, { store.config }, { store.tripPlaces }, it.lat, it.lon, online())
                }
            }

        /** Zones the app cached plus the ones the guardian fetched around the phone, without duplicates. */
        override val zones: List<DangerZone> get() = (store.dangerZones + store.nearbyZones).distinctBy { it.id }

        /** The user's mode, with battery saver switched on by a low battery or the system's power saver. */
        override val prefs: TrackingPrefs get() = effectivePrefs()

        override fun motion() = ActivityWatcher.state(appContext)

        override fun cellEstimate(cell: String): LocationEstimate? {
            val seen = cellObservations.takeIf { list -> list.any { it.key == cell } } ?: listOf(CellObservation(cell, null, true))
            return estimator.fromRadios(seen, now())
        }

        override suspend fun directoryEstimate(cell: String): LocationEstimate? {
            if (!online()) return null
            val config = store.config ?: return null
            score?.let { syncPacksSoon(it.lat, it.lon) }
            val keys = cellObservations.map { it.key }.ifEmpty { listOf(cell) }.filter { cells.lookup(it) == null }
            if (keys.isEmpty()) return null
            val hits = CellDirectory.lookup(config, keys, now())
            if (hits.isEmpty()) return null
            hits.forEach { cells.seed(it.key, it.lat, it.lon, it.accuracyM, it.samples, now()) }
            Log.i(TAG, "cell directory: ${hits.size} of ${keys.size} cells found")
            return cellEstimate(cell)
        }

        override fun placeKey(lat: Double, lon: Double): String? {
            val nearest = packStore.nearestLocality(lat, lon, 3_000.0)
            val circle = cellObservations.firstOrNull { it.registered }?.key?.split(":")?.takeIf { it.size == 5 }
                ?.let { com.example.saarthi_core.guardian.cells.TelecomCircles.circle(it[1], it[2]) }
            return com.example.saarthi_core.guardian.cells.PlaceNamer.name(lat, lon, nearest, circle).key.takeIf { nearest != null }
        }

        override fun bestAccuracyM(): Double =
            if (LocationAccess.approximateOnly(appContext)) LocationBudget.COARSE_ONLY_ACCURACY_M else 0.0

        override suspend fun networkFix(force: Boolean): LocationEstimate? {
            val fix = estimator.networkFix(servingCell, motion().inVehicle, force, effectiveMode().mode, cellObservations)
            if (fix != null) {
                saveMapsIfDue()
                queueContribution(fix)
            }
            return fix
        }

        override suspend fun fetchScore(at: LocationEstimate): FetchResult {
            val config = store.config ?: return FetchResult.Failed("not signed in")
            return ScoreClient.fetch(config, at, now())
        }

        override fun onAuthExpired() {
            if (store.authExpired) return
            store.authExpired = true
            CoreEvents.status(GuardianService.status(appContext)) // the app shows "sign in again"
        }

        override fun log(line: String) {
            Log.i(TAG, line)
            CoreEvents.log(line)
        }
    }

    val engine = GuardianEngine(io)

    // ---- position sources that arrive on their own -------------------------------------------

    /** A fix another app asked for (passive provider): teach the maps and, when useful, re-judge the score. */
    suspend fun handlePassiveFix(location: Location) {
        if (LocationAccess.isMock(appContext, location) || !location.hasAccuracy()) return
        val now = System.currentTimeMillis()
        val coarseOnly = LocationAccess.approximateOnly(appContext)
        val accuracy = max(location.accuracy.toDouble(), if (coarseOnly) LocationBudget.COARSE_ONLY_ACCURACY_M else 0.0)
        val at = location.time.takeIf { it > 0 } ?: now
        if (accuracy > MAX_PASSIVE_ACCURACY_M || now - at > MAX_PASSIVE_AGE_MS) return
        val fix = LocationEstimate(lat = location.latitude, lon = location.longitude, accuracyM = accuracy, source = EstimateSource.NETWORK, atMs = at)
        if (!coarseOnly) estimator.learn(fix.lat, fix.lon, fix.accuracyM, cellObservations, now)
        saveMapsIfDue()
        queueContribution(fix)
        val useful = BestFix.replaces(fix, store.lastEstimate, now, io.motion().current)
        if (!useful || now - lastPassiveEvalMs < PASSIVE_EVAL_GAP_MS) return
        lastPassiveEvalMs = now
        engine.onPositionHint(fix)
    }

    /**
     * A position nearby phones know (Bluetooth proximity to a group member whose SOS/location packet
     * carried theirs). Only adopted when it beats what the guardian has; accuracy is the peer's own
     * plus what the signal strength allows. Call from the mesh code when a peer position is read.
     */
    fun offerPeerHint(peerLat: Double, peerLon: Double, peerAccuracyM: Double, rssi: Int, atMs: Long) {
        val range = when {
            rssi >= -60 -> 15.0
            rssi >= -75 -> 40.0
            rssi >= -88 -> 100.0
            else -> return
        }
        val fix = LocationEstimate(lat = peerLat, lon = peerLon, accuracyM = peerAccuracyM + range, source = EstimateSource.NETWORK, atMs = atMs)
        val now = System.currentTimeMillis()
        if (now - atMs > 60_000 || !BestFix.replaces(fix, store.lastEstimate, now, io.motion().current)) return
        scope.launch { engine.onPositionHint(fix) }
    }

    /** A position the app asked the phone for ("Use GPS", the map): the guardian keeps it for every screen when it is the best. */
    fun injectFix(lat: Double, lon: Double, accuracyM: Double?, atMs: Long?, refresh: Boolean) {
        val now = System.currentTimeMillis()
        val accuracy = accuracyM ?: 50.0
        val source = if (accuracy <= GPS_ACCURACY_M) EstimateSource.GPS else EstimateSource.NETWORK
        val fix = LocationEstimate(lat = lat, lon = lon, accuracyM = accuracy, source = source, atMs = minOf(atMs ?: now, now))
        estimator.learn(fix.lat, fix.lon, fix.accuracyM, cellObservations, now)
        queueContribution(fix)
        scope.launch {
            engine.onExternalFix(fix, refresh)
            afterEvaluation()
            GuardianService.send(appContext, GuardianService.ACTION_UPDATE)
        }
    }

    // ---- housekeeping after every evaluation ---------------------------------------------------

    suspend fun afterEvaluation() {
        val now = System.currentTimeMillis()
        outbox.stillHere(io.motion().current, now)
        outbox.sendIfDue(now)
        syncZonesIfDue()
        flushContributionsIfDue()
        store.lastEstimate?.let {
            ZoneFences.maybeRefresh(appContext, it.lat, it.lon)
            PlaceReminders.check(appContext, it.lat, it.lon, it.accuracyM)
        }
    }

    private suspend fun syncZonesIfDue() {
        if (zonesSyncing) return
        val at = store.lastEstimate ?: return
        val config = store.config ?: return
        if (!io.online()) return
        val now = System.currentTimeMillis()
        if (!ZoneSync.due(store.zonesMark, at.lat, at.lon, now, effectiveMode().saver)) return
        zonesSyncing = true
        try {
            when (val r = ZoneSync.fetch(config, at.lat, at.lon)) {
                is ZoneSync.Result.Ok -> {
                    store.nearbyZones = r.zones
                    store.zonesMark = ZoneMark(now, at.lat, at.lon)
                    Log.i(TAG, "danger zones near the phone: ${r.zones.size}")
                }
                ZoneSync.Result.Unsupported -> {
                    store.zonesMark = ZoneMark(now, at.lat, at.lon) // try again after the normal window
                    Log.i(TAG, "danger zones: server has no /geofencing/nearby")
                }
                is ZoneSync.Result.Failed -> Log.i(TAG, "danger zones not fetched: ${r.reason}")
            }
        } finally {
            zonesSyncing = false
        }
    }

    private fun queueContribution(fix: LocationEstimate) {
        if (!store.shareCellData || fix.accuracyM > CONTRIBUTE_ACCURACY_M) return
        val keys = cellObservations.filter { it.registered }.map { it.key }.ifEmpty { listOfNotNull(servingCell) }
        if (keys.isEmpty()) return
        synchronized(contributions) {
            if (contributions.size < MAX_QUEUED) contributions += Contribution(fix.lat, fix.lon, fix.accuracyM, keys, fix.atMs)
        }
    }

    private suspend fun flushContributionsIfDue() {
        if (!store.shareCellData) {
            synchronized(contributions) { contributions.clear() }
            return
        }
        val config = store.config ?: return
        if (!io.online()) return
        val now = System.currentTimeMillis()
        val batch = synchronized(contributions) {
            val due = contributions.size >= FLUSH_AT || (contributions.isNotEmpty() && now - contributions.first().atMs >= FLUSH_AGE_MS)
            if (due) contributions.toList() else emptyList()
        }
        if (batch.isEmpty()) return
        if (CellDirectory.contribute(config, batch, now)) synchronized(contributions) { contributions.removeAll(batch) }
    }

    private fun saveMapsIfDue() {
        if (System.currentTimeMillis() - mapsSavedAtMs >= SAVE_EVERY_MS) flushCells()
    }

    /** Persists the learned cell and Wi-Fi maps (at most every 5 minutes, and when the service stops). */
    fun flushCells() {
        cellStore.save(cells)
        if (wifi.consumeDirty()) wifiStore.save(wifi)
        mapsSavedAtMs = System.currentTimeMillis()
    }

    // ---- what the app shows ---------------------------------------------------------------------

    /** For the Dart side (MethodChannel saarthi_core/location): what limits accuracy right now, and why. */
    fun capabilities(): Map<String, Any?> {
        val power = power()
        val chosen = store.trackingPrefs.mode
        val effective = LocationBudget.effective(chosen, power)
        return mapOf(
            "fine" to LocationAccess.fine(appContext),
            "coarse" to LocationAccess.coarse(appContext),
            "approximateOnly" to LocationAccess.approximateOnly(appContext),
            "locationOn" to GuardianService.locationOn(appContext),
            "playServices" to LocationAccess.playServices(appContext),
            "networkProvider" to LocationAccess.providerEnabled(appContext, LocationManager.NETWORK_PROVIDER),
            "gpsProvider" to LocationAccess.providerEnabled(appContext, LocationManager.GPS_PROVIDER),
            "powerSave" to power.powerSave,
            "batteryPct" to power.batteryPct,
            "charging" to power.charging,
            "chosenMode" to modeName(chosen),
            "effectiveMode" to modeName(effective.mode),
            "saverReason" to when (effective.saverReason) {
                SaverReason.USER -> "user"
                SaverReason.POWER_SAVE -> "powerSave"
                SaverReason.LOW_BATTERY -> "lowBattery"
                null -> null
            },
            "cellsKnown" to cells.size,
            "wifiKnown" to wifi.size,
            "shareCellData" to store.shareCellData,
        )
    }

    private fun modeName(mode: TrackingMode) = when (mode) {
        TrackingMode.BATTERY_SAVER -> "batterySaver"
        TrackingMode.PRECISE -> "precise"
        else -> "balanced"
    }

    companion object {
        private const val TAG = "SaarthiGuardian"
        private const val SAVE_EVERY_MS = 5 * 60_000L
        private const val MAX_PASSIVE_ACCURACY_M = 1500.0
        private const val MAX_PASSIVE_AGE_MS = 120_000L
        private const val GPS_ACCURACY_M = 50.0
        private const val PASSIVE_EVAL_GAP_MS = 30_000L
        private const val CONTRIBUTE_ACCURACY_M = 100.0
        private const val MAX_QUEUED = 200
        private const val FLUSH_AT = 25
        private const val FLUSH_AGE_MS = 30 * 60_000L
        private const val LOCATE_GAP_MS = 5 * 60_000L
        private const val LOCATE_FRESH_MS = 2 * 60_000L

        @Volatile
        private var instance: GuardianRuntime? = null

        fun get(context: Context): GuardianRuntime =
            instance ?: synchronized(this) { instance ?: GuardianRuntime(context).also { instance = it } }
    }
}
