package com.example.saarthi_core.guardian

import com.example.saarthi_core.SafetyScoreSnapshot
import com.example.saarthi_core.ScoreSource
import com.example.saarthi_core.TripLine
import com.example.saarthi_core.guardian.NotificationModel.of
import com.example.saarthi_core.mesh.SessionState
import com.example.saarthi_core.mesh.SosSession
import java.util.Calendar
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

private val now = Calendar.getInstance().apply { set(2026, 11, 9, 14, 0, 0); set(Calendar.MILLISECOND, 0) }.timeInMillis

private fun score(value: Int, atHour: Int = 13, min: Int = 55, reasons: List<String> = emptyList()) = SafetyScoreSnapshot(
    score = value.toLong(), risk = NotificationModel.riskLabel(value),
    updatedAtMs = Calendar.getInstance().apply { timeInMillis = now; set(Calendar.HOUR_OF_DAY, atHour); set(Calendar.MINUTE, min) }.timeInMillis,
    source = ScoreSource.ONLINE, lat = 18.5, lon = 73.8, accuracyM = 50.0, reasons = reasons, areaName = null,
)

private fun session(state: SessionState, wentOverBle: Boolean = true) = SosSession(
    sidHex = "ab", frame = ByteArray(0), c0 = ByteArray(0), meshId = 1, minutes = 0, hop = 0, own = true, state = state,
    firstSeenMs = now - 300_000, lastHeardMs = now, stateSinceMs = now - 120_000, rssi = null, record = null, stop = null,
    uploaded = false, relaying = false, wentOverBle = wentOverBle, cancelSinceMs = now - 120_000,
)

private fun active() = session(SessionState.ACTIVE)
private fun cancelled(wentOverBle: Boolean) = session(SessionState.CANCELLED, wentOverBle)
private fun alert() = RiskAlert("High-risk zone", "Medium: pickpocketing reported", now + 600_000)
private fun share() = ShareInfo("Trek group", now + 80 * 60_000)

private fun input(
    score: SafetyScoreSnapshot? = null, place: String? = null, locationOn: Boolean = true, bluetoothOn: Boolean = true,
    offline: Boolean = false, ownSos: SosSession? = null, riskAlert: RiskAlert? = null, sharing: ShareInfo? = null,
    gatewayUploads: Int = 0, gatewayAtMs: Long? = null, trip: TripLine? = null,
) = NotiInput(
    nowMs = now, score = score, place = place, estimate = null, locationOn = locationOn, bluetoothOn = bluetoothOn,
    offline = offline, ownSos = ownSos, ownSosServerHas = true, contactsTold = 3, phonesHeard = 2, riskAlert = riskAlert,
    nearbySos = 0, sharing = sharing, chatDuty = 0, gpsReason = null, gatewayUploads = gatewayUploads, gatewayAtMs = gatewayAtMs,
    trip = trip,
)

class NotificationModelTest {
    private val next = TripLine("next", "Next: Botanical Garden · 2:30 pm", "trip", now - 60_000, now + 3_600_000)
    private val guide = TripLine("guide", "Guiding at Government Museum", "tour/842", now - 60_000, now + 3_600_000)

    @Test fun `the trip's next step leads the calm state and the score's reason becomes a tile`() {
        val v = of(input(score = score(88, reasons = listOf("Low crime area")), place = "Ooty", trip = next))
        assertEquals(NotiMode.NORMAL, v.mode)
        assertEquals("Next: Botanical Garden · 2:30 pm", v.line)
        assertTrue("Low crime area" in v.extra, v.extra.toString())
        assertEquals(listOf("sos", "share", "stop"), v.actions.map { it.id })
    }

    @Test fun `a past trip line is ignored and an SOS hides it`() {
        val old = next.copy(untilMs = now - 1)
        assertNotEquals(old.text, of(input(score = score(88), trip = old)).line)
        val later = next.copy(fromMs = now + 60_000)
        assertNotEquals(later.text, of(input(score = score(88), trip = later)).line)
        val sos = of(input(score = score(88), ownSos = active(), trip = next))
        assertFalse(sos.extra.any { "Botanical" in it }, sos.extra.toString())
    }

    @Test fun `at a sight the middle button opens the tour, and an alert keeps the trip as a tile`() {
        val v = of(input(score = score(88), trip = guide))
        assertEquals(listOf("sos", "guide", "stop"), v.actions.map { it.id })
        assertEquals("tour/842", v.actions[1].route)
        val alerted = of(input(score = score(60), riskAlert = alert(), trip = guide))
        assertEquals(NotiMode.RISK_ALERT, alerted.mode)
        assertEquals(LineIcon.GUIDE, alerted.extraIcons[alerted.extra.indexOf("Guiding at Government Museum")])
    }

    @Test fun `the tile grid always holds two or four tiles, never one or three`() {
        val cases = listOf(
            input(), input(score = score(88)), input(score = score(40), place = "Panjim"),
            input(score = score(88), offline = true), input(score = score(88), locationOn = false),
            input(score = score(60), riskAlert = alert()), input(score = score(88), sharing = share()),
            input(score = score(88), bluetoothOn = false, offline = true), input(ownSos = active()),
        )
        for (c in cases) {
            val v = of(c)
            val footer = if (v.extraIcons.lastOrNull() == LineIcon.PLACE) 1 else 0
            val tiles = v.extra.size - footer
            assertTrue(tiles == 2 || tiles == 4 || tiles == 0, "${v.mode}: $tiles tiles ${v.extra}")
        }
        val calm = of(input(score = score(88), place = "Panjim"))
        assertTrue(calm.extraIcons.count { it != LineIcon.PLACE } >= 2, calm.extra.toString())
    }

    @Test fun `own SOS wins over everything`() {
        assertEquals(NotiMode.OWN_SOS, of(input(ownSos = active(), riskAlert = alert(), sharing = share())).mode)
    }

    @Test fun `after I'm safe the notification is back to normal, with the cancel as a line`() {
        val v = of(input(score = score(88), ownSos = cancelled(wentOverBle = true)))
        assertEquals("Safety 88 · Low risk", v.title)
        assertEquals(NotiMode.NORMAL, v.mode)
        assertTrue(v.actions.any { it.id == "stop" }, v.actions.toString())
        assertTrue("Telling phones nearby you're safe · 8 min" in v.extra, v.extra.toString())
    }

    @Test fun `an SOS the server has confirmed is still shown as on`() {
        val v = of(input(score = score(88), ownSos = session(SessionState.ACKED)))
        assertEquals(NotiMode.OWN_SOS, v.mode)
        assertEquals("SOS active", v.title)
    }

    @Test fun `cancel without Bluetooth shows no cancelling mode`() {
        assertNotEquals(NotiMode.CANCELLING, of(input(ownSos = cancelled(wentOverBle = false))).mode)
    }

    @Test fun `location off line names time and place`() {
        val v = of(input(locationOn = false, score = score(82, atHour = 13, min = 5), place = "Shivajinagar"))
        assertEquals("Location off · score from 1:05 PM near Shivajinagar", v.line)
        assertEquals("Safety 82 · last known", v.title)
        assertTrue(v.actions.any { it.id == "turn_on_location" })
    }

    @Test fun `approximate line shows km`() {
        assertEquals("≈ ±1.7 km", NotificationModel.accuracyText(1700.0))
        assertEquals("≈ ±450 m", NotificationModel.accuracyText(430.0))
    }

    @Test fun `risk labels by band`() {
        mapOf(96 to "Low risk", 85 to "Low risk", 84 to "Moderate risk", 70 to "Moderate risk", 69 to "High risk", 50 to "High risk", 49 to "Very high risk")
            .forEach { (s, l) -> assertEquals(l, NotificationModel.riskLabel(s)) }
    }

    @Test fun `bluetooth off shows its line during offline SOS`() {
        val v = of(input(ownSos = active(), offline = true, bluetoothOn = false))
        assertTrue(v.extra.any { it.contains("Bluetooth is off") })
        assertTrue(v.actions.any { it.id == "turn_on_bluetooth" })
    }

    @Test fun `normal mode actions`() {
        assertEquals(listOf("sos", "share", "stop"), of(input(score = score(82))).actions.map { it.id })
    }

    @Test fun `gateway line shows for 1 min`() {
        val v = of(input(gatewayUploads = 2, gatewayAtMs = now - 30_000))
        assertTrue(v.extra.contains("Relayed 2 messages to the server"))
        assertFalse(of(input(gatewayUploads = 2, gatewayAtMs = now - 61_000)).extra.any { it.startsWith("Relayed") })
    }

    @Test fun `risk alert on a drop of 15 or more, below 50, or a new zone of severity 0·5 or more`() {
        assertNotNull(RiskAlerts.detect(score(80), score(64), emptySet(), emptyMap(), emptyMap(), now))
        assertNotNull(RiskAlerts.detect(score(55), score(49), emptySet(), emptyMap(), emptyMap(), now))
        assertNotNull(RiskAlerts.detect(score(80), score(80), emptySet(), mapOf("z1" to 0.6), mapOf("z1" to "Pickpocketing"), now))
        assertNull(RiskAlerts.detect(score(80), score(70), emptySet(), mapOf("z1" to 0.3), mapOf("z1" to "Low"), now))
        // The internet went away and the phone estimates: no alarm, unless a danger zone is the reason.
        val guess = score(75).copy(source = ScoreSource.OFFLINE)
        assertNull(RiskAlerts.detect(score(98), guess, emptySet(), emptyMap(), emptyMap(), now))
        assertNotNull(RiskAlerts.detect(score(98), guess.copy(reasons = listOf("Inside a reported danger zone")), emptySet(), emptyMap(), emptyMap(), now))
    }
}
