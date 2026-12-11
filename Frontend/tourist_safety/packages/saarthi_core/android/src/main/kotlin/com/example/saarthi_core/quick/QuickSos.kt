package com.example.saarthi_core.quick

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.net.Uri
import android.os.BatteryManager
import android.os.Build
import android.os.VibrationEffect
import android.os.Vibrator
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.example.saarthi_core.R
import com.example.saarthi_core.guardian.GuardianRuntime
import com.example.saarthi_core.guardian.GuardianService
import com.example.saarthi_core.mesh.MeshCodec
import com.example.saarthi_core.mesh.MeshRuntime
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Countdown, then SOS, for triggers that happen without the app on screen. Main thread. */
class QuickSos(private val context: Context, private val scope: CoroutineScope) {
    private var job: Job? = null

    val pending: Boolean get() = job?.isActive == true

    fun arm() {
        if (pending || MeshRuntime.peek()?.ownSos() != null) return
        ensureChannel()
        buzz()
        notifyCountdown()
        job = scope.launch {
            delay(COUNTDOWN_MS)
            fire()
        }
    }

    fun cancel() {
        val was = pending
        job?.cancel()
        job = null
        NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID)
        if (was) Log.i(TAG, "quick SOS cancelled")
    }

    private fun fire() {
        job = null
        val at = position()
        if (at == null) {
            say("SOS not sent: no location yet", "Open Saarthi and send it from there, or call 112.")
            return
        }
        try {
            MeshRuntime.get(context).triggerSos(MeshCodec.KIND_GENERAL, at.first, at.second, battery())
            NotificationManagerCompat.from(context).cancel(NOTIFICATION_ID) // the guardian notification takes over
            GuardianService.send(context, GuardianService.ACTION_UPDATE)
        } catch (e: IllegalStateException) {
            say("SOS not sent", "Saarthi is not set up for Bluetooth SOS yet. Open the app, or call 112.")
        }
    }

    /** Last estimate of the guardian, else the system's last known fix. */
    @SuppressLint("MissingPermission") // checked by the try/catch: no permission means no position
    private fun position(): Pair<Double, Double>? {
        GuardianRuntime.get(context).store.lastEstimate?.let { return it.lat to it.lon }
        return try {
            val lm = context.getSystemService(LocationManager::class.java) ?: return null
            lm.getProviders(true).mapNotNull { lm.getLastKnownLocation(it) }.maxByOrNull { it.time }?.let { it.latitude to it.longitude }
        } catch (e: SecurityException) {
            null
        }
    }

    private fun battery(): Int =
        context.getSystemService(BatteryManager::class.java)?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY)
            ?.takeIf { it in 0..100 } ?: 50

    private fun buzz() {
        val v = context.getSystemService(Vibrator::class.java) ?: return
        v.vibrate(VibrationEffect.createWaveform(longArrayOf(0, 300, 200, 300, 200, 300), -1))
    }

    private fun notifyCountdown() {
        val cancel = PendingIntent.getService(
            context, 11,
            Intent(context, GuardianService::class.java).setAction(GuardianService.ACTION_QUICK_CANCEL),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val open = PendingIntent.getActivity(
            context, 12,
            Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://sos")).setPackage(context.packageName)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val n = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(ContextCompat.getColor(context, R.color.saarthi_core_risk_high))
            .setContentTitle("Sending SOS in 10 seconds")
            .setContentText("Tap Cancel if this was a mistake.")
            .setUsesChronometer(true)
            .setChronometerCountDown(true)
            .setWhen(System.currentTimeMillis() + COUNTDOWN_MS)
            .setOngoing(true)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(open)
            .addAction(0, "Cancel", cancel)
            .build()
        post(n)
    }

    private fun say(title: String, text: String) {
        post(
            NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(R.drawable.saarthi_core_ic_stat)
                .setContentTitle(title)
                .setContentText(text)
                .setStyle(NotificationCompat.BigTextStyle().bigText(text))
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setAutoCancel(true)
                .build(),
        )
    }

    private fun post(n: android.app.Notification) {
        try {
            NotificationManagerCompat.from(context).notify(NOTIFICATION_ID, n)
        } catch (e: SecurityException) {
            Log.w(TAG, "notification refused: ${e.message}") // POST_NOTIFICATIONS denied: the buzz is the only warning
        }
    }

    private fun ensureChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val channel = NotificationChannel(CHANNEL_ID, "SOS countdown", NotificationManager.IMPORTANCE_HIGH).apply {
            description = "A short countdown before an SOS started by shaking the phone"
            enableVibration(false) // buzz() does it
        }
        context.getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
    }

    companion object {
        private const val TAG = "SaarthiQuickSos"
        private const val CHANNEL_ID = "saarthi_sos_quick"
        private const val NOTIFICATION_ID = 0x5A2
        const val COUNTDOWN_MS = 10_000L
    }
}
