package com.example.saarthi_core.guardian

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertIs
import kotlin.test.assertNull

/**
 * Started with startForegroundService, the guardian must reach startForeground within seconds or
 * Android kills the app (ForegroundServiceDidNotStartInTimeException), so it is started only when
 * it will get there.
 */
class GuardianStartPolicyTest {
    private val location = GuardianStartPolicy.LOCATION
    private val nearby = GuardianStartPolicy.CONNECTED_DEVICE

    private fun decide(
        wanted: Boolean = true,
        types: Int,
        sdk: Int = 31,
        foreground: Boolean = true,
        backgroundLocation: Boolean = false,
    ) = GuardianStartPolicy.decide(wanted, types, sdk, foreground, backgroundLocation)

    @Test
    fun `right after sign-up, with nothing allowed yet, it is not started and says what to allow`() {
        val d = assertIs<GuardianStartPolicy.Decision.Skip>(decide(types = 0))
        assertEquals(GuardianStartPolicy.NEEDS_PERMISSION, d.reason)
    }

    @Test
    fun `with protection off and no SOS going out it is not started, and nothing is blocked`() {
        val d = assertIs<GuardianStartPolicy.Decision.Skip>(decide(wanted = false, types = location or nearby))
        assertNull(d.reason)
    }

    @Test
    fun `nearby devices alone, or location alone in the app, is enough to start`() {
        assertIs<GuardianStartPolicy.Decision.Start>(decide(types = nearby))
        assertIs<GuardianStartPolicy.Decision.Start>(decide(types = location, sdk = 34))
    }

    @Test
    fun `from the background on Android 14+, while-in-use location alone cannot start it`() {
        val d = assertIs<GuardianStartPolicy.Decision.Skip>(decide(types = location, sdk = 34, foreground = false))
        assertEquals(GuardianStartPolicy.NEEDS_APP, d.reason)
        assertIs<GuardianStartPolicy.Decision.Start>(
            decide(types = location, sdk = 34, foreground = false, backgroundLocation = true),
        )
        assertIs<GuardianStartPolicy.Decision.Start>(decide(types = location or nearby, sdk = 34, foreground = false))
        assertIs<GuardianStartPolicy.Decision.Start>(
            decide(types = location, sdk = 33, foreground = false),
            "Android 13 and below start it and only hold back location",
        )
    }

    @Test
    fun `below Android 10 there are no service types, and the manifest applies`() {
        assertIs<GuardianStartPolicy.Decision.Start>(decide(types = 0, sdk = 28))
    }

    @Test
    fun `watchdog restarts when protection should be on and the service is gone`() {
        assertEquals(WatchdogPolicy.Action.START, WatchdogPolicy.decide(true, running = false, batteryExempt = true, exactAlarm = false))
        assertEquals(WatchdogPolicy.Action.EXACT_ALARM, WatchdogPolicy.decide(true, false, false, true))
        assertEquals(WatchdogPolicy.Action.TELL_USER, WatchdogPolicy.decide(true, false, false, false))
        assertEquals(WatchdogPolicy.Action.TICK, WatchdogPolicy.decide(true, true, false, false))
        assertEquals(WatchdogPolicy.Action.NOTHING, WatchdogPolicy.decide(false, false, true, true))
    }
}
