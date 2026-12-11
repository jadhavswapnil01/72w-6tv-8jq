package com.example.saarthi_core.mesh

import java.util.Random
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertTrue

class AirtimeSchedulerTest {
    private var clock = 0L
    private val s = AirtimeScheduler { clock }

    @Test
    fun `fresh chat beats an older own SOS 2 to 1`() {
        clock = 300_000
        s.set(listOf(AirItem("sos", 4, 0), AirItem("chat", 2, 300_000)))
        val picks = (1..9).map { s.next() }
        assertEquals(6, picks.count { it == "chat" })
    }

    @Test
    fun `after the boost the SOS leads 2 to 1`() {
        clock = 300_000
        s.set(listOf(AirItem("sos", 4, 0), AirItem("chat", 2, 300_000)))
        clock += 121_000
        val picks = (1..9).map { s.next() }
        assertEquals(6, picks.count { it == "sos" })
    }

    @Test
    fun `fresh SOS over older chat gives S S S C`() {
        clock = 300_000
        s.set(listOf(AirItem("sos", 4, 300_000), AirItem("chat", 2, 0)))
        assertEquals(listOf("sos", "sos", "sos", "chat", "sos", "sos", "sos", "chat"), (1..8).map { s.next() })
    }

    @Test
    fun `no item waits more than 4 slots`() {
        val rnd = Random(5)
        repeat(1000) {
            val items = (0 until 1 + rnd.nextInt(4)).map { AirItem("i$it", 1 + rnd.nextInt(8), if (rnd.nextBoolean()) clock else clock - 500_000) }
            val sched = AirtimeScheduler { clock }
            sched.set(items)
            val last = HashMap<String, Int>()
            for (slot in 1..40) {
                val id = sched.next()!!
                val gap = slot - (last[id] ?: 0)
                if (last.containsKey(id) || items.size > 1) assertTrue(gap <= 4 || items.size == 1, "gap $gap for $id with ${items.size} items")
                last[id] = slot
            }
        }
    }
}
