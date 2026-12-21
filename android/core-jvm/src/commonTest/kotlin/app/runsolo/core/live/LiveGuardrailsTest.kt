package app.runsolo.core.live

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue

class LiveGuardrailsTest {
    private fun on(plannedKind: String? = null, plannedMinutes: Int? = null) =
        VoiceCoach.Config(full = true, recoveryGuardrail = true, plannedKind = plannedKind, plannedMinutes = plannedMinutes)

    private fun input(
        t: Long = 60_000L,
        activeMs: Long = 60_000L,
        hr: Double? = 140.0,
        coachable: Boolean = true,
        stretch: Boolean = true,
        msToPhaseEnd: Long? = null,
        quiet: Boolean = true,
    ) = LiveGuardrails.Input(t, activeMs, hr, coachable, stretch, msToPhaseEnd, quiet)

    // ---- truth table: fires / does not fire ----

    @Test
    fun `fires once near the start when everything holds`() {
        val g = LiveGuardrails(on())
        val line = g.next(input())
        assertNotNull(line)
        assertEquals(LiveGuardrails.Kind.recovery, line.kind)
        assertTrue(line.text.length < 60, "a short, calm line")
    }

    @Test
    fun `off when the config flag is off which is the default`() {
        assertNull(LiveGuardrails(VoiceCoach.Config(full = true)).next(input()))
        assertNull(LiveGuardrails(VoiceCoach.Config(full = true, recoveryGuardrail = false)).next(input()))
    }

    @Test
    fun `off at minimal detail even with the flag`() {
        assertNull(LiveGuardrails(VoiceCoach.Config(full = false, recoveryGuardrail = true)).next(input()))
    }

    @Test
    fun `a config from before the field existed is identical to off`() {
        val old = VoiceCoach.Config(full = true, zoneBottomsBpm = listOf(114.0, 133.0, 152.0, 171.0), plannedMaxZone = 2)
        assertFalse(old.recoveryGuardrail)
        assertNull(old.strainTargetHi)
        assertNull(LiveGuardrails(old).next(input()))
    }

    // ---- stale HR is silent ----

    @Test
    fun `stale or missing heart rate is silent then it fires when the reading is back`() {
        val g = LiveGuardrails(on())
        assertNull(g.next(input(hr = null)))
        assertNotNull(g.next(input(hr = 140.0)))
    }

    // ---- windows ----

    @Test
    fun `none in the first 30 s of active time and one from 30 s`() {
        val g = LiveGuardrails(on())
        assertNull(g.next(input(activeMs = 0L)))
        assertNull(g.next(input(activeMs = 29_999L)))
        assertNotNull(g.next(input(activeMs = 30_000L)))
    }

    @Test
    fun `only near the start and nothing after 3 minutes of active time`() {
        val g = LiveGuardrails(on())
        assertNotNull(g.next(input(activeMs = 180_000L)))
        assertNull(g.next(input(activeMs = 180_001L)))
        assertNull(g.next(input(activeMs = 20 * 60_000L)))
    }

    @Test
    fun `none in the last 60 s of a part when the end is known`() {
        val g = LiveGuardrails(on())
        assertNull(g.next(input(msToPhaseEnd = 60_000L)))
        assertNull(g.next(input(msToPhaseEnd = 0L)))
        assertNotNull(g.next(input(msToPhaseEnd = 60_001L)))
        assertNotNull(g.next(input(msToPhaseEnd = null)))
    }

    @Test
    fun `none in the last 60 s of the planned time`() {
        // A 4 minute planned run: 180 s in leaves 60 s.
        val g = LiveGuardrails(on("easy", 4))
        assertNull(g.next(input(activeMs = 180_000L)))
        assertNotNull(g.next(input(activeMs = 179_000L)))
        // Planned time only counts with a planned kind (as PlannedTimeCues).
        assertNotNull(LiveGuardrails(on(null, 4)).next(input(activeMs = 180_000L)))
    }

    @Test
    fun `none in a rep session work segments warm-up recovery or cool-down`() {
        val g = LiveGuardrails(on())
        assertNull(g.next(input(stretch = false)))
        assertNull(g.next(input(coachable = false)))
        assertNull(g.next(input(coachable = false, stretch = false)))
    }

    @Test
    fun `not when something else is speaking or due`() {
        assertNull(LiveGuardrails(on()).next(input(quiet = false)))
    }

    // ---- rate limit: counters move only when said ----

    @Test
    fun `a line offered but dropped by the budget burns nothing`() {
        val g = LiveGuardrails(on())
        assertNotNull(g.next(input()))
        // The budget dropped it: said() is not called, so it is offered again.
        assertNotNull(g.next(input(t = 61_000L)))
    }

    @Test
    fun `said once is never said again this run`() {
        val g = LiveGuardrails(on())
        val line = g.next(input())!!
        g.said(line.kind, 60_000L)
        assertNull(g.next(input(t = 60_000L + LiveGuardrails.MIN_GAP_MS + 1, activeMs = 100_000L)))
    }

    @Test
    fun `a restore after the first 30 s counts the line as said`() {
        val g = LiveGuardrails(on())
        g.restoredAt(90_000L, 90_000L)
        assertNull(g.next(input()))
        // A restore inside the silent start leaves it available.
        val early = LiveGuardrails(on())
        early.restoredAt(10_000L, 10_000L)
        assertNotNull(early.next(input()))
    }

    @Test
    fun `a restore counts toward the per run cap and the gap`() {
        val g = LiveGuardrails(on())
        g.restoredAt(90_000L, 100_000L)
        assertFalse(g.rateAllows(100_000L + LiveGuardrails.MIN_GAP_MS - 1))
        assertTrue(g.rateAllows(100_000L + LiveGuardrails.MIN_GAP_MS))
        g.said(LiveGuardrails.Kind.recovery, 500_000L)
        g.said(LiveGuardrails.Kind.recovery, 900_000L)
        assertFalse(g.rateAllows(100_000_000L))
        // A restore inside the silent start counts for nothing.
        val early = LiveGuardrails(on())
        early.restoredAt(10_000L, 0L)
        assertTrue(early.rateAllows(0L))
    }

    @Test
    fun `the rate limit is one per 5 minutes and 3 per run`() {
        assertEquals(5 * 60_000L, LiveGuardrails.MIN_GAP_MS)
        assertEquals(3, LiveGuardrails.MAX_PER_RUN)
        val g = LiveGuardrails(on())
        assertTrue(g.rateAllows(0L))
        g.said(LiveGuardrails.Kind.recovery, 100_000L)
        assertFalse(g.rateAllows(100_000L + LiveGuardrails.MIN_GAP_MS - 1))
        assertTrue(g.rateAllows(100_000L + LiveGuardrails.MIN_GAP_MS))
        g.said(LiveGuardrails.Kind.recovery, 500_000L)
        g.said(LiveGuardrails.Kind.recovery, 900_000L)
        // Three said: no more however long ago the last one was.
        assertFalse(g.rateAllows(100_000_000L))
    }

    // ---- TalkBudget / SpeechClock: the single gate ----

    @Test
    fun `a guardrail never lands on a pacing beat the budget is holding the gap for`() {
        val budget = TalkBudget(VoiceLevel.coach)
        val speech = SpeechClock()
        val g = LiveGuardrails(on())
        // A km beat was just queued at t = 50 s (P3).
        val km = budget.offer(TalkLine(CueSlot.km, "km:1", "1 k."), 50_000L, speech.busyUntil)!!
        speech.queued(50_000L, km.words)
        val t = 60_000L
        val line = g.next(input(t = t, activeMs = 60_000L, quiet = speech.busyUntil <= t))!!
        // 10 s later: the budget's 25 s gap is closed, so the line is dropped (and burns no counter).
        assertNull(budget.offer(TalkLine(CueSlot.guardrail, "guardrail:1", line.text), t, speech.busyUntil))
        assertNotNull(g.next(input(t = t + 1_000L, activeMs = 61_000L)))
        // Once the gap is open it is accepted, exactly once.
        val later = 50_000L + 26_000L
        val said = budget.offer(TalkLine(CueSlot.guardrail, "guardrail:2", line.text), later, speech.busyUntil)
        assertNotNull(said)
        g.said(line.kind, later)
        assertNull(g.next(input(t = later + 1_000L, activeMs = 77_000L)))
    }

    @Test
    fun `a guardrail never overlaps a line still being spoken`() {
        val speech = SpeechClock()
        val g = LiveGuardrails(on())
        speech.queued(60_000L, 10) // 3.75 s of speech from t = 60 s
        assertTrue(speech.busyUntil > 60_000L)
        // The recorder derives quiet from the speech clock: still busy at 62 s, not at 64 s.
        assertNull(g.next(input(t = 62_000L, activeMs = 62_000L, quiet = speech.busyUntil <= 62_000L)))
        assertNotNull(g.next(input(t = 64_000L, activeMs = 64_000L, quiet = speech.busyUntil <= 64_000L)))
    }

    @Test
    fun `a P0 cue is never held back by a guardrail that was said`() {
        val budget = TalkBudget(VoiceLevel.coach)
        val said = budget.offer(TalkLine(CueSlot.guardrail, "guardrail:1", "Recovery's low today. Keep this one easy."), 60_000L, 0L)
        assertNotNull(said)
        // A structure cue (P0) 1 s later is still said.
        assertNotNull(budget.offer(TalkLine(CueSlot.structure, "s", "Rep one."), 61_000L, 0L))
    }

    @Test
    fun `the guardrail slot is a coaching priority and never P0 or a game beat`() {
        assertEquals(2, CueSlot.guardrail.priority)
    }

    @Test
    fun `a strain target is carried but nothing speaks it`() {
        val cfg = VoiceCoach.Config(full = true, recoveryGuardrail = true, strainTargetHi = 14.0)
        assertEquals(14.0, cfg.strainTargetHi)
        val g = LiveGuardrails(cfg)
        assertEquals(LiveGuardrails.Kind.recovery, g.next(input())!!.kind)
        assertEquals(1, LiveGuardrails.Kind.values().size)
    }
}
