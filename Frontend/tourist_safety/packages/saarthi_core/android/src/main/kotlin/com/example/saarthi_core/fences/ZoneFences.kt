package com.example.saarthi_core.fences

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.work.Constraints
import androidx.work.CoroutineWorker
import androidx.work.ExistingWorkPolicy
import androidx.work.NetworkType
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import com.example.saarthi_core.R
import com.example.saarthi_core.ZoneFenceStatus
import com.example.saarthi_core.guardian.Geo
import com.example.saarthi_core.guardian.GuardianNotification
import com.example.saarthi_core.guardian.GuardianRuntime
import com.example.saarthi_core.guardian.GuardianService
import com.example.saarthi_core.guardian.ServerHttp
import com.example.saarthi_core.reminders.PlaceReminders
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofenceStatusCodes
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.tasks.await
import java.io.File
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter

/**
 * Zone alerts while Saarthi is closed (plan section 10): up to 99 zones that matter around the traveller, chosen by
 * the server, registered with Android's geofencing, which watches them with low-power location and wakes
 * [ZoneFenceReceiver] on entry. A 100th "refresh" circle around where the set was chosen asks for the next set when
 * the phone leaves it. The guardian, when it runs, is the primary watcher; these are the safety net.
 *
 * With travel tips on, the same set also holds the next trip city (entering it offers its arrival brief) and the
 * best-known sights nearby (a short tip after a stay of several minutes, at most 3 a day, quiet).
 */
object ZoneFences {
    private const val TAG = "SaarthiFences"
    private const val PREFS = "saarthi_zone_fences"
    private const val FILE = "zone_fences.json"
    private const val REQUEST_CODE = 7301
    private const val MIN_GAP_MS = 10 * 60_000L
    private const val MAX_AGE_MS = 6 * 60 * 60_000L
    private const val MAX_EXPIRY_MS = 48 * 60 * 60_000L
    private const val PLACE_LOITER_MS = 8 * 60_000
    const val TIPS_CHANNEL_ID = "saarthi_tips"
    private val DAY: DateTimeFormatter = DateTimeFormatter.ofPattern("yyyyMMdd").withZone(ZoneId.of("Asia/Kolkata"))

    internal val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mutex = Mutex()

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun enabled(ctx: Context): Boolean = prefs(ctx).getBoolean("enabled", false)

    fun tips(ctx: Context): Boolean = prefs(ctx).getBoolean("tips", false)

    /** Something to watch: zone alerts, travel tips or both. */
    private fun active(ctx: Context): Boolean = enabled(ctx) || tips(ctx)

    /** Android lets an app watch areas only with precise location allowed all the time. */
    fun permitted(ctx: Context): Boolean {
        fun has(p: String) = ContextCompat.checkSelfPermission(ctx, p) == PackageManager.PERMISSION_GRANTED
        return has(Manifest.permission.ACCESS_FINE_LOCATION) &&
            (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || has(Manifest.permission.ACCESS_BACKGROUND_LOCATION))
    }

    fun status(ctx: Context): ZoneFenceStatus {
        val p = prefs(ctx)
        val permitted = permitted(ctx)
        return ZoneFenceStatus(
            enabled = enabled(ctx),
            permitted = permitted,
            count = if (permitted) p.getInt("count", 0).toLong() else 0L,
            refreshedAtMs = p.getLong("at", 0L).takeIf { it > 0 },
            problem = if (!permitted) null else p.getString("problem", null),
            tips = tips(ctx),
            tipsCount = if (permitted) p.getInt("tips_count", 0).toLong() else 0L,
        )
    }

    fun setEnabled(ctx: Context, on: Boolean): ZoneFenceStatus = set(ctx, "enabled", on)

    /** Arrival briefs and place tips while Saarthi is closed. */
    fun setTips(ctx: Context, on: Boolean): ZoneFenceStatus = set(ctx, "tips", on)

    private fun set(ctx: Context, key: String, on: Boolean): ZoneFenceStatus {
        val app = ctx.applicationContext
        val was = prefs(app).getBoolean(key, false)
        prefs(app).edit().putBoolean(key, on).apply()
        scope.launch {
            // A different mix of kinds needs a new set; the same one only when it is old.
            if (active(app)) refresh(app, reason = "app", force = was != on || stale(app)) else clear(app)
        }
        return status(app)
    }

    /** Old, or nothing watched (never set up, or permission and Location came back since). */
    private fun stale(ctx: Context): Boolean =
        System.currentTimeMillis() - prefs(ctx).getLong("at", 0L) > MAX_AGE_MS || prefs(ctx).getInt("count", 0) == 0

    /** After a position update (the guardian): a new set once the phone has left the area or the set is old. */
    fun maybeRefresh(ctx: Context, lat: Double, lon: Double) {
        val app = ctx.applicationContext
        if (!active(app) || !permitted(app)) return
        val p = prefs(app)
        val at = p.getLong("at", 0L)
        val now = System.currentTimeMillis()
        if (now - at < MIN_GAP_MS) return
        val cLat = Double.fromBits(p.getLong("c_lat", 0L))
        val cLon = Double.fromBits(p.getLong("c_lon", 0L))
        val radius = p.getFloat("c_r", 0f)
        val left = radius <= 0f || Geo.distanceM(lat, lon, cLat, cLon) > radius * 0.8
        if (left || now - at > MAX_AGE_MS) scope.launch { refresh(app, lat, lon, "moved") }
    }

    /** Leaving the refresh circle: fetched by WorkManager when the network allows (a receiver has seconds). */
    fun refreshSoon(ctx: Context, lat: Double?, lon: Double?) {
        val data = if (lat != null && lon != null) workDataOf("lat" to lat, "lon" to lon) else workDataOf()
        val work = OneTimeWorkRequestBuilder<FenceRefreshWorker>()
            .setInputData(data)
            .setConstraints(Constraints.Builder().setRequiredNetworkType(NetworkType.CONNECTED).build())
            .build()
        WorkManager.getInstance(ctx.applicationContext)
            .enqueueUniqueWork("saarthi-zone-fences", ExistingWorkPolicy.REPLACE, work)
    }

    /** Asks the server for the set around ([lat], [lon]) (else the last known position) and registers it. */
    suspend fun refresh(ctx: Context, lat: Double? = null, lon: Double? = null, reason: String, force: Boolean = false): Boolean =
        mutex.withLock {
            val app = ctx.applicationContext
            if (!active(app)) return@withLock clear(app).let { false }
            if (!permitted(app)) return@withLock clear(app).let { false }
            val p = prefs(app)
            val now = System.currentTimeMillis()
            if (!force && lat == null && now - p.getLong("at", 0L) < MIN_GAP_MS) return@withLock true
            val runtime = GuardianRuntime.get(app)
            val config = runtime.store.config ?: return@withLock problem(app, "Sign in to Saarthi first").let { false }
            val (la, lo) = if (lat != null && lon != null) {
                lat to lon
            } else {
                position(app) ?: return@withLock problem(app, "Saarthi does not know where you are yet").let { false }
            }
            val kinds = listOfNotNull(
                "zones".takeIf { enabled(app) },
                "arrival".takeIf { tips(app) },
                "places".takeIf { tips(app) },
            ).joinToString(",")
            val r = ServerHttp.request(
                config, "GET", "/v2/zones/fences?lat=${"%.5f".format(java.util.Locale.ROOT, la)}" +
                    "&lng=${"%.5f".format(java.util.Locale.ROOT, lo)}&kinds=$kinds", timeoutMs = 20_000,
            )
            if (r == null) {
                // Offline: keep (or bring back) what is saved; the next chance tries again.
                saved(app)?.let { register(app, it) }
                return@withLock problem(app, "Waiting for the internet to update").let { false }
            }
            if (r.code == 404 || r.code == 503) return@withLock problem(app, "Not available on this server yet").let { false }
            if (r.code !in 200..299) return@withLock problem(app, "Could not update (${r.code})").let { false }
            val set = FenceModel.parse(r.body) ?: return@withLock problem(app, "Could not read the areas").let { false }
            File(app.filesDir, FILE).writeText(r.body)
            val ok = register(app, set)
            p.edit()
                .putLong("at", now)
                .putLong("c_lat", set.refresh.lat.toBits())
                .putLong("c_lon", set.refresh.lon.toBits())
                .putFloat("c_r", set.refresh.radiusM)
                .apply()
            Log.i(TAG, "${set.fences.size} areas watched ($reason), refresh at ${set.refresh.radiusM.toInt()} m")
            ok
        }

    /** After a reboot or an app update Android has forgotten the areas: the saved set goes back without the network. */
    fun reRegister(ctx: Context) {
        val app = ctx.applicationContext
        if (!active(app) || !permitted(app)) return
        scope.launch {
            mutex.withLock { saved(app)?.let { register(app, it) } }
            refreshSoon(app, null, null)
        }
    }

    fun saved(ctx: Context): FenceSet? = try {
        File(ctx.applicationContext.filesDir, FILE).takeIf { it.exists() }?.readText()?.let(FenceModel::parse)
    } catch (_: Exception) {
        null
    }

    @SuppressLint("MissingPermission")
    private suspend fun position(ctx: Context): Pair<Double, Double>? {
        GuardianRuntime.get(ctx).store.lastEstimate?.let { return it.lat to it.lon }
        return try {
            LocationServices.getFusedLocationProviderClient(ctx).lastLocation.await()?.let { it.latitude to it.longitude }
        } catch (_: Exception) {
            null
        }
    }

    @SuppressLint("MissingPermission")
    private suspend fun register(ctx: Context, set: FenceSet): Boolean {
        val client = LocationServices.getGeofencingClient(ctx)
        runCatching { client.removeGeofences(pendingIntent(ctx)).await() }
        val now = System.currentTimeMillis()
        val zonesOn = enabled(ctx)
        val tipsOn = tips(ctx)
        var zoneCount = 0
        val zones = set.fences.mapNotNull { f ->
            val b = Geofence.Builder()
                .setRequestId(f.id)
                .setCircularRegion(f.lat, f.lon, f.radiusM.coerceAtLeast(100f))
            when (f.type) {
                Fence.TYPE_ARRIVAL -> {
                    if (!tipsOn) return@mapNotNull null
                    b.setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER)
                        .setNotificationResponsiveness(5 * 60_000)
                        .setExpirationDuration(MAX_EXPIRY_MS)
                }
                Fence.TYPE_PLACE -> {
                    if (!tipsOn) return@mapNotNull null
                    // Only a stay counts: walking past a sight is not a reason to buzz.
                    b.setTransitionTypes(Geofence.GEOFENCE_TRANSITION_DWELL)
                        .setLoiteringDelay(PLACE_LOITER_MS)
                        .setNotificationResponsiveness(3 * 60_000)
                        .setExpirationDuration(MAX_EXPIRY_MS)
                }
                else -> {
                    val left = f.validUntilMs?.let { it - now }
                    if (!zonesOn || (left != null && left < 60_000)) return@mapNotNull null
                    zoneCount++
                    b.setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_DWELL)
                        .setLoiteringDelay(3 * 60_000)
                        .setNotificationResponsiveness(2 * 60_000)
                        .setExpirationDuration(minOf(left ?: MAX_EXPIRY_MS, MAX_EXPIRY_MS))
                }
            }.build()
        }.take((99 - PlaceReminders.reserved(ctx)).coerceAtLeast(0)) // reminders keep their share of Android's 100
        val refresh = Geofence.Builder()
            .setRequestId(FenceModel.REFRESH_ID)
            .setCircularRegion(set.refresh.lat, set.refresh.lon, set.refresh.radiusM.coerceAtLeast(500f))
            .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_EXIT)
            .setNotificationResponsiveness(5 * 60_000)
            .setExpirationDuration(Geofence.NEVER_EXPIRE)
            .build()
        val request = GeofencingRequest.Builder()
            // Already inside a zone when the set is registered: that counts as entering it.
            .setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER)
            .addGeofences(zones + refresh)
            .build()
        return try {
            client.addGeofences(request, pendingIntent(ctx)).await()
            prefs(ctx).edit().putInt("count", zoneCount).putInt("tips_count", zones.size - zoneCount)
                .remove("problem").apply()
            true
        } catch (e: Exception) {
            val code = (e as? ApiException)?.statusCode
            Log.w(TAG, "geofences not added: $code ${e.message}")
            prefs(ctx).edit().putInt("count", 0).apply()
            problem(
                ctx,
                when (code) {
                    GeofenceStatusCodes.GEOFENCE_NOT_AVAILABLE -> "Turn on Location (Google location accuracy) to use this"
                    GeofenceStatusCodes.GEOFENCE_INSUFFICIENT_LOCATION_PERMISSION -> "Needs precise location, allowed all the time"
                    else -> "Android could not watch the areas"
                },
            )
            false
        }
    }

    private suspend fun clear(ctx: Context) {
        runCatching { LocationServices.getGeofencingClient(ctx).removeGeofences(pendingIntent(ctx)).await() }
        prefs(ctx).edit().putInt("count", 0).apply()
    }

    /** Location was turned off: Android dropped every geofence; the next refresh adds them back. */
    fun markLost(ctx: Context) {
        prefs(ctx).edit().putInt("count", 0).putLong("at", 0L).apply()
    }

    private fun problem(ctx: Context, text: String) {
        prefs(ctx).edit().putString("problem", text).apply()
        Log.i(TAG, text)
    }

    private fun pendingIntent(ctx: Context): PendingIntent {
        // Mutable: Play services adds the triggering areas to the intent.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(ctx.applicationContext, REQUEST_CODE, Intent(ctx, ZoneFenceReceiver::class.java), flags)
    }

    /**
     * Entry into (or a stay in) areas [ids] at [lat], [lon]: one notification per zone a day (more only if it got
     * worse), the arrival brief once a week per city, and a place tip within the daily budget.
     */
    fun onEnter(ctx: Context, ids: List<String>, lat: Double?, lon: Double?, accuracyM: Float?) {
        val app = ctx.applicationContext
        val set = saved(app) ?: return
        val byId = set.fences.associateBy { it.id }
        val hit = ids.mapNotNull { byId[it] }
        val now = System.currentTimeMillis()
        val day = DAY.format(Instant.ofEpochMilli(now))
        val p = prefs(app)
        if (tips(app)) {
            hit.filter { it.type == Fence.TYPE_ARRIVAL && it.cityId != null }.forEach { f ->
                val last = p.getLong("arrived_${f.cityId}", 0L)
                if (now - last >= FenceModel.ARRIVAL_AGAIN_MS && notifyTip(app, f, "saarthi://arrival/${f.cityId}")) {
                    p.edit().putLong("arrived_${f.cityId}", now).apply()
                }
            }
            hit.filter { it.type == Fence.TYPE_PLACE && it.placeId != null }.take(1).forEach { f ->
                val today = p.getString("tips_day", null)
                val told = if (today != null && today.startsWith("$day:")) today.substringAfter(':').toIntOrNull() ?: 0 else 0
                val last = p.getLong("tip_${f.placeId}", 0L).takeIf { it > 0 }
                if (FenceModel.tipAllowed(now, told, last) &&
                    notifyTip(app, f, "saarthi://guides/${f.cityId ?: 0}/places/${f.placeId}")
                ) {
                    p.edit().putLong("tip_${f.placeId}", now).putString("tips_day", "$day:${told + 1}").apply()
                }
            }
        }
        // The guardian warns by itself while it runs; this is the net for when it does not.
        if (!enabled(app) || GuardianService.running) return
        for (f in hit.filter { it.type == Fence.TYPE_ZONE }.distinctBy { it.zoneId }) {
            val level = FenceModel.warnLevel(f, now, lat, lon, accuracyM) ?: continue
            val told = p.getString("told_${f.zoneId}", null)
            if (told != null && told.startsWith(day) && FenceModel.rank(told.substringAfter(':')) >= FenceModel.rank(level)) continue
            if (notify(app, f, level)) p.edit().putString("told_${f.zoneId}", "$day:$level").apply()
        }
    }

    @SuppressLint("MissingPermission")
    private fun notify(ctx: Context, f: Fence, level: String): Boolean {
        val manager = NotificationManagerCompat.from(ctx)
        if (!manager.areNotificationsEnabled()) return false
        GuardianNotification(ctx).ensureChannel()
        val body = FenceModel.body(f)
        val open = PendingIntent.getActivity(
            ctx, (f.zoneId % 100_000).toInt() + 40_000,
            Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://zones/${f.zoneId}"))
                .setPackage(ctx.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val color = when (level) {
            "danger" -> 0xFFDC2626.toInt()
            "avoid" -> 0xFFEA580C.toInt()
            else -> 0xFFD97706.toInt()
        }
        val n = NotificationCompat.Builder(ctx, GuardianNotification.ALERTS_CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(color)
            .setContentTitle(FenceModel.title(f, level))
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(if (level == "danger") NotificationCompat.PRIORITY_MAX else NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
            .setAutoCancel(true)
            .setContentIntent(open)
            .addAction(0, "Why", open)
            .build()
        // Same tag and id as the server's push for this zone: one replaces the other, never two.
        return try {
            manager.notify("zone-${f.zoneId}", 0, n)
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "notification refused: ${e.message}")
            false
        }
    }
}

/** A quiet notification: the arrival brief of a city, or a tip at a place. */
@SuppressLint("MissingPermission")
private fun notifyTip(ctx: Context, f: Fence, link: String): Boolean {
    val manager = NotificationManagerCompat.from(ctx)
    if (!manager.areNotificationsEnabled()) return false
    manager.createNotificationChannelsCompat(
        listOf(
            NotificationChannelCompat.Builder(ZoneFences.TIPS_CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
                .setName(ctx.getString(R.string.saarthi_core_channel_tips))
                .setDescription(ctx.getString(R.string.saarthi_core_channel_tips_desc))
                .setShowBadge(false)
                .build(),
        ),
    )
    val body = f.body ?: return false
    val open = PendingIntent.getActivity(
        ctx, (f.id.hashCode() and 0x7fff) + 50_000,
        Intent(Intent.ACTION_VIEW, Uri.parse(link))
            .setPackage(ctx.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )
    val n = NotificationCompat.Builder(ctx, ZoneFences.TIPS_CHANNEL_ID)
        .setSmallIcon(R.drawable.saarthi_core_ic_stat)
        .setColor(0xFF0D9488.toInt())
        .setContentTitle(f.title)
        .setContentText(body)
        .setStyle(NotificationCompat.BigTextStyle().bigText(body))
        .setPriority(NotificationCompat.PRIORITY_LOW)
        .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
        .setAutoCancel(true)
        .setContentIntent(open)
        .addAction(0, if (f.type == Fence.TYPE_ARRIVAL) "Open brief" else "More", open)
    // At a sight with a written tour, Saarthi offers to guide (the tour is on the phone once opened).
    if (f.type == Fence.TYPE_PLACE && f.guide && f.placeId != null) {
        val tour = PendingIntent.getActivity(
            ctx, (f.id.hashCode() and 0x7fff) + 60_000,
            Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://tour/${f.placeId}"))
                .setPackage(ctx.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // Or just listen: the tour's stories read aloud, phone in the pocket.
        val listen = PendingIntent.getActivity(
            ctx, (f.id.hashCode() and 0x7fff) + 70_000,
            Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://tour/${f.placeId}/listen"))
                .setPackage(ctx.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        n.setContentTitle("You are at ${f.title}").addAction(0, "Guide me", tour).addAction(0, "Listen", listen)
    }
    val built = n.build()
    return try {
        manager.notify("tip-${f.id}", 0, built)
        true
    } catch (e: SecurityException) {
        Log.w("SaarthiFences", "notification refused: ${e.message}")
        false
    }
}

/** Fetches the next set after the phone left the refresh circle (needs the network, so not in the receiver). */
class FenceRefreshWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val lat = inputData.getDouble("lat", Double.NaN).takeUnless { it.isNaN() }
        val lon = inputData.getDouble("lon", Double.NaN).takeUnless { it.isNaN() }
        ZoneFences.refresh(applicationContext, lat, lon, "left the area", force = true)
        return Result.success()
    }
}
