package com.example.saarthi_core.mesh

import java.util.Locale
import kotlin.math.roundToInt

class AlertText(val title: String, val body: String)

/**
 * Words for SOS alerts. Strangers stay anonymous ("Someone nearby needs help", a rough distance
 * from signal strength); group members are named, with what happened and how far away they are.
 */
object MeshText {
    /** Rough distance from signal strength; phones differ too much for more than three steps. */
    fun distance(rssi: Int?): String = when {
        rssi == null -> "Nearby"
        rssi >= -70 -> "Within about 10 m"
        rssi >= -85 -> "Within about 30 m"
        else -> "Nearby"
    }

    fun kind(kind: Int?): String = when (kind) {
        MeshCodec.KIND_MEDICAL -> "Medical emergency"
        MeshCodec.KIND_ACCIDENT -> "Accident"
        MeshCodec.KIND_HARASSMENT -> "Harassment"
        MeshCodec.KIND_LOST -> "Lost"
        MeshCodec.KIND_FIRE -> "Fire"
        MeshCodec.KIND_DISASTER -> "Disaster"
        else -> "Emergency"
    }

    fun metres(m: Double): String =
        if (m < 1000) "${(m / 10).roundToInt() * 10} m away" else String.format(Locale.US, "%.1f km away", m / 1000)

    /** [name] and [kind] only for group members (their SOS can be read); [metres] when both positions are known. */
    fun alert(name: String?, kind: Int?, rssi: Int?, metres: Double?): AlertText = if (name == null) {
        AlertText("Someone nearby needs help", "${distance(rssi)}. Saarthi is passing their call for help on.")
    } else {
        AlertText("$name needs help", "${kind(kind)}, ${metres?.let(::metres) ?: distance(rssi).lowercase(Locale.US)}")
    }

    fun cancelled(name: String?): AlertText = if (name == null) {
        AlertText("Help no longer needed", "The person nearby cancelled their SOS.")
    } else {
        AlertText("$name is safe", "$name cancelled their SOS.")
    }
}
