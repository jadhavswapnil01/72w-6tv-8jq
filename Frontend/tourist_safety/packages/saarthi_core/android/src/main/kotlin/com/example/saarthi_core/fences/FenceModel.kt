package com.example.saarthi_core.fences

import org.json.JSONArray
import org.json.JSONObject
import java.time.Instant
import java.time.OffsetDateTime
import java.time.ZoneId

/** One level in force from [fromMs] to [toMs]. */
data class FenceStep(val fromMs: Long, val toMs: Long, val level: String)

/**
 * One area Android watches (GET /v2/zones/fences): a zone or part of a long one ([type] "zone"), the next trip city
 * ("arrival", which offers its arrival brief) or a known sight ("place", a short tip after a stay).
 */
data class Fence(
    val id: String,
    val zoneId: Long,
    val lat: Double,
    val lon: Double,
    val radiusM: Float,
    val kind: String,
    val level: String,
    val title: String,
    val advice: String?,
    val categoryLabel: String,
    val schedule: List<FenceStep>,
    val hourly: List<String?>?,
    val validUntilMs: Long?,
    /** Encoded polygons: [outer, hole, ...] per polygon (Google polyline, 1e-5). */
    val rings: List<List<String>>,
    val type: String = TYPE_ZONE,
    val cityId: Long? = null,
    val placeId: Long? = null,
    /** The notification text for arrival and place fences. */
    val body: String? = null,
    /** A place Saarthi has a guided tour of: its tip offers "Guide me". */
    val guide: Boolean = false,
) {
    companion object {
        const val TYPE_ZONE = "zone"
        const val TYPE_ARRIVAL = "arrival"
        const val TYPE_PLACE = "place"
    }
}

/** The circle whose exit asks the server for the next set. */
data class RefreshArea(val lat: Double, val lon: Double, val radiusM: Float)

data class FenceSet(val fences: List<Fence>, val refresh: RefreshArea)

/** The decisions a geofence trigger needs, offline and without Android (unit tested). */
object FenceModel {
    const val REFRESH_ID = "refresh"
    private val IST: ZoneId = ZoneId.of("Asia/Kolkata")
    private val RANK = mapOf("caution" to 1, "avoid" to 2, "danger" to 3)
    const val TIPS_PER_DAY = 3
    const val PLACE_AGAIN_MS = 7 * 24 * 60 * 60_000L
    const val ARRIVAL_AGAIN_MS = 7 * 24 * 60 * 60_000L

    fun parse(json: String): FenceSet? = try {
        val root = JSONObject(json)
        val r = root.getJSONObject("refresh")
        val list = root.optJSONArray("fences") ?: JSONArray()
        FenceSet(
            fences = (0 until list.length()).mapNotNull { list.optJSONObject(it)?.let(::fence) },
            refresh = RefreshArea(r.getDouble("lat"), r.getDouble("lng"), r.getDouble("radius_m").toFloat()),
        )
    } catch (_: Exception) {
        null
    }

    private fun fence(o: JSONObject): Fence? = try {
        val steps = o.optJSONArray("schedule") ?: JSONArray()
        val hourly = o.optJSONArray("hourly")
        val rings = o.optJSONArray("rings") ?: JSONArray()
        Fence(
            id = o.getString("id"),
            zoneId = o.optLong("zone_id", 0L),
            lat = o.getDouble("lat"),
            lon = o.getDouble("lng"),
            radiusM = o.getDouble("radius_m").toFloat(),
            kind = o.optString("kind", "explicit"),
            level = o.optString("level", "caution"),
            title = o.optString("title", "Risk zone"),
            advice = o.optString("advice").takeIf { it.isNotBlank() && it != "null" },
            categoryLabel = o.optString("category_label", ""),
            schedule = (0 until steps.length()).mapNotNull { i ->
                val s = steps.optJSONObject(i) ?: return@mapNotNull null
                val from = millis(s.optString("from")) ?: return@mapNotNull null
                val to = millis(s.optString("to")) ?: return@mapNotNull null
                FenceStep(from, to, s.optString("level"))
            },
            hourly = hourly?.let { h -> (0 until h.length()).map { if (h.isNull(it)) null else h.optString(it) } },
            validUntilMs = millis(o.optString("valid_until")),
            rings = (0 until rings.length()).map { p ->
                val poly = rings.optJSONArray(p) ?: JSONArray()
                (0 until poly.length()).map { poly.optString(it) }
            },
            type = o.optString("type", Fence.TYPE_ZONE).ifBlank { Fence.TYPE_ZONE },
            cityId = o.optLong("city_id", 0L).takeIf { it > 0 },
            placeId = o.optLong("place_id", 0L).takeIf { it > 0 },
            body = o.optString("body").takeIf { it.isNotBlank() && it != "null" },
            guide = o.optBoolean("guide", false),
        )
    } catch (_: Exception) {
        null
    }

    fun millis(iso: String?): Long? = try {
        if (iso.isNullOrBlank() || iso == "null") null else OffsetDateTime.parse(iso).toInstant().toEpochMilli()
    } catch (_: Exception) {
        null
    }

    /** The level at [atMs]: the schedule first, then the hourly pattern until valid_until (as the server does). */
    fun levelAt(f: Fence, atMs: Long): String? {
        f.schedule.firstOrNull { atMs >= it.fromMs && atMs < it.toMs }?.let { return it.level.ifBlank { null } }
        if (f.schedule.isNotEmpty() && atMs < f.schedule.last().toMs) return null
        val hourly = f.hourly
        val until = f.validUntilMs
        if (hourly != null && hourly.size == 24 && until != null && atMs < until) {
            return hourly[Instant.ofEpochMilli(atMs).atZone(IST).hour]
        }
        if (f.schedule.isEmpty() && hourly == null && (until == null || atMs < until)) return f.level
        return null
    }

    /**
     * Whether to warn now for a trigger at ([lat], [lon]) with [accuracyM]: the zone is in force, and the point is
     * inside its real shape (a fix too rough to tell trusts the circle). Returns the level, or null.
     */
    fun warnLevel(f: Fence, atMs: Long, lat: Double?, lon: Double?, accuracyM: Float?): String? {
        val level = levelAt(f, atMs) ?: return null
        if (lat == null || lon == null || f.rings.isEmpty()) return level
        if (accuracyM != null && accuracyM > 120f) return level
        return if (inside(f.rings, lat, lon)) level else null
    }

    fun rank(level: String?): Int = RANK[level] ?: 0

    /**
     * Whether a place tip may be shown now: not at night (21:30 to 07:00 in India), at most [TIPS_PER_DAY] a day,
     * and not for a place tipped in the last week. [toldToday] counts the tips already shown on [atMs]'s day.
     */
    fun tipAllowed(atMs: Long, toldToday: Int, lastForPlaceMs: Long?): Boolean {
        val t = Instant.ofEpochMilli(atMs).atZone(IST)
        val minutes = t.hour * 60 + t.minute
        if (minutes >= 21 * 60 + 30 || minutes < 7 * 60) return false
        if (toldToday >= TIPS_PER_DAY) return false
        return lastForPlaceMs == null || atMs - lastForPlaceMs >= PLACE_AGAIN_MS
    }

    fun inside(polygons: List<List<String>>, lat: Double, lon: Double): Boolean = polygons.any { rings ->
        val outer = rings.firstOrNull()?.let(::decode) ?: return@any false
        inRing(outer, lat, lon) && rings.drop(1).none { inRing(decode(it), lat, lon) }
    }

    /** Ray casting over (lat, lon) points. */
    fun inRing(ring: List<DoubleArray>, lat: Double, lon: Double): Boolean {
        var inside = false
        var j = ring.size - 1
        for (i in ring.indices) {
            val (yi, xi) = ring[i][0] to ring[i][1]
            val (yj, xj) = ring[j][0] to ring[j][1]
            if ((yi > lat) != (yj > lat) && lon < (xj - xi) * (lat - yi) / (yj - yi) + xi) inside = !inside
            j = i
        }
        return inside
    }

    /** A Google encoded polyline (precision 5) to (lat, lon) points. */
    fun decode(encoded: String): List<DoubleArray> {
        val out = ArrayList<DoubleArray>()
        var index = 0
        var lat = 0
        var lon = 0
        while (index < encoded.length) {
            for (k in 0..1) {
                var shift = 0
                var result = 0
                var b: Int
                do {
                    b = encoded[index++].code - 63
                    result = result or ((b and 0x1f) shl shift)
                    shift += 5
                } while (b >= 0x20 && index < encoded.length)
                val delta = if (result and 1 != 0) (result shr 1).inv() else result shr 1
                if (k == 0) lat += delta else lon += delta
            }
            out += doubleArrayOf(lat / 1e5, lon / 1e5)
        }
        return out
    }

    /** "Avoid: Protest march near Charing Cross", the same words the server's alerts use. */
    fun title(f: Fence, level: String): String = when (level) {
        "danger" -> "Danger: ${f.title}"
        "avoid" -> "Avoid: ${f.title}"
        else -> "Take care: ${f.title}"
    }

    fun body(f: Fence): String = buildString {
        append("You are in this area.")
        f.advice?.let { append(' ').append(it.trim().trimEnd('.')).append('.') }
        if (f.kind == "checking") append(" Not confirmed yet.")
    }
}
