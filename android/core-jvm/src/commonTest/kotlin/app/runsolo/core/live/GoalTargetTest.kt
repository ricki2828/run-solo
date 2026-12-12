package app.runsolo.core.live

import app.runsolo.core.model.CueKind
import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveBoardKind
import app.runsolo.core.model.LiveContext
import app.runsolo.core.model.LiveEntry
import app.runsolo.core.model.LiveTarget
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Where the goal-time wording is switched on: only a distance goal whose target is for the goal's own distance. */
class GoalTargetTest {
    // Production targets are always predictions (StartTarget.forSession).
    private val target = LiveTarget(5_000.0, 1_470_000, predicted = true)

    private fun ctx(t: LiveTarget? = target, choice: String? = "chase", boards: List<LiveBoard> = emptyList(), muted: Boolean = false) = LiveContext(
        boards = boards, target = t, coachingMuted = muted, builtAtMs = 0, engineVersion = 1, coachChoice = choice,
    )

    /** The 5K goal's own board (by key), one past run. */
    private val board = LiveBoard(
        key = "be:5000", label = "5K", kind = LiveBoardKind.distance, targetM = 5_000.0,
        entries = listOf(LiveEntry("r0", 0, fromStartSplitsMs = listOf(300_000, 600_000, 900_000, 1_200_000, 1_500_000), finalMetric = 1_500_000.0)),
    )

    @Test
    fun `a goal with a board to rank on - the place line leads and the goal time status steps aside`() {
        assertEquals(true, LiveCoach(ctx(boards = listOf(board)), RunMode.intervals, fiveK).goalProgress(2_000.0, 558_000)?.placeLeads)
        assertEquals(true, LiveCoach(ctx(boards = listOf(board), choice = null), RunMode.intervals, fiveK).goalProgress(2_000.0, 558_000)?.placeLeads, "not asked at Start")
        // Nothing to rank on, Steady (no comparisons), or tips muted: no place line, so the goal time still speaks.
        assertEquals(false, LiveCoach(ctx(), RunMode.intervals, fiveK).goalProgress(2_000.0, 558_000)?.placeLeads, "no board")
        assertEquals(false, LiveCoach(ctx(boards = listOf(board), choice = "steady"), RunMode.intervals, fiveK).goalProgress(2_000.0, 558_000)?.placeLeads, "steady")
        assertEquals(false, LiveCoach(ctx(boards = listOf(board), muted = true), RunMode.intervals, fiveK).goalProgress(2_000.0, 558_000)?.placeLeads, "muted")
        assertEquals(false, LiveCoach(ctx(boards = listOf(board.copy(entries = emptyList()))), RunMode.intervals, fiveK).goalProgress(2_000.0, 558_000)?.placeLeads, "an empty board")
    }

    private val fiveK = SessionSpec.goalDistance(5_000, "5K")

    @Test
    fun `a board whose runs stop short of this km - no place to read so the goal time stays on`() {
        // A goal board keeps short ghosts: this past run has splits for km 1 and 2 only.
        val short = board.copy(entries = listOf(board.entries.single().copy(fromStartSplitsMs = listOf(300_000, 600_000))))
        val c = LiveCoach(ctx(boards = listOf(short)), RunMode.intervals, fiveK)
        assertEquals(true, c.goalProgress(1_500.0, 440_000)?.placeLeads, "km 1 has a place")
        assertEquals(true, c.goalProgress(2_500.0, 740_000)?.placeLeads, "km 2 has a place")
        assertEquals(false, c.goalProgress(3_200.0, 950_000)?.placeLeads, "km 3 has none: the runner would hear nothing")
    }

    @Test
    fun `a distance goal with a target for its own distance has a goal target and a goal progress`() {
        val c = LiveCoach(ctx(), RunMode.intervals, fiveK)
        assertEquals(target, c.goalTarget)
        val g = assertNotNull(c.goalProgress(2_000.0, 558_000))
        assertEquals(2_000.0, g.distanceM)
        assertEquals(558_000L, g.elapsedMs)
        assertEquals(30_000L, GoalMargin.aheadMs(g.target, g.distanceM, g.elapsedMs))
    }

    @Test
    fun `ease off on a goal run takes the goal time away - no goal target no goal progress`() {
        val c = LiveCoach(ctx(), RunMode.intervals, fiveK)
        assertTrue(c.enterEase())
        assertTrue(c.easeMode)
        assertNull(c.goalTarget)
        assertNull(c.goalProgress(2_000.0, 558_000))
    }

    @Test
    fun `the ease mode is for a goal that is still running only`() {
        assertEquals(false, LiveCoach(ctx(), RunMode.free, null).enterEase(), "a Free run")
        assertEquals(false, LiveCoach(ctx(), RunMode.intervals, SessionSpec.norwegian4x4()).enterEase(), "an interval session")
        val c = LiveCoach(ctx(), RunMode.intervals, fiveK)
        c.goalReachedAt(5_000.0, 1_400_000)
        assertEquals(false, c.enterEase(), "the goal is over")
        assertEquals(false, c.easeMode)
    }

    @Test
    fun `after an ease off the cue has no PB chase and no km facts so no prompt and no gap`() {
        val c = LiveCoach(ctx(), RunMode.intervals, fiveK)
        c.enterEase()
        for (k in 1..4) {
            assertNull(c.chaseAtCue(CueKind.projection, k, k * 330_000L), "km $k")
            assertNull(c.takeKmFacts(), "km $k")
        }
    }

    @Test
    fun `a restore keeps the ease mode`() {
        val c = LiveCoach(ctx(), RunMode.intervals, fiveK)
        c.restoreEase(true)
        assertTrue(c.easeMode)
        assertNull(c.goalTarget)
        assertNull(c.chaseAtCue(CueKind.projection, 2, 600_000))
        assertNull(c.takeKmFacts())
        val plain = LiveCoach(ctx(), RunMode.intervals, fiveK)
        plain.restoreEase(false)
        assertEquals(false, plain.easeMode)
        assertNotNull(plain.goalTarget)
        // A Free run never enters it, whatever the journal says.
        val free = LiveCoach(ctx(), RunMode.free, null)
        free.restoreEase(true)
        assertEquals(false, free.easeMode)
    }

    @Test
    fun `every other run has none`() {
        assertNull(LiveCoach(ctx(), RunMode.intervals, SessionSpec.goalTime(1_800, "30 min")).goalTarget, "a time goal")
        assertNull(LiveCoach(ctx(), RunMode.intervals, fiveK.copy(templateId = SessionSpec.EVENT_ID)).goalTarget, "the timed 5 km event")
        assertNull(LiveCoach(ctx(), RunMode.intervals, SessionSpec.norwegian4x4()).goalTarget, "an interval session")
        assertNull(LiveCoach(ctx(), RunMode.free, null).goalTarget, "a Free run")
        assertNull(LiveCoach(ctx(), RunMode.trail, null).goalTarget, "a Trail run")
        assertNull(LiveCoach(ctx(t = null), RunMode.intervals, fiveK).goalTarget, "no target")
        assertNull(LiveCoach(ctx(LiveTarget(10_000.0, 3_000_000, true)), RunMode.intervals, fiveK).goalTarget, "a target for another distance")
        assertNull(LiveCoach(null, RunMode.intervals, fiveK).goalTarget, "no context")
        assertNull(LiveCoach(ctx(), RunMode.free, null).goalProgress(2_000.0, 558_000))
    }

    @Test
    fun `the goal is over at the line - no goal progress in the cool-down`() {
        val c = LiveCoach(ctx(), RunMode.intervals, fiveK)
        c.goalReachedAt(5_000.0, 1_400_000)
        assertNull(c.goalProgress(5_100.0, 1_430_000))
    }

    @Test
    fun `the goal time reaches the prompt facts for chase and Steady and a Free run leaves none`() {
        for (choice in listOf("chase", "steady")) {
            val c = LiveCoach(ctx(choice = choice), RunMode.intervals, fiveK)
            c.chaseAtCue(CueKind.projection, 3, 850_000)
            val f = assertNotNull(c.takeKmFacts(), choice)
            assertEquals(1_470_000L, f.goalTimeMs, choice)
            // Km 3 at 14:10 against the even split 14:42: 32 s ahead (behind is negative).
            assertEquals(-32_000L, f.behindTargetMs, choice)
        }
        val free = LiveCoach(ctx(), RunMode.free, null)
        free.onTick(289_500, 998.0, 290_500, 1_002.0) { it }
        assertNull(free.takeKmFacts()?.goalTimeMs)
    }
}
