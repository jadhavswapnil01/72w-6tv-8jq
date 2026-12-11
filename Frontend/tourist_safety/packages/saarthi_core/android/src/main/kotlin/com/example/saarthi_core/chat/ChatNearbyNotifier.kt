package com.example.saarthi_core.chat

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

/**
 * A content-free notification for messages that arrived from phones nearby while the Flutter UI is not
 * running. Native cannot decrypt them (the keys live in Dart), so it can only say "something is waiting".
 * Dart removes it (tag [TAG], id [ID]) as soon as it has opened the envelopes and shown the real notification.
 */
class ChatNearbyNotifier(private val context: Context) {
    fun show() {
        ensureChannel()
        val open = PendingIntent.getActivity(
            context,
            REQUEST,
            Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://chat"))
                .setPackage(context.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(context.applicationInfo.icon)
            .setContentTitle("New message from someone nearby")
            .setContentText("Open Saarthi to read it.")
            .setCategory(NotificationCompat.CATEGORY_MESSAGE)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setOnlyAlertOnce(true)
            .setContentIntent(open)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(TAG, ID, notification)
        } catch (e: SecurityException) {
            Log.w("SaarthiChat", "notification refused: ${e.message}") // POST_NOTIFICATIONS denied
        }
    }

    /** Same id as Dart's PushChannels.chat: creating an existing channel changes nothing. */
    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(CHANNEL_ID, "Messages", NotificationManager.IMPORTANCE_HIGH)
        context.getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
    }

    companion object {
        const val CHANNEL_ID = "saarthi_chat"
        const val TAG = "chat-nearby"
        const val ID = 1
        private const val REQUEST = 7101
    }
}
