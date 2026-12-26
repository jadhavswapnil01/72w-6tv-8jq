package com.example.saarthi_core

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.system.OsConstants

/** Why the app's process ended the last time. */
internal object LastEnding {
    /**
     * Android ended it because memory was short. Some phones cannot tell and only name the signal (SIGKILL); there every such ending counts,
     * which costs a smaller window for the model on the phone, nothing else. Known from Android 11.
     */
    fun ranOut(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return false
        val manager = context.getSystemService(ActivityManager::class.java) ?: return false
        val last = manager.getHistoricalProcessExitReasons(context.packageName, 0, 5)
            .firstOrNull { it.processName == context.packageName } ?: return false
        return ranOut(last.reason, last.status, ActivityManager.isLowMemoryKillReportSupported())
    }

    fun ranOut(reason: Int, status: Int, reported: Boolean): Boolean =
        reason == ApplicationExitInfo.REASON_LOW_MEMORY ||
            (!reported && reason == ApplicationExitInfo.REASON_SIGNALED && status == OsConstants.SIGKILL)
}
