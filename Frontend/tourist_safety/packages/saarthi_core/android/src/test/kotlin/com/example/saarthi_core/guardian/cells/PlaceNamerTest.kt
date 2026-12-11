package com.example.saarthi_core.guardian.cells

import kotlin.test.Test
import kotlin.test.assertEquals

class PlaceNamerTest {
    private val shivajinagar = Locality("Shivajinagar", "Pune", 18.5308, 73.8475, 5000)

    @Test
    fun `404-22 is Maharashtra and Goa`() = assertEquals(listOf("Maharashtra", "Goa"), TelecomCircles.circle("404", "22")!!.states)

    @Test
    fun `404-90 is Maharashtra`() = assertEquals(listOf("Maharashtra"), TelecomCircles.circle("404", "90")!!.states)

    @Test
    fun `locality within 3 km names it`() =
        assertEquals("Near Shivajinagar, Pune", PlaceNamer.name(18.5204, 73.8567, shivajinagar, null).label)

    @Test
    fun `beyond 3 km uses district`() = assertEquals("Pune", PlaceNamer.name(18.60, 73.95, shivajinagar, null).label)

    @Test
    fun `no position uses circle`() =
        assertEquals("Maharashtra & Goa (from your network)", PlaceNamer.name(null, null, null, TelecomCircles.circle("404", "22")).label)
}
