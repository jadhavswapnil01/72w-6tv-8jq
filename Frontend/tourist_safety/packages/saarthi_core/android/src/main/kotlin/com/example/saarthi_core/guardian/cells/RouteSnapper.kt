package com.example.saarthi_core.guardian.cells

import com.example.saarthi_core.guardian.Geo
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.roundToInt

data class LatLon(val lat: Double, val lon: Double)

data class Snapped(val lat: Double, val lon: Double, val kmFromStart: Double, val label: String)

/**
 * On a trip leg (A to B, with the route's line between them) a coarse position is not "somewhere within 2 km" but
 * a place along the route: "Between Pune and Mumbai, about 60 km from Pune". Pure. Progress only moves forward
 * (a cell that flips back does not drag the traveller back), except by the 0.2 km a real fix may differ.
 */
class RouteSnapper(val from: String, val to: String, val line: List<LatLon>) {
    private val cumKm = DoubleArray(line.size).also { c ->
        for (i in 1 until line.size) c[i] = c[i - 1] + Geo.distanceM(line[i - 1].lat, line[i - 1].lon, line[i].lat, line[i].lon) / 1000.0
    }
    private var progressKm = 0.0
    private var lastAtMs = 0L

    /** On the route: its position and distance from the start; null when the point is off the corridor (or the line is empty). */
    fun snap(lat: Double, lon: Double, accuracyM: Double, nowMs: Long): Snapped? {
        if (line.size < 2) return null
        if (nowMs - lastAtMs > FORGET_MS) progressKm = 0.0
        var bestD = Double.MAX_VALUE
        var bestKm = 0.0
        for (i in 0 until line.size - 1) {
            val (t, d) = project(lat, lon, line[i], line[i + 1])
            if (d < bestD) {
                bestD = d
                bestKm = cumKm[i] + t * (cumKm[i + 1] - cumKm[i])
            }
        }
        if (bestD > max(accuracyM, CORRIDOR_M)) return null
        progressKm = max(progressKm, bestKm - BACKSTEP_KM).coerceAtLeast(0.0)
        lastAtMs = nowMs
        val at = pointAt(progressKm)
        return Snapped(at.lat, at.lon, progressKm, "Between $from and $to · about ${progressKm.roundToInt()} km from $from")
    }

    /** (fraction along the segment, metres from the segment) in a local flat frame: fine at leg scale. */
    private fun project(lat: Double, lon: Double, a: LatLon, b: LatLon): Pair<Double, Double> {
        val k = cos(Math.toRadians(lat))
        val ax = a.lon * k; val ay = a.lat; val bx = b.lon * k; val by = b.lat
        val px = lon * k; val py = lat
        val dx = bx - ax; val dy = by - ay
        val len2 = dx * dx + dy * dy
        val t = if (len2 == 0.0) 0.0 else (((px - ax) * dx + (py - ay) * dy) / len2).coerceIn(0.0, 1.0)
        val qLat = a.lat + t * (b.lat - a.lat)
        val qLon = a.lon + t * (b.lon - a.lon)
        return t to Geo.distanceM(lat, lon, qLat, qLon)
    }

    private fun pointAt(km: Double): LatLon {
        for (i in 0 until line.size - 1) {
            if (km <= cumKm[i + 1] || i == line.size - 2) {
                val span = cumKm[i + 1] - cumKm[i]
                val t = if (span == 0.0) 0.0 else ((km - cumKm[i]) / span).coerceIn(0.0, 1.0)
                return LatLon(line[i].lat + t * (line[i + 1].lat - line[i].lat), line[i].lon + t * (line[i + 1].lon - line[i].lon))
            }
        }
        return line.last()
    }

    companion object {
        const val CORRIDOR_M = 2_000.0
        private const val BACKSTEP_KM = 0.2
        private const val FORGET_MS = 6 * 3600_000L

        /** Google's encoded polyline (1e5 precision) to points. */
        fun decode(encoded: String): List<LatLon> {
            val out = ArrayList<LatLon>()
            var i = 0; var lat = 0; var lon = 0
            while (i < encoded.length) {
                for (axis in 0..1) {
                    var shift = 0; var result = 0; var b: Int
                    do {
                        b = encoded[i++].code - 63
                        result = result or ((b and 0x1F) shl shift)
                        shift += 5
                    } while (b >= 0x20)
                    val delta = if (result and 1 != 0) (result shr 1).inv() else result shr 1
                    if (axis == 0) lat += delta else lon += delta
                }
                out.add(LatLon(lat / 1e5, lon / 1e5))
            }
            return out
        }
    }
}
