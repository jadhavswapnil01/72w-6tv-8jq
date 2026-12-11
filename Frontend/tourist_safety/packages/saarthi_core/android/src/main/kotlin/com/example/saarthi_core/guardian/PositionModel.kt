package com.example.saarthi_core.guardian

import com.example.saarthi_core.TrackingMode
import com.example.saarthi_core.TrackingPrefs
import kotlin.math.max

/** A cell the radio can see. [key] is a [CellKeys] key; [dbm] is null when the modem hides it. */
data class CellObservation(
    val key: String,
    val dbm: Int?,
    val registered: Boolean,
    /** LTE physical cell id and carrier: what a neighbour reveals when its full identity is hidden. */
    val pci: Int? = null,
    val earfcn: Int? = null,
    /** LTE timing advance steps of the serving cell (about 78 m each); null when not reported. */
    val ta: Int? = null,
)

/** A Wi-Fi access point from the OS's cached scan. [id] is a hash of the BSSID; the BSSID itself is never stored. */
data class WifiObservation(val id: String, val rssi: Int)

data class PowerState(val batteryPct: Int, val charging: Boolean, val powerSave: Boolean)

enum class SaverReason { USER, POWER_SAVE, LOW_BATTERY }

/** The mode actually in force: the user's choice, or battery saver switched on by the phone's state. */
data class EffectiveMode(val mode: TrackingMode, val saverReason: SaverReason?) {
    val saver: Boolean get() = mode == TrackingMode.BATTERY_SAVER
    val automatic: Boolean get() = saverReason == SaverReason.POWER_SAVE || saverReason == SaverReason.LOW_BATTERY
}

/**
 * How much position-seeking each mode may spend. Pure, so every rule is unit-tested on the JVM.
 *
 * Battery saver never asks for GPS and rarely for a network fix: it lives on what the phone already
 * knows (learned cells, cached Wi-Fi scans, fixes other apps made). Accuracy drops to cell level
 * (about 0.5-2 km), the score thresholds double, and every feature keeps working.
 */
object LocationBudget {
    /** Below this level (and not charging) battery saver switches on by itself. */
    const val AUTO_SAVER_BELOW_PCT = 15

    /** What Android gives an app that was granted approximate location only (about 1.6 km grid). */
    const val COARSE_ONLY_ACCURACY_M = 2000.0

    private const val MIN = 60_000L

    fun effective(chosen: TrackingMode, power: PowerState): EffectiveMode = when {
        chosen == TrackingMode.BATTERY_SAVER -> EffectiveMode(chosen, SaverReason.USER)
        power.powerSave -> EffectiveMode(TrackingMode.BATTERY_SAVER, SaverReason.POWER_SAVE)
        power.batteryPct in 0 until AUTO_SAVER_BELOW_PCT && !power.charging ->
            EffectiveMode(TrackingMode.BATTERY_SAVER, SaverReason.LOW_BATTERY)
        else -> EffectiveMode(chosen, null)
    }

    /** The user's multipliers, doubled at least when saver was switched on automatically. */
    fun effectivePrefs(prefs: TrackingPrefs, power: PowerState): TrackingPrefs {
        if (!effective(prefs.mode, power).automatic) return prefs
        return TrackingPrefs(
            mode = TrackingMode.BATTERY_SAVER,
            distanceMultiplier = max(prefs.distanceMultiplier, 2.0),
            stalenessMultiplier = max(prefs.stalenessMultiplier, 2.0),
        )
    }

    /** Least time between two active (network) position requests. */
    fun fixIntervalMs(mode: TrackingMode, inVehicle: Boolean): Long = when (mode) {
        TrackingMode.BATTERY_SAVER -> if (inVehicle) 10 * MIN else 30 * MIN
        TrackingMode.PRECISE -> if (inVehicle) 1 * MIN else 2 * MIN
        else -> if (inVehicle) 2 * MIN else 5 * MIN
    }

    /** A cached fix up to this old is reused instead of asking the radios again. */
    fun maxFixAgeMs(mode: TrackingMode): Long = when (mode) {
        TrackingMode.BATTERY_SAVER -> 10 * MIN
        TrackingMode.PRECISE -> 30_000L
        else -> MIN
    }

    /** Shortest and longest sleep of the guardian's timer. */
    fun tickBoundsMs(mode: TrackingMode): Pair<Long, Long> = when (mode) {
        TrackingMode.BATTERY_SAVER -> 5 * MIN to 30 * MIN
        TrackingMode.PRECISE -> MIN to 10 * MIN
        else -> MIN to 15 * MIN
    }
}
