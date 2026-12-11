// packages/saarthi_core/android/src/main/kotlin/com/example/saarthi_core/mesh/SosChannel.kt
package com.example.saarthi_core.mesh

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import android.media.AudioAttributes
import android.os.Build
import android.provider.Settings

/**
 * The one native definition of the `saarthi_sos` channel (the Dart side in push_channels.dart must
 * stay identical: name, description, importance HIGH, alarm sound, vibration pattern).
 *
 * Android keeps whichever definition is created FIRST and ignores later changes, so call
 * [ensure] as early as possible: in the plugin's onAttachedToEngine (before Dart runs) and in
 * MeshNotifier.ensureChannel().
 */
object SosChannel {
    const val ID = "saarthi_sos"
    private val PATTERN = longArrayOf(0, 600, 300, 600, 300, 900)

    fun ensure(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        val alarm = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_ALARM)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()
        val channel = NotificationChannel(ID, "SOS alerts", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Someone in your group or nearby needs help"
            setSound(Settings.System.DEFAULT_ALARM_ALERT_URI, alarm)
            enableVibration(true)
            vibrationPattern = PATTERN
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            setShowBadge(true)
            // Asks to ring through Do Not Disturb. Android only honours it once the user has
            // granted Do Not Disturb access (see [hasDndAccess]); harmless until then.
            setBypassDnd(true)
        }
        manager.createNotificationChannel(channel)
    }

    /** True when the user allowed this app to override Do Not Disturb for the SOS channel. */
    fun hasDndAccess(context: Context): Boolean =
        context.getSystemService(NotificationManager::class.java)?.isNotificationPolicyAccessGranted == true
}
