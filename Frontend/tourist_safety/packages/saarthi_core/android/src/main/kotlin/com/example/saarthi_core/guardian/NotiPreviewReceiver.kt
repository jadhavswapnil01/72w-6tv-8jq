package com.example.saarthi_core.guardian

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import androidx.core.app.NotificationManagerCompat
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.mesh.SessionState
import com.example.saarthi_core.mesh.SosSession

/**
 * Debug builds only: posts every scenario of the guardian notification side by side, from made-up inputs run
 * through the real model and renderer, so the designs can be checked without staging an SOS.
 *   adb shell am broadcast -n <app>/com.example.saarthi_core.guardian.NotiPreviewReceiver --ei page 0   (0..3, -1 clears)
 */
class NotiPreviewReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE == 0) return
        val nm = NotificationManagerCompat.from(context)
        SCENARIOS.indices.forEach { nm.cancel(BASE_ID + it) }
        nm.cancel(GuardianNotification.ALERT_ID)
        val page = intent.getIntExtra("page", 0)
        if (page < 0) return
        val noti = GuardianNotification(context)
        val now = System.currentTimeMillis()
        try {
            if (page == SCENARIOS.size / PAGE) {
                noti.postRiskHeadsUp(RiskAlert("High-risk zone", "Land slide area · 40 m ahead", now + 60_000))
                return
            }
            SCENARIOS.withIndex().drop(page * PAGE).take(PAGE).forEach { (i, make) ->
                nm.notify(BASE_ID + i, noti.render(NotificationModel.of(make(now)), quickCancel = true))
            }
        } catch (e: SecurityException) {
            // notifications not allowed
        }
    }

    private companion object {
        const val BASE_ID = 0x5C0
        const val PAGE = 3

        fun score(now: Long, value: Long, vararg reasons: String) =
            SafetyScoreSnapshot(value, "", now - 3 * 60_000, ScoreSource.ONLINE, 0.0, 0.0, 12.0, reasons.toList(), "Colaba")

        fun sos(now: Long, state: SessionState) = SosSession(
            "00", ByteArray(0), ByteArray(0), 0, 30, 0, true, state, now - 120_000, now, now, null, null, null,
            uploaded = state == SessionState.ACTIVE, relaying = false, wentOverBle = true, cancelSinceMs = now - 60_000,
        )

        fun base(now: Long) = NotiInput(
            nowMs = now, score = score(now, 82, "Low crime area", "Well-lit main road"), place = "Colaba",
            estimate = null, locationOn = true, bluetoothOn = true, offline = false, ownSos = null,
            ownSosServerHas = false, contactsTold = 0, phonesHeard = 0, riskAlert = null, nearbySos = 0,
            sharing = null, chatDuty = 0, gpsReason = null,
        )

        val SCENARIOS: List<(Long) -> NotiInput> = listOf(
            { now -> base(now) },
            { now -> base(now).copy(score = score(now, 55, "Land slide area 20 m away", "Poor air quality AQI 152")) },
            { now -> base(now).copy(sharing = ShareInfo("Hiking group", now + 3 * 3_600_000)) },
            { now -> base(now).copy(trip = com.example.saarthi_core.TripLine("next", "Next: Botanical Garden · 2:30 pm", "trip", now, now + 3_600_000)) },
            { now -> base(now).copy(trip = com.example.saarthi_core.TripLine("guide", "Guiding at Government Museum", "tour/842", now, now + 3_600_000)) },
            { now -> base(now).copy(ownSos = sos(now, SessionState.ACTIVE), ownSosServerHas = true, contactsTold = 3) },
            { now -> base(now).copy(ownSos = sos(now, SessionState.ACTIVE), offline = true, phonesHeard = 2, chatDuty = 2) },
            { now -> base(now).copy(ownSos = sos(now, SessionState.ACTIVE), offline = true, bluetoothOn = false) },
            { now -> base(now).copy(nearbySos = 2, offline = true) },
            { now -> base(now).copy(score = score(now, 38, "High-risk zone"), riskAlert = RiskAlert("High-risk zone", "Land slide area · 40 m ahead", now + 600_000)) },
            { now -> base(now).copy(ownSos = sos(now, SessionState.CANCELLED)) },
            { now -> base(now).copy(locationOn = false) },
            { now -> base(now).copy(estimate = LocationEstimate(0.0, 0.0, 900.0, EstimateSource.CELL, now)) },
            { now -> base(now).copy(offline = true, chatDuty = 3, gatewayUploads = 2, gatewayAtMs = now - 60_000, gpsReason = "Weak GPS indoors") },
        )
    }
}
