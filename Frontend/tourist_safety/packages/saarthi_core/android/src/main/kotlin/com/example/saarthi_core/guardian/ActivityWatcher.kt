package com.example.saarthi_core.guardian

import android.Manifest
import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat
import androidx.core.content.edit
import com.example.saarthi_core.me.Outbox
import com.google.android.gms.location.ActivityRecognition
import com.google.android.gms.location.ActivityTransition
import com.google.android.gms.location.ActivityTransitionRequest
import com.google.android.gms.location.ActivityTransitionResult
import com.google.android.gms.location.DetectedActivity

enum class Motion {
    STILL, WALKING, RUNNING, ON_BICYCLE, IN_VEHICLE, UNKNOWN;

    companion object {
        /** Maps play-services DetectedActivity codes. */
        fun fromDetected(type: Int): Motion = when (type) {
            DetectedActivity.IN_VEHICLE -> IN_VEHICLE
            DetectedActivity.ON_BICYCLE -> ON_BICYCLE
            DetectedActivity.STILL -> STILL
            DetectedActivity.WALKING -> WALKING
            DetectedActivity.RUNNING -> RUNNING
            else -> UNKNOWN
        }
    }
}

/** The user's current activity from enter/exit transitions. Pure. */
class MotionState(current: Motion = Motion.UNKNOWN, sinceMs: Long = 0) {
    var current: Motion = current
        private set
    var sinceMs: Long = sinceMs
        private set

    val stillSinceMs: Long? get() = if (current == Motion.STILL) sinceMs else null
    val inVehicle: Boolean get() = current == Motion.IN_VEHICLE

    fun onTransition(motion: Motion, entered: Boolean, atMs: Long) {
        if (entered) {
            current = motion
            sinceMs = atMs
        } else if (motion == current) {
            current = Motion.UNKNOWN
            sinceMs = atMs
        }
    }

    fun save(): String = "${current.name}:$sinceMs"

    companion object {
        fun restore(saved: String?): MotionState {
            val parts = saved?.split(':') ?: return MotionState()
            val motion = Motion.entries.firstOrNull { it.name == parts.getOrNull(0) } ?: return MotionState()
            val since = parts.getOrNull(1)?.toLongOrNull() ?: return MotionState()
            return MotionState(motion, since)
        }
    }
}

/**
 * Subscribes to activity transitions (enter/exit of still, on foot, cycling, in vehicle).
 * Transitions arrive at [ActivityTransitionReceiver] even when the service was restarted; the state
 * is persisted so the still-clock survives that.
 */
object ActivityWatcher {
    private const val TAG = "ActivityWatcher"
    private const val PREFS = "saarthi_core"
    private const val KEY = "motionState"
    private const val REQUEST_CODE = 0x5A01

    @Volatile
    var listener: ((MotionState) -> Unit)? = null

    private val WATCHED = listOf(
        DetectedActivity.STILL,
        DetectedActivity.WALKING,
        DetectedActivity.RUNNING,
        DetectedActivity.ON_BICYCLE,
        DetectedActivity.IN_VEHICLE,
    )

    fun state(context: Context): MotionState =
        MotionState.restore(context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).getString(KEY, null))

    @SuppressLint("MissingPermission")
    fun start(context: Context): Boolean {
        if (!permitted(context)) return false
        val transitions = WATCHED.flatMap { type ->
            listOf(ActivityTransition.ACTIVITY_TRANSITION_ENTER, ActivityTransition.ACTIVITY_TRANSITION_EXIT).map { kind ->
                ActivityTransition.Builder().setActivityType(type).setActivityTransition(kind).build()
            }
        }
        return try {
            ActivityRecognition.getClient(context)
                .requestActivityTransitionUpdates(ActivityTransitionRequest(transitions), pendingIntent(context))
                .addOnFailureListener { Log.w(TAG, "transitions refused: ${it.message}") }
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "transitions refused: ${e.message}")
            false
        }
    }

    @SuppressLint("MissingPermission")
    fun stop(context: Context) {
        if (!permitted(context)) return
        try {
            ActivityRecognition.getClient(context).removeActivityTransitionUpdates(pendingIntent(context))
        } catch (_: SecurityException) {
        }
    }

    internal fun onResult(context: Context, intent: Intent) {
        val result = ActivityTransitionResult.extractResult(intent) ?: return
        val state = state(context)
        val nowWall = System.currentTimeMillis()
        val nowElapsed = SystemClock.elapsedRealtimeNanos()
        for (event in result.transitionEvents) {
            val atMs = nowWall - (nowElapsed - event.elapsedRealTimeNanos) / 1_000_000
            val before = state.current
            state.onTransition(
                Motion.fromDetected(event.activityType),
                entered = event.transitionType == ActivityTransition.ACTIVITY_TRANSITION_ENTER,
                atMs = atMs,
            )
            if (state.current != before) Outbox.get(context).motion(state.current, atMs)
        }
        context.getSharedPreferences(PREFS, Context.MODE_PRIVATE).edit { putString(KEY, state.save()) }
        Log.i(TAG, "motion ${state.current} since ${state.sinceMs}")
        listener?.invoke(state)
    }

    private fun pendingIntent(context: Context): PendingIntent {
        val intent = Intent(context, ActivityTransitionReceiver::class.java)
        // Mutable: play services fills in the result extras.
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or
            (if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) PendingIntent.FLAG_MUTABLE else 0)
        return PendingIntent.getBroadcast(context, REQUEST_CODE, intent, flags)
    }

    private fun permitted(context: Context): Boolean {
        val permission = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            Manifest.permission.ACTIVITY_RECOGNITION
        } else {
            "com.google.android.gms.permission.ACTIVITY_RECOGNITION"
        }
        return ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED
    }
}

class ActivityTransitionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (ActivityTransitionResult.hasResult(intent)) ActivityWatcher.onResult(context, intent)
    }
}
