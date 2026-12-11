package com.example.saarthi_core

import android.annotation.SuppressLint
import android.content.ActivityNotFoundException
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.PowerManager
import android.provider.Settings

/** Opens system screens, trying the most direct one first and falling back. */
internal object SystemSettingsLauncher {
    fun open(context: Context, setting: SystemSetting): Boolean =
        candidates(context, setting).any { start(context, it) }

    private fun start(context: Context, intent: Intent): Boolean = try {
        context.startActivity(intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        true
    } catch (_: ActivityNotFoundException) {
        false
    } catch (_: SecurityException) {
        false // OEM screens that are not exported
    }

    // Saarthi relays SOS for nearby people; Doze would silence that, so the direct request is justified.
    @SuppressLint("BatteryLife")
    private fun candidates(context: Context, setting: SystemSetting): List<Intent> {
        val pkg = context.packageName
        val appDetails = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", pkg, null))
        return when (setting) {
            SystemSetting.APP_DETAILS -> listOf(appDetails)
            SystemSetting.BATTERY_OPTIMIZATION -> {
                val exempt = context.getSystemService(PowerManager::class.java)?.isIgnoringBatteryOptimizations(pkg) == true
                val request = Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS, Uri.fromParts("package", pkg, null))
                // Explicit handlers first: MIUI registers two of its own pages for the request (and
                // hides the AOSP one), so the generic intent shows a "Complete action using" chooser.
                // MIUI's per-app battery saver page is the one that stops MIUI killing the app.
                listOfNotNull(
                    if (exempt) null else Intent(request).setComponent(
                        ComponentName("com.miui.powerkeeper", "com.miui.powerkeeper.ui.HiddenAppsConfigActivity"),
                    ),
                    if (exempt) null else Intent(request).setPackage("com.android.settings"),
                    if (exempt) null else request,
                    Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
                    appDetails,
                )
            }
            SystemSetting.NOTIFICATIONS -> listOf(
                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).putExtra(Settings.EXTRA_APP_PACKAGE, pkg),
                appDetails,
            )
            SystemSetting.LOCATION -> listOf(Intent(Settings.ACTION_LOCATION_SOURCE_SETTINGS))
            SystemSetting.BLUETOOTH -> listOf(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
            SystemSetting.AUTOSTART -> AUTOSTART.map { (p, c) -> Intent().setComponent(ComponentName(p, c)) }
        }
    }

    /** OEM autostart / background-launch managers, most common first. */
    private val AUTOSTART = listOf(
        "com.miui.securitycenter" to "com.miui.permcenter.autostart.AutoStartManagementActivity",
        "com.coloros.safecenter" to "com.coloros.safecenter.permission.startup.StartupAppListActivity",
        "com.coloros.safecenter" to "com.coloros.safecenter.startupapp.StartupAppListActivity",
        "com.oplus.safecenter" to "com.oplus.safecenter.permission.startup.StartupAppListActivity",
        "com.oppo.safe" to "com.oppo.safe.permission.startup.StartupAppListActivity",
        "com.vivo.permissionmanager" to "com.vivo.permissionmanager.activity.BgStartUpManagerActivity",
        "com.iqoo.secure" to "com.iqoo.secure.ui.phoneoptimize.AddWhiteListActivity",
        "com.huawei.systemmanager" to "com.huawei.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        "com.huawei.systemmanager" to "com.huawei.systemmanager.optimize.process.ProtectActivity",
        "com.hihonor.systemmanager" to "com.hihonor.systemmanager.startupmgr.ui.StartupNormalAppListActivity",
        "com.oneplus.security" to "com.oneplus.security.chainlaunch.view.ChainLaunchAppListActivity",
        "com.samsung.android.lool" to "com.samsung.android.sm.battery.ui.BatteryActivity",
        "com.asus.mobilemanager" to "com.asus.mobilemanager.entry.FunctionActivity",
    )
}
