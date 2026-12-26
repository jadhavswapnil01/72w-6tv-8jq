package com.example.saarthi_core.guardian

import com.example.saarthi_core.EstimateSource
import com.example.saarthi_core.LocationEstimate
import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.TripLine
import com.example.saarthi_core.mesh.MeshEngine
import com.example.saarthi_core.mesh.SessionState
import com.example.saarthi_core.mesh.SosSession
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.ceil
import kotlin.math.roundToLong

/** What the always-on notification is about, most urgent first (spec §5.7). */
enum class NotiMode { OWN_SOS, RISK_ALERT, SOS_NEARBY, CANCELLING, SHARING, CHAT_DUTY, LOCATION_OFF, APPROXIMATE, NORMAL }

enum class Tone { NEUTRAL, GOOD, AMBER, RED }

data class RiskAlert(val title: String, val detail: String, val untilMs: Long)

data class ShareInfo(val label: String, val endsAtMs: Long?)

data class NotiInput(
    val nowMs: Long,
    val score: SafetyScoreSnapshot?,
    val place: String?,
    val estimate: LocationEstimate?,
    val locationOn: Boolean,
    val bluetoothOn: Boolean,
    val offline: Boolean,
    val ownSos: SosSession?,
    val ownSosServerHas: Boolean,
    val contactsTold: Int,
    val phonesHeard: Int,
    val riskAlert: RiskAlert?,
    val nearbySos: Int,
    val sharing: ShareInfo?,
    val chatDuty: Int,
    val gpsReason: String?,
    val gatewayUploads: Int = 0,
    val gatewayAtMs: Long? = null,
    /** The next step of the trip, or the place Saarthi is guiding at; ignored once past its time. */
    val trip: TripLine? = null,
)

/** ids: im_safe, open, view, sos, share, stop, stop_share, turn_on_location, turn_on_bluetooth, guide ([route]) */
data class NotiAction(val id: String, val label: String, val route: String? = null)

/** The picture each status line is drawn with in the expanded notification. */
enum class LineIcon { ZONE, AIR, NIGHT, SAFE, CHAT, BLUETOOTH, RELAY, MESH, GPS, PLACE, SHARE, SOS, TOWER, TRIP, GUIDE }

data class NotiView(
    val mode: NotiMode,
    val title: String,
    val line: String,
    val extra: List<String>,
    val badge: String?,
    val tone: Tone,
    val colorized: Boolean,
    val actions: List<NotiAction>,
    /** One per [extra] line. */
    val extraIcons: List<LineIcon> = emptyList(),
)

/** Mode 2's producer: a sharp drop, a fall below 50, or walking into a serious zone. */
object RiskAlerts {
    const val HOLD_MS = 10 * 60_000L

    fun detect(
        prev: SafetyScoreSnapshot?,
        next: SafetyScoreSnapshot,
        prevZones: Set<String>,
        nextZones: Map<String, Double>,
        zoneNames: Map<String, String>,
        nowMs: Long,
    ): RiskAlert? {
        val until = nowMs + HOLD_MS
        val entered = nextZones.filter { (id, severity) -> id !in prevZones && severity >= 0.5 }
        entered.maxByOrNull { it.value }?.let { (id, severity) ->
            val title = if (severity >= 0.75) "High-risk zone" else "Risk zone"
            val detail = zoneNames[id]?.let { "${severityWord(severity)}: ${it.replaceFirstChar { c -> c.lowercase() }} reported" }
                ?: "You are inside an area flagged ${severityWord(severity).lowercase()} risk"
            return RiskAlert(title, detail, until)
        }
        // Without internet the phone estimates: a lower number is then a change of who counts, unless a danger zone is the reason.
        if (next.source == ScoreSource.OFFLINE && prev?.source != ScoreSource.OFFLINE && next.reasons.none { "danger zone" in it }) return null
        val now = next.score.toInt()
        val before = prev?.score?.toInt()
        val dropped = before != null && before - now >= 15
        val fellBelow = now < 50 && (before == null || before >= 50)
        if (!dropped && !fellBelow) return null
        val why = next.reasons.take(2).joinToString(", ") { it.replaceFirstChar { c -> c.lowercase() } }
        return RiskAlert("Safety dropped to $now", why, until)
    }

    private fun severityWord(s: Double) = when {
        s >= 0.75 -> "High"
        s >= 0.5 -> "Medium"
        else -> "Low"
    }
}

/** The notification's whole content as a pure function of state, so every mode is testable. */
object NotificationModel {
    private const val GATEWAY_LINE_MS = 60_000L

    /** Coarser than this, the position is a tower-level guess and the notification says so. */
    const val APPROX_M = 500.0

    /** One wording for the app and the notification, from the score band (never the server's word). */
    fun riskLabel(score: Int): String = when {
        score >= 85 -> "Low risk"
        score >= 70 -> "Moderate risk"
        score >= 50 -> "High risk"
        else -> "Very high risk"
    }

    /** Most lines that fit on one row of a notification on a 6.5" phone. */
    private const val LINE_MAX = 34

    /**
     * A reason cut to one short row: "Land slide · 20 m away", "Moderate air quality · AQI 142".
     * The safety card keeps the full sentence; the notification only points at it.
     */
    fun brief(reason: String): String {
        ZONE.matchEntire(reason.trim())?.let { m ->
            val what = m.groupValues[1].trim().replaceFirstChar { it.uppercase() }
            return fit(m.groupValues[2].takeIf { it.isNotBlank() }?.let { "$what · ${it.trim()}" } ?: what, keepTail = true)
        }
        var r = reason.trim().replace(AQI, "· AQI $1")
        // Short enough for a tile: "Poor air · AQI 152".
        if ("AQI" in r) r = r.replace(Regex("(?i)\\bair quality\\b"), "air")
        // "Poor air quality · AQI 152 significantly affects…": the number is where the line ends.
        AQI_END.find(r)?.let { r = r.substring(0, it.range.last + 1) }
        CUT.find(r)?.let { r = r.substring(0, it.range.first) }
        return fit(r.trim().trimEnd('.', ',').replace(Regex("\\s+"), " "), keepTail = false)
    }

    /** Shortens [s] to [LINE_MAX]; with [keepTail], the part after the last " · " (a distance) survives. */
    private fun fit(s: String, keepTail: Boolean): String {
        if (s.length <= LINE_MAX) return s
        val dot = s.lastIndexOf(" · ")
        if (keepTail && dot > 0) {
            val tail = s.substring(dot)
            return s.substring(0, (LINE_MAX - tail.length - 1).coerceAtLeast(8)).trimEnd() + "…" + tail
        }
        return s.take(LINE_MAX - 1).trimEnd() + "…"
    }

    private val ZONE = Regex("""(?i)(?:critical|high|medium|low|reported) risk zone:\s*(.+?)\s*(?:\((.+? away)\))?""")
    private val AQI = Regex("""\(\s*AQI:?\s*(\d+)\s*\)""")
    private val AQI_END = Regex("""AQI:? \d+""")
    private val CUT = Regex("""(?i)\s+(causes|because|which|due to|leading to|- )""")

    /** "≈ ±450 m" (to 50 m) under 1 km, else "≈ ±1.7 km". */
    fun accuracyText(m: Double): String =
        if (m < 1000) "≈ ±${((m / 50).roundToLong() * 50).coerceAtLeast(50)} m"
        else "≈ ±${String.format(Locale.US, "%.1f", m / 1000)} km"

    fun of(i: NotiInput): NotiView {
        val lines = LinkedHashMap<NotiMode, String>() // every mode that applies, in precedence order
        val own = i.ownSos
        val sosActive = own != null && own.state.live // ACKED: the server has it, the SOS is still on
        // Own SOS: the headline says where it stands; each fact behind it gets its own tile.
        val sosFacts = mutableListOf<Pair<String, LineIcon>>()
        if (sosActive) {
            lines[NotiMode.OWN_SOS] = when {
                i.offline && !i.bluetoothOn -> "No internet or Bluetooth · not reaching anyone yet"
                i.offline -> "No internet · sending over Bluetooth"
                i.ownSosServerHas -> "The server has your SOS"
                else -> "Sending your SOS to the server"
            }
            if (i.contactsTold > 0) sosFacts += "${plural(i.contactsTold, "contact")} told" to LineIcon.CHAT
            if (i.phonesHeard > 0) sosFacts += "Heard by ${plural(i.phonesHeard, "phone")} nearby" to LineIcon.BLUETOOTH
            if (i.offline && i.bluetoothOn) sosFacts += "Phones nearby pass it on" to LineIcon.MESH
        }
        val alert = i.riskAlert?.takeIf { it.untilMs > i.nowMs }
        if (alert != null) lines[NotiMode.RISK_ALERT] = alert.detail.ifBlank { alert.title }
        if (i.nearbySos > 0) {
            lines[NotiMode.SOS_NEARBY] = if (i.offline) "Passing their SOS to phones nearby" else "Their SOS reached the server"
        }
        // After "I'm safe" the notification goes straight back to normal (Stop, Share, SOS); the radio keeps telling
        // phones nearby the SOS is over for a while, and that is one small line, not the headline.
        val cancelLeft = cancelMinutesLeft(own, i.nowMs)
        val cancelLine = cancelLeft?.let { "Telling phones nearby you're safe · $it min" }
        i.sharing?.let { s ->
            // One row: "Sharing with Hiking until 6:30 PM" (or "for 40 min" when it ends within the hour).
            val until = s.endsAtMs?.let { end ->
                if (end - i.nowMs < 60 * 60_000L) " for ${duration(end - i.nowMs)}" else " until ${clock(end)}"
            } ?: ""
            lines[NotiMode.SHARING] = "Sharing with ${s.label}$until"
        }
        // Messages waiting for someone nearby are a status, never the headline of a safety notification.
        // Only without internet: online, the server already delivered them and the Bluetooth copy is a quiet backup.
        val chatLine = if (i.offline && i.chatDuty > 0) "Sending ${plural(i.chatDuty, "message")} over Bluetooth" else null
        val score = i.score
        if (!i.locationOn) {
            val at = score?.let { " · score from ${clock(it.updatedAtMs)}" } ?: ""
            val near = i.place?.let { " near $it" } ?: ""
            lines[NotiMode.LOCATION_OFF] = "Location off$at$near"
        }
        val approx = i.estimate?.takeIf { it.source != EstimateSource.GPS && it.accuracyM > APPROX_M }
        val updated = score?.let { "updated ${ago(i.nowMs - it.updatedAtMs)}" }
        val footer = listOfNotNull(i.place?.let { "Near $it" }, updated).joinToString(" · ")
            .replaceFirstChar { it.uppercase() }.ifEmpty { null }
        val reasons = score?.reasons.orEmpty().map { brief(it) }.filter { it.isNotBlank() }.distinct().take(2)
        val trip = i.trip?.takeIf { i.nowMs >= it.fromMs && it.untilMs > i.nowMs && it.text.isNotBlank() }
        val tripTile = trip?.let { fit(it.text, keepTail = true) to (if (it.kind == "guide") LineIcon.GUIDE else LineIcon.TRIP) }
        // The calm state leads with the trip's next step when there is one, else with why the score is what it
        // is; where and when go to the footer.
        lines[NotiMode.NORMAL] = tripTile?.first ?: reasons.firstOrNull() ?: footer ?: "Checking where you are"
        // An approximate position is one short tile with a tower, not a sentence: "Towers ≈ ±1.7 km".
        if (approx != null && i.locationOn) {
            val how = if (approx.source == EstimateSource.CELL) "Towers" else "Wi-Fi"
            lines[NotiMode.APPROXIMATE] = "$how ${accuracyText(approx.accuracyM)}"
        }
        // How the position is known, as a tile whenever it is not already the headline: towers, Wi-Fi or GPS.
        val positionTile = i.estimate?.takeIf { NotiMode.APPROXIMATE !in lines }?.let { e ->
            val how = when (e.source) {
                EstimateSource.CELL -> "Towers"
                EstimateSource.NETWORK -> "Wi-Fi"
                EstimateSource.GPS -> "GPS"
            }
            "$how ${accuracyText(e.accuracyM)}" to (if (e.source == EstimateSource.GPS) LineIcon.GPS else LineIcon.TOWER)
        }

        val mode = lines.keys.first()
        val main = lines.getValue(mode)
        val good = (score?.score ?: 0) >= 70
        val tagged0 = buildList {
            if (sosActive && i.offline && !i.bluetoothOn) add("Bluetooth is off" to LineIcon.BLUETOOTH)
            addAll(sosFacts)
            if (mode == NotiMode.SOS_NEARBY && i.nearbySos > 1) add("${plural(i.nearbySos, "SOS")} nearby" to LineIcon.SOS)
            lines.filterKeys { it != mode && it != NotiMode.NORMAL }.forEach { (m, text) -> add(text to modeIcon(m)) }
            // The trip is a tile under anything more urgent, but never in an SOS.
            if (tripTile != null && mode != NotiMode.OWN_SOS && mode != NotiMode.SOS_NEARBY) add(tripTile)
            // In an SOS the score's reasons ("Low crime area") are noise.
            if (mode != NotiMode.OWN_SOS && mode != NotiMode.SOS_NEARBY && mode != NotiMode.CANCELLING) {
                reasons.forEach { add(it to reasonIcon(it, good)) }
            }
            cancelLine?.let { add(it to LineIcon.SAFE) }
            chatLine?.let { add(it to LineIcon.CHAT) }
            val gatewayAt = i.gatewayAtMs
            if (i.gatewayUploads > 0 && gatewayAt != null && i.nowMs - gatewayAt <= GATEWAY_LINE_MS) {
                add("Relayed ${plural(i.gatewayUploads, "message")} to the server" to LineIcon.RELAY)
            }
            i.gpsReason?.let { add(it to LineIcon.GPS) }
        }.filter { it.first != main }.distinctBy { it.first }
        // Always four pictures when there is enough to say (three at the least in the calm state): what matters most
        // first, then how the position is known, how the phone is connected, and where and when.
        val fillers = listOfNotNull(
            positionTile,
            when {
                i.offline && i.bluetoothOn -> "Offline · Bluetooth ready" to LineIcon.MESH
                i.offline -> "Offline · Bluetooth off" to LineIcon.BLUETOOTH
                i.bluetoothOn -> "Online · phones nearby can reach you" to LineIcon.BLUETOOTH
                else -> "Online · Bluetooth off" to LineIcon.BLUETOOTH
            },
            updated?.let { "Score ${it}" to LineIcon.SAFE },
            if (i.locationOn) "Location on" to LineIcon.GPS else null,
            "Protection is on" to LineIcon.SAFE,
        ).filter { f -> f.first != main && tagged0.none { it.first == f.first } }
        // The expanded notification draws a 2 x 2 grid: always four tiles, or two, never one or three. What matters
        // most comes first (it takes the top-left place), then how the position is known, then the connection.
        val grid = (tagged0.filter { it.second != LineIcon.PLACE } + fillers).distinctBy { it.first }.take(4)
        val body = if (grid.size % 2 == 1) grid.dropLast(1) else grid
        val footerTile = footer?.takeIf { it != main }?.let { it to LineIcon.PLACE }
        val tagged = body + listOfNotNull(footerTile)
        val extra = tagged.map { it.first }

        return NotiView(
            mode = mode,
            title = when (mode) {
                NotiMode.OWN_SOS -> "SOS active"
                NotiMode.SOS_NEARBY -> "Someone nearby needs help"
                NotiMode.RISK_ALERT -> alert?.title?.ifBlank { null } ?: title(i, score, approx)
                else -> title(i, score, approx)
            },
            line = main,
            extra = extra,
            badge = score?.score?.toString(),
            tone = tone(mode, alert, score),
            colorized = mode == NotiMode.OWN_SOS,
            actions = actions(mode, i, sosActive, trip),
            extraIcons = tagged.map { it.second },
        )
    }

    private fun modeIcon(m: NotiMode) = when (m) {
        NotiMode.OWN_SOS, NotiMode.SOS_NEARBY -> LineIcon.SOS
        NotiMode.RISK_ALERT -> LineIcon.ZONE
        NotiMode.CANCELLING -> LineIcon.SAFE
        NotiMode.SHARING -> LineIcon.SHARE
        NotiMode.CHAT_DUTY -> LineIcon.CHAT
        NotiMode.LOCATION_OFF -> LineIcon.GPS
        NotiMode.APPROXIMATE -> LineIcon.TOWER
        NotiMode.NORMAL -> LineIcon.PLACE
    }

    private fun reasonIcon(reason: String, good: Boolean): LineIcon {
        val r = reason.lowercase()
        return when {
            "aqi" in r || "air" in r || "smog" in r || "pollut" in r -> LineIcon.AIR
            "night" in r || "dark" in r || "late" in r -> LineIcon.NIGHT
            good -> LineIcon.SAFE
            else -> LineIcon.ZONE
        }
    }

    private fun title(i: NotiInput, score: SafetyScoreSnapshot?, approx: LocationEstimate?): String {
        if (score == null) return if (i.ownSos?.state?.live == true) "SOS active" else "Checking your safety"
        val tail = when {
            !i.locationOn -> "last known"
            else -> riskLabel(score.score.toInt())
        }
        return "Safety ${score.score} · $tail"
    }

    private fun tone(mode: NotiMode, alert: RiskAlert?, score: SafetyScoreSnapshot?): Tone = when (mode) {
        NotiMode.OWN_SOS, NotiMode.SOS_NEARBY -> Tone.RED
        NotiMode.RISK_ALERT -> if ((score?.score ?: 100) < 50 || alert?.title == "High-risk zone") Tone.RED else Tone.AMBER
        else -> when {
            score == null -> Tone.NEUTRAL
            score.score >= 70 -> Tone.GOOD
            score.score >= 50 -> Tone.AMBER
            else -> Tone.RED
        }
    }

    private fun actions(mode: NotiMode, i: NotiInput, sosActive: Boolean, trip: TripLine?): List<NotiAction> {
        val sos = NotiAction("sos", "SOS")
        val stop = NotiAction("stop", "Stop")
        return when (mode) {
            NotiMode.OWN_SOS -> listOfNotNull(
                NotiAction("im_safe", "I'm safe"),
                if (i.offline && !i.bluetoothOn) NotiAction("turn_on_bluetooth", "Bluetooth") else null,
                NotiAction("open", "Open"),
            )
            // Every mode that stays on screen has a way to close it (or what keeps it there).
            NotiMode.RISK_ALERT -> listOf(NotiAction("view", "View"), sos, NotiAction("dismiss_alert", "Dismiss"))
            NotiMode.SOS_NEARBY -> listOf(NotiAction("view", "View"), NotiAction("dismiss_nearby", "Dismiss"))
            NotiMode.CHAT_DUTY -> listOf(NotiAction("open_chat", "Open"), NotiAction("chat_off", "Turn off"))
            NotiMode.CANCELLING -> listOf(NotiAction("open", "Open"))
            NotiMode.SHARING -> if (sosActive) listOf(NotiAction("stop_share", "Stop sharing")) else listOf(sos, NotiAction("stop_share", "Stop sharing"))
            NotiMode.LOCATION_OFF -> listOf(NotiAction("turn_on_location", "Turn on"), sos, stop)
            // At a sight Saarthi guides at, the middle button opens the tour instead of sharing.
            NotiMode.APPROXIMATE, NotiMode.NORMAL -> when {
                sosActive -> emptyList()
                trip?.kind == "guide" -> listOf(sos, NotiAction("guide", "Guide", trip.route), stop)
                else -> listOf(sos, NotiAction("share", "Share"), stop)
            }
        }
    }

    /** Minutes the cancel stays on the air, only when the SOS itself went over Bluetooth. */
    private fun cancelMinutesLeft(own: SosSession?, now: Long): Long? {
        if (own == null || !own.wentOverBle) return null
        if (own.state != SessionState.CANCELLED && own.state != SessionState.CANCEL_ACKED) return null
        if (own.state == SessionState.CANCEL_ACKED && own.echoHeard) return null // phones nearby have it: done
        val left = MeshEngine.OWN_CANCEL_AIR_MS - (now - own.cancelSinceMs)
        return if (left > 0) ceil(left / 60_000.0).toLong() else null
    }

    private fun plural(n: Int, word: String) = if (n == 1) "1 $word" else "$n ${word}s"

    private fun clock(ms: Long): String = SimpleDateFormat("h:mm a", Locale.US).format(Date(ms))

    private fun ago(ms: Long): String {
        val min = ms / 60_000
        return when {
            min < 1 -> "just now"
            min < 60 -> "$min min ago"
            min < 1440 -> "${min / 60} h ago"
            else -> "${min / 1440} d ago"
        }
    }

    private fun duration(ms: Long): String {
        val min = ceil(ms.coerceAtLeast(0) / 60_000.0).toLong()
        return if (min < 60) "$min min" else if (min % 60 == 0L) "${min / 60} h" else "${min / 60} h ${min % 60} min"
    }
}
