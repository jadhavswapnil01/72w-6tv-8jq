package com.example.saarthi_core

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.location.LocationManager
import android.os.Bundle
import androidx.core.location.LocationManagerCompat
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.Priority

/**
 * Turns Location on without leaving the app (Task 13): runs the Play services settings check, which shows the
 * system's one-tap dialog over this transparent screen, reports the answer and finishes. Without Play services the
 * answer is simply whether Location is on.
 */
class LocationOnActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return // the dialog is already up (rotation)
        if (isOn(this)) return done(true)
        val request = LocationSettingsRequest.Builder()
            .addLocationRequest(LocationRequest.Builder(Priority.PRIORITY_BALANCED_POWER_ACCURACY, 60_000).build())
            .setAlwaysShow(true)
            .build()
        LocationServices.getSettingsClient(this).checkLocationSettings(request)
            .addOnSuccessListener { done(true) }
            .addOnFailureListener { e ->
                if (e is ResolvableApiException) {
                    try {
                        e.startResolutionForResult(this, REQUEST)
                        return@addOnFailureListener
                    } catch (_: Exception) {
                    }
                }
                done(isOn(this))
            }
    }

    @Deprecated("Activity result API is not available to a plain Activity")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQUEST) done(resultCode == RESULT_OK || isOn(this))
    }

    private fun done(on: Boolean) {
        pending?.invoke(on)
        pending = null
        finish()
        overridePendingTransition(0, 0)
    }

    companion object {
        private const val REQUEST = 0x10C
        /** The waiting answer; one ask at a time (a second ask replaces the first, which gets false). */
        @Volatile private var pending: ((Boolean) -> Unit)? = null

        fun isOn(context: Context): Boolean =
            LocationManagerCompat.isLocationEnabled(context.getSystemService(Context.LOCATION_SERVICE) as LocationManager)

        fun ask(context: Context, answer: (Boolean) -> Unit) {
            if (isOn(context)) return answer(true)
            pending?.invoke(false)
            pending = answer
            context.startActivity(
                Intent(context, LocationOnActivity::class.java)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION),
            )
        }
    }
}
