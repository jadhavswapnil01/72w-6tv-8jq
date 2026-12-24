package com.example.saarthi_core.me

import android.content.ContentValues
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import android.database.sqlite.SQLiteOpenHelper
import android.util.Log
import com.example.saarthi_core.CoreSecrets
import com.example.saarthi_core.CoreStore
import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.guardian.Geo
import com.example.saarthi_core.guardian.Motion
import com.example.saarthi_core.guardian.ServerHttp
import com.example.saarthi_core.net.NetWatch
import com.example.saarthi_core.net.Reach
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import org.json.JSONArray
import org.json.JSONException
import org.json.JSONObject
import java.time.Instant

/** Which positions say something new. Pure. */
internal object Worth {
    data class Noted(val lat: Double, val lon: Double, val accuracyM: Double, val atMs: Long)

    private const val MOVED_M = 80.0
    private const val ROUGH_M = 300.0
    private const val AGAIN_MS = 10 * 60_000L
    private const val ROUGH_GAP_MS = 2 * 60_000L

    /** They moved further than the position may be wrong by, it became much more exact, or ten minutes went by. */
    fun noting(last: Noted?, fix: LocationEstimate): Boolean {
        if (last == null) return true
        val gap = fix.atMs - last.atMs
        if (gap <= 0) return false
        if (gap >= AGAIN_MS || fix.accuracyM <= 0.5 * last.accuracyM && last.accuracyM > MOVED_M) return true
        if (fix.accuracyM > ROUGH_M && gap < ROUGH_GAP_MS) return false // two towers taking turns are no journey
        return Geo.distanceM(last.lat, last.lon, fix.lat, fix.lon) >= maxOf(MOVED_M, 0.5 * fix.accuracyM)
    }
}

/**
 * What the phone saw of the traveller's day and has not told Saarthi yet: positions and movement, also with the app closed and without
 * internet. Everything is encrypted under a key of this phone, waits here in order, and goes to the server in batches
 * (`POST /v2/me/observe`). The last two days stay, so the phone can work out where they are by itself.
 *
 * Nothing is noted unless [on]: the app switches it on for accounts that have it, and the server's answer switches it off.
 */
internal class Outbox private constructor(context: Context) {
    private val store = CoreStore(context)
    private val db = object : SQLiteOpenHelper(context, NAME, null, 1) {
        override fun onCreate(db: SQLiteDatabase) {
            db.execSQL("CREATE TABLE obs (id INTEGER PRIMARY KEY AUTOINCREMENT, at INTEGER NOT NULL, kind TEXT NOT NULL, source TEXT NOT NULL, data TEXT NOT NULL, sent INTEGER NOT NULL DEFAULT 0, UNIQUE(at, kind, source))")
            db.execSQL("CREATE INDEX obs_waiting ON obs(sent, id)")
        }

        override fun onUpgrade(db: SQLiteDatabase, oldVersion: Int, newVersion: Int) = Unit
    }

    /** One after the other, in the order things happened, and never on the main thread. */
    @OptIn(ExperimentalCoroutinesApi::class)
    private val line = Dispatchers.IO.limitedParallelism(1)
    private val scope = CoroutineScope(SupervisorJob() + line)

    private var last: Worth.Noted? = null
    private var lastAtMs = 0L
    private var lastHow: String? = null
    private var triedAtMs = 0L
    private var waitUntilMs = 0L
    private var movedSinceSent = false

    val on: Boolean get() = store.understanding

    fun switch(on: Boolean) {
        if (on == store.understanding) return
        store.understanding = on
        if (!on) clear()
    }

    /** Sign-out, another account, or switched off: nothing of it stays. */
    fun clear() {
        scope.launch {
            db.writableDatabase.delete("obs", null, null)
            last = null
            lastHow = null
            lastAtMs = 0
        }
    }

    fun position(fix: LocationEstimate) {
        if (!on) return
        scope.launch {
            if (!Worth.noting(last, fix)) return@launch
            last = Worth.Noted(fix.lat, fix.lon, fix.accuracyM, fix.atMs)
            val source = when (fix.source) {
                EstimateSource.GPS -> "gps"
                EstimateSource.CELL -> "cell"
                else -> "network"
            }
            put(fix.atMs, "position", source, JSONObject().put("lat", fix.lat).put("lng", fix.lon).put("acc", fix.accuracyM))
        }
    }

    fun motion(motion: Motion, atMs: Long) {
        if (!on) return
        scope.launch {
            val how = word(motion)
            if (how == lastHow) return@launch
            lastHow = how
            movedSinceSent = true
            put(atMs, "activity", "sensor", JSONObject().put("how", how))
        }
    }

    /** The phone lies still and nothing else happens: once in half an hour it says so. Without that a phone that is off looks the same. */
    fun stillHere(motion: Motion, nowMs: Long) {
        if (!on || motion != Motion.STILL) return
        scope.launch {
            if (nowMs - lastAtMs < ALIVE_MS) return@launch
            put(nowMs, "activity", "sensor", JSONObject().put("how", word(motion)))
        }
    }

    /** Something the app noticed itself: `{kind, at (ms), source, data}`. */
    fun note(json: String) {
        if (!on) return
        scope.launch {
            try {
                val o = JSONObject(json)
                put(o.getLong("at"), o.getString("kind"), o.optString("source", "you"), o.getJSONObject("data"))
            } catch (e: JSONException) {
                Log.w(TAG, "not noted: ${e.message}")
            }
        }
    }

    private fun put(atMs: Long, kind: String, source: String, data: JSONObject) {
        if (!on) return // switched off while this waited in line
        val row = ContentValues().apply {
            put("at", atMs); put("kind", kind); put("source", source); put("data", CoreSecrets.seal(data.toString()))
        }
        db.writableDatabase.insertWithOnConflict("obs", null, row, SQLiteDatabase.CONFLICT_IGNORE)
        lastAtMs = maxOf(lastAtMs, atMs)
    }

    /** What was noted since [sinceMs], sent or not, in order: the phone's own view of the day. */
    suspend fun since(sinceMs: Long): String = withContext(line) {
        val rows = JSONArray()
        rows("at >= ?", arrayOf(sinceMs.toString()), "at", 2000).forEach { rows.put(it.json(millis = true)) }
        rows.toString()
    }

    private class Row(val id: Long, val atMs: Long, val kind: String, val source: String, val data: JSONObject?) {
        fun json(millis: Boolean): JSONObject =
            JSONObject().put("kind", kind).put("at", if (millis) atMs else Instant.ofEpochMilli(atMs).toString()).put("source", source).put("data", data)
    }

    private fun rows(where: String, args: Array<String>, order: String, limit: Int): List<Row> =
        db.readableDatabase.query("obs", arrayOf("id", "at", "kind", "source", "data"), where, args, null, null, order, "$limit").use {
            buildList {
                while (it.moveToNext()) {
                    val data = CoreSecrets.open(it.getString(4))?.let(::JSONObject) // null: the phone's key is gone, and with it the row
                    add(Row(it.getLong(0), it.getLong(1), it.getString(2), it.getString(3), data))
                }
            }
        }

    /** Sends what waits when there is enough of it, it waits long enough, or the movement changed. */
    suspend fun sendIfDue(nowMs: Long, now: Boolean = false) = withContext(line) {
        if (!on || NetWatch.reach != Reach.ONLINE || nowMs < waitUntilMs || !now && nowMs - triedAtMs < GAP_MS) return@withContext
        val config = store.config ?: return@withContext
        val (count, oldest) = db.readableDatabase.rawQuery("SELECT COUNT(*), MIN(at) FROM obs WHERE sent = 0", null).use {
            it.moveToFirst(); it.getInt(0) to it.getLong(1)
        }
        if (count == 0 || !now && !movedSinceSent && count < ENOUGH && nowMs - oldest < LONGEST_MS) return@withContext
        triedAtMs = nowMs
        repeat(MOST_BATCHES) {
            val batch = rows("sent = 0", emptyArray(), "id", BATCH)
            if (batch.isEmpty()) return@repeat
            val items = JSONArray(batch.filter { it.data != null }.map { it.json(millis = false) })
            val body = JSONObject().put("items", items).put("sent_at", Instant.ofEpochMilli(System.currentTimeMillis()).toString()).toString()
            val answer = ServerHttp.request(config, "POST", "/v2/me/observe", body, timeoutMs = 20_000) ?: return@withContext
            when {
                answer.code in 200..299 -> {
                    if (!goesOn(answer.body)) {
                        store.understanding = false
                        db.writableDatabase.delete("obs", null, null)
                        Log.i(TAG, "the server wants no more of it")
                        return@withContext
                    }
                    done(batch)
                }
                answer.code == 400 || answer.code == 413 || answer.code == 422 -> done(batch) // these it will never take
                else -> { // signed out, too many, or the server is not well
                    waitUntilMs = nowMs + if (answer.code == 404) NOT_THERE_MS else BACK_OFF_MS
                    return@withContext
                }
            }
        }
        movedSinceSent = false
        db.writableDatabase.delete("obs", "(sent = 1 AND at < ?) OR at < ?", arrayOf("${nowMs - KEEP_MS}", "${nowMs - TOO_OLD_MS}"))
    }

    private fun done(batch: List<Row>) {
        db.writableDatabase.execSQL("UPDATE obs SET sent = 1 WHERE sent = 0 AND id <= ${batch.last().id}")
    }

    companion object {
        private const val TAG = "SaarthiMe"
        private const val NAME = "me.db"
        private const val BATCH = 200
        private const val MOST_BATCHES = 10
        private const val ENOUGH = 20
        private const val GAP_MS = 3 * 60_000L
        private const val LONGEST_MS = 10 * 60_000L
        private const val ALIVE_MS = 30 * 60_000L
        private const val BACK_OFF_MS = 10 * 60_000L
        private const val NOT_THERE_MS = 6 * 3600_000L
        private const val KEEP_MS = 48 * 3600_000L
        private const val TOO_OLD_MS = 29 * 24 * 3600_000L // the server takes nothing older

        fun word(motion: Motion): String = when (motion) {
            Motion.STILL -> "still"
            Motion.WALKING -> "walk"
            Motion.RUNNING -> "run"
            Motion.ON_BICYCLE -> "cycle"
            Motion.IN_VEHICLE -> "vehicle"
            Motion.UNKNOWN -> ""
        }

        private fun goesOn(body: String): Boolean = try {
            JSONObject(body).optBoolean("go_on", true)
        } catch (_: JSONException) {
            true
        }

        @Volatile
        private var instance: Outbox? = null

        fun get(context: Context): Outbox =
            instance ?: synchronized(this) { instance ?: Outbox(context.applicationContext).also { instance = it } }
    }
}
