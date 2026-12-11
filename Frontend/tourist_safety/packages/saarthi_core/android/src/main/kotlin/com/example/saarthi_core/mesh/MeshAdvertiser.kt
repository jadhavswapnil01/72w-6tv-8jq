package com.example.saarthi_core.mesh

import android.Manifest
import android.annotation.SuppressLint
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.le.AdvertiseData
import android.bluetooth.le.AdvertisingSet
import android.bluetooth.le.AdvertisingSetCallback
import android.bluetooth.le.AdvertisingSetParameters
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.content.ContextCompat

/**
 * Puts the [AdPlanner]'s plan on the air with the AdvertisingSet API: non-connectable,
 * non-scannable sets, interval and power following each set's urgency. Sets whose content
 * changes are updated in place; Android limits how many run at once, so the limit learnt from
 * "too many advertisers" is kept.
 */
@SuppressLint("MissingPermission") // every entry point checks permitted()
class MeshAdvertiser(private val context: Context) {
    private inner class Live(var slot: AdSlot) {
        var set: AdvertisingSet? = null
        val callback = object : AdvertisingSetCallback() {
            override fun onAdvertisingSetStarted(advertisingSet: AdvertisingSet?, txPower: Int, status: Int) {
                if (status == ADVERTISE_SUCCESS) {
                    set = advertisingSet
                    lastFailure = 0
                    onChanged?.invoke()
                    return
                }
                Log.w(TAG, "advertising set ${slot.phy} failed: $status")
                synchronized(this@MeshAdvertiser) {
                    if (status == ADVERTISE_FAILED_TOO_MANY_ADVERTISERS) setLimit = maxOf(1, live.size - 1)
                    live.entries.removeAll { it.value === this@Live }
                    lastFailure = status
                }
                onChanged?.invoke()
            }
        }
    }

    private val live = HashMap<Int, Live>()

    @Volatile
    private var setLimit = MAX_SETS

    val advertising: Boolean get() = live.isNotEmpty()

    /** An ADVERTISE_FAILED_* code from the last failed start; cleared by the next start that works. */
    @Volatile
    var lastFailure = 0
        private set

    /** Called on any thread when a set starts, fails or everything stops, so the app can show the truth. */
    @Volatile
    var onChanged: (() -> Unit)? = null

    /** At least one set is really on the air (started, not merely requested). */
    val onAir: Boolean get() = synchronized(this) { live.values.any { it.set != null } }

    /** Something failed and nothing is on the air. */
    val failed: Boolean get() = lastFailure != 0 && !onAir

    private fun adapter() = context.getSystemService(BluetoothManager::class.java)?.adapter

    fun permitted(): Boolean = Build.VERSION.SDK_INT < Build.VERSION_CODES.S ||
        ContextCompat.checkSelfPermission(context, Manifest.permission.BLUETOOTH_ADVERTISE) == PackageManager.PERMISSION_GRANTED

    fun caps(): AdCaps {
        val a = adapter() ?: return AdCaps(extended = false, coded = false, maxSets = 0)
        // A bundle plus its manufacturer-data header must fit in one advertisement.
        val extended = a.isLeExtendedAdvertisingSupported && a.leMaximumAdvertisingDataLength >= MeshCodec.EXTENDED_MAX_PAYLOAD + 4
        return AdCaps(extended, extended && a.isLeCodedPhySupported, if (extended) setLimit else 1)
    }

    @Synchronized
    fun apply(plan: List<AdSlot>) {
        val adapter = adapter()
        val advertiser = if (adapter?.isEnabled == true && permitted()) adapter.bluetoothLeAdvertiser else null
        if (advertiser == null) {
            stopAll()
            return
        }
        for ((i, l) in live.entries.toList()) {
            val wanted = plan.getOrNull(i)
            if (wanted == null || wanted.phy != l.slot.phy || wanted.mode != l.slot.mode || wanted.connectable != l.slot.connectable || l.set == null && !wanted.payload.contentEquals(l.slot.payload)) {
                stopOne(i)
            }
        }
        plan.forEachIndexed { i, slot ->
            val l = live[i]
            if (l == null) {
                start(i, slot)
            } else if (!l.slot.payload.contentEquals(slot.payload)) {
                l.slot = slot
                l.set?.setAdvertisingData(data(slot))
            }
        }
    }

    private fun start(index: Int, slot: AdSlot) {
        val advertiser = adapter()?.bluetoothLeAdvertiser ?: return
        val params = AdvertisingSetParameters.Builder()
            .setLegacyMode(slot.phy == AdPhy.LEGACY)
            .setConnectable(slot.connectable)
            .setScannable(slot.connectable) // legacy connectable advertising must be scannable
            .setInterval(
                when (slot.mode) {
                    RadioMode.LOW_LATENCY -> AdvertisingSetParameters.INTERVAL_LOW
                    RadioMode.BALANCED -> AdvertisingSetParameters.INTERVAL_MEDIUM
                    RadioMode.LOW_POWER -> AdvertisingSetParameters.INTERVAL_HIGH
                },
            )
            .setTxPowerLevel(
                if (slot.mode == RadioMode.LOW_LATENCY) AdvertisingSetParameters.TX_POWER_HIGH else AdvertisingSetParameters.TX_POWER_MEDIUM,
            )
            .apply {
                when (slot.phy) {
                    AdPhy.CODED -> {
                        setPrimaryPhy(BluetoothDevice.PHY_LE_CODED)
                        setSecondaryPhy(BluetoothDevice.PHY_LE_CODED)
                    }
                    AdPhy.EXTENDED_1M -> {
                        setPrimaryPhy(BluetoothDevice.PHY_LE_1M)
                        setSecondaryPhy(BluetoothDevice.PHY_LE_1M)
                    }
                    AdPhy.LEGACY -> Unit
                }
            }
            .build()
        val l = Live(slot)
        live[index] = l
        try {
            advertiser.startAdvertisingSet(params, data(slot), null, null, null, l.callback)
        } catch (e: RuntimeException) {
            Log.w(TAG, "advertising refused: ${e.message}")
            live.remove(index)
        }
    }

    private fun stopOne(index: Int) {
        val l = live.remove(index) ?: return
        try {
            adapter()?.bluetoothLeAdvertiser?.stopAdvertisingSet(l.callback)
        } catch (e: RuntimeException) {
            // adapter already off
        }
    }

    @Synchronized
    fun stopAll() {
        val had = live.isNotEmpty()
        live.keys.toList().forEach(::stopOne)
        if (had) onChanged?.invoke()
    }

    /** Bluetooth went off: the system dropped every set. */
    @Synchronized
    fun forget() {
        val had = live.isNotEmpty()
        live.clear()
        if (had) onChanged?.invoke()
    }

    private fun data(slot: AdSlot) = AdvertiseData.Builder()
        .addManufacturerData(MeshScanner.COMPANY_ID, slot.payload)
        .setIncludeDeviceName(false)
        .setIncludeTxPowerLevel(false)
        .build()

    companion object {
        private const val TAG = "SaarthiMesh"
        const val MAX_SETS = 4
    }
}
