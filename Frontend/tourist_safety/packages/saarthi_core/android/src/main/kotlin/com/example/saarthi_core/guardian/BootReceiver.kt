package com.example.saarthi_core.guardian

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log

/** Restarts the guardian after a reboot or an app update, if the user left it on. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_BOOT_COMPLETED && intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return
        val runtime = GuardianRuntime.get(context)
        if (!runtime.store.guardianEnabled) return
        Log.i("SaarthiGuardian", "restarting after ${intent.action}")
        if (GuardianService.start(context) == GuardianService.StartResult.REFUSED) GuardianWatchdogWorker.schedule(context)
    }
}
