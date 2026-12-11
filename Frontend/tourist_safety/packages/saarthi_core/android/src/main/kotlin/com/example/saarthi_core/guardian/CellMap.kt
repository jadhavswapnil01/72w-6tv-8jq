package com.example.saarthi_core.guardian

import android.content.Context
import androidx.core.content.edit
import org.json.JSONArray
import org.json.JSONException
import kotlin.math.max
import kotlin.math.min

data class CellEntry(val lat: Double, val lon: Double, val accuracyM: Double, val samples: Int, val seenAtMs: Long)

/**
 * Where each mobile cell is, learned from the network fixes taken while it was the serving cell.
 * Lets the guardian place the user from a cell change alone, without asking for a location.
 * LRU-bounded at [MAX_CELLS]; thread-safe.
 */
class CellMap {
    private val cells = object : LinkedHashMap<String, CellEntry>(64, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<String, CellEntry>?) = size > MAX_CELLS
    }

    val size: Int
        @Synchronized get() = cells.size

    @Synchronized
    fun lookup(key: String): CellEntry? = cells[key]

    /** (serving area, earfcn, pci) -> the full key of a cell once seen serving: how a hidden neighbour is named. */
    private val pciIndex = HashMap<Triple<String, Int, Int>, String>()

    @Synchronized
    fun notePci(key: String, pci: Int, earfcn: Int) {
        area(key)?.let { pciIndex[Triple(it, earfcn, pci)] = key }
    }

    @Synchronized
    fun pciKey(servingKey: String, pci: Int, earfcn: Int): String? = area(servingKey)?.let { pciIndex[Triple(it, earfcn, pci)] }

    private fun area(key: String): String? = key.split(":").takeIf { it.size == 5 }?.let { it.take(4).joinToString(":") }

    /** Teaches the map that [key] serves a user at this fix. Fixes coarser than 1 km are ignored. */
    @Synchronized
    fun learn(key: String, lat: Double, lon: Double, fixAccuracyM: Double, nowMs: Long) {
        if (fixAccuracyM > MAX_LEARN_ACCURACY_M) return
        val old = cells[key]
        cells[key] = if (old == null) {
            // One fix says where the user was, not how big the cell is.
            CellEntry(lat, lon, max(SINGLE_FIX_ACCURACY_M, fixAccuracyM), 1, nowMs)
        } else {
            val n = min(old.samples, MAX_WEIGHT).toDouble() // capped so the mean can still move
            val meanLat = (old.lat * n + lat) / (n + 1)
            val meanLon = (old.lon * n + lon) / (n + 1)
            val spread = Geo.distanceM(meanLat, meanLon, lat, lon) + fixAccuracyM
            val previous = if (old.samples == 1) 0.0 else old.accuracyM
            CellEntry(meanLat, meanLon, max(MIN_ACCURACY_M, max(previous, spread)), old.samples + 1, nowMs)
        }
    }

    @Synchronized
    fun seed(key: String, lat: Double, lon: Double, accuracyM: Double, samples: Int, nowMs: Long) {
        if (cells.containsKey(key)) return
        cells[key] = CellEntry(lat, lon, max(MIN_ACCURACY_M, accuracyM), max(2, min(samples, MAX_WEIGHT)), nowMs)
    }

    @Synchronized
    fun keysOldestFirst(): List<String> = cells.keys.toList()

    /** [[key, lat, lon, accuracyM, samples, seenAtMs], ...] oldest first, so recency survives a reload. */
    @Synchronized
    fun toJson(): String = JSONArray(
        cells.map { (k, e) -> JSONArray(listOf(k, e.lat, e.lon, e.accuracyM, e.samples, e.seenAtMs)) },
    ).toString()

    companion object {
        const val MAX_CELLS = 2000
        private const val MAX_LEARN_ACCURACY_M = 1000.0
        private const val SINGLE_FIX_ACCURACY_M = 1000.0
        private const val MIN_ACCURACY_M = 500.0
        private const val MAX_WEIGHT = 20

        fun fromJson(json: String?): CellMap {
            val map = CellMap()
            if (json == null) return map
            try {
                val rows = JSONArray(json)
                for (i in 0 until rows.length()) {
                    val r = rows.getJSONArray(i)
                    map.cells[CellKeys.normalize(r.getString(0))] =
                        CellEntry(r.getDouble(1), r.getDouble(2), r.getDouble(3), r.getInt(4), r.getLong(5))
                }
            } catch (_: JSONException) {
                return CellMap()
            }
            return map
        }
    }
}

/** Persists the [CellMap] in its own prefs file so the main prefs stay small. */
class CellMapStore(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("saarthi_cellmap", Context.MODE_PRIVATE)

    fun load(): CellMap = CellMap.fromJson(prefs.getString(KEY, null))

    fun save(map: CellMap) = prefs.edit { putString(KEY, map.toJson()) }

    private companion object {
        const val KEY = "cells"
    }
}
