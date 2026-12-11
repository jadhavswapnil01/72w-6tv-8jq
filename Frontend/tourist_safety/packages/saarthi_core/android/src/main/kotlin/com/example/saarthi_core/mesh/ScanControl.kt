package com.example.saarthi_core.mesh

/** The platform scanner, one listener per [id]. */
interface ScanPort {
    /** Starts scanning in [mode] for listener [id]; false (or a throw) when refused. */
    fun start(mode: RadioMode, id: Int): Boolean

    /** Stops listener [id]; may throw while Bluetooth is off. */
    fun stop(id: Int)
}

/**
 * When to start and stop the scan. Every start uses a new listener: when Bluetooth goes off,
 * Android drops the scan but keeps the old listener registered in the app, and starting that
 * listener again is refused as "already started" (the scanner then never comes back). The old
 * listener is unregistered once Bluetooth is on again.
 */
class ScanControl(private val port: ScanPort, private val throttle: ScanThrottle = ScanThrottle()) {
    var mode: RadioMode? = null
        private set
    private var current = 0
    private var stale = 0
    private var lastId = 0

    /** Scans in [target] (null = stop). False when it cannot start now; try again later. */
    @Synchronized
    fun apply(target: RadioMode?, nowMs: Long): Boolean {
        if (target == mode) return true
        if (target == null) {
            halt()
            return true
        }
        if (!throttle.tryRestart(nowMs)) return false
        halt()
        dropStale()
        val id = ++lastId
        val ok = try {
            port.start(target, id)
        } catch (e: RuntimeException) { // SecurityException, IllegalStateException (adapter turning off)
            false
        }
        if (ok) {
            current = id
            mode = target
        }
        return ok
    }

    /** The platform reported that listener [id] failed; a late report about an older scan is ignored. */
    @Synchronized
    fun onFailed(id: Int) {
        if (id != current) return
        current = 0
        mode = null
    }

    /** Bluetooth went off: the scan is gone, its listener is still registered. */
    @Synchronized
    fun radioOff() {
        if (current != 0) stale = current
        current = 0
        mode = null
    }

    private fun halt() {
        val id = current
        current = 0
        mode = null
        if (id != 0) quietly { port.stop(id) }
    }

    private fun dropStale() {
        val id = stale
        stale = 0
        if (id != 0) quietly { port.stop(id) }
    }

    private inline fun quietly(block: () -> Unit) {
        try {
            block()
        } catch (e: RuntimeException) {
            // already gone
        }
    }
}
