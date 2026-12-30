package app.runsolo.core.live

import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveBoardKind
import app.runsolo.core.model.LiveEntry
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

/** Places and pace between the km marks (30-Dec). All runs here are made up. */
class PlaceWatchTest {
    private fun board(vararg perKm: Long) = LiveBoard(
        key = "be:5000", label = "5K", kind = LiveBoardKind.distance, targetM = 5_000.0,
        entries = perKm.mapIndexed { i, p -> LiveEntry("r$i", 0, fromStartSplitsMs = List(5) { (it + 1) * p }, finalMetric = 5.0 * p) },
    )

    /** Runs [legs] (metres to pace, s/km) one tick a second; every event with the distance it came at. */
    private fun run(w: PlaceWatch, vararg legs: Pair<Double, Double>): List<Pair<Double, PlaceWatch.Event>> {
        val out = ArrayList<Pair<Double, PlaceWatch.Event>>()
        var d = 0.0
        var ms = 0L
        for ((to, pace) in legs) while (d < to) {
            d += 1_000 / pace
            ms += 1_000
            w.tick(d, ms)?.let { out.add(d to it) }
        }
        return out
    }

    @Test
    fun `two places lost inside one km are two calls`() {
        // Past runs at 5:20 and 5:25 a km; 5:00 for 3 km, then a walk.
        val e = run(PlaceWatch(board(320_000, 325_000)), 3_000.0 to 300.0, 4_000.0 to 600.0)
        val changes = e.filter { it.second.kind == PlaceWatch.Kind.change }
        assertEquals(listOf(1 to 2, 2 to 3), changes.map { it.second.from to it.second.state.rank })
        assertTrue(changes.all { it.first in 3_100.0..3_500.0 }, "between the marks: ${changes.map { it.first }}")
        assertTrue(LiveWords.placeEvent(changes[0].second).startsWith("Down to 2nd. "))
        assertTrue(LiveWords.placeEvent(changes[1].second).startsWith("Down to 3rd. "))
    }

    @Test
    fun `being caught is warned before the pass`() {
        val e = run(PlaceWatch(board(320_000)), 3_000.0 to 300.0, 4_900.0 to 360.0)
        assertEquals(listOf(PlaceWatch.Kind.caught, PlaceWatch.Kind.change), e.map { it.second.kind })
        assertTrue(LiveWords.placeEvent(e[0].second).startsWith("Your best is "), LiveWords.placeEvent(e[0].second))
    }

    @Test
    fun `a slow catch is warned too`() {
        // The past run closes 20 s a km.
        val e = run(PlaceWatch(board(350_000)), 2_000.0 to 335.0, 4_900.0 to 370.0)
        assertEquals(listOf(PlaceWatch.Kind.caught, PlaceWatch.Kind.change), e.map { it.second.kind })
    }

    @Test
    fun `metres that come late after weak GPS are not a jump`() {
        val w = PlaceWatch(board(340_000))
        for (i in 1..400) w.tick(i * 1_000 / 300.0, i * 1_000L)
        // 40 seconds with no metres (not ticked), then all of them at once.
        assertNull(w.tick(440 * 1_000 / 300.0, 440_000))
        assertEquals(1, assertNotNull(w.state).rank)
    }

    @Test
    fun `catching and passing`() {
        val e = run(PlaceWatch(board(320_000, 325_000)), 2_000.0 to 335.0, 5_000.0 to 295.0)
        assertTrue(e.any { it.second.kind == PlaceWatch.Kind.catching })
        val up = e.filter { it.second.kind == PlaceWatch.Kind.change }
        assertEquals(listOf(2, 1), up.map { it.second.state.rank })
        assertTrue(LiveWords.placeEvent(up[0].second).startsWith("Up to 2nd. "))
    }

    @Test
    fun `an even run level with a past run does not chatter`() {
        val w = PlaceWatch(board(300_000))
        var n = 0
        for (i in 1..1_490) {
            // Two seconds either side of the past run, over and over.
            val wobble = if (i / 4 % 2 == 0) 2_000L else -2_000L
            if (w.tick(i * 1_000 / 300.0, i * 1_000L + wobble) != null) n++
        }
        assertEquals(0, n)
    }

    @Test
    fun `a GPS jump is not a pass`() {
        val w = PlaceWatch(board(290_000))
        for (i in 1..400) w.tick(i * 1_000 / 300.0, i * 1_000L)
        val before = assertNotNull(w.state).rank
        val jump = 400 * 1_000 / 300.0 + 400
        assertNull(w.tick(jump, 401_000))
        for (i in 1..29) assertNull(w.tick(jump + i * 1_000 / 300.0, 401_000L + i * 1_000))
        assertEquals(2, before)
    }

    @Test
    fun `no calls in the first 500 metres`() {
        val w = PlaceWatch(board(300_000))
        for (i in 1..140) w.tick(i * 1_000 / 300.0, i * 1_000L)
        assertNull(w.state)
    }

    @Test
    fun `every between-mark line is short`() {
        for (kind in PlaceWatch.Kind.entries) for (of in listOf(2, 9)) {
            val s = PlaceWatch.State(if (of == 2) 1 else 5, of, 69_000, 69_000)
            val line = LiveWords.placeEvent(PlaceWatch.Event(kind, 4, s, 650.0))
            assertTrue(CueComposer.words(line) <= CueComposer.MAX_WORDS, "${CueComposer.words(line)}: $line")
        }
    }

    @Test
    fun `slowing down is said once and not again`() {
        val p = PaceShift()
        val said = ArrayList<String>()
        var d = 0.0
        var ms = 0L
        p.told(300_000)
        while (d < 5_000) {
            d += if (d < 3_200) 1_000 / 300.0 else 1_000 / 420.0
            ms += 1_000
            p.tick(d, ms, quiet = true)?.let { said.add(it) }
        }
        assertTrue(said.size in 1..2 && said.all { it.startsWith("Slowed to ") }, "$said")
        assertTrue(CueComposer.words(said.first()) <= CueComposer.MAX_WORDS)
    }

    @Test
    fun `an even pace says nothing`() {
        val p = PaceShift()
        p.told(300_000)
        for (i in 1..1_400) assertNull(p.tick(i * 1_000 / 305.0, i * 1_000L, quiet = true))
    }
}
