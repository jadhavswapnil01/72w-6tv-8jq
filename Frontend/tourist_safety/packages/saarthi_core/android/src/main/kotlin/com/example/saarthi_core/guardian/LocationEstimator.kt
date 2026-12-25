package com.example.saarthi_core.guardian

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Build
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Looper
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.location.LocationManagerCompat
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.guardian.cells.CellEstimator
import com.example.saarthi_core.guardian.cells.CellPos
import com.example.saarthi_core.guardian.cells.EstimateSmoother
import com.google.android.gms.common.ConnectionResult
import com.google.android.gms.common.GoogleApiAvailability
import com.google.android.gms.location.CurrentLocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority
import com.google.android.gms.tasks.CancellationTokenSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.tasks.await
import kotlinx.coroutines.withTimeoutOrNull
import kotlin.coroutines.resume
import kotlin.math.max

enum class FixGate { REQUEST, RATE_LIMITED, LOCATION_OFF }

/** How often the guardian may ask for a network fix. Pure. */
object NetworkFixLimit {
    /** Location off is checked first: an attempt that cannot run must not use up the slot. */
    fun gate(nowMs: Long, lastRequestMs: Long?, inVehicle: Boolean, force: Boolean, locationOn: Boolean): FixGate =
        gate(nowMs, lastRequestMs, inVehicle, force, locationOn, TrackingMode.BALANCED)

    fun gate(nowMs: Long, lastRequestMs: Long?, inVehicle: Boolean, force: Boolean, locationOn: Boolean, mode: TrackingMode): FixGate = when {
        !locationOn -> FixGate.LOCATION_OFF
        force || allowed(nowMs, lastRequestMs, inVehicle, mode) -> FixGate.REQUEST
        else -> FixGate.RATE_LIMITED
    }

    fun allowed(nowMs: Long, lastRequestMs: Long?, inVehicle: Boolean): Boolean = allowed(nowMs, lastRequestMs, inVehicle, TrackingMode.BALANCED)

    fun allowed(nowMs: Long, lastRequestMs: Long?, inVehicle: Boolean, mode: TrackingMode): Boolean {
        if (lastRequestMs == null || nowMs < lastRequestMs) return true
        return nowMs - lastRequestMs >= LocationBudget.fixIntervalMs(mode, inVehicle)
    }
}

/** What this phone may use to find out where it is, read live (permission, switches, Play services). */
object LocationAccess {
    private fun granted(c: Context, p: String) = ContextCompat.checkSelfPermission(c, p) == PackageManager.PERMISSION_GRANTED

    fun fine(c: Context) = granted(c, Manifest.permission.ACCESS_FINE_LOCATION)

    fun coarse(c: Context) = granted(c, Manifest.permission.ACCESS_COARSE_LOCATION)

    fun anyLocation(c: Context) = fine(c) || coarse(c)

    /** Android 12+: the user allowed approximate location only (permission_handler reports this as "granted"). */
    fun approximateOnly(c: Context) = coarse(c) && !fine(c)

    fun locationOn(c: Context): Boolean =
        c.getSystemService(LocationManager::class.java)?.let { LocationManagerCompat.isLocationEnabled(it) } ?: false

    fun providerEnabled(c: Context, provider: String): Boolean =
        c.getSystemService(LocationManager::class.java)?.isProviderEnabled(provider) == true

    fun playServices(c: Context): Boolean = try {
        GoogleApiAvailability.getInstance().isGooglePlayServicesAvailable(c) == ConnectionResult.SUCCESS
    } catch (_: Exception) {
        false
    }

    /** A made-up position. Only the test copy of the app ("Saarthi Test", see app/build.gradle.kts) takes it for a real one. */
    @Suppress("DEPRECATION")
    fun isMock(c: Context, l: Location): Boolean =
        !c.packageName.endsWith(".trial") && (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) l.isMock else l.isFromMockProvider)
}

/**
 * Where the user is, cheapest source first:
 *  1. learned cells + cached Wi-Fi ([fromRadios]): no radio, no network;
 *  2. a rate-limited network fix: fused provider (Play services) or LocationManager's network provider
 *     (phones without Play services), never GPS;
 * and every good fix teaches the cell and Wi-Fi maps ([learn]).
 * GPS is requested elsewhere, only by features that need it (own SOS, live sharing, the map).
 */
class LocationEstimator(
    context: Context,
    private val cells: CellMap,
    private val wifi: WifiMap,
    private val scanner: WifiScanner,
    private val packs: com.example.saarthi_core.guardian.cells.CellPackStore? = null,
) {
    private val context = context.applicationContext
    private val fused by lazy { LocationServices.getFusedLocationProviderClient(this.context) }
    private val manager = this.context.getSystemService(LocationManager::class.java)
    private var lastRequestMs: Long? = null

    fun fromCell(cellKey: String?, nowMs: Long): LocationEstimate? {
        val entry = cellKey?.let { cells.lookup(it) } ?: return null
        return LocationEstimate(entry.lat, entry.lon, entry.accuracyM, EstimateSource.CELL, nowMs)
    }

    /** The best position from what is already known: every visible cell plus the cached Wi-Fi scan. */
    fun fromRadios(observations: List<CellObservation>, nowMs: Long): LocationEstimate? {
        val cell = fromCellsNew(observations) ?: PositionFusion.fromCells(observations) { cells.lookup(it) }
        val wifiFix = PositionFusion.fromWifi(scanner.observations()) { wifi.lookup(it) }
        val f = PositionFusion.combine(cell, wifiFix) ?: return null
        Log.i(TAG, "radios: ${f.kind} ${f.matched} matched, ±${f.accuracyM.toInt()} m")
        val source = if (f.kind == PositionFusion.Kind.CELL) EstimateSource.CELL else EstimateSource.NETWORK
        return LocationEstimate(f.lat, f.lon, f.accuracyM, source, nowMs)
    }

    private val smoother = EstimateSmoother()

    /** What the phone knows about a cell: its own map first, then the downloaded packs. */
    private fun resolve(key: String): CellPos? =
        cells.lookup(key)?.let { CellPos(it.lat, it.lon, it.accuracyM) }
            ?: packs?.lookup(key)?.let { CellPos(it.lat, it.lon, it.radiusM) }

    /** The serving cell with its neighbours: signal-weighted, capped by timing advance, steadied while still. */
    private fun fromCellsNew(observations: List<CellObservation>): PositionFusion.Fused? {
        val serving = observations.firstOrNull { it.registered && !it.key.startsWith("pci:") } ?: return null
        observations.forEach { o -> if (o.pci != null && o.earfcn != null && !o.key.startsWith("pci:")) cells.notePci(o.key, o.pci, o.earfcn) }
        val e = CellEstimator.estimate(serving, observations.filter { it !== serving }, ::resolve) { pci, earfcn ->
            cells.pciKey(serving.key, pci, earfcn)
        } ?: return null
        val s = smoother.update(e, moving = false, nowMs = System.currentTimeMillis())
        return PositionFusion.Fused(s.lat, s.lon, s.accuracyM, PositionFusion.Kind.CELL, s.cellsUsed)
    }

    /** Teaches the cell and Wi-Fi maps where [observations] (and the cached scan) were at this fix. */
    fun learn(lat: Double, lon: Double, accuracyM: Double, observations: List<CellObservation>, nowMs: Long) {
        for (o in observations) {
            val trusted = if (o.registered) {
                accuracyM <= CELL_LEARN_ACCURACY_M
            } else {
                accuracyM <= NEIGHBOUR_LEARN_ACCURACY_M && (o.dbm ?: -140) >= NEIGHBOUR_MIN_DBM
            }
            if (trusted) cells.learn(o.key, lat, lon, accuracyM, nowMs)
        }
        if (accuracyM <= WIFI_LEARN_ACCURACY_M) {
            scanner.observations(maxAgeMs = 60_000L)
                .filter { it.rssi >= WIFI_LEARN_MIN_RSSI }
                .take(12)
                .forEach { wifi.learn(it.id, lat, lon, accuracyM, nowMs) }
        }
    }

    /**
     * A fresh network position, or null when rate-limited, not permitted or unavailable. [force] skips
     * the rate limit (user Refresh). Battery saver reuses fixes up to 10 minutes old.
     */
    @SuppressLint("MissingPermission")
    suspend fun networkFix(
        servingCell: String?,
        inVehicle: Boolean,
        force: Boolean,
        mode: TrackingMode,
        observations: List<CellObservation>,
    ): LocationEstimate? {
        val now = System.currentTimeMillis()
        when (NetworkFixLimit.gate(now, lastRequestMs, inVehicle, force, LocationAccess.locationOn(context), mode)) {
            FixGate.LOCATION_OFF -> {
                Log.i(TAG, "network fix: location is off")
                return null
            }
            FixGate.RATE_LIMITED -> {
                Log.i(TAG, "network fix: rate-limited ($mode)")
                return null
            }
            FixGate.REQUEST -> Unit
        }
        if (!LocationAccess.anyLocation(context)) {
            Log.i(TAG, "network fix: no location permission")
            return null
        }
        lastRequestMs = now
        val maxAge = LocationBudget.maxFixAgeMs(mode)
        val location = fusedFix(maxAge) ?: providerFix(maxAge) ?: run {
            Log.i(TAG, "network fix: none (no network position)")
            return null
        }
        if (LocationAccess.isMock(context, location)) {
            Log.i(TAG, "network fix: mock location ignored")
            return null
        }
        val coarseOnly = LocationAccess.approximateOnly(context)
        val reported = if (location.hasAccuracy()) location.accuracy.toDouble() else 1000.0
        val fix = LocationEstimate(
            lat = location.latitude,
            lon = location.longitude,
            accuracyM = max(reported, if (coarseOnly) LocationBudget.COARSE_ONLY_ACCURACY_M else 0.0),
            source = EstimateSource.NETWORK,
            atMs = location.time.takeIf { it > 0 } ?: now,
        )
        if (!coarseOnly) {
            val seen = observations.ifEmpty { listOfNotNull(servingCell?.let { CellObservation(it, null, true) }) }
            learn(fix.lat, fix.lon, fix.accuracyM, seen, now)
        }
        return fix
    }

    /** Fused provider; null without Play services or when it fails. */
    private suspend fun fusedFix(maxAgeMs: Long): Location? {
        if (!LocationAccess.playServices(context)) return null
        val request = CurrentLocationRequest.Builder()
            .setPriority(Priority.PRIORITY_BALANCED_POWER_ACCURACY)
            .setMaxUpdateAgeMillis(maxAgeMs)
            .setDurationMillis(30_000)
            .build()
        val cancel = CancellationTokenSource()
        return try {
            @SuppressLint("MissingPermission")
            val location = fused.getCurrentLocation(request, cancel.token).await()
            location
        } catch (e: CancellationException) {
            cancel.cancel()
            throw e
        } catch (e: Exception) {
            Log.w(TAG, "fused fix failed: ${e.message}")
            null
        }
    }

    /** The platform's network provider (Wi-Fi + cell): the fallback where Play services are missing or failed. */
    @SuppressLint("MissingPermission")
    private suspend fun providerFix(maxAgeMs: Long): Location? {
        val m = manager ?: return null
        if (!m.isProviderEnabled(LocationManager.NETWORK_PROVIDER)) return null
        try {
            m.getLastKnownLocation(LocationManager.NETWORK_PROVIDER)?.let {
                if (System.currentTimeMillis() - it.time <= maxAgeMs) return it
            }
        } catch (_: SecurityException) {
            return null
        }
        return withTimeoutOrNull(PROVIDER_TIMEOUT_MS) {
            suspendCancellableCoroutine<Location?> { cont ->
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                        val signal = CancellationSignal()
                        cont.invokeOnCancellation { signal.cancel() }
                        m.getCurrentLocation(LocationManager.NETWORK_PROVIDER, signal, ContextCompat.getMainExecutor(context)) { loc ->
                            if (cont.isActive) cont.resume(loc)
                        }
                    } else {
                        val listener = object : LocationListener {
                            override fun onLocationChanged(location: Location) {
                                m.removeUpdates(this)
                                if (cont.isActive) cont.resume(location)
                            }

                            override fun onProviderEnabled(provider: String) {}

                            override fun onProviderDisabled(provider: String) {}

                            @Deprecated("Required below API 30")
                            override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
                        }
                        cont.invokeOnCancellation { m.removeUpdates(listener) }
                        m.requestLocationUpdates(LocationManager.NETWORK_PROVIDER, 0L, 0f, listener, Looper.getMainLooper())
                    }
                } catch (_: SecurityException) {
                    if (cont.isActive) cont.resume(null)
                }
            }
        }
    }

    private companion object {
        const val TAG = "LocationEstimator"
        const val PROVIDER_TIMEOUT_MS = 20_000L
        const val CELL_LEARN_ACCURACY_M = 1000.0
        const val NEIGHBOUR_LEARN_ACCURACY_M = 300.0
        const val NEIGHBOUR_MIN_DBM = -95
        const val WIFI_LEARN_ACCURACY_M = 100.0
        const val WIFI_LEARN_MIN_RSSI = -85
    }
}
