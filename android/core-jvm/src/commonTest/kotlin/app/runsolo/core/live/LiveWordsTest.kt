package app.runsolo.core.live

import app.runsolo.core.model.CueKind
import app.runsolo.core.model.CueProfile
import app.runsolo.core.model.Phase
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.record.CueWords
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** WARN-2: every compare, with the longest numbers, fits the cue it rides on in 16 words; no em dashes. */
class LiveWordsTest {
    private fun r(kind: CompareKind, rank: Int, of: Int, index: Int = 40, label: String = "10K", deltaMs: Long? = null, deltaSec: Double? = null, deltaVo2: Double? = null, value: Double? = null, place: PlaceFacts? = null) =
        CompareResult("k", label, kind, index, rank, of, deltaMs, deltaSec, deltaVo2, value, place)

    /** The place line's facts: gaps and paces in seconds (a pace of 0 = none). */
    private fun pf(up: Int? = null, upPace: Int = 0, down: Int? = null, downPace: Int = 0, avg: Int = 310) = PlaceFacts(
        upGapMs = up?.let { it * 1_000L }, upPaceMs = upPace.takeIf { it > 0 }?.let { it * 1_000L },
        downGapMs = down?.let { it * 1_000L }, downPaceMs = downPace.takeIf { it > 0 }?.let { it * 1_000L }, avgPaceMs = avg * 1_000L,
    )

    /** What a km leaves the compare: the place line picks the longest wording that fits. */
    private fun roomAfter(base: String) = CueComposer.MAX_WORDS - CueComposer.words(base)

    /** The longest base cue each kind can ride on. */
    private val longestBase = mapOf(
        CompareKind.distance to LiveWords.kmSplit(10, 7_199_000, 599_000),
        CompareKind.intervals to CueWords.text(CueKind.phaseEnd, null, SessionSpec.norwegian4x4(), Phase.cooldown, 4, null)!!,
        CompareKind.cooper to CooperProjection.cue(11, 9_999.0),
        CompareKind.target to CueWords.text(CueKind.projection, 7_199_000.0, SessionSpec.norwegian4x4().copy(cueProfile = CueProfile.standard), Phase.work, 1, 0, 9)!!,
    )

    private val longest = listOf(
        r(CompareKind.distance, 20, 21, deltaMs = 999_000, place = pf(up = 999, upPace = 599, down = 999, downPace = 599, avg = 599)),
        r(CompareKind.distance, 1, 21, deltaMs = -999_000, place = pf(down = 999, downPace = 599)),
        r(CompareKind.distance, 21, 21, deltaMs = 999_000, place = pf(up = 999, upPace = 120, avg = 599)),
        r(CompareKind.distance, 2, 2, deltaMs = 999_000, place = pf(up = 999, upPace = 599, avg = 599)),
        r(CompareKind.distance, 1, 2, deltaMs = -999_000, place = pf(down = 999, downPace = 599)),
        r(CompareKind.intervals, 20, 21, deltaSec = 9.0), r(CompareKind.intervals, 1, 21, deltaSec = -9.0), r(CompareKind.intervals, 1, 2, deltaSec = 9.0),
        r(CompareKind.cooper, 20, 21, deltaVo2 = -30.0), r(CompareKind.cooper, 1, 2, deltaVo2 = -30.0), r(CompareKind.cooper, 2, 21, deltaVo2 = -1.0),
        r(CompareKind.target, 1, 1, label = "predicted", deltaMs = 999_000, value = 7_199_000.0),
    )

    @Test
    fun `every compare template fits its longest cue in 16 words`() {
        for (c in longest) {
            val base = longestBase.getValue(c.kind)
            val words = LiveWords.compare(c, room = roomAfter(base))
            val composed = CueComposer.compose(base, words)
            assertTrue(composed.compareSpoken, "dropped: $base + $words")
            assertTrue(CueComposer.words(composed.text) <= CueComposer.MAX_WORDS, "${CueComposer.words(composed.text)} words: ${composed.text}")
            assertFalse(composed.text!!.contains('—'), composed.text!!)
        }
        assertEquals(7, CueComposer.words(LiveWords.kmSplit(10, 7_199_000, 599_000)), "the longest km split")
    }

    @Test
    fun `the plan's copy`() {
        // 11-Dec place line: the next place up and the pace that takes it; the place behind when it fits.
        val split = LiveWords.kmSplit(3, 920_000, 307_000)
        val second = r(CompareKind.distance, 2, 7, label = "5K", deltaMs = 6_000, place = pf(up = 6, upPace = 302, down = 4, downPace = 318, avg = 307))
        assertEquals("3 k, 15 minutes 20, pace 5:07. 2nd. 6 seconds off 1st, 5:02 takes it.", CueComposer.compose(split, LiveWords.compare(second, room = roomAfter(split))).text)
        assertEquals("2nd. 6 seconds off 1st, 5:02 takes it. 4 seconds clear of 3rd.", LiveWords.compare(second, room = roomAfter("3 k.")))
        assertEquals("1st. 9 seconds clear of 2nd, 5:20 holds it.", LiveWords.compare(r(CompareKind.distance, 1, 7, label = "5K", deltaMs = -9_000, place = pf(down = 9, downPace = 320))))
        // One past run: "your best", never "1st" or "2nd".
        assertEquals("12 seconds off your best, 5:00 takes it.", LiveWords.compare(r(CompareKind.distance, 2, 2, label = "5K", deltaMs = 12_000, place = pf(up = 12, upPace = 300, avg = 305))))
        assertEquals("12 seconds up on your best, 5:10 holds it.", LiveWords.compare(r(CompareKind.distance, 1, 2, label = "5K", deltaMs = -12_000, place = pf(down = 12, downPace = 310))))
        assertEquals("Level with your best.", LiveWords.compare(r(CompareKind.distance, 1, 2, deltaMs = 0, place = pf(down = 0))))
        // Taking 2nd needs 30 s a km quicker than the run so far: not offered; the place behind instead.
        val far = r(CompareKind.distance, 3, 7, deltaMs = 60_000, place = pf(up = 20, upPace = 280, down = 5, downPace = 330, avg = 310))
        assertEquals("3rd. 5 seconds clear of 4th, 5:30 holds it.", LiveWords.compare(far))
        // Easing off: never a pace to go faster, even a realistic one.
        val near = r(CompareKind.distance, 3, 7, deltaMs = 60_000, place = pf(up = 20, upPace = 305, down = 5, downPace = 330, avg = 310))
        assertEquals("3rd. 20 seconds off 2nd, 5:05 takes it. 5 seconds clear of 4th.", LiveWords.compare(near))
        assertEquals("3rd. 5 seconds clear of 4th, 5:30 holds it.", LiveWords.compare(near, push = false))
        // Last, out of reach: the place and the gap, no pace.
        assertEquals("7th. 1 minute off 6th.", LiveWords.compare(r(CompareKind.distance, 7, 7, deltaMs = 90_000, place = pf(up = 60, upPace = 250, avg = 310))))
        // A thin line of the board left (the last km of a 5K): no pace, the place stands.
        assertEquals("2nd. 3 seconds off 1st.", LiveWords.compare(r(CompareKind.distance, 2, 3, deltaMs = 3_000, place = pf(up = 3))))
        assertEquals("6 minutes. Heading for about 2.78km. VO2 about 51. 2nd of 4 so far.", CueComposer.compose(CooperProjection.cue(6, 2_780.0), LiveWords.compare(r(CompareKind.cooper, 2, 4, deltaVo2 = -1.0))).text)
        assertEquals("On pace for 24:12. 8 seconds up on your predicted 24:30.", CueComposer.compose("On pace for 24:12", LiveWords.compare(r(CompareKind.target, 1, 1, label = "predicted", deltaMs = -8_000, value = 1_470_000.0))).text)
        assertEquals("Recover. Best start to this session you've had.", CueComposer.compose("Recover", LiveWords.compare(r(CompareKind.intervals, 1, 5, index = 3, deltaSec = -2.0))).text)
        // #79 review: a minute or more is said in minutes and seconds, and still fits the km split.
        val split5 = LiveWords.kmSplit(5, 1_757_000, 362_000)
        assertEquals(
            "5 k, 29 minutes 17, pace 6:02. 11th. 2 minutes 17 off 10th.",
            CueComposer.compose(split5, LiveWords.compare(r(CompareKind.distance, 11, 12, deltaMs = 137_000, place = pf(up = 137, upPace = 330, avg = 351)), room = roomAfter(split5))).text,
        )
        assertEquals("1st. 1 minute 5 clear of 2nd.", LiveWords.compare(r(CompareKind.distance, 1, 21, deltaMs = -65_000, place = pf(down = 65))))
    }

    @Test
    fun `budget - the compare outranks the nudge an extra that does not fit is dropped never queued`() {
        val base = "one two three four five six seven eight"
        val fits = CueComposer.compose(base, "a b c d e f", "x y z")
        assertTrue(fits.compareSpoken)
        assertFalse(fits.nudgeSpoken, "8 + 6 + 3 > 16: the nudge goes")
        assertEquals("$base. a b c d e f", fits.text)
        val over = CueComposer.compose(base, "a b c d e f g h i", "x y")
        assertFalse(over.compareSpoken)
        assertTrue(over.nudgeSpoken)
        assertEquals(base, CueComposer.compose(base, null, null).text)
    }

    @Test
    fun `a km line is composed as beats - distance time pace then the place`() {
        val c = CueComposer.compose("3 k, 15 minutes 20, pace 5:07.", "2nd, 4 seconds behind.")
        assertEquals(listOf("3 k, 15 minutes 20, pace 5:07.", "2nd, 4 seconds behind."), c.beats)
        assertEquals("3 k, 15 minutes 20, pace 5:07. 2nd, 4 seconds behind.", c.text)
        assertEquals(c.text, c.beats.joinToString(" "), "the beats are the text, point for point")
    }

    @Test
    fun `a compare that does not fit is not a beat and a null base is no empty beat`() {
        val long = "one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen sixteen"
        assertEquals(listOf("3 k."), CueComposer.compose("3 k.", long).beats)
        assertEquals(listOf("2nd."), CueComposer.compose(null, "2nd.").beats)
        assertEquals(emptyList(), CueComposer.compose(null, null).beats)
        assertEquals(listOf("3 k.", "2nd.", "Easy."), CueComposer.compose("3 k.", "2nd.", "Easy.").beats)
    }
}
