package com.example.saarthi_core.guardian

import android.app.AlarmManager
import android.content.Context
import android.os.Build
import android.os.PowerManager
import android.util.Log
import androidx.work.CoroutineWorker
import androidx.work.ExistingPeriodicWorkPolicy
import androidx.work.PeriodicWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import com.example.saarthi_core.CoreEvents
import java.util.concurrent.TimeUnit

/**
 * Every 15 minutes: nudges the running guardian (a score check that survives Doze), or restarts it
 * when Android killed it and a background start is allowed (battery optimization exemption).
 */
class GuardianWatchdogWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {
    override suspend fun doWork(): Result {
        val context = applicationContext
        val runtime = GuardianRuntime.get(context)
        if (!runtime.store.guardianEnabled) return Result.success()
        when (WatchdogPolicy.decide(true, GuardianService.running, canStartFromBackground(context), canSetExactAlarm(context))) {
            WatchdogPolicy.Action.NOTHING -> Unit
            WatchdogPolicy.Action.TICK -> GuardianService.send(context, GuardianService.ACTION_TICK)
            WatchdogPolicy.Action.START -> GuardianService.start(context)
            WatchdogPolicy.Action.EXACT_ALARM -> {
                // An exact alarm may start a foreground service from the background: restart in a few seconds.
                GuardianRestartReceiver.schedule(context)
            }
            WatchdogPolicy.Action.TELL_USER -> {
                Log.i(TAG, "guardian not running; waiting for the app or a battery optimization exemption")
                runtime.store.restartBlocked = true
                runtime.store.blockedReason = GuardianStartPolicy.NEEDS_BATTERY
                CoreEvents.status(GuardianService.status(context)) // the app shows the hint
                GuardianRestartReceiver.tellUser(context)
            }
        }
        return Result.success()
    }

    private fun canSetExactAlarm(context: Context): Boolean {
        val am = context.getSystemService(AlarmManager::class.java) ?: return false
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.S || am.canScheduleExactAlarms()
    }

    private fun canStartFromBackground(context: Context): Boolean =
        context.getSystemService(PowerManager::class.java)?.isIgnoringBatteryOptimizations(context.packageName) == true

    companion object {
        private const val TAG = "SaarthiGuardian"
        private const val NAME = "saarthi_guardian_watchdog"

        fun schedule(context: Context) {
            val request = PeriodicWorkRequestBuilder<GuardianWatchdogWorker>(15, TimeUnit.MINUTES).build()
            WorkManager.getInstance(context).enqueueUniquePeriodicWork(NAME, ExistingPeriodicWorkPolicy.KEEP, request)
        }

        fun cancel(context: Context) {
            WorkManager.getInstance(context).cancelUniqueWork(NAME)
        }
    }
}
