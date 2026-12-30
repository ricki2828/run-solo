package app.runsolo.core.live

import app.runsolo.core.journal.JournalLine
import app.runsolo.core.model.CueKind
import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveBoardKind
import app.runsolo.core.model.LiveContext
import app.runsolo.core.model.LiveEntry
import app.runsolo.core.model.Phase
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** The comparison maths and the cap of "chase your best" (the pre-run choice). No clocks: run time is data. */
class ChaseCoachTest {
    private fun fiveK(vararg entries: Pair<String, List<Long>>) = LiveBoard(
        key = "be:5000", label = "5K", kind = LiveBoardKind.distance, targetM = 5_000.0,
        entries = entries.map { (id, s) -> LiveEntry(id, 0, fromStartSplitsMs = s, finalMetric = s.last().toDouble()) },
        // The PB window's own splits: for these even-shaped runs the fastest finisher's.
        pbSplitsMs = entries.minByOrNull { it.second.last() }?.second,
    )

    /** An even-paced 5K: km k at k * [perKmMs]. */
    private fun even(perKmMs: Long) = List(5) { (it + 1) * perKmMs }

    private val best = "best" to even(290_000) // 24:10
    private val slower = "slower" to even(310_000)

    // ---- the maths ----

    @Test
    fun `base is the PB window read at the same km`() {
        val g = assertNotNull(ChaseCompare.vsBest(fiveK(slower, best), 3, 880_000))
        assertEquals("be:5000", g.boardKey)
        assertEquals(880_000L - 870_000L, g.deltaMs)
        assertEquals(-5_000L, ChaseCompare.vsBest(fiveK(best), 2, 575_000)!!.deltaMs)
    }

    @Test
    fun `a PB set mid-run races its window pace - a 6 minute warm-up changes nothing`() {
        // Real shape: 6 min jog, then a 5K window of 24:10. The board carries the WINDOW's km splits (cumulative from the
        // window start), not the run's clock. A live run at 4:50/km from Start is level with it.
        val window = listOf(290_000L, 580_000L, 870_000L, 1_160_000L, 1_450_000L)
        val board = fiveK().copy(pbSplitsMs = window)
        assertEquals(0L, ChaseCompare.vsBest(board, 3, 870_000)!!.deltaMs)
        assertEquals(-20_000L, ChaseCompare.vsBest(board, 5, 1_430_000)!!.deltaMs)
        assertEquals(15_000L, ChaseCompare.vsBest(board, 1, 305_000)!!.deltaMs)
    }

    @Test
    fun `a PB window that bridged a 20 s GPS dropout compares at the true time through the gap`() {
        // 5K at about 4:10/km, a 20 s dropout inside km 2: the engine bridged it, so the window still counts the true
        // time and km 2 onward carry the 20 s.
        val window = listOf(250_000L, 520_000L, 770_000L, 1_020_000L, 1_270_000L)
        val board = fiveK().copy(pbSplitsMs = window)
        assertEquals(10_000L, ChaseCompare.vsBest(board, 4, 1_030_000)!!.deltaMs)
        assertEquals(-20_000L, ChaseCompare.vsBest(board, 5, 1_250_000)!!.deltaMs)
    }

    @Test
    fun `a PB without usable window splits is silent - short - zero - flat - missing`() {
        val short = listOf(200_000L, 400_000L, 600_000L)
        val zero = listOf(0L, 100_000L, 200_000L, 300_000L, 400_000L)
        val flat = listOf(100_000L, 200_000L, 200_000L, 300_000L, 400_000L)
        for (bad in listOf(short, zero, flat)) assertNull(ChaseCompare.vsBest(fiveK().copy(pbSplitsMs = bad), 1, 300_000))
        assertNull(ChaseCompare.vsBest(fiveK(best).copy(pbSplitsMs = null), 1, 300_000))
    }

    @Test
    fun `a faster run on the board never stands in for a PB with no splits`() {
        // Another run is on the board with from-start splits, but the board's PB window has none: no cue.
        assertNull(ChaseCompare.vsBest(fiveK(slower).copy(pbSplitsMs = null), 2, 600_000))
    }

    @Test
    fun `a km under 0 8 of the PB's fastest km is a jump - the relative guard`() {
        // PB window at 4:50/km, so its fastest km is 290 s and the floor is 232 s.
        val board = fiveK(best)
        assertEquals(290_000L, ChaseCompare.fastestPbKmMs(board))
        assertFalse(ChaseCompare.plausible(1, 231_000, board), "3:51 for a 4:50 runner")
        assertTrue(ChaseCompare.plausible(1, 233_000, board))
        assertTrue(ChaseCompare.plausible(2, 470_000, board))
        assertFalse(ChaseCompare.plausible(2, 460_000, board))
        // The absolute floor still holds for a runner whose PB km is faster than the floor says.
        val quick = fiveK().copy(pbSplitsMs = List(5) { (it + 1) * 130_000L })
        assertFalse(ChaseCompare.plausible(1, 110_000, quick), "under 2:00 is never running")
        assertTrue(ChaseCompare.plausible(1, 125_000, quick))
        // No PB splits: only the absolute floor.
        assertTrue(ChaseCompare.plausible(1, 130_000, fiveK()))
    }

    @Test
    fun `the fastest PB km is read from the window's own splits - the first km counts`() {
        val uneven = fiveK().copy(pbSplitsMs = listOf(270_000L, 580_000L, 880_000L, 1_190_000L, 1_500_000L))
        assertEquals(270_000L, ChaseCompare.fastestPbKmMs(uneven))
        assertNull(ChaseCompare.fastestPbKmMs(fiveK()))
    }

    @Test
    fun `a km faster than 2 minutes is a jump not running`() {
        assertTrue(ChaseCompare.plausible(1, 250_000))
        assertTrue(ChaseCompare.plausible(2, 240_000))
        assertFalse(ChaseCompare.plausible(1, 119_000))
        assertFalse(ChaseCompare.plausible(2, 200_000))
        assertFalse(ChaseCompare.plausible(0, 500_000))
    }

    @Test
    fun `no base cases - empty board - past the board - no time yet - not a distance board`() {
        assertNull(ChaseCompare.vsBest(fiveK(), 1, 300_000))
        assertNull(ChaseCompare.vsBest(fiveK(best), 6, 1_700_000), "km 6 is past a 5K board")
        assertNull(ChaseCompare.vsBest(fiveK(best), 0, 100_000))
        assertNull(ChaseCompare.vsBest(fiveK(best), 2, 0))
        assertNull(ChaseCompare.vsBest(fiveK(best).copy(targetM = null), 2, 580_000))
        assertNull(ChaseCompare.vsBest(fiveK().copy(kind = LiveBoardKind.cooper), 2, 580_000))
    }

    @Test
    fun `a half marathon board reads 21 km from its 21097 m distance`() {
        val half = LiveBoard(
            key = "be:21097", label = "Half", kind = LiveBoardKind.distance, targetM = 21_097.5,
            entries = listOf(LiveEntry("h", 0, fromStartSplitsMs = List(21) { (it + 1) * 330_000L }, finalMetric = 6_930_000.0)),
            pbSplitsMs = List(21) { (it + 1) * 330_000L },
        )
        assertEquals(21, ChaseCompare.boardKm(half))
        assertEquals(10_000L, ChaseCompare.vsBest(half, 19, 19 * 330_000L + 10_000)!!.deltaMs)
    }

    // ---- the policy ----

    private fun gap(deltaMs: Long, board: String = "be:5000") = ChaseCompare.Gap(deltaMs, board)

    private fun chase(furthest: Double? = null, goal: Double? = null, fired: List<JournalLine.CueFired> = emptyList()) =
        ChaseCoach(CoachChoice.chase, furthest, goal, fired)

    @Test
    fun `km 1 is never a gap line - a fast start is not news`() {
        assertNull(chase().atKm(1, gap(-20_000), "5K"))
    }

    @Test
    fun `ahead and behind wording with the board label and the spoken gap`() {
        assertEquals("10 seconds up on your best 5K.", chase().atKm(2, gap(-10_000), "5K")!!.text)
        assertEquals("12 seconds off your best 5K.", chase().atKm(2, gap(12_000), "5K")!!.text)
        assertEquals("1 minute 5 off your best 10K.", chase().atKm(7, gap(65_000), "10K")!!.text)
        assertEquals(ChaseKind.ahead, chase().atKm(2, gap(-10_000), "5K")!!.kind)
        assertEquals(ChaseKind.behind, chase().atKm(2, gap(10_000), "5K")!!.kind)
    }

    @Test
    fun `under 3 seconds is level and says nothing`() {
        assertNull(chase().atKm(2, gap(2_400), "5K"))
        assertNull(chase().atKm(2, gap(-2_400), "5K"))
        assertNotNull(chase().atKm(2, gap(3_000), "5K"))
    }

    @Test
    fun `no gap or no label - no line`() {
        assertNull(chase().atKm(3, null, "5K"))
        assertNull(chase().atKm(3, gap(-10_000), null))
    }

    @Test
    fun `a gap line every second km only - a km is offered once`() {
        val c = chase()
        val k2 = assertNotNull(c.atKm(2, gap(-10_000), "5K"))
        c.said(k2)
        assertNull(c.atKm(3, gap(-11_000), "5K"), "one km after a line")
        assertNull(c.atKm(3, gap(-11_000), "5K"), "same km again")
        assertNotNull(c.atKm(4, gap(-12_000), "5K"))
    }

    @Test
    fun `a line the budget dropped is not counted so the next km may speak`() {
        val c = chase()
        assertNotNull(c.atKm(2, gap(-10_000), "5K")) // offered, never said()
        assertNotNull(c.atKm(3, gap(-10_000), "5K"))
    }

    @Test
    fun `falling behind speaks out of turn as slipping and back ahead too`() {
        val c = chase()
        c.said(c.atKm(2, gap(-8_000), "5K")!!)
        val slip = assertNotNull(c.atKm(3, gap(6_000), "5K"))
        assertEquals(ChaseKind.slipping, slip.kind)
        assertEquals("Slipping, 6 seconds off your best 5K.", slip.text)
        c.said(slip)
        val back = assertNotNull(c.atKm(4, gap(-4_000), "5K"))
        assertEquals(ChaseKind.ahead, back.kind)
    }

    @Test
    fun `a level km in between does not hide a flip - the side is the last one seen`() {
        val c = chase()
        c.said(c.atKm(2, gap(-8_000), "5K")!!)
        assertNull(c.atKm(3, gap(1_000), "5K"), "level, not news")
        assertEquals(ChaseKind.slipping, c.atKm(4, gap(7_000), "5K")!!.kind)
    }

    @Test
    fun `a board switch at km 6 is a new base - ahead of the best 5K then behind the 10K is not slipping`() {
        val c = chase()
        c.said(c.atKm(4, gap(-8_000, "be:5000"), "5K")!!)
        c.atKm(5, gap(-9_000, "be:5000"), "5K")
        val km6 = assertNotNull(c.atKm(6, gap(8_000, "be:10000"), "10K"))
        assertEquals(ChaseKind.behind, km6.kind)
        assertEquals("8 seconds off your best 10K.", km6.text)
        // On the same board a drop still is a slip.
        c.said(km6)
        c.atKm(7, gap(-5_000, "be:10000"), "10K")
        assertEquals(ChaseKind.slipping, c.atKm(8, gap(6_000, "be:10000"), "10K")!!.kind)
    }

    @Test
    fun `a last 2 km line said bare does not use a gap slot`() {
        val c = chase(goal = 10_000.0)
        val bare = assertNotNull(c.atKm(8, null, null))
        c.said(bare)
        assertNotNull(c.atKm(9, gap(-9_000), "10K"), "the first gap line is still free")
    }

    @Test
    fun `at most 5 gap lines a run`() {
        val c = chase()
        var said = 0
        for (km in 2..30) {
            c.atKm(km, gap(if (km % 4 == 0) -9_000 else 9_000), "5K")?.let {
                c.said(it)
                said++
            }
        }
        assertEquals(ChaseCoach.MAX_GAP_LINES, said)
    }

    @Test
    fun `a restore keeps the cap and the spacing from the journaled chase lines`() {
        val fired = listOf(
            JournalLine.CueFired(0, 0, JournalLine.FiredKind.chase, "ahead", 2, 1),
            JournalLine.CueFired(0, 0, JournalLine.FiredKind.chase, "behind", 4, 1),
            JournalLine.CueFired(0, 0, JournalLine.FiredKind.compare, "be:5000", 5, 1),
        )
        val c = chase(fired = fired)
        assertNull(c.atKm(5, gap(9_000), "10K"), "one km after the km 4 line")
        assertNotNull(c.atKm(6, gap(9_000), "10K"))
    }

    // ---- furthest this month ----

    @Test
    fun `furthest run this month fires once at the first km past it`() {
        val c = chase(furthest = 8_400.0)
        assertNull(c.atKm(8, null, null), "8 km is not past 8.4")
        val f = assertNotNull(c.atKm(9, null, null))
        assertEquals(ChaseKind.furthest, f.kind)
        assertEquals("Furthest run this month.", f.text)
        c.said(f)
        assertNull(c.atKm(10, null, null))
    }

    @Test
    fun `a furthest line the budget dropped is offered again at the next km - and still true`() {
        val c = chase(furthest = 4_000.0)
        assertNotNull(c.atKm(5, null, null))
        assertEquals(ChaseKind.furthest, c.atKm(6, null, null)!!.kind)
    }

    @Test
    fun `no month base - no furthest line`() {
        assertNull(chase(furthest = null).atKm(9, null, null))
        assertNull(ChaseCoach.of(CoachChoice.chase, true, null, Double.NaN)!!.atKm(9, null, null))
    }

    @Test
    fun `furthest wins the km over a gap line`() {
        val c = chase(furthest = 4_500.0)
        assertEquals(ChaseKind.furthest, c.atKm(5, gap(-9_000), "5K")!!.kind)
    }

    // ---- last 2 km of a goal ----

    @Test
    fun `5K goal - 2 k to go at km 3 with the gap`() {
        val c = chase(goal = 5_000.0)
        assertNotEquals(ChaseKind.last2k, c.atKm(2, gap(-9_000), "5K")!!.kind)
        val l = assertNotNull(c.atKm(3, gap(-9_000), "5K"))
        assertEquals(ChaseKind.last2k, l.kind)
        assertEquals("2 k to go, 9 seconds up on your best 5K.", l.text)
        assertEquals("2 k to go.", l.shortText, "what is said if the gap would not fit the 16-word cue")
        c.said(l)
        assertNotEquals(ChaseKind.last2k, c.atKm(4, gap(-9_000), "5K")?.kind)
    }

    private fun assertNotEquals(a: Any?, b: Any?) = assertFalse(a == b, "expected different values, both $a")

    @Test
    fun `last 2 km without a base is just the distance to go`() {
        assertEquals("2 k to go.", chase(goal = 10_000.0).atKm(8, null, null)!!.text)
    }

    @Test
    fun `odd goal distances say the real distance to go`() {
        assertEquals("2.5 k to go.", chase(goal = 7_500.0).atKm(5, null, null)!!.text)
        assertEquals("2.1 k to go.", chase(goal = 21_098.0).atKm(19, null, null)!!.text)
        assertNull(chase(goal = 21_098.0).atKm(18, null, null), "3.1 km out")
        assertEquals("2 k to go.", chase(goal = 4_000.0).atKm(2, null, null)!!.text)
        assertNull(chase(goal = 3_000.0).atKm(1, null, null), "a 3 km goal has no last 2 km")
    }

    @Test
    fun `steady says only the distance to go on a goal and never a gap`() {
        val s = ChaseCoach(CoachChoice.steady, 3_000.0, 5_000.0)
        assertNull(s.atKm(2, gap(-20_000), "5K"))
        val toGo = assertNotNull(s.atKm(3, gap(-20_000), "5K"))
        assertEquals("2 k to go.", toGo.text)
        s.said(toGo)
        assertNull(s.atKm(4, gap(-20_000), "5K"))
        assertNull(ChaseCoach(CoachChoice.steady, 3_000.0, null).atKm(4, gap(20_000), "5K"), "a free run: silence")
    }

    // ---- wired into the live coach ----

    private fun ctx(choice: String?, vararg boards: LiveBoard, furthest: Double? = null, muted: Boolean = false) = LiveContext(
        boards = boards.toList(), coachingMuted = muted, builtAtMs = 0, engineVersion = 1,
        coachChoice = choice, monthFurthestM = furthest,
    )

    private fun cross(coach: LiveCoach, km: Int, atMs: Long) =
        coach.onTick(atMs - 500, km * 1_000.0 - 2.0, atMs + 500, km * 1_000.0 + 2.0) { it }

    /** Every km from 1 to [upTo] at [perKmMs] each (a real run crosses them in turn); the last km's cue. */
    private fun walk(coach: LiveCoach, upTo: Int, perKmMs: Long): LiveCoach.KmCue? {
        var last: LiveCoach.KmCue? = null
        for (km in 1..upTo) last = cross(coach, km, km * perKmMs)
        return last
    }

    @Test
    fun `free run with chase - the place line is the one line for the km - no second gap vs the best`() {
        // 11-Dec: one line a km, naming the next place, never a second "best" figure.
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.free, null)
        assertNull(cross(coach, 1, 300_000)!!.chase, "km 1")
        val k = assertNotNull(cross(coach, 2, 570_000))
        assertEquals("2 k, 9 minutes 30, pace 4:30.", k.base)
        assertNull(k.chase, "the place line speaks for the km")
        assertTrue(k.fire!!.speak)
        assertTrue(k.fire!!.overlay)
        assertTrue(k.fire!!.text.startsWith("10 seconds up on your best"), k.fire!!.text)
    }

    @Test
    fun `free run with no choice - exactly as before`() {
        val coach = LiveCoach(ctx(null, fiveK(best, slower)), RunMode.free, null)
        val k = assertNotNull(cross(coach, 3, 875_000))
        assertNull(k.chase)
        assertTrue(k.fire!!.speak)
        assertTrue(k.fire!!.overlay)
        assertNull(coach.coachChoice)
    }

    @Test
    fun `steady free run - no chase line`() {
        val coach = LiveCoach(ctx("steady", fiveK(best)), RunMode.free, null)
        for (km in 1..4) assertNull(cross(coach, km, km * 280_000L)!!.chase)
        assertEquals(CoachChoice.steady, coach.coachChoice)
    }

    @Test
    fun `muted tips - no chase line`() {
        val coach = LiveCoach(ctx("chase", fiveK(best), muted = true), RunMode.free, null)
        assertNull(walk(coach, 2, 285_000)!!.chase)
    }

    @Test
    fun `km splits off - no chase line because there is no km line to ride`() {
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.free, null)
        coach.kmSplits = false
        assertNull(walk(coach, 2, 285_000)?.chase)
    }

    @Test
    fun `chase on a laps run is off - only Free and goal runs are asked`() {
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.laps, null)
        assertNull(coach.coachChoice)
    }

    @Test
    fun `an unknown choice from a newer build is no choice`() {
        val coach = LiveCoach(ctx("sprint", fiveK(best, slower)), RunMode.free, null)
        assertNull(coach.coachChoice)
        assertTrue(cross(coach, 3, 875_000)!!.fire!!.speak)
    }

    @Test
    fun `km 6 to 10 read the 10K board`() {
        val tenK = LiveBoard(
            "be:10000", "10K", LiveBoardKind.distance, 10_000.0,
            listOf(LiveEntry("t", 0, fromStartSplitsMs = List(10) { (it + 1) * 300_000L }, finalMetric = 3_000_000.0)),
            pbSplitsMs = List(10) { (it + 1) * 300_000L },
        )
        val coach = LiveCoach(ctx("chase", fiveK(best), tenK), RunMode.free, null)
        walk(coach, 5, 290_000) // level with the best 5K all the way: nothing to say
        val k6 = cross(coach, 6, 1_830_000)!!
        assertEquals("be:10000", k6.fire!!.key)
        assertTrue(k6.fire!!.text.startsWith("30 seconds off your best"), k6.fire!!.text)
        assertNull(k6.chase, "one line a km")
    }

    @Test
    fun `goal run with chase - the goal km place line speaks and the chase keeps only the distance to go`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.intervals, spec)
        val fire = assertNotNull(coach.atCue(CueKind.projection, 2, 1.0, Phase.work, 0, 570_000, null))
        assertTrue(fire.speak)
        assertTrue(fire.overlay)
        assertNull(coach.chaseAtCue(CueKind.projection, 2, 570_000), "no gap vs the best on top of the place line")
        val km3 = assertNotNull(coach.atCue(CueKind.projection, 3, 1.0, Phase.work, 0, 850_000, null))
        val toGo = assertNotNull(coach.chaseAtCue(CueKind.projection, 3, 850_000))
        assertTrue(toGo.text.startsWith("2 k to go. Ahead of your best."), toGo.text)
        assertEquals("2 k to go.", toGo.shortText)
        // The whole cue fits the 16 words with the km, so the place line is not cut back to the bare line.
        val fitted = ChaseFit.fit(km3.base, toGo)
        assertEquals(toGo.text, fitted.chase)
        assertTrue(CueComposer.words(fitted.base) + CueComposer.words(fitted.chase) <= CueComposer.MAX_WORDS)
    }

    @Test
    fun `goal run with chase - a long place line is re-worded to fit beside 2 k to go`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        // Seven past runs: the full place line (both neighbours and a pace) is too long beside "3 k. 2 k to go.".
        val seven = LiveBoard(
            key = "be:5000", label = "5K", kind = LiveBoardKind.distance, targetM = 5_000.0,
            entries = (0 until 7).map { i -> List(5) { k -> (k + 1) * (280_000L + i * 4_000L) } }.mapIndexed { i, s -> LiveEntry("r$i", 0, fromStartSplitsMs = s, finalMetric = s.last().toDouble()) },
        )
        val coach = LiveCoach(ctx("chase", seven), RunMode.intervals, spec)
        // 3rd at km 2, 4th at km 3: "Down to 4th." with both averages is the longest line.
        assertNotNull(coach.atCue(CueKind.projection, 2, 1.0, Phase.work, 0, 575_000, null))
        val km3 = assertNotNull(coach.atCue(CueKind.projection, 3, 1.0, Phase.work, 0, 870_000, null))
        assertTrue(CueComposer.words(km3.text) > 10, km3.text)
        val toGo = assertNotNull(coach.chaseAtCue(CueKind.projection, 3, 870_000))
        val fitted = ChaseFit.fit(km3.base, toGo)
        assertEquals(toGo.text, fitted.chase, "fits whole, never the bare line")
        assertTrue(fitted.chase.startsWith("2 k to go. Down to 4th."), fitted.chase)
        assertTrue(CueComposer.words(fitted.base) + CueComposer.words(fitted.chase) <= CueComposer.MAX_WORDS)
    }

    @Test
    fun `goal run - a GPS jump that brings a km early says no gap`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.intervals, spec)
        // km 1 and 2 at running pace: km 2 is 10 s up on the best.
        coach.chaseAtCue(CueKind.projection, 1, 290_000)
        assertEquals("10 seconds up on your best 5K.", coach.chaseAtCue(CueKind.projection, 2, 570_000)!!.text)
        // A jump pushes km 3 in 40 s after km 2: it would read "up on your best" by minutes. Only the distance to go.
        assertEquals("2 k to go.", coach.chaseAtCue(CueKind.projection, 3, 610_000)!!.text)
        // The jump spills into km 4 (read against the wrong km 3): only the distance to go.
        assertEquals("1 k to go.", coach.chaseAtCue(CueKind.projection, 4, 880_000)!!.text)
        // Back on pace, km 5 says a gap again.
        assertTrue(coach.chaseAtCue(CueKind.projection, 5, 1_170_000)!!.text.contains(" up on your best 5K"))
    }

    @Test
    fun `free run - a km in 3 minutes 20 for a 4 50 runner is a jump too - relative guard`() {
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.free, null)
        walk(coach, 1, 290_000)
        // 200 s is over the 2:00 floor but under 0.8 x 290 s.
        assertNull(cross(coach, 2, 290_000 + 200_000)?.chase)
    }

    @Test
    fun `free run on a board with past runs - no place line at a jumped km or the km it spills into`() {
        val coach = LiveCoach(ctx("chase", fiveK(best, slower)), RunMode.free, null)
        walk(coach, 1, 290_000)
        val k2 = cross(coach, 2, 350_000)
        assertTrue(k2?.fire == null || !k2.fire!!.speak, "km 2 in 60 s: a jump")
        assertNull(k2?.chase)
        val k3 = cross(coach, 3, 640_000)
        assertTrue(k3?.fire == null || !k3.fire!!.speak, "km 3 is read against a wrong km 2")
        assertNull(k3?.chase)
        val k4 = assertNotNull(cross(coach, 4, 930_000))
        assertTrue(k4.fire!!.speak, "km 4 is clean again: the place line speaks")
    }

    @Test
    fun `goal run on a board with past runs - no place line at a jumped km or the km it spills into`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val coach = LiveCoach(ctx("chase", fiveK(best, slower)), RunMode.intervals, spec)
        fun km(k: Int, ms: Long) = coach.atCue(CueKind.projection, k, 1.0, Phase.work, 0, ms, null)
        assertNotNull(km(1, 290_000))
        assertNull(km(2, 350_000), "a jump")
        assertNull(km(3, 640_000), "spill")
        assertTrue(assertNotNull(km(4, 930_000)).speak)
    }

    @Test
    fun `free run - the km after a jump is skipped too - the jump spills into it`() {
        // A board with the PB's splits but no runs to place against: the chase line itself speaks.
        val pbOnly = LiveBoard("be:5000", "5K", LiveBoardKind.distance, 5_000.0, emptyList(), pbSplitsMs = even(290_000))
        val coach = LiveCoach(ctx("chase", pbOnly), RunMode.free, null)
        walk(coach, 1, 290_000)
        assertNull(cross(coach, 2, 350_000)?.chase, "km 2 in 60 s: a jump")
        assertNull(cross(coach, 3, 640_000)?.chase, "km 3 at a normal 290 s is read against a wrong km 2")
        assertNotNull(cross(coach, 4, 930_000)?.chase, "km 4 is clean again")
    }

    @Test
    fun `goal run - the km after a jump is skipped and the one after speaks`() {
        val spec = SessionSpec.goalDistance(8_000, "8 km")
        val coach = LiveCoach(ctx("chase", LiveBoard("goal:d8000", "8 km", LiveBoardKind.distance, 8_000.0, emptyList(), pbSplitsMs = List(10) { (it + 1) * 290_000L }, pbSplitsLabel = "10K")), RunMode.intervals, spec)
        coach.chaseAtCue(CueKind.projection, 1, 290_000)
        assertNull(coach.chaseAtCue(CueKind.projection, 2, 350_000), "km 2 in 60 s: a jump, nothing to say")
        assertNull(coach.chaseAtCue(CueKind.projection, 3, 640_000), "spill")
        assertTrue(coach.chaseAtCue(CueKind.projection, 4, 930_000)!!.text.contains(" up on your "))
    }

    @Test
    fun `a 10 k goal - the 75 percent line does not silence the chase at km 8 and 9`() {
        val spec = SessionSpec.goalDistance(10_000, "10K")
        val board = LiveBoard(
            key = "be:10000", label = "10K", kind = LiveBoardKind.distance, targetM = 10_000.0,
            entries = listOf(LiveEntry("best", 0, fromStartSplitsMs = List(10) { (it + 1) * 300_000L }, finalMetric = 3_000_000.0)),
            pbSplitsMs = List(10) { (it + 1) * 300_000L },
        )
        val coach = LiveCoach(ctx("chase", board), RunMode.intervals, spec)
        // 10 s a km up on the best through km 7, each line said (so the gap lines are spaced as on a run).
        for (km in 1..7) coach.chaseAtCue(CueKind.projection, km, km * 290_000L)?.let { coach.chaseSaid(it) }
        // The 75% line at 7.5 km is not a km: no chase line, and the jump guard does not move.
        assertNull(coach.chaseAtCue(CueKind.projection, app.runsolo.core.record.CueScheduler.QUARTER_INDEX, 2_175_000))
        // Nor a goal-km compare (LiveCoach ignores the index too, not just the session).
        assertNull(coach.atCue(CueKind.projection, app.runsolo.core.record.CueScheduler.QUARTER_INDEX, 7_500.0, Phase.work, 0, 2_175_000, null))
        val km8 = assertNotNull(coach.chaseAtCue(CueKind.projection, 8, 2_320_000))
        assertTrue(km8.text.startsWith("2 k to go, ") && km8.text.contains(" up on your "), km8.text)
        coach.chaseSaid(km8)
        // Km 9 is slow: behind now, a flip, and it is still trusted.
        val km9 = assertNotNull(coach.chaseAtCue(CueKind.projection, 9, 2_720_000))
        assertTrue(km9.text.startsWith("Slipping, ") && km9.text.contains(" off your "), km9.text)
    }

    // ---- a custom goal races the nearest standard PB pro-rata ----

    @Test
    fun `an 8 km goal races the 10K PB km splits and says 10K pace`() {
        // Real shape: the 10K PB window at 5:00/km; the goal board is goal:d8000 and carries those splits, labelled.
        val spec = SessionSpec.goalDistance(8_000, "8 km")
        val board = LiveBoard(
            key = "goal:d8000", label = "8 km", kind = LiveBoardKind.distance, targetM = 8_000.0,
            entries = emptyList(), // production: no 8 km goal was ever reached
            pbSplitsMs = List(10) { (it + 1) * 300_000L },
            pbSplitsLabel = "10K",
        )
        val coach = LiveCoach(ctx("chase", board), RunMode.intervals, spec)
        coach.chaseAtCue(CueKind.projection, 1, 300_000)
        assertEquals("10 seconds up on your 10K pace.", coach.chaseAtCue(CueKind.projection, 2, 590_000)!!.text)
        // 2 km to go on an 8 km goal is km 6.
        coach.chaseAtCue(CueKind.projection, 3, 890_000)
        coach.chaseAtCue(CueKind.projection, 4, 1_190_000)
        coach.chaseAtCue(CueKind.projection, 5, 1_490_000)
        assertEquals("2 k to go, 20 seconds up on your 10K pace.", coach.chaseAtCue(CueKind.projection, 6, 1_780_000)!!.text)
    }

    @Test
    fun `proxy wording is pace and never a best 8 km`() {
        val g = ChaseCompare.Gap(12_000, "goal:d8000", proxy = true)
        assertEquals("12 seconds off your 10K pace.", chase().atKm(2, g, "10K")!!.text)
        assertEquals("10 seconds up on your best 5K.", chase().atKm(2, gap(-10_000), "5K")!!.text)
    }

    @Test
    fun `a goal past the splits the proxy has says nothing`() {
        // A 12 km goal with a 10K proxy would read past km 10: no gap.
        val board = fiveK().copy(key = "goal:d12000", targetM = 12_000.0, pbSplitsMs = List(10) { (it + 1) * 300_000L }, pbSplitsLabel = "10K")
        assertNull(ChaseCompare.vsBest(board, 11, 3_400_000))
    }

    @Test
    fun `free run - a km in under 2 minutes after a jump says no gap`() {
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.free, null)
        walk(coach, 1, 290_000)
        val k = cross(coach, 2, 290_000 + 60_000) // km 2 only 60 s after km 1
        assertNull(k?.chase)
    }

    @Test
    fun `goal chase line needs the km projection cue`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.intervals, spec)
        assertNull(coach.chaseAtCue(CueKind.minuteMark, 2, 570_000))
        assertNull(coach.chaseAtCue(CueKind.projection, null, 570_000))
    }

    @Test
    fun `a goal with no earlier run still says 2 k to go`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val coach = LiveCoach(ctx("chase"), RunMode.intervals, spec)
        assertEquals("2 k to go.", coach.chaseAtCue(CueKind.projection, 3, 850_000)!!.text)
    }

    @Test
    fun `a chase line already journaled is not repeated after a restore`() {
        val fired = listOf(JournalLine.CueFired(0, 0, JournalLine.FiredKind.chase, "furthest", 9, 1))
        assertNull(ChaseCoach(CoachChoice.chase, 8_400.0, null, fired).atKm(10, null, null))
    }

    @Test
    fun `a GPS jump past several kms in one tick says no gap`() {
        val coach = LiveCoach(ctx("chase", fiveK(best)), RunMode.free, null)
        walk(coach, 1, 290_000)
        // km 2 and 3 crossed in one tick (a leap in the distance): the crossing time is interpolated, so no cue.
        val k = coach.onTick(300_000, 1_050.0, 700_000, 3_050.0) { it }
        assertNull(k?.chase)
    }
    // ---- the facts the prompt rules read ----

    @Test
    fun `a Free km leaves the gap facts once - chase has the gap and steady has none`() {
        val chase = LiveCoach(ctx("chase", fiveK(best)), RunMode.free, null)
        walk(chase, 1, 290_000)
        chase.takeKmFacts()
        cross(chase, 2, 570_000)
        val f = assertNotNull(chase.takeKmFacts())
        assertEquals(2, f.km)
        assertEquals(-10_000L, f.gapMs)
        assertEquals("5K", f.label)
        assertTrue(f.chase)
        assertNull(f.goalDistanceM)
        assertNull(chase.takeKmFacts(), "handed over once")
        val steady = LiveCoach(ctx("steady", fiveK(best)), RunMode.free, null)
        walk(steady, 1, 290_000)
        cross(steady, 2, 570_000)
        val s = assertNotNull(steady.takeKmFacts())
        assertNull(s.gapMs)
        assertFalse(s.chase)
        // No choice, or a jump: no facts or no gap.
        val none = LiveCoach(ctx(null, fiveK(best)), RunMode.free, null)
        walk(none, 2, 290_000)
        assertNull(none.takeKmFacts())
    }

    @Test
    fun `a goal km leaves the goal distance and how far behind the target`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val context = ctx("chase", fiveK(best)).copy(target = app.runsolo.core.model.LiveTarget(5_000.0, 1_400_000, false))
        val coach = LiveCoach(context, RunMode.intervals, spec)
        // Km 3 at 14:40: the even split of 23:20 is 14:00, so 40 s behind the target (and 10 s off the PB window).
        coach.chaseAtCue(CueKind.projection, 3, 880_000)
        val f = assertNotNull(coach.takeKmFacts())
        assertEquals(5_000.0, f.goalDistanceM)
        assertEquals(40_000L, f.behindTargetMs)
        assertEquals(10_000L, f.gapMs)
    }

    @Test
    fun `a jump leaves no gap and no behind in the facts`() {
        val spec = SessionSpec.goalDistance(5_000, "5K")
        val context = ctx("chase", fiveK(best)).copy(target = app.runsolo.core.model.LiveTarget(5_000.0, 1_400_000, false))
        val coach = LiveCoach(context, RunMode.intervals, spec)
        coach.chaseAtCue(CueKind.projection, 1, 290_000)
        coach.takeKmFacts()
        coach.chaseAtCue(CueKind.projection, 2, 330_000) // km 2 in 40 s
        val f = assertNotNull(coach.takeKmFacts())
        assertNull(f.gapMs)
        assertNull(f.behindTargetMs)
    }
}
