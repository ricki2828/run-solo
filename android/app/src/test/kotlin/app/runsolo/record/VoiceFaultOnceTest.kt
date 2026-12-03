package app.runsolo.record

import app.runsolo.record.SpeechQueue.Outcome
import org.junit.Assert.assertEquals
import org.junit.Test

/** The "using beeps" banner is raised once, and only when the engine itself failed: not for a line that was just late. */
class VoiceFaultOnceTest {
    @Test
    fun `a late line on a healthy engine does not raise and the first engine failure does`() {
        val once = VoiceFaultOnce()
        val outcomes = listOf(
            Outcome("km", "spoken"),
            Outcome("start", "toned:stale"),
            Outcome("km", "dropped:stale"),
            Outcome("km", "toned:init_failed", engineFault = true),
            Outcome("km", "toned:retries_exhausted", engineFault = true),
        )
        assertEquals(listOf(false, false, false, true, false), outcomes.map { once.shouldRaise(it) })
    }
}
