package app.runsolo.record

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The Ready countdown's quiet beats are counted in flight: one that never calls back must not leave music ducked. */
class QuietBeatsTest {
    @Test
    fun `a beat that never calls back expires at the cap`() {
        val beats = QuietBeats(capMs = 5_000)
        beats.add(1_000)
        beats.add(2_000)
        assertEquals(0, beats.expire(5_900))
        assertEquals(1, beats.expire(6_000))
        assertEquals(1, beats.count)
        assertEquals(1, beats.expire(7_000))
        assertEquals(0, beats.count)
    }

    @Test
    fun `a late callback for an expired beat is not counted twice`() {
        val beats = QuietBeats(capMs = 5_000)
        beats.add(0)
        beats.expire(5_000)
        assertFalse(beats.done())
    }

    @Test
    fun `done and clear take beats off the count`() {
        val beats = QuietBeats()
        beats.add(0)
        beats.add(1)
        beats.add(2)
        assertTrue(beats.done())
        assertEquals(2, beats.clear())
        assertEquals(0, beats.count)
    }
}
