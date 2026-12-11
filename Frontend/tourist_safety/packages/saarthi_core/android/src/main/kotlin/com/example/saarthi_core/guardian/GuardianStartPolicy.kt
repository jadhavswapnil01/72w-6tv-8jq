package com.example.saarthi_core.guardian

import android.content.pm.ServiceInfo

/**
 * Whether the guardian may be started as a foreground service now. Pure.
 *
 * Started with startForegroundService, the service must call startForeground within seconds, or
 * Android kills the whole app (ForegroundServiceDidNotStartInTimeException). It cannot do that
 * without a service type whose permission is granted, so it is only started when it will.
 */
object GuardianStartPolicy {
    const val LOCATION = ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
    const val CONNECTED_DEVICE = ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE

    const val NEEDS_PERMISSION = "Allow location or nearby devices so Saarthi can protect you in the background"
    const val NEEDS_APP = "Saarthi could not start its protection. Open the app to restart it."
    const val NEEDS_BATTERY = "Android stopped Saarthi protection. Allow unrestricted battery use so it can restart on its own."

    private const val Q = 29 // service types exist
    private const val U = 34 // while-in-use location refused to a service started from the background

    sealed interface Decision {
        data object Start : Decision

        /** Not started; [reason] is shown to the user, or null when nothing is wanted. */
        data class Skip(val reason: String?) : Decision
    }

    /**
     * [wanted]: protection is on, or the user's own SOS is going out. [types]: the service types
     * whose permissions are granted. [foreground]: the app is on screen.
     */
    fun decide(wanted: Boolean, types: Int, sdk: Int, foreground: Boolean, backgroundLocation: Boolean): Decision {
        if (!wanted) return Decision.Skip(null)
        if (sdk < Q) return Decision.Start
        if (types == 0) return Decision.Skip(NEEDS_PERMISSION)
        val usable = if (sdk >= U && !foreground && !backgroundLocation) types and LOCATION.inv() else types
        return if (usable == 0) Decision.Skip(NEEDS_APP) else Decision.Start
    }
}

/** What the 15-minute watchdog does. Pure. */
object WatchdogPolicy {
    enum class Action { NOTHING, TICK, START, EXACT_ALARM, TELL_USER }

    /**
     * [enabled]: protection should be on. [running]: the service is. [batteryExempt]: unrestricted battery use, so a
     * background start is allowed. [exactAlarm]: the app may set exact alarms, which may start a foreground service.
     */
    fun decide(enabled: Boolean, running: Boolean, batteryExempt: Boolean, exactAlarm: Boolean): Action = when {
        !enabled -> Action.NOTHING
        running -> Action.TICK
        batteryExempt -> Action.START
        exactAlarm -> Action.EXACT_ALARM
        else -> Action.TELL_USER
    }
}
