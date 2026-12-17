package com.example.saarthi_core.guardian

import android.app.Notification
import android.app.PendingIntent
import android.bluetooth.BluetoothAdapter
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.example.saarthi_core.R
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.mesh.SessionState

/** What the guardian notification says while the user's own SOS lasts. */
data class OwnSosLine(val title: String, val text: String, val cancellable: Boolean, val quickCancel: Boolean)

/** Notification copy. Pure, so it is unit-tested. */
object GuardianText {
    /** For this long after sending, "I'm safe" cancels at once; after it, the app asks first (design D7). */
    const val QUICK_CANCEL_MS = 60_000L

    /** Null once the server has confirmed the cancel: the notification goes back to the score. [relaying]: the radios really are sending the SOS. */
    fun ownSos(state: SessionState, sentAtMs: Long, nowMs: Long, relaying: Boolean = true): OwnSosLine? {
        val quick = quickCancelLeftMs(sentAtMs, nowMs) > 0
        return when (state) {
            SessionState.ACTIVE ->
                if (relaying) {
                    OwnSosLine("SOS is on", "Phones nearby are passing it on. Tap for status.", true, quick)
                } else {
                    OwnSosLine("SOS is on, but not heard nearby", "Bluetooth or its permission is off. Tap to fix, or call 112.", true, quick)
                }
            SessionState.ACKED -> OwnSosLine("SOS is on", "Saarthi has your alert. Authorities are told.", true, quick)
            SessionState.CANCELLED -> OwnSosLine("Cancelling your SOS", "Telling phones nearby you are safe.", false, false)
            SessionState.CANCEL_ACKED -> null
        }
    }

    fun quickCancelLeftMs(sentAtMs: Long, nowMs: Long): Long = (sentAtMs + QUICK_CANCEL_MS - nowMs).coerceAtLeast(0)

    fun title(score: SafetyScoreSnapshot?): String =
        if (score == null) "Checking your safety" else "Safety ${score.score} · ${score.risk}"

    fun text(score: SafetyScoreSnapshot?, scannerLine: String?): String {
        val parts = mutableListOf<String>()
        if (score == null) {
            parts += "Waiting for your location"
        } else {
            if (score.source == ScoreSource.OFFLINE) parts += "Offline estimate"
            parts += score.reasons.firstOrNull() ?: "No reported dangers here"
            // The always-visible surface says when the position is only approximate (cell level).
            if ((score.accuracyM ?: 0.0) > 1000.0) parts += "Approximate location"
        }
        scannerLine?.let { parts += it }
        return parts.joinToString(" · ")
    }

    /** What stops live scores, most fundamental first; null when nothing does. */
    fun problem(locationOn: Boolean, authExpired: Boolean): String? = when {
        !locationOn -> "Location is off. Turn it on for live safety scores"
        authExpired -> "Open Saarthi to sign in again"
        else -> null
    }

    /** Null until a scanner exists (Phase 5): the notification never claims protection it lacks. */
    fun scannerLine(available: Boolean, enabled: Boolean, bluetoothOn: Boolean): String? = when {
        !available -> null
        !enabled -> "SOS scanner paused"
        !bluetoothOn -> "Turn on Bluetooth to hear SOS nearby"
        else -> "Listening for SOS nearby"
    }
}

/** The always-on guardian notification (channel saarthi_guardian, silent), rendered from a [NotiView]. */
class GuardianNotification(context: Context) {
    private val context = context.applicationContext

    fun ensureChannel() {
        val guardian = NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_LOW)
            .setName(context.getString(R.string.saarthi_core_channel_guardian))
            .setDescription(context.getString(R.string.saarthi_core_channel_guardian_desc))
            .setShowBadge(false)
            .setSound(null, null)
            .setVibrationEnabled(false)
            .build()
        val alerts = NotificationChannelCompat.Builder(ALERTS_CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_HIGH)
            .setName(context.getString(R.string.saarthi_core_channel_alerts))
            .setDescription(context.getString(R.string.saarthi_core_channel_alerts_desc))
            .build()
        NotificationManagerCompat.from(context).createNotificationChannelsCompat(listOf(guardian, alerts))
    }

    /**
     * One notification for every mode (spec §5.7). Own SOS is colorized big text; every other mode uses
     * the badge layouts, or big text on makers that draw custom views badly. Swiping it away re-posts it.
     */
    fun render(v: NotiView, quickCancel: Boolean = false): Notification {
        val sos = v.mode == NotiMode.OWN_SOS
        val expanded = (listOf(v.line) + v.extra).joinToString("\n")
        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(ContextCompat.getColor(context, toneColor(v.tone)))
            .setContentTitle(v.title)
            .setContentText(v.line)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setShowWhen(false)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .setDeleteIntent(service(GuardianService.ACTION_REPOST, 7))
            .setContentIntent(openRoute(if (sos) "sos" else "home", 0))
        var pills = false
        if (sos) {
            builder.setCategory(NotificationCompat.CATEGORY_ALARM)
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
        } else {
            builder.setCategory(NotificationCompat.CATEGORY_SERVICE).setPriority(NotificationCompat.PRIORITY_LOW)
        }
        if (plainOnly()) {
            builder.setStyle(NotificationCompat.BigTextStyle().bigText(expanded))
                .setLargeIcon(
                    if (v.badge == null && v.mode == NotiMode.SHARING) ScoreRing.pin(context)
                    else if (v.badge == null && v.mode == NotiMode.CHAT_DUTY) ScoreRing.chat(context)
                    else ScoreRing.badge(context, v.badge?.toIntOrNull()),
                )
        } else {
            builder.setStyle(NotificationCompat.DecoratedCustomViewStyle())
                .setCustomContentView(views(v, R.layout.saarthi_core_noti_collapsed, 40f, quickCancel))
                .setCustomBigContentView(views(v, R.layout.saarthi_core_noti_expanded, 44f, quickCancel))
            pills = true // drawn inside the layout
        }
        if (!pills) v.actions.forEach { a -> builder.addAction(action(a, quickCancel)) }
        return builder.build()
    }

    /** A heads-up on the loud channel that clears itself after a minute; the details stay in the always-on one. */
    fun postRiskHeadsUp(alert: RiskAlert) {
        fun alertViews(withPills: Boolean) = RemoteViews(context.packageName, R.layout.saarthi_core_noti_alert).apply {
            setImageViewResource(R.id.saarthi_core_alert_icon, alertIcon(alert))
            setTextViewText(R.id.saarthi_core_alert_title, alert.title)
            setTextViewText(R.id.saarthi_core_alert_detail, alert.detail)
            setViewVisibility(R.id.saarthi_core_alert_detail, if (alert.detail.isBlank()) View.GONE else View.VISIBLE)
            setViewVisibility(R.id.saarthi_core_alert_pills, if (withPills) View.VISIBLE else View.GONE)
            setOnClickPendingIntent(R.id.saarthi_core_alert_view, openRoute("home", 19))
            setOnClickPendingIntent(R.id.saarthi_core_alert_sos, openRoute("sos", 20))
            setOnClickPendingIntent(R.id.saarthi_core_alert_dismiss, service(GuardianService.ACTION_DISMISS_ALERT, 21))
        }
        val n = NotificationCompat.Builder(context, ALERTS_CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(ContextCompat.getColor(context, R.color.saarthi_core_risk_high))
            .setContentTitle(alert.title)
            .setContentText(alert.detail)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setCustomContentView(alertViews(withPills = false))
            .setCustomHeadsUpContentView(alertViews(withPills = false))
            .setCustomBigContentView(alertViews(withPills = true))
            .setCategory(NotificationCompat.CATEGORY_RECOMMENDATION)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setTimeoutAfter(60_000)
            .addAction(0, "Dismiss", service(GuardianService.ACTION_DISMISS_ALERT, 22))
            .setContentIntent(openRoute("home", 8))
            .build()
        try {
            NotificationManagerCompat.from(context).notify(ALERT_ID, n)
        } catch (e: SecurityException) {
            // notifications not allowed: the always-on one still shows the alert when it is allowed again
        }
    }

    private fun views(v: NotiView, layout: Int, ringDp: Float, quickCancel: Boolean): RemoteViews {
        val views = RemoteViews(context.packageName, layout)
        val score = v.badge?.toIntOrNull()
        val pinOnly = v.badge == null && v.mode == NotiMode.SHARING
        val chatOnly = v.badge == null && v.mode == NotiMode.CHAT_DUTY
        val alarm = v.mode == NotiMode.OWN_SOS || v.mode == NotiMode.SOS_NEARBY
        views.setImageViewBitmap(
            R.id.saarthi_core_ring,
            when {
                alarm -> ScoreRing.alarm(context, ringDp)
                pinOnly -> ScoreRing.pin(context, ringDp)
                chatOnly -> ScoreRing.chat(context, ringDp)
                else -> ScoreRing.bitmap(context, score, ringDp)
            },
        )
        views.setTextViewText(R.id.saarthi_core_score, if (pinOnly || alarm || chatOnly) "" else v.badge ?: "--")
        if (score != null) views.setTextColor(R.id.saarthi_core_score, ContextCompat.getColor(context, ScoreRing.colorRes(score)))
        views.setTextViewText(R.id.saarthi_core_title, v.title)
        views.setTextViewText(R.id.saarthi_core_line, v.line)
        if (layout == R.layout.saarthi_core_noti_expanded) {
            val lines = v.extra.mapIndexed { i, text -> text to (v.extraIcons.getOrNull(i) ?: LineIcon.ZONE) }
            val footer = lines.lastOrNull()?.takeIf { it.second == LineIcon.PLACE }
            val tiles = (if (footer != null) lines.dropLast(1) else lines).take(TILES.size)
            TILES.forEachIndexed { i, (tile, icon, text) ->
                val line = tiles.getOrNull(i)
                // A lone tile keeps its half width: the empty neighbour is invisible, not gone.
                views.setViewVisibility(tile, if (line == null) View.INVISIBLE else View.VISIBLE)
                if (line != null) {
                    views.setImageViewResource(icon, iconRes(line.second))
                    views.setTextViewText(text, line.first)
                }
            }
            views.setViewVisibility(R.id.saarthi_core_tiles_row1, if (tiles.isNotEmpty()) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.saarthi_core_tiles_row2, if (tiles.size > 2) View.VISIBLE else View.GONE)
            views.setViewVisibility(R.id.saarthi_core_footer_row, if (footer != null) View.VISIBLE else View.GONE)
            footer?.let { views.setTextViewText(R.id.saarthi_core_footer, it.first) }
            val acts = v.actions.take(PILLS.size)
            views.setViewVisibility(R.id.saarthi_core_pills, if (acts.isEmpty()) View.GONE else View.VISIBLE)
            PILLS.forEachIndexed { i, (id, iconId, textId) ->
                val a = acts.getOrNull(i)
                views.setViewVisibility(id, if (a == null) View.GONE else View.VISIBLE)
                if (a != null) {
                    val (bg, fg) = when (a.id) {
                        "sos" -> R.drawable.saarthi_core_pill_sos to android.R.color.white
                        "im_safe" -> R.drawable.saarthi_core_pill_safe to android.R.color.white
                        "stop", "stop_share", "dismiss_alert", "dismiss_nearby", "chat_off" ->
                            R.drawable.saarthi_core_pill_neutral to R.color.saarthi_core_pill_neutral_text
                        else -> R.drawable.saarthi_core_pill_tonal to R.color.saarthi_core_pill_tonal_text
                    }
                    views.setInt(id, "setBackgroundResource", bg)
                    views.setTextViewText(textId, a.label)
                    views.setTextColor(textId, ContextCompat.getColor(context, fg))
                    // A picture next to a short word: "Share" with a pin, "Bluetooth" with its mark.
                    val icon = when (a.id) {
                        "share" -> R.drawable.saarthi_core_ic_share
                        "turn_on_bluetooth" -> R.drawable.saarthi_core_ic_bluetooth
                        "turn_on_location" -> R.drawable.saarthi_core_ic_gps
                        "guide" -> R.drawable.saarthi_core_ic_guide
                        else -> 0
                    }
                    views.setViewVisibility(iconId, if (icon == 0) View.GONE else View.VISIBLE)
                    if (icon != 0) views.setImageViewResource(iconId, icon)
                    views.setOnClickPendingIntent(id, pillIntent(a, quickCancel))
                }
            }
        }
        return views
    }

    /** The picture for a heads-up: air, night or a risk zone, read from what the alert says. */
    private fun alertIcon(alert: RiskAlert): Int {
        val t = (alert.title + " " + alert.detail).lowercase()
        return when {
            "aqi" in t || "air" in t -> R.drawable.saarthi_core_ic_air
            "night" in t || "dark" in t -> R.drawable.saarthi_core_ic_night
            "sos" in t -> R.drawable.saarthi_core_ic_sos
            else -> R.drawable.saarthi_core_ic_zone
        }
    }

    private fun iconRes(i: LineIcon) = when (i) {
        LineIcon.ZONE -> R.drawable.saarthi_core_ic_zone
        LineIcon.AIR -> R.drawable.saarthi_core_ic_air
        LineIcon.NIGHT -> R.drawable.saarthi_core_ic_night
        LineIcon.SAFE -> R.drawable.saarthi_core_ic_safe
        LineIcon.CHAT -> R.drawable.saarthi_core_ic_chat
        LineIcon.BLUETOOTH -> R.drawable.saarthi_core_ic_bluetooth
        LineIcon.RELAY -> R.drawable.saarthi_core_ic_relay
        LineIcon.MESH -> R.drawable.saarthi_core_ic_mesh
        LineIcon.GPS -> R.drawable.saarthi_core_ic_gps
        LineIcon.TOWER -> R.drawable.saarthi_core_ic_tower
        LineIcon.PLACE -> R.drawable.saarthi_core_ic_place
        LineIcon.SHARE -> R.drawable.saarthi_core_ic_share
        LineIcon.SOS -> R.drawable.saarthi_core_ic_sos
        LineIcon.TRIP -> R.drawable.saarthi_core_ic_route
        LineIcon.GUIDE -> R.drawable.saarthi_core_ic_guide
    }

    /** As [action], but what needs the owner goes through [NotiActionActivity] (a locked phone asks to unlock). */
    private fun pillIntent(a: NotiAction, quickCancel: Boolean): PendingIntent = when {
        a.id == "stop" -> owner(GuardianService.ACTION_STOP, 17)
        a.id == "im_safe" && quickCancel -> owner(GuardianService.ACTION_IM_SAFE, 18)
        else -> action(a, quickCancel).actionIntent!!
    }

    private fun owner(serviceAction: String, requestCode: Int): PendingIntent = PendingIntent.getActivity(
        context,
        requestCode,
        Intent(context, NotiActionActivity::class.java)
            .putExtra(NotiActionActivity.EXTRA_ACTION, serviceAction)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun action(a: NotiAction, quickCancel: Boolean): NotificationCompat.Action {
        val intent = when (a.id) {
            // In the first minute "I'm safe" cancels at once; after it, the SOS screen asks first (design D7).
            "im_safe" -> if (quickCancel) service(GuardianService.ACTION_IM_SAFE, 5) else openRoute("sos", 6)
            "open" -> openRoute("sos", 9)
            "view" -> openRoute("home", 10)
            "sos" -> openRoute("sos", 11)
            "share" -> openRoute("share-location", 12)
            "stop_share" -> service(GuardianService.ACTION_STOP_SHARE, 13)
            "dismiss_alert" -> service(GuardianService.ACTION_DISMISS_ALERT, 23)
            "dismiss_nearby" -> service(GuardianService.ACTION_DISMISS_NEARBY, 24)
            "chat_off" -> service(GuardianService.ACTION_CHAT_OFF, 25)
            "open_chat" -> openRoute("chat", 26)
            "guide" -> openRoute(a.route ?: "home", 27)
            "stop" -> service(GuardianService.ACTION_STOP, 3)
            "turn_on_location" -> activity(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS), 14)
            "turn_on_bluetooth" -> activity(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), 15)
            else -> openRoute("home", 16)
        }
        return NotificationCompat.Action.Builder(0, a.label, intent)
            // Whoever holds a locked phone cannot cancel the SOS or stop protection.
            .setAuthenticationRequired(a.id == "im_safe" || a.id == "stop")
            .build()
    }

    private fun toneColor(t: Tone) = when (t) {
        Tone.GOOD -> R.color.saarthi_core_risk_low
        Tone.AMBER -> R.color.saarthi_core_risk_medium
        Tone.RED -> R.color.saarthi_core_risk_high
        Tone.NEUTRAL -> R.color.saarthi_core_mark
    }

    /** Makers whose custom notification views were found broken get plain text with the badge as large icon. */
    private fun plainOnly() = Build.MANUFACTURER.lowercase() in PLAIN_MAKERS

    private fun openRoute(route: String, requestCode: Int): PendingIntent {
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://$route"))
            .setPackage(context.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        return PendingIntent.getActivity(context, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
    }

    private fun activity(intent: Intent, requestCode: Int): PendingIntent = PendingIntent.getActivity(
        context, requestCode, intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
        PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )

    private fun service(action: String, requestCode: Int): PendingIntent =
        PendingIntent.getService(
            context,
            requestCode,
            Intent(context, GuardianService::class.java).setAction(action),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )

    companion object {
        const val CHANNEL_ID = "saarthi_guardian"
        const val ALERTS_CHANNEL_ID = "saarthi_alerts"
        const val NOTIFICATION_ID = 0x5A1
        const val ALERT_ID = 0x5A2
        /** None now: MIUI lost the system action row under custom views, but the pills are part of the layout
         *  (expanded fine on a Poco X3, 2026-12-10). Kept as the switch should a maker draw them badly. */
        private val PLAIN_MAKERS = emptySet<String>()
        private val TILES = listOf(
            Triple(R.id.saarthi_core_tile1, R.id.saarthi_core_tile1_icon, R.id.saarthi_core_tile1_text),
            Triple(R.id.saarthi_core_tile2, R.id.saarthi_core_tile2_icon, R.id.saarthi_core_tile2_text),
            Triple(R.id.saarthi_core_tile3, R.id.saarthi_core_tile3_icon, R.id.saarthi_core_tile3_text),
            Triple(R.id.saarthi_core_tile4, R.id.saarthi_core_tile4_icon, R.id.saarthi_core_tile4_text),
        )
        private val PILLS = listOf(
            Triple(R.id.saarthi_core_pill1, R.id.saarthi_core_pill1_icon, R.id.saarthi_core_pill1_text),
            Triple(R.id.saarthi_core_pill2, R.id.saarthi_core_pill2_icon, R.id.saarthi_core_pill2_text),
            Triple(R.id.saarthi_core_pill3, R.id.saarthi_core_pill3_icon, R.id.saarthi_core_pill3_text),
        )
    }
}
