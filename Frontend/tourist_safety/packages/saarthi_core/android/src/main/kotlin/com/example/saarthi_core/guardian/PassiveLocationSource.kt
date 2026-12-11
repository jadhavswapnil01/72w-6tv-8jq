package com.example.saarthi_core.guardian

import android.annotation.SuppressLint
import android.content.Context
import android.location.Location
import android.location.LocationListener
import android.location.LocationManager
import android.os.Bundle
import android.os.Looper
import android.util.Log

/**
 * Fixes that other apps (Maps, a navigation app, our own map screen) asked for, delivered to us for
 * free: the passive provider never turns a radio on. Each one teaches the cell and Wi-Fi maps and may
 * refresh the guardian's position without a single request of its own.
 */
class PassiveLocationSource(context: Context, private val onLocation: (Location) -> Unit) {
    private val context = context.applicationContext
    private val manager = this.context.getSystemService(LocationManager::class.java)
    private var started = false

    private val listener = object : LocationListener {
        override fun onLocationChanged(location: Location) = onLocation(location)

        override fun onProviderEnabled(provider: String) {}

        override fun onProviderDisabled(provider: String) {}

        // Abstract below API 30; ignored.
        @Deprecated("Required below API 30")
        override fun onStatusChanged(provider: String?, status: Int, extras: Bundle?) {}
    }

    @SuppressLint("MissingPermission")
    fun start(): Boolean {
        if (started) return true
        val m = manager ?: return false
        if (!LocationAccess.anyLocation(context)) return false
        return try {
            m.requestLocationUpdates(LocationManager.PASSIVE_PROVIDER, MIN_TIME_MS, MIN_DISTANCE_M, listener, Looper.getMainLooper())
            started = true
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "passive updates refused: ${e.message}")
            false
        } catch (e: IllegalArgumentException) {
            Log.w(TAG, "no passive provider: ${e.message}")
            false
        }
    }

    fun stop() {
        if (!started) return
        started = false
        manager?.removeUpdates(listener)
    }

    private companion object {
        const val TAG = "PassiveLocation"
        const val MIN_TIME_MS = 30_000L
        const val MIN_DISTANCE_M = 50f
    }
}
