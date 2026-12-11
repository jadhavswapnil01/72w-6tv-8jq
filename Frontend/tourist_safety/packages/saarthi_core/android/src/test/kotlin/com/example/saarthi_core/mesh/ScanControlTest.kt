package com.example.saarthi_core.mesh

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Behaves like Android's BluetoothLeScanner: the app-side client map survives Bluetooth going
 * off (the stack's scans do not), starting a listener that is still in the map is refused as
 * "already started", and stopping while the radio is off throws.
 */
private class FakeScanPort : ScanPort {
    var radioOn = true
    var refuse = false
    val clientMap = mutableSetOf<Int>()
    val stackScans = mutableMapOf<Int, RadioMode>()

    override fun start(mode: RadioMode, id: Int): Boolean {
        check(radioOn) { "BT Adapter is not turned ON" }
        if (refuse || id in clientMap) return false
        clientMap += id
        stackScans[id] = mode
        return true
    }

    override fun stop(id: Int) {
        check(radioOn) { "BT Adapter is not turned ON" }
        clientMap -= id
        stackScans.remove(id)
    }

    fun bluetoothOff() {
        radioOn = false
        stackScans.clear()
    }
}

class ScanControlTest {
    private val port = FakeScanPort()
    private val control = ScanControl(port)
    private var now = 0L
    private fun apply(mode: RadioMode?) = control.apply(mode, nowMs = now).also { now += 10_000 }

    @Test
    fun scanningResumesAfterBluetoothGoesOffAndOn() {
        assertTrue(apply(RadioMode.LOW_POWER))
        port.bluetoothOff()
        control.radioOff()
        assertNull(control.mode)

        port.radioOn = true
        assertTrue(apply(RadioMode.LOW_POWER))
        assertEquals(listOf(RadioMode.LOW_POWER), port.stackScans.values.toList(), "the stack is scanning again")
        assertEquals(1, port.clientMap.size, "the listener from before Bluetooth went off is dropped")
        assertEquals(RadioMode.LOW_POWER, control.mode)
    }

    @Test
    fun pauseAndResumeSwitchTheScanOffAndOn() {
        apply(RadioMode.LOW_POWER)
        assertTrue(apply(null))
        assertTrue(port.stackScans.isEmpty())
        assertTrue(apply(RadioMode.LOW_POWER))
        assertEquals(1, port.stackScans.size)
        assertTrue(apply(RadioMode.BALANCED))
        assertEquals(listOf(RadioMode.BALANCED), port.stackScans.values.toList())
    }

    @Test
    fun aLateFailureOfAnOldScanLeavesTheCurrentOneAlone() {
        apply(RadioMode.LOW_POWER)
        val first = port.stackScans.keys.single()
        apply(RadioMode.BALANCED)
        val second = port.stackScans.keys.single()
        control.onFailed(first)
        assertEquals(RadioMode.BALANCED, control.mode)
        control.onFailed(second)
        assertNull(control.mode)
        assertTrue(apply(RadioMode.BALANCED), "a failed scan can be started again")
    }

    @Test
    fun aRefusedOrThrottledStartLeavesTheScannerOffForARetry() {
        port.refuse = true
        assertFalse(apply(RadioMode.LOW_POWER))
        assertNull(control.mode)
        port.refuse = false
        assertTrue(apply(RadioMode.LOW_POWER))

        val tight = ScanControl(FakeScanPort())
        repeat(4) { i -> assertTrue(tight.apply(if (i % 2 == 0) RadioMode.LOW_POWER else RadioMode.BALANCED, nowMs = i.toLong())) }
        assertFalse(tight.apply(RadioMode.LOW_POWER, nowMs = 5))
        assertTrue(tight.apply(RadioMode.LOW_POWER, nowMs = 31_000))
    }
}
