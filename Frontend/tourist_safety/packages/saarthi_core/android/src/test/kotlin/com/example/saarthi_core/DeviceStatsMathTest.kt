package com.example.saarthi_core

import android.net.ConnectivityManager
import android.os.BatteryManager
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class DeviceStatsMathTest {
    @Test
    fun capacityPropertyIsUsedWhenValid() {
        assertEquals(64, DeviceStatsMath.batteryPercent(capacity = 64, level = 10, scale = 100))
    }

    @Test
    fun fallsBackToStickyBroadcastLevelAndScale() {
        // BatteryManager returns Int.MIN_VALUE (or 0 on some OEMs) when the property is unsupported.
        assertEquals(50, DeviceStatsMath.batteryPercent(capacity = Int.MIN_VALUE, level = 128, scale = 256))
        assertEquals(87, DeviceStatsMath.batteryPercent(capacity = 0, level = 87, scale = 100))
    }

    @Test
    fun unknownWhenNothingIsUsable() {
        assertEquals(-1, DeviceStatsMath.batteryPercent(capacity = Int.MIN_VALUE, level = -1, scale = -1))
    }

    @Test
    fun chargingFollowsTheBroadcastStatusWhenTheManagerSaysNo() {
        // MIUI (Poco X3, Android 12): isCharging=false while dumpsys battery reports status 2 on USB.
        assertTrue(DeviceStatsMath.charging(isChargingProperty = false, status = BatteryManager.BATTERY_STATUS_CHARGING))
        assertTrue(DeviceStatsMath.charging(isChargingProperty = false, status = BatteryManager.BATTERY_STATUS_FULL))
        assertTrue(DeviceStatsMath.charging(isChargingProperty = true, status = -1))
        assertFalse(DeviceStatsMath.charging(isChargingProperty = false, status = BatteryManager.BATTERY_STATUS_DISCHARGING))
        assertFalse(DeviceStatsMath.charging(isChargingProperty = false, status = -1))
    }

    @Test
    fun clampsToZeroToHundred() {
        assertEquals(100, DeviceStatsMath.batteryPercent(capacity = 104, level = -1, scale = -1))
    }

    @Test
    fun dataSaverOnlyCountsWhenItRestrictsThisApp() {
        assertTrue(DeviceStatsMath.dataSaver(ConnectivityManager.RESTRICT_BACKGROUND_STATUS_ENABLED))
        // The user let Saarthi use data freely while Data Saver is on.
        assertFalse(DeviceStatsMath.dataSaver(ConnectivityManager.RESTRICT_BACKGROUND_STATUS_WHITELISTED))
        assertFalse(DeviceStatsMath.dataSaver(ConnectivityManager.RESTRICT_BACKGROUND_STATUS_DISABLED))
        assertFalse(DeviceStatsMath.dataSaver(-1))
    }
}
