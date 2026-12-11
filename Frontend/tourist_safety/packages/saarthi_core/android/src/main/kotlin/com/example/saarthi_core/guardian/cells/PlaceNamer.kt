package com.example.saarthi_core.guardian.cells

import com.example.saarthi_core.guardian.Geo

/** Words for a position, from whatever is known: a named place nearby, else a district, else the network's circle. */
object PlaceNamer {
    data class Place(val label: String, val key: String)

    private const val NEAR_M = 3_000.0

    fun name(lat: Double?, lon: Double?, nearest: Locality?, circle: TelecomCircles.Circle?): Place {
        if (lat != null && lon != null && nearest != null) {
            val district = nearest.district.takeIf { it.isNotBlank() && !it.equals(nearest.name, ignoreCase = true) }
            if (Geo.distanceM(lat, lon, nearest.lat, nearest.lon) <= NEAR_M) {
                val label = if (district != null) "Near ${nearest.name}, $district" else "Near ${nearest.name}"
                return Place(label, "loc:${nearest.name}:${nearest.district}")
            }
            if (district != null) return Place(district, "dist:$district")
        }
        if (circle != null) return Place("${circle.name} (from your network)", "circle:${circle.name}")
        return Place("Unknown area", "unknown")
    }
}
