package com.example.saarthi_core

import android.app.ActivityManager
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.os.StatFs

/** Pure helpers behind [DeviceStatsReader], kept apart so they run in JVM unit tests. */
internal object DeviceStatsMath {
    /**
     * Battery percent from BatteryManager's capacity property, else the sticky
     * ACTION_BATTERY_CHANGED level/scale; -1 when neither is usable.
     */
    fun batteryPercent(capacity: Int, level: Int, scale: Int): Int = when {
        capacity in 1..Int.MAX_VALUE -> capacity.coerceIn(0, 100)
        level >= 0 && scale > 0 -> (level * 100 / scale).coerceIn(0, 100)
        else -> -1
    }

    /**
     * Charging per BatteryManager.isCharging OR the sticky broadcast's status. Some OEM builds
     * (MIUI on Android 12) report isCharging=false while the status is CHARGING on USB power.
     */
    fun charging(isChargingProperty: Boolean, status: Int): Boolean =
        isChargingProperty ||
            status == BatteryManager.BATTERY_STATUS_CHARGING ||
            status == BatteryManager.BATTERY_STATUS_FULL

    /**
     * Data Saver is on and restricts this app (RESTRICT_BACKGROUND_STATUS_ENABLED); the user can
     * let one app use data freely while it is on (WHITELISTED), which does not count.
     */
    fun dataSaver(restrictBackgroundStatus: Int): Boolean =
        restrictBackgroundStatus == ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED
}

/** Reads RAM, storage, battery, build and BLE capabilities. No permissions needed. */
internal object DeviceStatsReader {
    fun read(context: Context): DeviceStats {
        val memory = ActivityManager.MemoryInfo().also {
            context.getSystemService(ActivityManager::class.java)?.getMemoryInfo(it)
        }
        val fs = StatFs(context.filesDir.path)

        val bm = context.getSystemService(BatteryManager::class.java)
        val sticky: Intent? = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val battery = DeviceStatsMath.batteryPercent(
            capacity = bm?.getIntProperty(BatteryManager.BATTERY_PROPERTY_CAPACITY) ?: Int.MIN_VALUE,
            level = sticky?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1,
            scale = sticky?.getIntExtra(BatteryManager.EXTRA_SCALE, -1) ?: -1,
        )

        val leFeature = context.packageManager.hasSystemFeature(PackageManager.FEATURE_BLUETOOTH_LE)
        val adapter = if (leFeature) context.getSystemService(BluetoothManager::class.java)?.adapter else null
        // These getters need no permission, but some OEM stacks still throw when Bluetooth is off.
        fun <T> ble(default: T, read: () -> T): T = try {
            if (adapter == null) default else read()
        } catch (_: SecurityException) {
            default
        } catch (_: RuntimeException) {
            default
        }

        return DeviceStats(
            totalRamBytes = memory.totalMem,
            availRamBytes = memory.availMem,
            totalStorageBytes = fs.totalBytes,
            freeStorageBytes = fs.availableBytes,
            batteryPercent = battery.toLong(),
            charging = DeviceStatsMath.charging(
                isChargingProperty = bm?.isCharging == true,
                status = sticky?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1,
            ),
            powerSave = context.getSystemService(PowerManager::class.java)?.isPowerSaveMode == true,
            dataSaver = DeviceStatsMath.dataSaver(
                context.getSystemService(ConnectivityManager::class.java)?.restrictBackgroundStatus ?: -1,
            ),
            sdkInt = Build.VERSION.SDK_INT.toLong(),
            manufacturer = Build.MANUFACTURER,
            model = Build.MODEL,
            socModel = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) Build.SOC_MODEL.takeUnless { it == Build.UNKNOWN } else null,
            bleSupported = adapter != null,
            bleExtendedAdvertising = ble(false) { adapter!!.isLeExtendedAdvertisingSupported },
            bleCodedPhy = ble(false) { adapter!!.isLeCodedPhySupported },
            bleMaxAdvertisingDataLength = ble(0) { adapter!!.leMaximumAdvertisingDataLength }.toLong(),
        )
    }
}
