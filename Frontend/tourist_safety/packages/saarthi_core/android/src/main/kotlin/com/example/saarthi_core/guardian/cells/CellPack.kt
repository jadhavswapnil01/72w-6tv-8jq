package com.example.saarthi_core.guardian.cells

import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest

data class PackCell(val key64: Long, val lat: Double, val lon: Double, val radiusM: Double)

data class Locality(val name: String, val district: String, val lat: Double, val lon: Double, val population: Int)

/** Pack v1, as Backend/server/cells/packs.py writes it. */
object CellPack {
    class Parsed(val tile: String, val version: Int, val cells: List<PackCell>, val localities: List<Locality>)

    /** SHA-256 of the cell key, first 8 bytes, big-endian (the server's `key64`, with the sign bit as-is). */
    fun key64(key: String): Long {
        val d = MessageDigest.getInstance("SHA-256").digest(key.toByteArray(Charsets.UTF_8))
        return ByteBuffer.wrap(d, 0, 8).order(ByteOrder.BIG_ENDIAN).long
    }

    fun parse(bytes: ByteArray): Parsed {
        require(bytes.size >= 20 && String(bytes, 0, 4, Charsets.US_ASCII) == "SCP1") { "not a cell pack" }
        val b = ByteBuffer.wrap(bytes).order(ByteOrder.BIG_ENDIAN)
        val tile = String(bytes, 4, 4, Charsets.US_ASCII)
        b.position(8)
        val version = b.int
        val nCells = b.int
        val nLoc = b.int
        val cells = ArrayList<PackCell>(nCells)
        repeat(nCells) {
            val k = b.long
            val lat = b.int / 1e6
            val lon = b.int / 1e6
            val radius = (b.short.toInt() and 0xFFFF) * 10.0
            cells.add(PackCell(k, lat, lon, radius))
        }
        val locs = ArrayList<Locality>(nLoc)
        repeat(nLoc) {
            val lat = b.int / 1e6
            val lon = b.int / 1e6
            val pop = b.int
            val name = text(b)
            val district = text(b)
            locs.add(Locality(name, district, lat, lon, pop))
        }
        return Parsed(tile, version, cells, locs)
    }

    private fun text(b: ByteBuffer): String {
        val n = b.get().toInt() and 0xFF
        val s = String(b.array(), b.position(), n, Charsets.UTF_8)
        b.position(b.position() + n)
        return s
    }
}
