package com.example.saarthi_core.guardian.cells

import com.example.saarthi_core.guardian.CellObservation
import com.example.saarthi_core.guardian.Geo
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sqrt

data class CellPos(val lat: Double, val lon: Double, val radiusM: Double)

/**
 * Places the phone from the cells it can see: the serving cell, weighted by signal, pulled towards stronger
 * neighbours, with the radius capped by timing advance (LTE: one TA step is about 78 m of distance to the tower).
 * Pure. A cell the phone knows nothing about falls back to its tracking-area centroid from the packs.
 */
object CellEstimator {
    data class Estimate(val lat: Double, val lon: Double, val accuracyM: Double, val cellsUsed: Int)

    const val MIN_RADIUS_M = 300.0
    private const val TA_STEP_M = 78.12
    private const val TA_MARGIN_M = 150.0
    private const val DEFAULT_DBM = -110
    private const val SERVING_BOOST = 2.0

    /** `tac:<radio>:<mcc>:<mnc>:<tac>` for a `radio:mcc:mnc:tac:cell` key; null when it is not shaped like one. */
    fun tacKey(key: String): String? {
        val p = key.split(":")
        return if (p.size == 5) "tac:${p[0]}:${p[1]}:${p[2]}:${p[3]}" else null
    }

    fun estimate(
        serving: CellObservation,
        neighbours: List<CellObservation>,
        resolve: (String) -> CellPos?,
        pciKey: (Int, Int) -> String?,
    ): Estimate? {
        val servingPos = resolve(serving.key)
        if (servingPos == null) {
            val tac = tacKey(serving.key)?.let(resolve) ?: return null
            return Estimate(tac.lat, tac.lon, max(MIN_RADIUS_M, tac.radiusM), 1)
        }
        val cap = serving.ta?.takeIf { it in 0..1282 }?.let { it * TA_STEP_M + TA_MARGIN_M }
        val servingRadius = max(MIN_RADIUS_M, if (cap != null) minOf(servingPos.radiusM, cap) else servingPos.radiusM)

        val used = ArrayList<Pair<CellPos, Double>>()
        used.add(servingPos to weight(serving.dbm) * SERVING_BOOST)
        for (n in neighbours) {
            val key = if (n.key.startsWith("pci:") && n.pci != null && n.earfcn != null) pciKey(n.pci, n.earfcn) else n.key
            val pos = key?.let(resolve) ?: continue
            if (key == serving.key) continue
            // a neighbour that is nowhere near the serving cell (a stale or mixed-up entry) is ignored
            if (Geo.distanceM(servingPos.lat, servingPos.lon, pos.lat, pos.lon) > servingPos.radiusM + pos.radiusM) continue
            used.add(pos to weight(n.dbm))
        }
        val total = used.sumOf { it.second }
        val lat = used.sumOf { it.second * it.first.lat } / total
        val lon = used.sumOf { it.second * it.first.lon } / total
        val spread = sqrt(used.sumOf { it.second * Geo.distanceM(lat, lon, it.first.lat, it.first.lon).pow(2) } / total)
        return Estimate(lat, lon, max(servingRadius, spread), used.size)
    }

    private fun weight(dbm: Int?): Double = 10.0.pow(((dbm ?: DEFAULT_DBM) + 140) / 20.0)
}
