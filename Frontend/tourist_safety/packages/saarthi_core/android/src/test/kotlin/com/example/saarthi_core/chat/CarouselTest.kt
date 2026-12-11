package com.example.saarthi_core.chat

import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class CarouselTest {
    private var clock = 1_000_000L
    private val c = Carousel { clock }
    private val secret = ByteArray(16) { (it + 1).toByte() }

    private fun item(n: Int, size: Int = 100): MailItem {
        val id = ByteArray(8) { (n * 16 + it).toByte() }
        return MailItem(id, byteArrayOf(1, 2, 3, n.toByte()), ByteArray(size) { n.toByte() }, clock, clock + 3_600_000L, 3,
            own = true, itemId = id, doneCommit = ChatCodec.commitOf(secret))
    }

    @Test
    fun `rejects items over 200 B`() {
        assertFalse(c.offer(item(1, 201)))
        assertTrue(c.offer(item(1, 200)))
        assertEquals(1, c.size())
    }

    @Test
    fun `drops after 10 min`() {
        c.offer(item(1))
        clock += 9 * 60_000
        assertNotNull(c.current())
        clock += 61_000
        assertNull(c.current())
    }

    @Test
    fun `rotates every 3 s`() {
        c.offer(item(1))
        c.offer(item(2))
        val first = c.current()!!.copyOfRange(43, 143)
        clock += 3_000
        val second = c.current()!!.copyOfRange(43, 143)
        assertFalse(first.contentEquals(second))
        clock += 3_000
        assertContentEquals(first, c.current()!!.copyOfRange(43, 143))
    }

    @Test
    fun `done removes the item`() {
        val it1 = item(1)
        c.offer(it1)
        c.drop(it1.itemId)
        assertNull(c.current())
    }

    @Test
    fun `a frame parses back to its entry and envelope, and done frames round trip`() {
        val i = item(3, 120)
        val (entry, env) = Carousel.parse(Carousel.frame(i, clock))!!
        assertContentEquals(i.itemId, entry.itemId)
        assertContentEquals(i.envelope, env)
        assertContentEquals(i.doneCommit, entry.doneCommit)
        assertTrue(Carousel.frame(i, clock).size <= 245)
        val back = Carousel.parseDone(Carousel.doneFrame(listOf(DoneRecord(i.itemId, secret)))!!)
        assertContentEquals(secret, back.single().secret)
    }
}
