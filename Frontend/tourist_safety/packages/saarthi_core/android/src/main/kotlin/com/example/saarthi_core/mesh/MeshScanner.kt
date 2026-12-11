package com.example.saarthi_core.mesh

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.SystemClock
import android.util.Log
import androidx.core.content.ContextCompat

/**
 * Listens for Saarthi mesh frames: a filtered scan (manufacturer 0xFFFF, first byte 0b10101xxx)
 * whose duty cycle follows the engine (LOW_POWER idle, BALANCED after an SOS, LOW_LATENCY while
 * the mesh screen is open). Starts and stops are decided by [ScanControl].
 */
@SuppressLint("MissingPermission") // apply() checks permitted() before any start
class MeshScanner(private val context: Context, private val onPayload: (ByteArray, Int, BluetoothDevice?) -> Unit) {
    private val port = object : ScanPort {
        private val listeners = HashMap<Int, ScanCallback>()

        override fun start(mode: RadioMode, id: Int): Boolean {
            val adapter = adapter()?.takeIf { it.isEnabled } ?: return false
            val scanner = adapter.bluetoothLeScanner ?: return false
            val listener = listener(id)
            scanner.startScan(listOf(FILTER), settings(mode, adapter), listener)
            listeners[id] = listener
            Log.i(TAG, "scanning $mode")
            return true
        }

        override fun stop(id: Int) {
            val listener = listeners.remove(id) ?: return
            val scanner = adapter()?.takeIf { it.isEnabled }?.bluetoothLeScanner ?: error("Bluetooth is off")
            scanner.stopScan(listener)
        }
    }
    private val control: ScanControl = ScanControl(port)

    val scanning: Boolean get() = control.mode != null

    private fun listener(id: Int): ScanCallback = object : ScanCallback() {
        override fun onScanResult(callbackType: Int, result: ScanResult) = deliver(result)

        override fun onBatchScanResults(results: MutableList<ScanResult>) = results.forEach(::deliver)

        override fun onScanFailed(errorCode: Int) {
            Log.w(TAG, "scan failed: $errorCode")
            control.onFailed(id)
        }
    }

    private fun deliver(result: ScanResult) {
        result.scanRecord?.getManufacturerSpecificData(COMPANY_ID)?.let { onPayload(it, result.rssi, result.device) }
    }

    private fun adapter(): BluetoothAdapter? = context.getSystemService(BluetoothManager::class.java)?.adapter

    fun permitted(): Boolean = permitted(context)

    /** Scans in [target] mode (null = stop). False when it cannot right now; the caller retries later. */
    fun apply(target: RadioMode?): Boolean {
        if (target != null && adapter()?.isEnabled != true) {
            control.radioOff()
            return false
        }
        if (target != null && !permitted()) {
            control.apply(null, SystemClock.elapsedRealtime())
            return false
        }
        return control.apply(target, SystemClock.elapsedRealtime())
    }

    /** Bluetooth went off: the system dropped the scan. */
    fun forget() = control.radioOff()

    private fun settings(mode: RadioMode, adapter: BluetoothAdapter) = ScanSettings.Builder()
        .setScanMode(
            when (mode) {
                RadioMode.LOW_POWER -> ScanSettings.SCAN_MODE_LOW_POWER
                RadioMode.BALANCED -> ScanSettings.SCAN_MODE_BALANCED
                RadioMode.LOW_LATENCY -> ScanSettings.SCAN_MODE_LOW_LATENCY
            },
        )
        .setCallbackType(ScanSettings.CALLBACK_TYPE_ALL_MATCHES)
        .apply {
            if (adapter.isLeExtendedAdvertisingSupported) {
                setLegacy(false) // hear bundles and Coded PHY too
                setPhy(ScanSettings.PHY_LE_ALL_SUPPORTED)
            }
        }
        .build()

    companion object {
        private const val TAG = "SaarthiMesh"
        const val COMPANY_ID = 0xFFFF

        private val FILTER: ScanFilter by lazy {
            ScanFilter.Builder()
                .setManufacturerData(COMPANY_ID, byteArrayOf(MeshCodec.MAGIC.toByte()), byteArrayOf(0xF8.toByte()))
                .build()
        }

        fun permitted(context: Context): Boolean {
            fun granted(p: String) = ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED
            return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                granted(Manifest.permission.BLUETOOTH_SCAN)
            } else {
                granted(Manifest.permission.ACCESS_FINE_LOCATION) // and location must be on, below Android 12
            }
        }
    }
}
