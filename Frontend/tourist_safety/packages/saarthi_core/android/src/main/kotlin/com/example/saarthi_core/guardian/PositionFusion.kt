package com.example.saarthi_core.guardian

import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

/**
 * Turns what the phone can see (cells, Wi-Fi) and what it has learned into one position with an honest
 * accuracy. Pure: no Android calls. The accuracy rules are heuristics to be tuned with field data
 * (the guardian logs what each source said), but they only ever err towards "less sure".
 */
object PositionFusion {
    enum class Kind { CELL, WIFI, CELL_WIFI }

    data class Fused(val lat: Double, val lon: Double, val accuracyM: Double, val kind: Kind, val matched: Int)

    private const val MIN_CELL_FUSED_ACCURACY_M = 250.0
    private const val MIN_WIFI_ACCURACY_M = 35.0
    private const val WIFI_MAX_ENTRY_ACCURACY_M = 500.0
    private const val CONFLICT_SLACK_M = 300.0

    private data class KnownCell(val obs: CellObservation, val entry: CellEntry)
    private data class KnownAp(val obs: WifiObservation, val entry: WifiEntry)

    /**
     * Cells whose position is known, weighted by signal strength and by how well each is known. Cells
     * that contradict the best one (further apart than their accuracies allow) are dropped. Neighbour
     * cells are usually hidden by the modem, so most of the time this is the serving cell plus, on
     * dual-connectivity or multi-RAT phones, one or two more.
     */
    fun fromCells(observations: List<CellObservation>, lookup: (String) -> CellEntry?): Fused? {
        val known = observations.mapNotNull { o -> lookup(o.key)?.let { KnownCell(o, it) } }
        if (known.isEmpty()) return null
        val best = known.maxByOrNull { weight(it) } ?: return null
        val agreeing = known.filter {
            Geo.distanceM(it.entry.lat, it.entry.lon, best.entry.lat, best.entry.lon) <= it.entry.accuracyM + best.entry.accuracyM
        }
        if (agreeing.size == 1) return Fused(best.entry.lat, best.entry.lon, best.entry.accuracyM, Kind.CELL, 1)
        val total = agreeing.sumOf { weight(it) }
        val lat = agreeing.sumOf { weight(it) * it.entry.lat } / total
        val lon = agreeing.sumOf { weight(it) * it.entry.lon } / total
        val spread = sqrt(agreeing.sumOf { weight(it) * Geo.distanceM(lat, lon, it.entry.lat, it.entry.lon).pow(2) } / total)
        val accuracy = max(MIN_CELL_FUSED_ACCURACY_M, min(best.entry.accuracyM, spread + 0.5 * best.entry.accuracyM))
        return Fused(lat, lon, accuracy, Kind.CELL, agreeing.size)
    }

    /**
     * Wi-Fi access points this phone has seen at a good fix before. Needs two of them, or one seen at
     * least three times; unreliable (moving) ones never count; outliers are trimmed.
     */
    fun fromWifi(observations: List<WifiObservation>, lookup: (String) -> WifiEntry?): Fused? {
        var known = observations.mapNotNull { o ->
            lookup(o.id)?.takeIf { !it.unreliable && it.accuracyM <= WIFI_MAX_ENTRY_ACCURACY_M }?.let { KnownAp(o, it) }
        }
        if (known.isEmpty()) return null
        if (known.size == 1) {
            val e = known[0].entry
            return if (e.samples >= 3) Fused(e.lat, e.lon, max(MIN_WIFI_ACCURACY_M, e.accuracyM), Kind.WIFI, 1) else null
        }
        if (known.size == 2) {
            val (a, b) = known
            val gap = Geo.distanceM(a.entry.lat, a.entry.lon, b.entry.lat, b.entry.lon)
            if (gap > a.entry.accuracyM + b.entry.accuracyM + 200) {
                val stronger = known.maxByOrNull { it.obs.rssi } ?: return null
                return if (stronger.entry.samples >= 3) {
                    Fused(stronger.entry.lat, stronger.entry.lon, max(MIN_WIFI_ACCURACY_M, stronger.entry.accuracyM), Kind.WIFI, 1)
                } else {
                    null
                }
            }
        }
        var (lat, lon) = centroid(known)
        if (known.size >= 3) {
            val distances = known.map { Geo.distanceM(lat, lon, it.entry.lat, it.entry.lon) }.sorted()
            val limit = max(150.0, 2.5 * distances[distances.size / 2])
            val kept = known.filter { Geo.distanceM(lat, lon, it.entry.lat, it.entry.lon) <= limit }
            if (kept.size < 2) return null
            if (kept.size < known.size) {
                known = kept
                centroid(known).let { lat = it.first; lon = it.second }
            }
        }
        val total = known.sumOf { wifiWeight(it) }
        val spread = sqrt(known.sumOf { wifiWeight(it) * Geo.distanceM(lat, lon, it.entry.lat, it.entry.lon).pow(2) } / total)
        val bestAccuracy = known.minOf { it.entry.accuracyM }
        return Fused(lat, lon, max(MIN_WIFI_ACCURACY_M, spread + 0.6 * bestAccuracy), Kind.WIFI, known.size)
    }

    /**
     * Wi-Fi is the sharper source, but a router that moved (or a hotspot nobody flagged yet) would
     * place the user somewhere else entirely: when the two disagree beyond what both allow, the cell wins.
     */
    fun combine(cell: Fused?, wifi: Fused?): Fused? {
        if (wifi == null) return cell
        if (cell == null) return wifi
        val gap = Geo.distanceM(cell.lat, cell.lon, wifi.lat, wifi.lon)
        if (gap > cell.accuracyM + wifi.accuracyM + CONFLICT_SLACK_M) return cell
        return Fused(wifi.lat, wifi.lon, wifi.accuracyM, Kind.CELL_WIFI, cell.matched + wifi.matched)
    }

    private fun signalWeight(dbm: Int?, registered: Boolean): Double {
        val s = 10.0.pow(((dbm ?: -100) + 120) / 20.0) // -100 dBm -> 10, -70 dBm -> 316
        return if (registered) s * 2 else s
    }

    private fun weight(k: KnownCell): Double = signalWeight(k.obs.dbm, k.obs.registered) / (k.entry.accuracyM * k.entry.accuracyM)

    private fun wifiWeight(k: KnownAp): Double {
        val accuracy = max(20.0, k.entry.accuracyM)
        return 10.0.pow((k.obs.rssi + 100) / 20.0) / (accuracy * accuracy)
    }

    private fun centroid(known: List<KnownAp>): Pair<Double, Double> {
        val total = known.sumOf { wifiWeight(it) }
        return known.sumOf { wifiWeight(it) * it.entry.lat } / total to known.sumOf { wifiWeight(it) * it.entry.lon } / total
    }
}
