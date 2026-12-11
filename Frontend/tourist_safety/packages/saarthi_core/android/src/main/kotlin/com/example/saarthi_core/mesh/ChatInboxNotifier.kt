// packages/saarthi_core/android/src/main/kotlin/com/example/saarthi_core/mesh/ChatInboxNotifier.kt
package com.example.saarthi_core.mesh

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.example.saarthi_core.R

/**
 * Chat envelopes that arrive over Bluetooth while no Dart code is listening (UI closed, engine
 * gone). Native stores them but cannot decrypt (the keys are in Dart), so all it can honestly say
 * is "a phone nearby sent you something". Dart removes this notification as soon as it runs and
 * posts the real, decrypted one (ChatNotifier.clearNearbyPlaceholder).
 *
 * ID and TAG must match _headlessId / _headlessTag in chat_notifier.dart.
 */
object ChatInboxNotifier {
    const val CHANNEL_ID = "saarthi_chat"
    const val TAG = "nearby-chat"
    const val NOTIFICATION_ID = 0x5C1

    /** Same definition as PushChannels.chat in Dart; created only if Dart has not created it yet. */
    private fun ensureChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = context.getSystemService(NotificationManager::class.java) ?: return
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        val channel = NotificationChannel(CHANNEL_ID, "Messages", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "Group and direct messages"
            setShowBadge(true)
            enableVibration(true)
        }
        manager.createNotificationChannel(channel)
    }

    fun notifyHeadless(context: Context) {
        val app = context.applicationContext
        if (!NotificationManagerCompat.from(app).areNotificationsEnabled()) return
        ensureChannel(app)
        // Opens the Chat tab (route /chat via the app's saarthi:// deep links; unknown paths open Home).
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://chat"))
            .setPackage(app.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(
            app,
            NOTIFICATION_ID,
            intent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val text = "A phone nearby sent you a message. Open Saarthi to read it."
        val notification = NotificationCompat.Builder(app, CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(ContextCompat.getColor(app, R.color.saarthi_core_mark))
            .setContentTitle("New message nearby")
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text))
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setOnlyAlertOnce(true) // a burst of envelopes alerts once while this one is still posted
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        try {
            NotificationManagerCompat.from(app).notify(TAG, NOTIFICATION_ID, notification)
        } catch (e: SecurityException) {
            Log.w("SaarthiChat", "notification refused: ${e.message}") // POST_NOTIFICATIONS denied
        }
    }
}
