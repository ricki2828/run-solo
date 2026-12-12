package app.runsolo.core.live

import app.runsolo.core.record.CueWords
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.record.CueScheduler
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertTrue

/** A chase line on a goal run is not dropped by the 16-word cap: the goal's progress line gives way first. */
class ChaseFitTest {
    private val gapLine = ChaseCue(ChaseKind.slipping, 7, "Slipping, 1 minute 12 seconds off your best Half Marathon.", withGap = true)

    private fun total(f: ChaseFit.Fitted) = CueComposer.words(f.base) + CueComposer.words(f.chase)

    @Test
    fun `a line that fits is left alone`() {
        val c = ChaseCue(ChaseKind.ahead, 3, "12 seconds up on your best 10K.", withGap = true)
        assertEquals(ChaseFit.Fitted("On pace for 43:50", c.text), ChaseFit.fit("On pace for 43:50", c))
    }

    @Test
    fun `the progress line drops its finish time first`() {
        val c = ChaseCue(ChaseKind.ahead, 15, "12 seconds up on your best Half Marathon.", withGap = true)
        val f = ChaseFit.fit("15 k done, 6.1 k to go, finishing around 1:28:00", c)
        assertEquals("15 k done, 6.1 k to go", f.base)
        assertEquals(c.text, f.chase)
        assertTrue(total(f) <= CueComposer.MAX_WORDS)
    }

    @Test
    fun `a progress line with no finish time beside the last 2 km line says 2 k to go once`() {
        // The place line leads (12-Dec) but could not speak at this km: the progress line has no finish to drop.
        val gap = ChaseCue(ChaseKind.last2k, 8, "2 k to go, 12 seconds off your best 10K.", shortText = "2 k to go.", withGap = true)
        assertEquals(ChaseFit.Fitted("8 k done", gap.text), ChaseFit.fit("8 k done, 2 k to go", gap))
        val bare = ChaseCue(ChaseKind.last2k, 8, "2 k to go.")
        assertEquals(ChaseFit.Fitted("8 k done", bare.text), ChaseFit.fit("8 k done, 2 k to go", bare))
        assertEquals(ChaseFit.Fitted("6 k done", bare.text), ChaseFit.fit("6 k done, three quarters, 2 k to go", bare))
    }

    @Test
    fun `a Half at 19 k keeps the true distance to go - the last 2 km line says 2 point 1 k`() {
        val half = ChaseCoach(CoachChoice.steady, null, 21_098.0)
        val cue = assertNotNull(half.atKm(19, null, null))
        assertEquals("2.1 k to go.", cue.text)
        assertEquals(ChaseFit.Fitted("19 k done", "2.1 k to go."), ChaseFit.fit("19 k done, 2.1 k to go", cue))
    }

    @Test
    fun `the three-quarters line shrinks to the distance done`() {
        val f = ChaseFit.fit("7 k done, three quarters, 3 k to go, finishing around 49:30", gapLine)
        assertTrue(total(f) <= CueComposer.MAX_WORDS, "${f.base} | ${f.chase}")
        assertEquals(gapLine.text, f.chase)
        assertTrue(f.base!!.startsWith("7 k done"))
    }

    @Test
    fun `a last-2-km gap line keeps its gap and the progress line keeps only the distance done`() {
        val c = ChaseCue(ChaseKind.last2k, 8, "2 k to go, 1 minute 12 seconds up on your best 10K.", shortText = "2 k to go.", withGap = true)
        val f = ChaseFit.fit("8 k done, 2 k to go, finishing around 49:30", c)
        assertEquals(ChaseFit.Fitted("8 k done", c.text), f)
    }

    @Test
    fun `a base that cannot give way falls back to the short text`() {
        val c = ChaseCue(ChaseKind.last2k, 8, "2 k to go, 1 minute 12 seconds up on your best Half Marathon.", shortText = "2 k to go.", withGap = true)
        val base = "One two three four five six seven eight nine"
        assertEquals(ChaseFit.Fitted(base, "2 k to go."), ChaseFit.fit(base, c))
    }

    @Test
    fun `every goal progress line from 4 to 42 k leaves room for a gap line`() {
        for (goalKm in 4..42) {
            val spec = SessionSpec.goalDistance(goalKm * 1_000, "${goalKm}K")
            val step = spec.steps.first()
            val indices = (1 until goalKm) + CueScheduler.QUARTER_INDEX
            for (i in indices) {
                val base = CueWords.goalProgress(spec, step, i, 10_799_000.0) ?: continue
                val f = ChaseFit.fit(base, gapLine)
                assertTrue(total(f) <= CueComposer.MAX_WORDS, "$goalKm k #$i: ${f.base} | ${f.chase}")
                assertNotNull(f.base)
            }
        }
    }
}
