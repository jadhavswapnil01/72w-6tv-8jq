package com.example.saarthi_core.mesh

import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.util.Log
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.R
import kotlin.math.asin
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin
import kotlin.math.sqrt

/** Alerts for SOS heard over the mesh, on the high-importance `saarthi_sos` channel. */
class MeshNotifier(private val context: Context) {
    fun ensureChannel() = SosChannel.ensure(context)

    /** Alerts for other people's SOS (never this phone's own). */
    fun on(event: MeshEvent, peers: Map<Int, MeshPeer>, here: LocationEstimate?) {
        val s = when (event) {
            is MeshEvent.NewSos -> event.session
            is MeshEvent.Changed -> event.session.takeIf { it.state == SessionState.CANCELLED } ?: return
        }
        if (s.own) return
        val name = peers[s.meshId]?.name?.takeIf { s.record != null }
        val text = if (s.state == SessionState.CANCELLED) {
            MeshText.cancelled(name)
        } else {
            val metres = s.record?.let { r -> here?.let { distanceM(r.lat, r.lon, it.lat, it.lon) } }
            MeshText.alert(name, s.record?.kind, s.rssi, metres)
        }
        // Opens this SOS's detail screen (route /sos/mesh/<sid>) through the app's deep links.
        val detail = Intent(Intent.ACTION_VIEW, Uri.parse("saarthi://sos/mesh/${s.sidHex}"))
            .setPackage(context.packageName)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val open = PendingIntent.getActivity(
            context,
            s.sidHex.hashCode(),
            detail,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val notification = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.saarthi_core_ic_stat)
            .setColor(ContextCompat.getColor(context, R.color.saarthi_core_risk_high))
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentTitle(text.title)
            .setContentText(text.body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(text.body))
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setPriority(if (s.state == SessionState.CANCELLED) NotificationCompat.PRIORITY_DEFAULT else NotificationCompat.PRIORITY_HIGH)
            .setOnlyAlertOnce(s.state == SessionState.CANCELLED)
            .setAutoCancel(true)
            .setContentIntent(open)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(TAG_SOS, s.sidHex.hashCode(), notification)
        } catch (e: SecurityException) {
            Log.w("SaarthiMesh", "notification refused: ${e.message}") // POST_NOTIFICATIONS denied
        }
    }

    companion object {
        const val CHANNEL_ID = SosChannel.ID
        private const val TAG_SOS = "mesh-sos"

        fun distanceM(lat1: Double, lon1: Double, lat2: Double, lon2: Double): Double {
            val r = 6_371_000.0
            val dLat = Math.toRadians(lat2 - lat1)
            val dLon = Math.toRadians(lon2 - lon1)
            val a = sin(dLat / 2).pow(2) + cos(Math.toRadians(lat1)) * cos(Math.toRadians(lat2)) * sin(dLon / 2).pow(2)
            return 2 * r * asin(sqrt(a))
        }
    }
}
