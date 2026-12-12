package app.runsolo.core.record

import app.runsolo.core.live.CueComposer
import app.runsolo.core.model.CueKind
import app.runsolo.core.model.Phase
import app.runsolo.core.model.SessionSpec
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** A distance goal with no target time says how far it is and how far to go at every km, and at 75%. */
class GoalProgressCueTest {
    private val eight = SessionSpec.goalDistance(8_000, "8K")
    private val ten = SessionSpec.goalDistance(10_000, "10K")

    private fun km(spec: SessionSpec, k: Int, projectedMs: Double) =
        CueWords.text(CueKind.projection, projectedMs, spec, Phase.work, 1, 0, k)

    @Test
    fun `km line says done to go and the projected finish`() {
        assertEquals("1 k done, 7 k to go, finishing around 43:50", km(eight, 1, 2_630_000.0))
        assertEquals("5 k done, 3 k to go, finishing around 43:50", km(eight, 5, 2_630_000.0))
    }

    @Test
    fun `with the place line leading the goal lines leave out the projected finish`() {
        fun lead(spec: SessionSpec, k: Int, ms: Double) = CueWords.text(CueKind.projection, ms, spec, Phase.work, 1, 0, k, placeLeads = true)
        assertEquals("Three quarters done, 2.5 k to go", lead(ten, CueScheduler.QUARTER_INDEX, 3_000_000.0))
        assertEquals("6 k done, three quarters, 2 k to go", lead(eight, 6, 2_630_000.0))
        assertEquals("100 metres to go", CueWords.text(CueKind.distanceToGo, 2_630_000.0, eight, Phase.work, 1, 0, placeLeads = true))
        // Without a place line nothing changes.
        assertEquals("100 metres to go, on pace for 43:50", CueWords.text(CueKind.distanceToGo, 2_630_000.0, eight, Phase.work, 1, 0))
    }

    @Test
    fun `75 percent of an 8 k goal lands on km 6 and the km line carries it`() {
        assertEquals("6 k done, three quarters, 2 k to go, finishing around 43:50", km(eight, 6, 2_630_000.0))
    }

    @Test
    fun `75 percent of a 10 k goal falls between km and is its own cue`() {
        
        assertTrue(CueScheduler.distance(10_000, goal = true).any { it.kind == CueKind.halfway && it.at == 7_500L })
        assertEquals("Three quarters done, 2.5 k to go, finishing around 50:00", km(ten, CueScheduler.QUARTER_INDEX, 3_000_000.0))
    }

    @Test
    fun `no separate 75 percent point when a km is within 250 m of it`() {
        // 8 k: 75% is 6 000 m, a km. 9.8 k: 75% is 7 350 m, 350 m from km 7: its own cue.
        assertEquals(1, CueScheduler.distance(8_000, goal = true).count { it.at == 6_000L })
        assertTrue(CueScheduler.isStandaloneQuarter(9_800, 7_350))
        assertTrue(!CueScheduler.isStandaloneQuarter(8_000, 6_000))
    }

    @Test
    fun `the line fits the 16 word cue budget`() {
        assertTrue(CueComposer.words(km(eight, 6, 5_999_000.0)!!) <= CueComposer.MAX_WORDS)
        assertTrue(CueComposer.words(km(ten, CueScheduler.QUARTER_INDEX, 5_999_000.0)!!) <= CueComposer.MAX_WORDS)
    }

    @Test
    fun `a fraction of a km to go is said with one decimal`() {
        assertEquals("1 k done, 4.5 k to go, finishing around 30:00", km(SessionSpec.goalDistance(5_500, "5.5K"), 1, 1_800_000.0))
    }

    @Test
    fun `other runs keep the plain projection`() {
        assertEquals("On pace for 43:50", CueWords.text(CueKind.projection, 2_630_000.0, SessionSpec.norwegian4x4(), Phase.work, 1, 0, 3))
        assertNull(CueWords.goalProgress(null, null, 3, 1.0))
    }

    @Test
    fun `ease mode keeps its plain wording`() {
        assertEquals("On track for about 44 minutes", CueWords.text(CueKind.projection, 2_630_000.0, eight, Phase.work, 1, 0, 3, easeProjection = true))
    }
}
