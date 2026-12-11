package com.example.saarthi_core.guardian.cells

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import com.example.saarthi_core.guardian.Geo

/** The cell packs on the phone (`cell_packs.db`): cell id -> place, and named places, with no network. */
class CellPackStore(ctx: Context) : SQLiteOpenHelper(ctx.applicationContext, "cell_packs.db", null, 1) {
    override fun onCreate(db: SQLiteDatabase) {
        db.execSQL("CREATE TABLE cells (key64 INTEGER PRIMARY KEY, lat REAL NOT NULL, lon REAL NOT NULL, radius REAL NOT NULL, tile TEXT NOT NULL)")
        db.execSQL("CREATE INDEX cells_tile ON cells(tile)")
        db.execSQL("CREATE TABLE localities (id INTEGER PRIMARY KEY AUTOINCREMENT, tile TEXT NOT NULL, name TEXT NOT NULL, district TEXT NOT NULL, lat REAL NOT NULL, lon REAL NOT NULL, pop INTEGER NOT NULL)")
        db.execSQL("CREATE INDEX localities_pos ON localities(lat, lon)")
        db.execSQL("CREATE TABLE tiles (tile TEXT PRIMARY KEY, version INTEGER NOT NULL, fetched_at INTEGER NOT NULL)")
    }

    override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit

    /** Replaces everything the store knew about the pack's tile. */
    fun importPack(p: CellPack.Parsed, nowMs: Long = System.currentTimeMillis()) {
        val db = writableDatabase
        db.beginTransaction()
        try {
            db.delete("cells", "tile = ?", arrayOf(p.tile))
            db.delete("localities", "tile = ?", arrayOf(p.tile))
            val cell = ContentValues()
            for (c in p.cells) {
                cell.clear()
                cell.put("key64", c.key64); cell.put("lat", c.lat); cell.put("lon", c.lon)
                cell.put("radius", c.radiusM); cell.put("tile", p.tile)
                db.insertWithOnConflict("cells", null, cell, SQLiteDatabase.CONFLICT_REPLACE)
            }
            val loc = ContentValues()
            for (l in p.localities) {
                loc.clear()
                loc.put("tile", p.tile); loc.put("name", l.name); loc.put("district", l.district)
                loc.put("lat", l.lat); loc.put("lon", l.lon); loc.put("pop", l.population)
                db.insert("localities", null, loc)
            }
            val t = ContentValues().apply { put("tile", p.tile); put("version", p.version); put("fetched_at", nowMs) }
            db.insertWithOnConflict("tiles", null, t, SQLiteDatabase.CONFLICT_REPLACE)
            db.setTransactionSuccessful()
        } finally {
            db.endTransaction()
        }
    }

    fun lookup(key: String): PackCell? =
        readableDatabase.rawQuery("SELECT key64, lat, lon, radius FROM cells WHERE key64 = ?", arrayOf(CellPack.key64(key).toString())).use {
            if (it.moveToFirst()) PackCell(it.getLong(0), it.getDouble(1), it.getDouble(2), it.getDouble(3)) else null
        }

    /** The named place nearest to the position, within [maxM]; bigger places win a near tie. */
    fun nearestLocality(lat: Double, lon: Double, maxM: Double): Locality? {
        val dLat = maxM / 111_320.0
        val dLon = maxM / (111_320.0 * kotlin.math.cos(Math.toRadians(lat)).coerceAtLeast(0.01))
        var best: Locality? = null
        var bestD = Double.MAX_VALUE
        readableDatabase.rawQuery(
            "SELECT name, district, lat, lon, pop FROM localities WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?",
            arrayOf("${lat - dLat}", "${lat + dLat}", "${lon - dLon}", "${lon + dLon}"),
        ).use {
            while (it.moveToNext()) {
                val l = Locality(it.getString(0), it.getString(1), it.getDouble(2), it.getDouble(3), it.getInt(4))
                val d = Geo.distanceM(lat, lon, l.lat, l.lon)
                if (d <= maxM && d < bestD) { best = l; bestD = d }
            }
        }
        return best
    }

    /** tile -> pack version of every tile on the phone. */
    fun tiles(): Map<String, Int> =
        readableDatabase.rawQuery("SELECT tile, version FROM tiles", null).use {
            buildMap { while (it.moveToNext()) put(it.getString(0), it.getInt(1)) }
        }

    /** tile -> when it was fetched (ms). */
    fun fetchedAt(): Map<String, Long> =
        readableDatabase.rawQuery("SELECT tile, fetched_at FROM tiles", null).use {
            buildMap { while (it.moveToNext()) put(it.getString(0), it.getLong(1)) }
        }
}
