package com.example.saarthi_core.net

import kotlin.test.Test
import kotlin.test.assertEquals

/** Reach rules of spec §5.1: when the phone counts as online for SOS, chat and relaying. */
class ReachMachineTest {
    private var clock = 1_000_000L
    private val m = ReachMachine(now = { clock })

    private fun online() {
        m.onNetwork(validated = true, captive = false)
        assertEquals(Reach.ONLINE, m.reach)
    }

    private fun offline() {
        online()
        m.onNetwork(validated = false, captive = false)
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `unknown at start counts as online`() {
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `first validated network is online at once`() {
        m.onNetwork(validated = true, captive = false)
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `no network for 3 s at start is offline`() {
        clock += 3_001
        m.tick()
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `an unvalidated network at start waits for the grace period`() {
        m.onNetwork(validated = false, captive = false)
        assertEquals(Reach.ONLINE, m.reach)
        clock += 3_001
        m.tick()
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `losing validation goes offline at once`() {
        online()
        m.onNetwork(validated = false, captive = false)
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `captive portal is offline`() {
        m.onNetwork(validated = true, captive = true)
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `two backend failures within 30 s go offline`() {
        online()
        m.onBackendResult(false)
        clock += 29_000
        m.onBackendResult(false)
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `failures 31 s apart do not`() {
        online()
        m.onBackendResult(false)
        clock += 31_000
        m.onBackendResult(false)
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `a success between failures clears them`() {
        online()
        m.onBackendResult(false)
        m.onBackendResult(true)
        clock += 1_000
        m.onBackendResult(false)
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `back online needs 10 s validated and a backend success`() {
        offline()
        m.onNetwork(validated = true, captive = false)
        clock += 9_999
        m.onBackendResult(true)
        m.tick()
        assertEquals(Reach.OFFLINE, m.reach)
        clock += 2
        m.tick()
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `10 s validated without a backend success stays offline`() {
        offline()
        m.onNetwork(validated = true, captive = false)
        clock += 60_000
        m.tick()
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `a success from before the validated window does not count`() {
        offline()
        m.onBackendResult(true)
        clock += 1
        m.onNetwork(validated = true, captive = false)
        clock += 10_001
        m.tick()
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `offline from backend failures restarts the 10 s window`() {
        online()
        clock += 60_000
        m.onBackendResult(false)
        m.onBackendResult(false)
        assertEquals(Reach.OFFLINE, m.reach)
        m.onBackendResult(true)
        m.tick()
        assertEquals(Reach.OFFLINE, m.reach)
        clock += 10_001
        m.onBackendResult(true)
        m.tick()
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `flapping every 2 s never returns online`() {
        offline()
        repeat(20) {
            m.onNetwork(validated = true, captive = false)
            m.onBackendResult(true)
            clock += 2_000
            m.tick()
            m.onNetwork(validated = false, captive = false)
            clock += 100
        }
        assertEquals(Reach.OFFLINE, m.reach)
    }

    @Test fun `forced offline overrides everything`() {
        online()
        m.setForcedOffline(true)
        assertEquals(Reach.OFFLINE, m.reach)
        m.setForcedOffline(false)
        assertEquals(Reach.ONLINE, m.reach)
    }

    @Test fun `needs ticks only while unknown or promoting`() {
        assertEquals(true, m.needsTick)
        online()
        assertEquals(false, m.needsTick)
        m.onNetwork(validated = false, captive = false)
        assertEquals(false, m.needsTick)
        m.onNetwork(validated = true, captive = false)
        assertEquals(true, m.needsTick)
    }

    @Test fun `wants a probe only when offline on a validated network`() {
        online()
        assertEquals(false, m.wantsProbe)
        m.onNetwork(validated = false, captive = false)
        assertEquals(false, m.wantsProbe)
        m.onNetwork(validated = true, captive = false)
        assertEquals(true, m.wantsProbe)
        m.setForcedOffline(true)
        assertEquals(false, m.wantsProbe)
    }
}
