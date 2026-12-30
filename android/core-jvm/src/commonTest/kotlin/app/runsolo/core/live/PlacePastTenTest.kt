package app.runsolo.core.live

import app.runsolo.core.model.CueKind
import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveBoardKind
import app.runsolo.core.model.LiveContext
import app.runsolo.core.model.LiveEntry
import app.runsolo.core.model.LiveTarget
import app.runsolo.core.model.Phase
import app.runsolo.core.model.RecoveryStyle
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.model.Step
import app.runsolo.core.model.StepKind
import app.runsolo.core.model.TargetKind
import app.runsolo.core.model.CueProfile
import app.runsolo.core.record.CueWords
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/**
 * Past 10th no place is spoken (12-Dec review): the live board carries the top 10 and the newest 10, so a place past
 * 10th is not a number it can vouch for. The run then hears what it heard with no place: the time lines on a goal, the
 * target on the event, the plain split and chase line on a Free run. The card (a live screen) is unchanged.
 */
class PlacePastTenTest {
    /** Twelve past 5 kms: entry i runs (290 + 5 i) s a km, so km 2 at 9:40, 9:50, ... 11:30. */
    private fun board(key: String) = LiveBoard(
        key = key, label = "5K", kind = LiveBoardKind.distance, targetM = 5_000.0,
        entries = (0 until 12).map { i ->
            val km = 290_000L + i * 5_000L
            LiveEntry("r$i", 0, fromStartSplitsMs = List(5) { k -> (k + 1) * km }, finalMetric = 5.0 * km)
        },
    )

    private fun ctx(b: LiveBoard, target: LiveTarget? = null, choice: String? = null) =
        LiveContext(boards = listOf(b), target = target, coachingMuted = false, builtAtMs = 0, engineVersion = 1, coachChoice = choice)

    private val goal = SessionSpec.goalDistance(5_000, "5K")
    private val predicted = LiveTarget(5_000.0, 1_470_000, predicted = true)
    private val event = SessionSpec(
        templateId = "parkrun", templateVersion = 1, name = "parkrun", warmupSeconds = 0, cooldownSeconds = null, lapLockout = false,
        autoStop = true, cueProfile = CueProfile.standard, hrBand = null, steps = listOf(Step(StepKind.work, TargetKind.distance, 5_000, RecoveryStyle.run, 1)),
    )

    // 11:15 at km 2: ten past runs were quicker there, so 11th.
    private val eleventhAtKm2 = 675_000L

    @Test
    fun `a goal running 11th hears its time lines - no place line no muted status`() {
        val coach = LiveCoach(ctx(board("be:5000"), predicted, "chase"), RunMode.intervals, goal)
        val f = coach.atCue(CueKind.projection, 2, 1_690_000.0, Phase.work, 0, eleventhAtKm2, null)
        assertTrue(f == null || !f.speak, "nothing spoken: ${f?.text}")
        assertFalse(coach.placeLeadsAt(2_000.0))
        assertEquals(false, coach.goalProgress(2_100.0, 710_000)?.placeLeads, "the goal-time status speaks again")
        val line = CueWords.text(CueKind.projection, 1_690_000.0, goal, Phase.work, 1, 0, 2, placeLeads = coach.placeLeadsAt(2_000.0))
        assertEquals("2 k done, 3 k to go, finishing around 28:10", line)
    }

    @Test
    fun `a goal running 9th still leads with its place`() {
        val coach = LiveCoach(ctx(board("be:5000"), predicted, "chase"), RunMode.intervals, goal)
        // 10:55 at km 2: eight quicker, 9th.
        val f = assertNotNull(coach.atCue(CueKind.projection, 2, 1_660_000.0, Phase.work, 0, 655_000, null))
        assertTrue(f.speak)
        assertEquals("2 k.", f.base)
        assertTrue(f.text.startsWith("9th."), f.text)
        assertTrue(coach.placeLeadsAt(2_000.0))
    }

    @Test
    fun `after an ease off a runner past 10th hears no hold line`() {
        val coach = LiveCoach(ctx(board("be:5000"), predicted, "chase"), RunMode.intervals, goal)
        assertTrue(coach.enterEase())
        val f = coach.atCue(CueKind.projection, 2, 1_690_000.0, Phase.work, 0, eleventhAtKm2, null)
        assertTrue(f == null || !f.speak, "nothing spoken: ${f?.text}")
    }

    @Test
    fun `the event running 11th falls back to its target line`() {
        val coach = LiveCoach(ctx(board("parkrun:c"), predicted), RunMode.intervals, event)
        val f = assertNotNull(coach.atCue(CueKind.projection, 2, 1_690_000.0, Phase.work, 0, eleventhAtKm2, null))
        assertNull(f.base, "the cue keeps On pace for")
        assertEquals("1 minute 27 behind your predicted 24:30.", f.text)
        assertTrue(f.speak)
        assertEquals(CompareKind.target, f.result.kind)
    }

    @Test
    fun `a Free run past 10th says its split with no place - the card still shows`() {
        val coach = LiveCoach(ctx(board("be:5k")), RunMode.free, null)
        val k = assertNotNull(coach.onTick(eleventhAtKm2 - 500, 1_998.0, eleventhAtKm2 + 500, 2_002.0) { it })
        assertEquals("2 k, 11 minutes 15.", k.base)
        val f = assertNotNull(k.fire)
        assertFalse(f.speak, "no place spoken: ${f.text}")
        assertTrue(f.overlay)
        assertEquals(11, f.result.rank)
    }

    @Test
    fun `a Free run in the top 10 keeps the place line as before this PR`() {
        val coach = LiveCoach(ctx(board("be:5k")), RunMode.free, null)
        val k = assertNotNull(coach.onTick(654_500, 1_998.0, 655_500, 2_002.0) { it })
        val f = assertNotNull(k.fire)
        assertTrue(f.speak)
        assertTrue(f.text.startsWith("9th."), f.text)
    }

    /** One past 5 km with splits (5:00 a km) and a quicker one, [quickMs], whose splits stop at km 1. */
    private fun boardWithShortRun(quickMs: Double) = LiveBoard(
        key = "be:5000", label = "5K", kind = LiveBoardKind.distance, targetM = 5_000.0,
        entries = listOf(
            LiveEntry("full", 0, fromStartSplitsMs = List(5) { k -> (k + 1) * 300_000L }, finalMetric = 1_500_000.0),
            LiveEntry("short", 0, fromStartSplitsMs = listOf(290_000L), finalMetric = quickMs),
        ),
    )

    @Test
    fun `a lone compared run is your best only when it is`() {
        fun said(quickMs: Double): String {
            val coach = LiveCoach(ctx(boardWithShortRun(quickMs), predicted, "chase"), RunMode.intervals, goal)
            return assertNotNull(coach.atCue(CueKind.projection, 3, 1_460_000.0, Phase.work, 0, 880_000, null)).text
        }
        assertTrue(said(1_400_000.0).startsWith("20 seconds up on your 5K pace"), said(1_400_000.0))
        assertTrue(said(1_600_000.0).startsWith("20 seconds up on your best"), said(1_600_000.0))
        assertEquals(false, LiveCompare.distance(boardWithShortRun(1_400_000.0), 3, 880_000)?.holdsBest)
    }
}
