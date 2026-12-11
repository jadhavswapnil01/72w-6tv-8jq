package com.example.saarthi_core.guardian

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import com.example.saarthi_core.R

/**
 * The watchdog found protection off with nothing allowing a background start: an exact alarm (which Android lets start
 * a foreground service) brings it back, or, without that, the user is told in one line and can tap to resume.
 */
class GuardianRestartReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (GuardianRuntime.get(context).store.guardianEnabled && !GuardianService.running) GuardianService.start(context)
    }

    companion object {
        private const val REQUEST = 7311
        private const val PAUSED_ID = 7312

        private fun pending(context: Context) = PendingIntent.getBroadcast(
            context, REQUEST, Intent(context, GuardianRestartReceiver::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        fun schedule(context: Context) {
            val am = context.getSystemService(AlarmManager::class.java) ?: return
            try {
                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, System.currentTimeMillis() + 5_000L, pending(context))
            } catch (e: SecurityException) {
                tellUser(context)
            }
        }

        /** "Protection paused" with a tap that opens the app, which restarts it. */
        fun tellUser(context: Context) {
            val launch = context.packageManager.getLaunchIntentForPackage(context.packageName) ?: return
            val tap = PendingIntent.getActivity(context, PAUSED_ID, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val n = NotificationCompat.Builder(context, GuardianNotification.ALERTS_CHANNEL_ID)
                .setSmallIcon(R.drawable.saarthi_core_ic_stat)
                .setContentTitle("Protection paused")
                .setContentText("Tap to resume")
                .setContentIntent(tap)
                .setAutoCancel(true)
                .build()
            try {
                NotificationManagerCompat.from(context).notify(PAUSED_ID, n)
            } catch (e: SecurityException) {
                // notifications not allowed
            }
        }
    }
}
