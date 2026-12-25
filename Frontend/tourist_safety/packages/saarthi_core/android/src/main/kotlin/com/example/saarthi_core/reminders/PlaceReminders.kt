package com.example.saarthi_core.reminders

import android.Manifest
import android.annotation.SuppressLint
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.example.saarthi_core.R
import com.example.saarthi_core.guardian.Geo
import com.google.android.gms.common.api.ApiException
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofenceStatusCodes
import com.google.android.gms.location.GeofencingEvent
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.tasks.await
import org.json.JSONArray
import org.json.JSONObject

/** One "remind me when I reach ..." reminder. [radiusM] is how close counts as there (a city: a few km). */
data class PlaceReminder(
    val id: String,
    val note: String,
    val place: String,
    val lat: Double,
    val lon: Double,
    val radiusM: Float,
    val alarm: Boolean,
    val repeat: Boolean,
    val createdAtMs: Long,
    val lastFiredMs: Long = 0L,
) {
    fun toJson(): JSONObject = JSONObject()
        .put("id", id).put("note", note).put("place", place).put("lat", lat).put("lon", lon)
        .put("radius_m", radiusM.toDouble()).put("alarm", alarm).put("repeat", repeat)
        .put("created_at_ms", createdAtMs).put("last_fired_ms", lastFiredMs)

    companion object {
        fun fromJson(j: JSONObject): PlaceReminder? = try {
            PlaceReminder(
                id = j.getString("id"),
                note = j.optString("note", ""),
                place = j.optString("place", ""),
                lat = j.getDouble("lat"),
                lon = j.getDouble("lon"),
                radiusM = j.optDouble("radius_m", 300.0).toFloat().coerceIn(PlaceReminders.MIN_RADIUS_M, PlaceReminders.MAX_RADIUS_M),
                alarm = j.optBoolean("alarm", false),
                repeat = j.optBoolean("repeat", false),
                createdAtMs = j.optLong("created_at_ms", System.currentTimeMillis()),
                lastFiredMs = j.optLong("last_fired_ms", 0L),
            ).takeIf { it.id.isNotBlank() && it.lat in -90.0..90.0 && it.lon in -180.0..180.0 }
        } catch (_: Exception) {
            null
        }
    }
}

/**
 * Reminders tied to a place ("buy tea when I reach Coonoor", "call home when I land"): Android's geofencing watches
 * them with low-power location, so they fire with Saarthi closed, and the guardian checks them on every position it
 * computes while it runs. Kept on the phone only. A reminder fires once (then it is done) unless it repeats; a
 * repeating one fires again only after the phone has been away for a while.
 *
 * Android allows 100 watched areas per app; zone alerts take what reminders leave ([reserved]).
 */
object PlaceReminders {
    private const val TAG = "SaarthiReminders"
    private const val PREFS = "saarthi_place_reminders"
    private const val REQUEST_CODE = 7302
    const val MAX = 20
    const val MIN_RADIUS_M = 100f
    const val MAX_RADIUS_M = 20_000f
    private const val AGAIN_MS = 60 * 60_000L
    const val CHANNEL_ID = "saarthi_reminders"
    const val ALARM_CHANNEL_ID = "saarthi_reminder_alarms"
    const val ACTION_DONE = "com.example.saarthi_core.REMINDER_DONE"

    internal val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val mutex = Mutex()

    /** Told when a reminder fired or an alarm was answered (the open app looks again). */
    val onChange = java.util.concurrent.CopyOnWriteArraySet<() -> Unit>()

    internal fun changed() = onChange.forEach { runCatching { it() } }

    /** The alarms ringing right now, as Android shows them. */
    private fun ringing(ctx: Context): JSONArray {
        val a = JSONArray()
        val manager = ctx.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        runCatching { manager.activeNotifications }.getOrNull().orEmpty().forEach { s ->
            val tag = s.tag ?: return@forEach
            if (!tag.startsWith("reminder-") || (s.notification.flags and android.app.Notification.FLAG_INSISTENT) == 0) return@forEach
            val x = s.notification.extras
            a.put(
                JSONObject().put("id", tag.removePrefix("reminder-"))
                    .put("title", x.getCharSequence(NotificationCompat.EXTRA_TITLE)?.toString() ?: "")
                    .put("text", x.getCharSequence(NotificationCompat.EXTRA_TEXT)?.toString() ?: ""),
            )
        }
        return a
    }

    /** Seen: the ringing stops. */
    fun done(ctx: Context, id: String) {
        NotificationManagerCompat.from(ctx).cancel("reminder-$id", 0)
        changed()
    }

    private fun prefs(ctx: Context) = ctx.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun all(ctx: Context): List<PlaceReminder> {
        val raw = prefs(ctx).getString("list", null) ?: return emptyList()
        return try {
            val a = JSONArray(raw)
            (0 until a.length()).mapNotNull { PlaceReminder.fromJson(a.getJSONObject(it)) }
        } catch (_: Exception) {
            emptyList()
        }
    }

    /** Areas the zone alerts must leave free. */
    fun reserved(ctx: Context): Int = all(ctx).size

    private fun write(ctx: Context, list: List<PlaceReminder>) {
        val a = JSONArray()
        list.forEach { a.put(it.toJson()) }
        prefs(ctx).edit().putString("list", a.toString()).apply()
    }

    fun permitted(ctx: Context): Boolean {
        fun has(p: String) = ContextCompat.checkSelfPermission(ctx, p) == PackageManager.PERMISSION_GRANTED
        return has(Manifest.permission.ACCESS_FINE_LOCATION) &&
            (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q || has(Manifest.permission.ACCESS_BACKGROUND_LOCATION))
    }

    /** What the app shows: the list, whether Android can watch them, and why not. */
    fun statusJson(ctx: Context): String {
        val a = JSONArray()
        all(ctx).forEach { a.put(it.toJson()) }
        return JSONObject()
            .put("reminders", a)
            .put("ringing", ringing(ctx))
            .put("permitted", permitted(ctx))
            .put("watching", prefs(ctx).getInt("watching", 0))
            .put("problem", prefs(ctx).getString("problem", null) ?: JSONObject.NULL)
            .toString()
    }

    /** Adds or replaces (same id) a reminder. False when the list is full. */
    fun put(ctx: Context, json: String): Boolean {
        val r = PlaceReminder.fromJson(JSONObject(json)) ?: return false
        val list = all(ctx).filter { it.id != r.id }
        if (list.size >= MAX) return false
        write(ctx, list + r)
        registerSoon(ctx)
        return true
    }

    fun remove(ctx: Context, id: String) {
        write(ctx, all(ctx).filter { it.id != id })
        NotificationManagerCompat.from(ctx).cancel("reminder-$id", 0)
        registerSoon(ctx)
    }

    /** Sign-out: nothing of the traveller stays. */
    fun clear(ctx: Context) {
        prefs(ctx).edit().clear().apply()
        scope.launch { runCatching { LocationServices.getGeofencingClient(ctx).removeGeofences(pendingIntent(ctx)).await() } }
    }

    fun registerSoon(ctx: Context) {
        val app = ctx.applicationContext
        scope.launch { register(app) }
    }

    /** After a reboot or an app update Android has forgotten the areas. */
    fun reRegister(ctx: Context) = registerSoon(ctx)

    @SuppressLint("MissingPermission")
    private suspend fun register(ctx: Context): Unit = mutex.withLock {
        val client = LocationServices.getGeofencingClient(ctx)
        runCatching { client.removeGeofences(pendingIntent(ctx)).await() }
        val list = all(ctx)
        if (list.isEmpty()) {
            prefs(ctx).edit().putInt("watching", 0).remove("problem").apply()
            return@withLock
        }
        if (!permitted(ctx)) {
            prefs(ctx).edit().putInt("watching", 0).putString("problem", "Allow location all the time").apply()
            return@withLock
        }
        val fences = list.map { r ->
            Geofence.Builder()
                .setRequestId(r.id)
                .setCircularRegion(r.lat, r.lon, r.radiusM)
                .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_EXIT)
                // A city can wait a few minutes; a shop should not be passed by.
                .setNotificationResponsiveness(if (r.radiusM >= 2_000f) 3 * 60_000 else 30_000)
                .setExpirationDuration(Geofence.NEVER_EXPIRE)
                .build()
        }
        val request = GeofencingRequest.Builder()
            // Already there when the reminder is set: say nothing until the phone leaves and comes back.
            .setInitialTrigger(0)
            .addGeofences(fences)
            .build()
        try {
            client.addGeofences(request, pendingIntent(ctx)).await()
            prefs(ctx).edit().putInt("watching", fences.size).remove("problem").apply()
        } catch (e: Exception) {
            val code = (e as? ApiException)?.statusCode
            Log.w(TAG, "reminders not watched: $code ${e.message}")
            prefs(ctx).edit().putInt("watching", 0).putString(
                "problem",
                when (code) {
                    GeofenceStatusCodes.GEOFENCE_NOT_AVAILABLE -> "Turn on Location (Google location accuracy)"
                    GeofenceStatusCodes.GEOFENCE_TOO_MANY_GEOFENCES -> "Too many places watched: remove a reminder"
                    GeofenceStatusCodes.GEOFENCE_INSUFFICIENT_LOCATION_PERMISSION -> "Allow location all the time"
                    else -> "Android could not watch these places"
                },
            ).apply()
        }
    }

    private fun pendingIntent(ctx: Context): PendingIntent {
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(ctx.applicationContext, REQUEST_CODE, Intent(ctx, PlaceReminderReceiver::class.java), flags)
    }

    /** The guardian's position (while it runs): reminders fire at once instead of waiting for the geofence. */
    fun check(ctx: Context, lat: Double, lon: Double, accuracyM: Double?) {
        val app = ctx.applicationContext
        val list = all(app)
        if (list.isEmpty()) return
        val acc = (accuracyM ?: 50.0).coerceAtMost(1_000.0)
        val inside = list.filter { Geo.distanceM(lat, lon, it.lat, it.lon) + acc * 0.5 <= it.radiusM }.map { it.id }
        val outside = list.filter { Geo.distanceM(lat, lon, it.lat, it.lon) - acc * 0.5 > it.radiusM * 1.2 }.map { it.id }
        if (outside.isNotEmpty()) left(app, outside)
        if (inside.isNotEmpty()) arrived(app, inside, crossed = false)
    }

    /** The phone left [ids]: a repeating reminder may fire again on the next arrival. */
    fun left(ctx: Context, ids: List<String>) {
        val p = prefs(ctx)
        val e = p.edit()
        ids.forEach { e.putBoolean("away_$it", true) }
        e.apply()
    }

    /**
     * The phone reached [ids]. [crossed]: Android saw it cross into the area (never true for a reminder set while
     * already there). A position inside counts only after the phone was seen away. Each fires once; a repeating one
     * again after it was away for a while.
     */
    @Synchronized
    fun arrived(ctx: Context, ids: List<String>, crossed: Boolean) {
        val now = System.currentTimeMillis()
        val p = prefs(ctx)
        val list = all(ctx)
        var changed = false
        val out = list.mapNotNull { r ->
            if (r.id !in ids) return@mapNotNull r
            val away = p.getBoolean("away_${r.id}", false)
            if (!crossed && !away) return@mapNotNull r
            if (r.lastFiredMs > 0 && (!away || now - r.lastFiredMs < AGAIN_MS)) return@mapNotNull r
            notify(ctx, r)
            p.edit().putBoolean("away_${r.id}", false).apply()
            changed = true
            if (r.repeat) r.copy(lastFiredMs = now) else null
        }
        if (!changed) return
        val removed = out.size != list.size
        write(ctx, out)
        if (removed) registerSoon(ctx)
        changed()
    }

    private fun ensureChannels(ctx: Context) {
        val alarmSound = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
        NotificationManagerCompat.from(ctx).createNotificationChannelsCompat(
            listOf(
                NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH)
                    .setName(ctx.getString(R.string.saarthi_core_channel_reminders))
                    .setDescription(ctx.getString(R.string.saarthi_core_channel_reminders_desc))
                    .build(),
                NotificationChannelCompat.Builder(ALARM_CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH)
                    .setName(ctx.getString(R.string.saarthi_core_channel_reminder_alarms))
                    .setDescription(ctx.getString(R.string.saarthi_core_channel_reminder_alarms_desc))
                    .setSound(
                        alarmSound,
                        AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_ALARM)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                    .setVibrationEnabled(true)
                    .setVibrationPattern(longArrayOf(0, 600, 300, 600, 300, 900))
                    .build(),
            ),
        )
    }

    @SuppressLint("MissingPermission")
    private fun notify(ctx: Context, r: PlaceReminder) {
        val manager = NotificationManagerCompat.from(ctx)
        if (!manager.areNotificationsEnabled()) return
        ensureChannels(ctx)
        val code = (r.id.hashCode() and 0x7fff)
        val open = PendingIntent.getActivity(
            ctx, code + 80_000,
            Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://reminders"))
                .setPackage(ctx.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        // A wide circle rings well before: "reached" would send somebody off the train a station early.
        val km = Math.round(r.radiusM / 1000.0)
        val title = when {
            r.radiusM < 600 -> if (r.place.isBlank()) "You are here" else "You reached ${r.place}"
            r.place.isBlank() -> "Almost there"
            else -> "$km km to ${r.place}"
        }
        val body = r.note.ifBlank { if (r.radiusM < 600) "Your reminder for this place" else "You are getting close" }
        val n = NotificationCompat.Builder(ctx, if (r.alarm) ALARM_CHANNEL_ID else CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(0xFF0D9488.toInt())
            .setContentTitle(title)
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(if (r.alarm) NotificationCompat.CATEGORY_ALARM else NotificationCompat.CATEGORY_REMINDER)
            .setAutoCancel(true)
            .setContentIntent(open)
        if (r.alarm) {
            // Rings until seen, like an alarm clock; "Done" stops it.
            n.setOngoing(true)
            val done = PendingIntent.getBroadcast(
                ctx, code + 90_000,
                Intent(ctx, PlaceReminderReceiver::class.java).setAction(ACTION_DONE).putExtra("id", r.id),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            n.addAction(0, "Done", done)
        }
        n.addAction(0, "Open", open)
        val built = n.build()
        if (r.alarm) built.flags = built.flags or android.app.Notification.FLAG_INSISTENT
        try {
            manager.notify("reminder-${r.id}", 0, built)
        } catch (e: SecurityException) {
            Log.w(TAG, "notification refused: ${e.message}")
        }
    }
}

/** Android's geofencing (and the alarm's "Done") land here. */
class PlaceReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action == PlaceReminders.ACTION_DONE) {
            PlaceReminders.done(context, intent.getStringExtra("id") ?: return)
            return
        }
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError()) {
            Log.w("SaarthiReminders", "geofence error ${GeofenceStatusCodes.getStatusCodeString(event.errorCode)}")
            return
        }
        val ids = event.triggeringGeofences?.map { it.requestId }.orEmpty()
        if (ids.isEmpty()) return
        val pending = goAsync()
        PlaceReminders.scope.launch {
            try {
                when (event.geofenceTransition) {
                    Geofence.GEOFENCE_TRANSITION_ENTER -> PlaceReminders.arrived(context.applicationContext, ids, crossed = true)
                    Geofence.GEOFENCE_TRANSITION_EXIT -> PlaceReminders.left(context.applicationContext, ids)
                }
            } catch (e: Exception) {
                Log.w("SaarthiReminders", "trigger not handled: ${e.message}")
            } finally {
                pending.finish()
            }
        }
    }
}
