package app.runsolo

import java.io.File
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class SessionStrainQueueTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun queue(max: Int = 256): SessionStrainQueue {
        var t = 1000L
        return SessionStrainQueue(File(tmp.root, "q"), max) { t }
    }

    @Test fun appendPeekAck() {
        val q = queue()
        val a = q.append("{\"a\":1}")
        val b = q.append("{\"b\":2}")
        assertTrue(b > a)
        assertEquals(listOf("{\"a\":1}", "{\"b\":2}"), q.peek().map { it.json })
        q.ack(a)
        assertEquals(listOf("{\"b\":2}"), q.peek().map { it.json })
        q.ack(b)
        assertTrue(q.peek().isEmpty())
    }

    @Test fun boundedDropsTheOldest() {
        val q = queue(max = 3)
        for (i in 1..5) q.append("{\"n\":$i}")
        assertEquals(listOf("{\"n\":3}", "{\"n\":4}", "{\"n\":5}"), q.peek().map { it.json })
    }

    @Test fun anExistingFileIsReplacedNotLost() {
        val q = queue()
        for (i in 1..4) q.append("{\"n\":$i}")
        assertEquals(4, q.peek().size)
        assertEquals(listOf("q"), tmp.root.list()!!.toList())
    }

    @Test fun missingFileIsEmpty() = assertTrue(queue().peek().isEmpty())
}
