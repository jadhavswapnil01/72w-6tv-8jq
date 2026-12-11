package com.example.saarthi_core.guardian.cells

/** Geohash tiles, the same cut as the server's cell packs (Backend/server/cells/packs.py). */
object Geohash {
    private const val BASE32 = "0123456789bcdefghjkmnpqrstuvwxyz"

    fun encode(lat: Double, lon: Double, precision: Int): String {
        var latLo = -90.0; var latHi = 90.0; var lonLo = -180.0; var lonHi = 180.0
        val out = StringBuilder()
        var bits = 0; var bit = 0; var even = true
        while (out.length < precision) {
            if (even) {
                val mid = (lonLo + lonHi) / 2
                if (lon >= mid) { bits = bits * 2 + 1; lonLo = mid } else { bits *= 2; lonHi = mid }
            } else {
                val mid = (latLo + latHi) / 2
                if (lat >= mid) { bits = bits * 2 + 1; latLo = mid } else { bits *= 2; latHi = mid }
            }
            even = !even
            if (++bit == 5) { out.append(BASE32[bits]); bits = 0; bit = 0 }
        }
        return out.toString()
    }

    /** [latLo, latHi, lonLo, lonHi] of a tile. */
    fun bounds(hash: String): DoubleArray {
        var latLo = -90.0; var latHi = 90.0; var lonLo = -180.0; var lonHi = 180.0
        var even = true
        for (ch in hash) {
            val v = BASE32.indexOf(ch)
            for (shift in 4 downTo 0) {
                val on = (v shr shift) and 1 == 1
                if (even) {
                    val mid = (lonLo + lonHi) / 2
                    if (on) lonLo = mid else lonHi = mid
                } else {
                    val mid = (latLo + latHi) / 2
                    if (on) latLo = mid else latHi = mid
                }
                even = !even
            }
        }
        return doubleArrayOf(latLo, latHi, lonLo, lonHi)
    }

    /** The tiles touching [hash] (8 of them away from the poles and the date line). */
    fun neighbours(hash: String): List<String> {
        val b = bounds(hash)
        val dLat = b[1] - b[0]
        val dLon = b[3] - b[2]
        val cLat = (b[0] + b[1]) / 2
        val cLon = (b[2] + b[3]) / 2
        val out = ArrayList<String>(8)
        for (dy in -1..1) for (dx in -1..1) {
            if (dy == 0 && dx == 0) continue
            val lat = cLat + dy * dLat
            if (lat < -90.0 || lat > 90.0) continue
            var lon = cLon + dx * dLon
            if (lon > 180.0) lon -= 360.0
            if (lon < -180.0) lon += 360.0
            out.add(encode(lat, lon, hash.length))
        }
        return out
    }
}
