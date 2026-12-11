package com.example.saarthi_core.chat

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

class CourierTest {
    private fun entry(size: Int = 1000, hops: Int = 8) = IndexEntry(ByteArray(8), ByteArray(4), size, hops = hops, remainingMin = 30)
    private fun held(n: Int, size: Int, addedMs: Long) = MailItem(
        ByteArray(8) { n.toByte() }, ByteArray(4), ByteArray(size), addedMs, addedMs + 60_000, 3,
    )

    @Test
    fun `budget 8 hands over 4 and keeps 4`() {
        assertEquals(4 to 4, Courier.split(8))
        assertEquals(1 to 2, Courier.split(3))
    }

    @Test
    fun `budget 1 only delivers to members`() {
        assertFalse(Courier.mayHandTo(1, peerIsMember = false))
        assertTrue(Courier.mayHandTo(1, peerIsMember = true))
        assertTrue(Courier.mayHandTo(2, peerIsMember = false))
        assertFalse(Courier.mayTake(entry(hops = 1), CourierStats(), 0))
    }

    @Test
    fun `caps - item over 24 KiB, 16 per session, 64 per hour`() {
        val s = CourierStats()
        assertTrue(Courier.mayTake(entry(24 * 1024), s, 0))
        assertFalse(Courier.mayTake(entry(24 * 1024 + 1), s, 0))
        repeat(16) { Courier.noteTaken(s, 0) }
        assertFalse(Courier.mayTake(entry(), s, 0), "16 per session")
        val h = CourierStats()
        repeat(64) { Courier.noteTaken(h, 1_000L * it) }
        h.sessionTaken = 0
        assertFalse(Courier.mayTake(entry(), h, 100_000), "64 per hour")
        assertTrue(Courier.mayTake(entry(), h, 3_700_000), "an hour later it may again")
    }

    @Test
    fun `oldest dropped when full`() {
        val items = (0 until 100).map { held(it, 100, it.toLong()) }
        assertEquals(listOf(items[0]), Courier.evictFor(items, 100))
        val big = listOf(held(1, 1_500_000, 1), held(2, 500_000, 2))
        assertEquals(listOf(big[0]), Courier.evictFor(big, 100_000))
    }
}
