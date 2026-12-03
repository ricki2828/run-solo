package app.runsolo.record

import org.junit.Assert.assertEquals
import org.junit.Test

/** The "using beeps" banner is raised on the first toned line of a session, and only then. */
class VoiceFaultOnceTest {
    @Test
    fun `only the first toned outcome raises`() {
        val once = VoiceFaultOnce()
        val outcomes = listOf("spoken", "held:engine_starting", "dropped:stale", "voice_off", "toned:stale", "toned:init_failed")
        assertEquals(listOf(false, false, false, false, true, false), outcomes.map { once.shouldRaise(it) })
    }
}
