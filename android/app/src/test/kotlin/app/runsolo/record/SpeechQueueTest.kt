package app.runsolo.record

import app.runsolo.record.SpeechQueue.Action
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * The in-run speech state machine. The old player turned a cue asked for while the engine was still starting (or after it
 * died) into a beep and forgot the words; these pin that a line is held, re-tried on a re-created engine, and logged.
 */
class SpeechQueueTest {
    private fun speaks(a: List<Action>) = a.filterIsInstance<Action.Speak>().map { it.item.text }

    private fun outcomes(q: SpeechQueue) = q.drainLog().map { "${it.outcome}|${it.tag}" }

    @Test
    fun `a line asked for before the engine is ready is held then spoken - not toned`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        assertTrue(q.submit("Free run. Goal: 8 kilometres.", "summary", 100).isEmpty())
        assertEquals(1, q.heldCount)
        val out = q.engineInit(true, 700)
        assertEquals(listOf("Free run. Goal: 8 kilometres."), speaks(out))
        assertTrue(out.none { it is Action.Tone })
        assertEquals(listOf("held:engine_starting|summary"), outcomes(q))
    }

    @Test
    fun `held lines keep their order`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("one", "a", 1)
        q.submit("two", "b", 2)
        assertEquals(listOf("one", "two"), speaks(q.engineInit(true, 10)))
    }

    @Test
    fun `a ready engine speaks at once and the first utterance start is logged as spoken`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 10)
        q.drainLog()
        val speak = q.submit("1 k done", "km:1", 1_000).single() as Action.Speak
        assertTrue(q.speakResult(speak.item, true, 1_001).isEmpty())
        q.utteranceStarted(speak.item.id)
        assertEquals(listOf("spoken|km:1"), outcomes(q))
        assertTrue(q.utteranceDone(speak.item.id).single() is Action.Finish)
    }

    @Test
    fun `a refused speak re-creates the engine and the line is said once the new one is ready`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 10)
        val speak = q.submit("2 k done", "km:2", 5_000).single() as Action.Speak
        val out = q.speakResult(speak.item, false, 5_001)
        assertEquals(listOf(Action.Recreate), out)
        assertEquals(SpeechQueue.Engine.starting, q.engine)
        assertEquals(listOf("2 k done"), speaks(q.engineInit(true, 5_500)))
        assertTrue(outcomes(q).contains("speak_refused|km:2"))
    }

    @Test
    fun `an utterance that errors before it started re-creates the engine and is retried`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 10)
        val speak = q.submit("3 k done", "km:3", 9_000).single() as Action.Speak
        q.speakResult(speak.item, true, 9_001)
        assertEquals(listOf(Action.Recreate), q.utteranceError(speak.item.id, 9_100))
        assertEquals(listOf("3 k done"), speaks(q.engineInit(true, 9_400)))
    }

    @Test
    fun `a frozen engine that never starts the utterance is caught by the watchdog`() {
        val q = SpeechQueue(startTimeoutMs = 6_000)
        q.engineStarting(0)
        q.engineInit(true, 10)
        val speak = q.submit("4 k done", "km:4", 20_000).single() as Action.Speak
        q.speakResult(speak.item, true, 20_001)
        assertTrue(q.watchdog(24_000).isEmpty())
        assertEquals(listOf(Action.Recreate), q.watchdog(26_001))
        assertTrue(outcomes(q).contains("no_start|km:4"))
        assertEquals(listOf("4 k done"), speaks(q.engineInit(true, 26_800)))
    }

    @Test
    fun `an engine that never calls back is re-created`() {
        val q = SpeechQueue(initTimeoutMs = 10_000)
        q.engineStarting(0)
        q.submit("hello", "summary", 1_000)
        assertTrue(q.watchdog(9_000).isEmpty())
        assertEquals(listOf(Action.Recreate), q.watchdog(10_000))
        assertTrue(outcomes(q).contains("init_timeout|-"))
        assertEquals(listOf("hello"), speaks(q.engineInit(true, 11_000)))
    }

    @Test
    fun `a failed init is retried and the held line survives`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("hello", "summary", 1_000)
        assertEquals(listOf(Action.Recreate), q.engineInit(false, 1_500))
        assertEquals(listOf("hello"), speaks(q.engineInit(true, 2_000)))
    }

    @Test
    fun `a line that waited longer than the age cap is dropped not said late`() {
        val q = SpeechQueue(maxAgeMs = 45_000)
        q.engineStarting(0)
        q.submit("old", "km:1", 1_000)
        val out = q.engineInit(true, 60_000)
        assertTrue(speaks(out).isEmpty())
        assertTrue(out.single() is Action.Finish)
        assertTrue(outcomes(q).contains("dropped:stale|km:1"))
    }

    @Test
    fun `when the re-create budget is used up held lines are toned and the reason is logged`() {
        val q = SpeechQueue(maxRecreates = 2, recreateGapMs = 0)
        q.engineStarting(0)
        var now = 1_000L
        q.submit("x", "km:1", now)
        var actions = q.engineInit(false, ++now)
        assertEquals(listOf(Action.Recreate), actions)
        actions = q.engineInit(false, ++now)
        assertEquals(listOf(Action.Recreate), actions)
        actions = q.engineInit(false, ++now)
        assertTrue(actions.single() is Action.Tone)
        assertTrue(outcomes(q).contains("toned:init_failed|km:1"))
    }

    @Test
    fun `a line is not retried forever`() {
        val q = SpeechQueue(maxAttempts = 2, recreateGapMs = 0, maxRecreates = 10)
        q.engineStarting(0)
        q.engineInit(true, 1)
        var now = 100L
        var item = (q.submit("y", "km:9", now).single() as Action.Speak).item
        repeat(2) {
            val out = q.speakResult(item, false, ++now)
            val speak = if (out.any { it is Action.Recreate }) q.engineInit(true, ++now).filterIsInstance<Action.Speak>().firstOrNull() else null
            if (speak != null) item = speak.item else assertTrue(out.any { it is Action.Tone })
        }
        assertTrue(outcomes(q).any { it.startsWith("toned:retries_exhausted") })
    }

    @Test
    fun `a stop that interrupts a started utterance is not an engine failure`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 1)
        val speak = q.submit("briefing", "summary", 10).single() as Action.Speak
        q.speakResult(speak.item, true, 11)
        q.utteranceStarted(speak.item.id)
        assertTrue(q.utteranceDone(speak.item.id).single() is Action.Finish)
        assertEquals(SpeechQueue.Engine.ready, q.engine)
    }

    @Test
    fun `overflow drops the oldest held line and says so`() {
        val q = SpeechQueue(maxHeld = 2)
        q.engineStarting(0)
        q.submit("a", "1", 1)
        q.submit("b", "2", 2)
        q.submit("c", "3", 3)
        assertEquals(listOf("b", "c"), speaks(q.engineInit(true, 4)))
        assertTrue(outcomes(q).contains("dropped:overflow|1"))
    }

    @Test
    fun `events for an unknown utterance are ignored`() {
        val q = SpeechQueue()
        assertTrue(q.utteranceDone(99).isEmpty())
        assertTrue(q.utteranceError(99, 0).isEmpty())
        q.utteranceStarted(99)
        assertTrue(q.drainLog().isEmpty())
    }
}
