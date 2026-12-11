package com.example.saarthi_core.guardian

import android.Manifest
import android.annotation.SuppressLint
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.CellIdentityGsm
import android.telephony.CellIdentityLte
import android.telephony.CellIdentityNr
import android.telephony.CellIdentityTdscdma
import android.telephony.CellIdentityWcdma
import android.telephony.CellInfo
import android.telephony.CellInfoGsm
import android.telephony.CellInfoLte
import android.telephony.CellInfoNr
import android.telephony.CellInfoTdscdma
import android.telephony.CellInfoWcdma
import android.telephony.PhoneStateListener
import android.telephony.TelephonyCallback
import android.telephony.TelephonyManager
import android.util.Log
import androidx.annotation.RequiresApi
import androidx.core.content.ContextCompat
import java.util.concurrent.Executor

/** Stable identifiers for cells: `type:mcc:mnc:area:cell`. */
object CellKeys {
    private const val UNAVAILABLE_INT = Int.MAX_VALUE.toLong()

    fun of(type: String, mcc: String?, mnc: String?, area: Long, cell: Long): String? {
        if (mcc.isNullOrBlank() || mnc.isNullOrBlank()) return null
        if (!valid(area) || !valid(cell)) return null
        return "$type:$mcc:${mnc.toIntOrNull() ?: mnc}:$area:$cell" // "05" and "5" are one network: the server's keys carry no zero
    }

    /** [key] with its MNC as an integer (keys saved before the change carried "05"). */
    fun normalize(key: String): String {
        val p = key.split(":")
        if (p.size != 5) return key
        val mnc = p[2].toIntOrNull() ?: return key
        return "${p[0]}:${p[1]}:$mnc:${p[3]}:${p[4]}"
    }

    private fun valid(v: Long) = v >= 0 && v != UNAVAILABLE_INT && v != Long.MAX_VALUE

    /**
     * Key of a registered (serving) cell; null for neighbours, CDMA (networks retired), or when the
     * radio hides its identity.
     */
    fun of(info: CellInfo): String? = if (info.isRegistered) keyOf(info) else null

    /** Key of any cell whose full identity the radio exposes (modems usually hide it for neighbours). */
    fun keyOf(info: CellInfo): String? = when (info) {
        is CellInfoLte -> info.cellIdentity.let { id: CellIdentityLte -> of("lte", id.mccString, id.mncString, id.tac.toLong(), id.ci.toLong()) }
        is CellInfoWcdma -> info.cellIdentity.let { id: CellIdentityWcdma -> of("wcdma", id.mccString, id.mncString, id.lac.toLong(), id.cid.toLong()) }
        is CellInfoGsm -> info.cellIdentity.let { id: CellIdentityGsm -> of("gsm", id.mccString, id.mncString, id.lac.toLong(), id.cid.toLong()) }
        else -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) Q.keyOf(info) else null
    }

    /** Signal strength in dBm, null when the modem does not report a believable one. */
    fun dbmOf(info: CellInfo): Int? {
        val dbm = when (info) {
            is CellInfoLte -> info.cellSignalStrength.dbm
            is CellInfoWcdma -> info.cellSignalStrength.dbm
            is CellInfoGsm -> info.cellSignalStrength.dbm
            else -> if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) Q.dbmOf(info) else Int.MAX_VALUE
        }
        return dbm.takeIf { it in -150..-30 }
    }

    fun observationOf(info: CellInfo): CellObservation? {
        val lte = info as? CellInfoLte
        val pci = lte?.cellIdentity?.pci?.takeIf { it in 0..503 }
        val earfcn = lte?.cellIdentity?.earfcn?.takeIf { it >= 0 && it != Int.MAX_VALUE }
        val ta = if (info.isRegistered) lte?.cellSignalStrength?.timingAdvance?.takeIf { it in 0..1282 } else null
        val key = keyOf(info)
            // A neighbour usually hides its identity but shows pci + earfcn: that is learned against a serving area.
            ?: if (!info.isRegistered && pci != null && earfcn != null) "pci:$earfcn:$pci" else return null
        return CellObservation(key, dbmOf(info), info.isRegistered, pci, earfcn, ta)
    }

    /** Radio types that exist only on API 29+. Never touched below it. */
    @RequiresApi(Build.VERSION_CODES.Q)
    private object Q {
        fun keyOf(info: CellInfo): String? = when (info) {
            is CellInfoNr -> (info.cellIdentity as CellIdentityNr).let { id ->
                CellKeys.of("nr", id.mccString, id.mncString, id.tac.toLong(), id.nci)
            }
            is CellInfoTdscdma -> info.cellIdentity.let { id: CellIdentityTdscdma ->
                CellKeys.of("tdscdma", id.mccString, id.mncString, id.lac.toLong(), id.cid.toLong())
            }
            else -> null
        }

        fun dbmOf(info: CellInfo): Int = when (info) {
            is CellInfoNr -> info.cellSignalStrength.dbm
            is CellInfoTdscdma -> info.cellSignalStrength.dbm
            else -> Int.MAX_VALUE
        }
    }
}

/**
 * Reports serving-cell changes, the cheapest movement signal there is (the modem tracks it anyway).
 * Needs ACCESS_FINE_LOCATION; without it, [start] does nothing and returns false.
 */
class CellWatcher(context: Context, private val onServingCell: (String) -> Unit) {
    private val context = context.applicationContext
    private val telephony = context.getSystemService(TelephonyManager::class.java)
    private val executor: Executor = ContextCompat.getMainExecutor(context)
    private var callback: Any? = null

    @Volatile
    var servingCell: String? = null
        private set

    /** Every cell with a readable identity at the last read (serving first when present), with signal strength. */
    @Volatile
    var observations: List<CellObservation> = emptyList()
        private set

    fun start(): Boolean {
        if (callback != null) return true
        if (telephony == null || !hasFineLocation()) return false
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // CellInfoListener also demands READ_PHONE_STATE on 31+ ("make and manage phone calls").
                // The serving-cell location callback needs only fine location; it tells us *when* the
                // cell changed, and requestCellInfoUpdate (fine location only) says which cell it is.
                @Suppress("DEPRECATION")
                val cb = object : TelephonyCallback(), TelephonyCallback.CellLocationListener {
                    override fun onCellLocationChanged(location: android.telephony.CellLocation) = refresh()
                }
                telephony.registerTelephonyCallback(executor, cb)
                callback = cb
            } else {
                @Suppress("DEPRECATION")
                val listener = object : PhoneStateListener() {
                    @Deprecated("Deprecated in Java")
                    override fun onCellInfoChanged(cellInfo: MutableList<CellInfo>?) = onCells(cellInfo.orEmpty())
                }
                @Suppress("DEPRECATION")
                telephony.listen(listener, PhoneStateListener.LISTEN_CELL_INFO)
                callback = listener
            }
            refresh()
            true
        } catch (e: SecurityException) {
            Log.w(TAG, "cell updates refused", e)
            callback = null
            false
        }
    }

    fun stop() {
        val cb = callback ?: return
        callback = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && cb is TelephonyCallback) {
            telephony?.unregisterTelephonyCallback(cb)
        } else {
            @Suppress("DEPRECATION")
            (cb as? PhoneStateListener)?.let { telephony?.listen(it, PhoneStateListener.LISTEN_NONE) }
        }
    }

    /** Reads the current cells now (on motion triggers, where the listener may be throttled). */
    @SuppressLint("MissingPermission")
    fun refresh() {
        if (telephony == null || !hasFineLocation()) return
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                telephony.requestCellInfoUpdate(executor, object : TelephonyManager.CellInfoCallback() {
                    override fun onCellInfo(cellInfo: MutableList<CellInfo>) = onCells(cellInfo)
                })
            } else {
                onCells(telephony.allCellInfo.orEmpty())
            }
        } catch (e: SecurityException) {
            Log.w(TAG, "cell read refused", e)
        }
    }

    private fun onCells(cells: List<CellInfo>) {
        observations = cells.mapNotNull { CellKeys.observationOf(it) }
            .distinctBy { it.key }
            .sortedByDescending { it.registered }
        val key = cells.firstNotNullOfOrNull { CellKeys.of(it) } ?: return
        if (key == servingCell) return
        servingCell = key
        onServingCell(key)
    }

    private fun hasFineLocation() =
        ContextCompat.checkSelfPermission(context, Manifest.permission.ACCESS_FINE_LOCATION) == PackageManager.PERMISSION_GRANTED

    private companion object {
        const val TAG = "CellWatcher"
    }
}
