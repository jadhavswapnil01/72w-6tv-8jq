package com.example.saarthi_core.chat

import java.security.MessageDigest
import kotlin.test.Test
import kotlin.test.assertContentEquals
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The phone-to-phone chat mailbox of design D3, without radios. */
class ChatMailboxTest {
    private var nowMs = 1_764_800_000_000L
    private val box = ChatMailbox(now = { nowMs })

    private fun hint(n: Int) = byteArrayOf(n.toByte(), 2, 3, 4)
    private fun env(n: Int, size: Int = 40) = ByteArray(size) { (it * 7 + n).toByte() }
    private fun idOf(e: ByteArray) = MessageDigest.getInstance("SHA-256").digest(e).copyOf(8)

    @Test
    fun `a beacon carries mesh id, index version and up to 4 hints in a legacy advertisement`() {
        val frame = ChatCodec.beacon(beaconId = 0x123456, indexVersion = 7, hints = (1..5).map(::hint))
        assertEquals(0xA8, frame[0].toInt() and 0xFF)
        assertEquals(7 + 4 * 4, frame.size)
        val b = ChatCodec.parseBeacon(frame)!!
        assertEquals(0x123456, b.meshId)
        assertEquals(7, b.indexVersion)
        assertEquals((1..4).map { hint(it).toList() }, b.hints.map { it.toList() })
        assertNull(ChatCodec.parseBeacon(byteArrayOf(0xA9.toByte(), 1, 2)), "an SOS frame is not a beacon")
    }

    @Test
    fun `a typing tag rides in the beacon in place of a hint, and the hints still read the old way`() {
        val tag = byteArrayOf(9, 8, 7, 6)
        val frame = ChatCodec.beacon(0x0A0B0C, 5, (1..4).map(::hint), listOf(tag))
        assertEquals(7 + 4 * 4, frame.size, "still fits a legacy advertisement")
        assertEquals(3, frame[6].toInt(), "one hint gave way to the tag")
        val b = ChatCodec.parseBeacon(frame)!!
        assertEquals((1..3).map { hint(it).toList() }, b.hints.map { it.toList() })
        assertEquals(listOf(tag.toList()), b.tags.map { it.toList() })
        assertTrue(ChatCodec.parseBeacon(ChatCodec.beacon(1, 1, listOf(hint(1))))!!.tags.isEmpty())
        assertTrue(ChatCodec.isGone(ChatCodec.GONE))
        assertFalse(ChatCodec.isGone(byteArrayOf(0, 0, 1)))
    }

    @Test
    fun `the index lists message id, hint and size, and reads back`() {
        val entries = listOf(IndexEntry(idOf(env(1)), hint(1), 40), IndexEntry(idOf(env(2)), hint(2), 20_000))
        val back = ChatCodec.parseIndex(ChatCodec.index(entries))
        assertEquals(2, back.size)
        assertContentEquals(entries[1].msgId, back[1].msgId)
        assertContentEquals(hint(2), back[1].hint)
        assertEquals(20_000, back[1].size)
    }

    @Test
    fun `an envelope goes out in chunks that fit the MTU and comes back whole only at the end`() {
        val e = env(3, size = 1000)
        val chunks = ChatCodec.chunks(e, mtu = 185)
        assertTrue(chunks.all { it.size <= 185 - 3 })
        val r = Reassembler()
        chunks.dropLast(1).forEach { assertNull(r.add(it)) }
        assertContentEquals(e, r.add(chunks.last()))
        val r2 = Reassembler()
        assertNull(r2.add(chunks[1]), "out of order is not taken")
        assertNull(r2.add(chunks.last()))
    }

    @Test
    fun `a lost piece is asked for again from where it went missing, and the message still comes back whole`() {
        val e = env(4, size = 2000)
        val chunks = ChatCodec.chunks(e, mtu = 185)
        val r = Reassembler()
        chunks.take(3).forEach { assertNull(r.add(it)) }
        assertNull(r.add(chunks[4]), "piece 3 went missing")
        assertEquals(3, r.expected, "resume from the first missing piece")
        assertTrue(r.stalled)
        assertNull(r.add(chunks[1]), "a piece seen before is ignored")
        val resumed = ChatCodec.chunks(e, mtu = 185, from = r.expected)
        assertEquals(3, ((resumed.first()[0].toInt() and 0xFF) shl 8) or (resumed.first()[1].toInt() and 0xFF))
        resumed.dropLast(1).forEach { assertNull(r.add(it)) }
        assertContentEquals(e, r.add(resumed.last()))
        assertEquals(0, r.expected, "ready for the next message")
    }

    @Test
    fun `a request names the message and, when resuming, the piece to start from, and old 8-byte requests still work`() {
        val id = idOf(env(5))
        assertEquals(8, ChatCodec.request(id).size, "a fresh request reads like before")
        val (gotId, from) = ChatCodec.parseRequest(ChatCodec.request(id, from = 300))!!
        assertContentEquals(id, gotId)
        assertEquals(300, from)
        assertEquals(0, ChatCodec.parseRequest(id)!!.second)
        assertNull(ChatCodec.parseRequest(ByteArray(5)))
    }

    @Test
    fun `a stalled message is resumed three times, then left behind, and a fetch that left one behind is not synced`() {
        val p = StallPolicy()
        assertTrue(p.clean)
        assertEquals(4, p.stalled(expected = 4))
        assertEquals(6, p.stalled(expected = 6))
        assertEquals(6, p.stalled(expected = 6))
        assertNull(p.stalled(expected = 6), "the fourth stall gives up on this message")
        assertFalse(p.clean, "so the fetch must not mark the index version synced: the message is fetched again later")
        assertEquals(0, p.stalled(expected = 0), "the next message gets its own three resumes")
    }

    @Test
    fun `a message that completes clears its stall count`() {
        val p = StallPolicy()
        repeat(3) { p.stalled(expected = 1) }
        p.completed()
        assertEquals(2, p.stalled(expected = 2))
        assertTrue(p.clean)
    }

    @Test
    fun `queueing the same envelope twice keeps one item and the index version moves only on change`() {
        val id = box.queue(env(1), hint(1))
        assertEquals(idOf(env(1)).joinToString("") { "%02x".format(it) }, id)
        val v = box.indexVersion
        assertEquals(id, box.queue(env(1), hint(1)))
        assertEquals(v, box.indexVersion)
        box.queue(env(2), hint(2))
        assertEquals((v + 1) and 0xFF, box.indexVersion)
        assertEquals(2, ChatCodec.parseIndex(box.index()).size)
        assertContentEquals(env(2), box.item(idOf(env(2))))
    }

    @Test
    fun `items are served for 24 hours, at most 50, newest kept`() {
        box.queue(env(1), hint(1))
        nowMs += 23 * 3_600_000L
        repeat(55) { box.queue(env(100 + it), hint(9)) }
        assertEquals(50, ChatCodec.parseIndex(box.index()).size)
        assertNull(box.item(idOf(env(1))), "oldest dropped past 50")
        nowMs += 2 * 3_600_000L
        box.prune()
        assertEquals(50, ChatCodec.parseIndex(box.index()).size)
        nowMs += 23 * 3_600_000L
        box.prune()
        assertTrue(!box.hasLive(), "every item expired and was pruned")
    }

    @Test
    fun `the beacon names the conversations with something to fetch, newest first`() {
        box.queue(env(1), hint(1))
        box.queue(env(2), hint(2))
        box.queue(env(3), hint(1))
        assertEquals(listOf(hint(1), hint(2)).map { it.toList() }, box.beaconHints().map { it.toList() })
    }

    @Test
    fun `a phone connects only to beacons for its conversations, once per index version`() {
        box.myHints = setOf(hint(1).toList())
        val theirs = Beacon(meshId = 200, indexVersion = 3, hints = listOf(hint(1)))
        assertTrue(box.wantsSync(theirs))
        assertFalse(box.wantsSync(Beacon(200, 3, listOf(hint(5)))), "not my conversation")
        assertFalse(box.wantsSync(Beacon(box.beaconId(), 3, listOf(hint(1)))), "my own beacon")

        box.attempted(200)
        assertFalse(box.wantsSync(theirs), "an attempt is under way")
        box.synced(200, 3)
        nowMs += 60_000
        assertFalse(box.wantsSync(theirs), "nothing new since")
        assertTrue(box.wantsSync(theirs.copy(indexVersion = 4)))
    }

    @Test
    fun `an unfinished attempt is retried after 3 seconds, then 6, 12, 24 and at most 30`() {
        box.myHints = setOf(hint(1).toList())
        val theirs = Beacon(200, 3, listOf(hint(1)))
        for (wait in listOf(3_000L, 6_000L, 12_000L, 24_000L, 30_000L, 30_000L)) {
            box.attempted(200)
            nowMs += wait - 1
            assertFalse(box.wantsSync(theirs), "still waiting after ${wait - 1} ms")
            nowMs += 1
            assertTrue(box.wantsSync(theirs), "retried after $wait ms")
        }
        box.synced(200, 2) // a clean fetch starts the waits over
        box.attempted(200)
        nowMs += 3_000
        assertTrue(box.wantsSync(theirs))
    }

    @Test
    fun `only new items for my conversations are fetched, and only ones that hash right are kept`() {
        box.myHints = setOf(hint(1).toList())
        val mine = IndexEntry(idOf(env(1)), hint(1), 40, remainingMin = 60)
        val other = IndexEntry(idOf(env(2)), hint(2), 40, remainingMin = 60)
        val huge = IndexEntry(idOf(env(3)), hint(1), ChatCodec.MAX_ENVELOPE + 1, remainingMin = 60)
        assertEquals(listOf(mine), box.wanted(listOf(mine, other, huge)))

        assertFalse(box.accept(mine, env(9)), "content does not match its id")
        assertTrue(box.accept(mine, env(1)))
        assertEquals(emptyList(), box.wanted(listOf(mine)), "already have it")
        val drained = box.drain()
        assertEquals(1, drained.size)
        assertContentEquals(env(1), drained[0].envelope)
        assertContentEquals(hint(1), drained[0].hint)
        assertTrue(box.drain().isEmpty())
        assertFalse(box.accept(mine, env(1)), "a repeat is not delivered twice")
    }

    @Test
    fun `my own messages are never fetched back`() {
        box.myHints = setOf(hint(1).toList())
        box.queue(env(1), hint(1))
        assertEquals(emptyList(), box.wanted(listOf(IndexEntry(idOf(env(1)), hint(1), 40))))
    }

    @Test
    fun `the mailbox survives a restart`() {
        box.queue(env(1), hint(1))
        box.myHints = setOf(hint(1).toList())
        box.accept(IndexEntry(idOf(env(2)), hint(1), 40), env(2))
        val restored = ChatMailbox(now = { nowMs }, state = ChatMailboxJson.decode(ChatMailboxJson.encode(box.snapshot())))
        assertContentEquals(env(1), restored.item(idOf(env(1))))
        assertEquals(box.indexVersion, restored.indexVersion)
        assertEquals(1, restored.drain().size)
        assertFalse(restored.accept(IndexEntry(idOf(env(2)), hint(1), 40), env(2)), "still remembers what it saw")
    }

    // --- v3: items, DONE and duty bounds --------------------------------------------------------------------

    private val secret = ByteArray(16) { (it + 1).toByte() }
    private fun v3item(n: Int = 1, commit: ByteArray = ChatCodec.commitOf(secret)): MailItem {
        val e = env(n)
        val id = idOf(e)
        return MailItem(id, hint(n), e, nowMs, nowMs + 3_600_000L, 3, own = true, itemId = id, doneCommit = commit)
    }

    @Test
    fun `done with the right secret drops the item and refuses it later`() {
        val item = v3item()
        assertTrue(box.add(item))
        assertTrue(box.acceptDone(item.itemId, secret))
        assertNull(box.find(item.itemId))
        assertFalse(box.add(item))
    }

    @Test
    fun `wrong secret is ignored`() {
        val item = v3item()
        box.add(item)
        assertFalse(box.acceptDone(item.itemId, ByteArray(16)))
        assertTrue(box.find(item.itemId) != null)
    }

    @Test
    fun `duty ends after 2 h`() {
        val item = v3item(); box.add(item)
        nowMs += 7_200_001
        box.tick()
        assertFalse(box.find(item.itemId)!!.active)
    }

    @Test
    fun `no request for 30 min makes an item passive`() {
        val item = v3item(); box.add(item)
        nowMs += 1_800_001
        box.tick()
        assertFalse(box.find(item.itemId)!!.active)
    }

    @Test
    fun `a peer request counts as progress`() {
        val item = v3item(); box.add(item)
        nowMs += 1_700_000
        box.onRequested(item.itemId)
        nowMs += 200_000
        box.tick()
        assertTrue(box.find(item.itemId)!!.active)
    }

    @Test
    fun `beacon has only active tags but index lists passive items too`() {
        val a = v3item(1); val b = v3item(2)
        box.add(a); box.add(b)
        box.setDuty(listOf(b.itemId to false))
        assertContentEquals(a.msgId.copyOf(4), box.newestTag())
        assertEquals(listOf(a.hint.toList()), box.beaconHints().map { it.toList() })
        assertEquals(2, ChatCodec.parseIndex(box.index()).size)
    }

    @Test
    fun `index carries remaining minutes, not absolute time`() {
        box.add(v3item())
        nowMs += 600_000
        assertEquals(50, ChatCodec.parseIndex(box.index()).single().remainingMin)
    }

    @Test
    fun `done record spreads for 10 min`() {
        val item = v3item(); box.add(item)
        box.acceptDone(item.itemId, secret)
        assertEquals(1, box.doneToSpread(nowMs).size)
        assertEquals(1, ChatCodec.parseDone(box.index()).size)
        nowMs += 600_001
        assertTrue(box.doneToSpread(nowMs).isEmpty())
    }

    @Test
    fun `a v2 beacon is still read and a v3 beacon carries flags`() {
        val v2 = ChatCodec.beacon(1, 1, listOf(hint(1))).also { it[1] = 2 }
        assertEquals(0, ChatCodec.parseBeacon(v2)!!.flags)
        val v3 = ChatCodec.beacon(1, 1, listOf(hint(1)), flags = ChatCodec.FLAG_COURIER)
        assertEquals(ChatCodec.FLAG_COURIER, ChatCodec.parseBeacon(v3)!!.flags)
    }

    @Test
    fun `a v2 index from an un-updated phone still parses`() {
        val v2 = ByteArray(17).also { idOf(env(1)).copyInto(it); hint(1).copyInto(it, 8); it[13] = 40; it[14] = 3; it[16] = 5 }
        val e = ChatCodec.parseIndex(v2).single()
        assertEquals(40, e.size); assertEquals(5, e.remainingMin)
    }
}
