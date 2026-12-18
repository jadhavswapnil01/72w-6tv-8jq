package com.example.saarthi_core.fences

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofenceStatusCodes
import com.google.android.gms.location.GeofencingEvent
import kotlinx.coroutines.launch

/** Android's geofencing wakes this when the phone enters a watched zone or leaves the refresh circle. */
class ZoneFenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError()) {
            Log.w("SaarthiFences", "geofence error ${GeofenceStatusCodes.getStatusCodeString(event.errorCode)}")
            if (event.errorCode == GeofenceStatusCodes.GEOFENCE_NOT_AVAILABLE) ZoneFences.markLost(context)
            return
        }
        val ids = event.triggeringGeofences?.map { it.requestId }.orEmpty()
        val at = event.triggeringLocation
        when (event.geofenceTransition) {
            Geofence.GEOFENCE_TRANSITION_EXIT ->
                if (FenceModel.REFRESH_ID in ids) ZoneFences.refreshSoon(context, at?.latitude, at?.longitude)
            Geofence.GEOFENCE_TRANSITION_ENTER, Geofence.GEOFENCE_TRANSITION_DWELL -> {
                val pending = goAsync()
                ZoneFences.scope.launchCatching(pending) {
                    ZoneFences.onEnter(
                        context, ids.filter { it != FenceModel.REFRESH_ID },
                        at?.latitude, at?.longitude, at?.takeIf { it.hasAccuracy() }?.accuracy,
                    )
                }
            }
        }
    }

    private fun kotlinx.coroutines.CoroutineScope.launchCatching(pending: PendingResult, block: () -> Unit) {
        launch {
            try {
                block()
            } catch (e: Exception) {
                Log.w("SaarthiFences", "trigger not handled: ${e.message}")
            } finally {
                pending.finish()
            }
        }
    }
}
