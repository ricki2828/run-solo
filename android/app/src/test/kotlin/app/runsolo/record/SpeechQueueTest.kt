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
        assertEquals(listOf("held:engine_starting|summary", "engine_ready|-"), outcomes(q))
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
    fun `a ready engine speaks at once and the line is logged as spoken when it is done`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 10)
        q.drainLog()
        val speak = q.submit("1 k done", "km:1", 1_000).single() as Action.Speak
        assertTrue(q.speakResult(speak.item, true, 1_001).isEmpty())
        q.utteranceStarted(speak.item.id)
        assertTrue(outcomes(q).isEmpty())
        assertTrue(q.utteranceDone(speak.item.id).single() is Action.Finish)
        assertEquals(listOf("spoken|km:1"), outcomes(q))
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
    fun `a line with no tone that waited longer than the age cap is dropped not said late`() {
        val q = SpeechQueue(maxAgeMs = 45_000)
        q.engineStarting(0)
        q.submit("old", "km:1", 1_000, tone = false)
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

    /** The player's count: +1 per line handed to [SpeechQueue.submit], -1 per Finish or Tone (focus is abandoned at 0). */
    private class Player(val q: SpeechQueue) {
        var inFlight = 0
        val spoken = ArrayList<SpeechQueue.Item>()
        val texts = ArrayList<String>()
        var recreates = 0

        fun run(actions: List<Action>) {
            for (a in actions) {
                when (a) {
                    is Action.Speak -> { spoken.add(a.item); texts.add(a.item.text) }
                    is Action.Tone, is Action.Finish -> inFlight--
                    is Action.Gap -> {} // the line stays in flight across its silence
                    Action.Silence -> {}
                    Action.Recreate -> recreates++
                }
            }
        }

        fun submit(text: String, tag: String, now: Long): SpeechQueue.Item? {
            inFlight++
            val before = spoken.size
            run(q.submit(text, tag, now))
            return spoken.getOrNull(before)
        }

        fun submitBeats(text: String, tag: String, now: Long, beats: List<String>, gapMs: Long): SpeechQueue.Item? {
            inFlight++
            val before = spoken.size
            run(q.submit(text, tag, now, beats = beats, gapMs = gapMs))
            return spoken.getOrNull(before)
        }
    }

    @Test
    fun `a long first line does not make the line queued behind it look stuck`() {
        val q = SpeechQueue(startTimeoutMs = 6_000)
        q.engineStarting(0)
        q.submit("Free run. Goal: 8 kilometres. Chasing your best 8K.", "summary", 100)
        q.submit("8 K. Go", "start", 200)
        // A slow init: both lines are handed over at once, the briefing takes 10 s to say.
        val (first, second) = q.engineInit(true, 5_000).map { (it as Action.Speak).item }
        q.utteranceStarted(first.id)
        assertTrue(q.watchdog(11_100).isEmpty())
        assertTrue(q.watchdog(13_000).isEmpty())
        assertTrue(q.utteranceDone(first.id, 15_000).single() is Action.Finish)
        assertTrue(q.watchdog(17_000).isEmpty())
        q.utteranceStarted(second.id)
        assertTrue(q.watchdog(22_000).isEmpty())
        assertEquals(0, q.recreateCount)
        assertTrue(outcomes(q).none { it.startsWith("no_start") })
    }

    @Test
    fun `the queued line is still caught when it never starts after the one before it is done`() {
        val q = SpeechQueue(startTimeoutMs = 6_000)
        q.engineStarting(0)
        q.engineInit(true, 1)
        val a = (q.submit("ten second line", "summary", 1_000).single() as Action.Speak).item
        val b = (q.submit("8 K. Go", "start", 1_100).single() as Action.Speak).item
        q.utteranceStarted(a.id)
        q.utteranceDone(a.id, 11_000)
        assertTrue(q.watchdog(16_900).isEmpty())
        assertEquals(listOf(Action.Recreate), q.watchdog(17_000))
        assertTrue(outcomes(q).contains("no_start|start"))
        assertEquals(listOf(b.text), speaks(q.engineInit(true, 17_500)))
    }

    @Test
    fun `a started line whose onDone never comes is stuck after the cap and the cues after it are spoken`() {
        val q = SpeechQueue(startTimeoutMs = 6_000)
        q.engineStarting(0)
        q.engineInit(true, 1)
        val a = (q.submit("3 k. On pace for 25 minutes.", "km", 1_000).single() as Action.Speak).item
        val b = (q.submit("4 k.", "km", 2_000).single() as Action.Speak).item
        q.utteranceStarted(a.id, now = 1_100)
        // The TTS service dies mid-line: no onDone. Below the 30 s floor nothing happens.
        assertTrue(q.watchdog(31_000).isEmpty())
        val out = q.watchdog(31_100)
        assertEquals(listOf<Action>(Action.Finish(a), Action.Recreate), out)
        assertTrue(outcomes(q).contains("no_done|km"))
        assertEquals(listOf(b.text), speaks(q.engineInit(true, 32_000)))
        assertEquals(1, q.inFlightCount)
    }

    @Test
    fun `a long started line gets twice its spoken length before it counts as stuck`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 1)
        val text = List(60) { "word" }.joinToString(" ")
        val a = (q.submit(text, "summary", 0).single() as Action.Speak).item
        q.utteranceStarted(a.id, now = 0)
        // 60 words at 400 ms, doubled: 48 s.
        assertTrue(q.watchdog(47_900).isEmpty())
        assertTrue(q.watchdog(48_000).contains(Action.Recreate))
    }

    @Test
    fun `onDone without onStart still frees the engine for the next line's start timer`() {
        val q = SpeechQueue(startTimeoutMs = 6_000)
        q.engineStarting(0)
        q.engineInit(true, 1)
        val a = (q.submit("short", "km", 1_000).single() as Action.Speak).item
        q.submit("next", "km", 1_100)
        // onStart for the first line never arrives, but it is done at 10 s: the next line is timed from then.
        assertTrue(q.utteranceDone(a.id, 10_000).single() is Action.Finish)
        assertTrue(q.watchdog(15_900).isEmpty())
        assertEquals(listOf(Action.Recreate), q.watchdog(16_000))
    }

    @Test
    fun `a re-create finishes the line being said and re-queues the rest in order so focus is released`() {
        val q = SpeechQueue(startTimeoutMs = 6_000)
        val p = Player(q)
        q.engineStarting(0)
        q.engineInit(true, 1)
        val a = p.submit("one", "a", 100)!!
        val b = p.submit("two", "b", 200)!!
        val c = p.submit("three", "c", 300)!!
        q.utteranceStarted(a.id)
        // The engine errors on the second line before it starts: re-created while the first is still being said.
        p.run(q.utteranceError(b.id, 1_000))
        assertEquals(1, p.recreates)
        assertEquals(0, q.inFlightCount)
        assertEquals(2, q.heldCount)
        // The old engine's callbacks are ignored from now on: nothing else would end the first line.
        assertEquals(2, p.inFlight)
        val before = p.spoken.size
        p.run(q.engineInit(true, 1_500))
        assertEquals(listOf("two", "three"), p.spoken.drop(before).map { it.text })
        p.spoken.drop(before).forEach { q.utteranceStarted(it.id); p.run(q.utteranceDone(it.id, 2_000)) }
        assertEquals(0, p.inFlight)
        assertEquals(c.id, p.spoken.last().id)
    }

    @Test
    fun `no leftover from the old engine trips the watchdog on the new one`() {
        val q = SpeechQueue(startTimeoutMs = 6_000, recreateGapMs = 0)
        val p = Player(q)
        q.engineStarting(0)
        q.engineInit(true, 1)
        p.submit("one", "a", 100)
        p.submit("two", "b", 200)
        p.run(q.watchdog(6_200))
        assertEquals(1, p.recreates)
        assertEquals(0, q.inFlightCount)
        p.run(q.engineInit(true, 7_000))
        // The new engine says both; nothing is left behind from the old one to look stuck 6 s later.
        val now = p.spoken.takeLast(2)
        q.utteranceStarted(now[0].id)
        assertTrue(q.watchdog(13_100).isEmpty())
        p.run(q.utteranceDone(now[0].id, 13_200))
        q.utteranceStarted(now[1].id)
        p.run(q.utteranceDone(now[1].id, 14_000))
        assertTrue(q.watchdog(30_000).isEmpty())
        assertEquals(1, p.recreates)
        assertEquals(0, p.inFlight)
    }

    @Test
    fun `the re-create budget is per failure streak not per run`() {
        val q = SpeechQueue(maxRecreates = 2, recreateGapMs = 0)
        q.engineStarting(0)
        var now = 0L
        repeat(5) {
            assertEquals(listOf(Action.Recreate), q.engineInit(false, ++now))
            assertEquals(1, q.recreateCount)
            q.engineInit(true, ++now)
            assertEquals(0, q.recreateCount)
            val speak = q.submit("x", "km", ++now).single() as Action.Speak
            assertEquals(listOf(Action.Recreate), q.speakResult(speak.item, false, ++now).filter { it == Action.Recreate })
            q.engineInit(true, ++now).forEach { if (it is Action.Speak) { q.utteranceStarted(it.item.id); q.utteranceDone(it.item.id, now) } }
            q.engineStarting(++now)
        }
    }

    @Test
    fun `a line the old engine says after the watchdog re-queued it is not said twice`() {
        // The re-create waits out its gap, so the old engine is still alive when the line goes back in the queue.
        val q = SpeechQueue(startTimeoutMs = 6_000, recreateGapMs = 60_000)
        q.engineStarting(0)
        q.engineInit(false, 0) // the first re-create happens here, the next one is gapped
        q.engineInit(true, 1)
        val speak = q.submit("5 k done", "km:5", 100).single() as Action.Speak
        val attempt = speak.item.attempts
        q.watchdog(6_200)
        assertEquals(1, q.heldCount)
        // Late: the old engine starts and finishes it after all.
        q.utteranceStarted(speak.item.id, attempt)
        assertEquals(0, q.heldCount)
        assertTrue(q.utteranceDone(speak.item.id, 8_000, attempt).single() is Action.Finish)
        // A second done (an onStop after onDone) is ignored, and nothing is left to speak on the next engine.
        assertTrue(q.utteranceDone(speak.item.id, 8_100, attempt).isEmpty())
        assertTrue(speaks(q.engineInit(true, 70_000)).isEmpty())
    }

    @Test
    fun `a callback for an earlier attempt does not end the retry`() {
        val q = SpeechQueue(recreateGapMs = 0)
        q.engineStarting(0)
        q.engineInit(true, 1)
        val first = q.submit("6 k done", "km:6", 100).single() as Action.Speak
        q.speakResult(first.item, false, 101)
        val retry = q.engineInit(true, 500).single() as Action.Speak
        assertEquals(first.item.id, retry.item.id)
        assertTrue(first.utteranceId != retry.utteranceId)
        val old = SpeechQueue.parseUtteranceId(first.utteranceId)!!
        assertTrue(q.utteranceDone(old.first, 600, old.second).isEmpty())
        assertEquals(1, q.inFlightCount)
        val cur = SpeechQueue.parseUtteranceId(retry.utteranceId)!!
        assertTrue(q.utteranceDone(cur.first, 700, cur.second).single() is Action.Finish)
    }

    @Test
    fun `utterance ids parse and quiet beats are not queue lines`() {
        assertEquals(12L to 2, SpeechQueue.parseUtteranceId(SpeechQueue.utteranceId(12, 2)))
        assertEquals(7L to SpeechQueue.ANY, SpeechQueue.parseUtteranceId("cue-7"))
        assertEquals(null, SpeechQueue.parseUtteranceId("q-123456"))
        assertEquals(null, SpeechQueue.parseUtteranceId(null))
    }

    @Test
    fun `a flush ends what was in flight and logs the unsaid lines as dropped`() {
        val q = SpeechQueue()
        val p = Player(q)
        q.engineStarting(0)
        q.engineInit(true, 1)
        val a = p.submit("briefing", "summary", 10)!!
        p.submit("km line", "km:1", 20)
        q.utteranceStarted(a.id)
        p.run(q.flushed("briefing_cut", dropHeld = true))
        assertEquals(0, p.inFlight)
        assertEquals(0, q.inFlightCount)
        assertTrue(outcomes(q).contains("dropped:briefing_cut|km:1"))
        // The engine's late onStop for each finds nothing.
        assertTrue(q.utteranceDone(a.id, 30).isEmpty())
    }

    @Test
    fun `a flush drops held lines only when asked`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("held", "summary", 10)
        assertTrue(q.flushed("quiet_flush", dropHeld = false).isEmpty())
        assertEquals(1, q.heldCount)
        assertTrue(q.flushed("briefing_cut", dropHeld = true).single() is Action.Finish)
        assertEquals(0, q.heldCount)
    }

    @Test
    fun `a step start keeps its accent through to the tone fallback`() {
        val q = SpeechQueue(maxRecreates = 0)
        q.engineStarting(0)
        q.engineInit(false, 1)
        val tone = q.submit("8 K. Go", "start", 10, accent = true).single() as Action.Tone
        assertTrue(tone.item.accent)
    }

    private fun ready(): SpeechQueue {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 1)
        q.drainLog()
        return q
    }

    private fun SpeechQueue.say(tag: String, now: Long, boundary: Boolean = false) =
        (submit(tag, tag, now, boundary = boundary).single() as Action.Speak).item

    @Test
    fun `the engine becoming ready is noted`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.engineInit(true, 10)
        assertEquals(listOf("engine_ready|-"), outcomes(q))
    }

    @Test
    fun `a stale tone-eligible line is toned not dropped`() {
        val q = SpeechQueue(maxAgeMs = 45_000)
        q.engineStarting(0)
        q.submit("old", "km:1", 1_000)
        val out = q.engineInit(true, 60_000)
        assertTrue(speaks(out).isEmpty())
        assertTrue(out.single() is Action.Tone)
        assertTrue(outcomes(q).contains("toned:stale|km:1"))
    }

    @Test
    fun `a line that finishes without onStart is noted spoken once`() {
        val q = ready()
        val a = q.say("km", 100)
        assertTrue(q.utteranceDone(a.id, 900).single() is Action.Finish)
        assertEquals(listOf("spoken|km"), outcomes(q))
    }

    @Test
    fun `a line stopped before it started is not noted spoken`() {
        val q = ready()
        val a = q.say("km", 100)
        assertTrue(q.utteranceStopped(a.id, 900).single() is Action.Finish)
        assertEquals(listOf("dropped:stopped|km"), outcomes(q))
    }

    @Test
    fun `a step line held past 3 seconds is toned when the engine is ready`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("Go", "start", 100, boundary = true)
        q.submit("1 k", "km", 100)
        val out = q.engineInit(true, 3_200)
        assertEquals(listOf("1 k"), speaks(out))
        assertEquals(listOf("Go"), out.filterIsInstance<Action.Tone>().map { it.item.text })
    }

    @Test
    fun `the watchdog tones a held step line without waiting for the engine`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("Go", "start", 100, boundary = true)
        assertTrue(q.watchdog(3_000).isEmpty())
        assertTrue(q.watchdog(3_200).single() is Action.Tone)
        assertEquals(0, q.heldCount)
        assertTrue(outcomes(q).contains("toned:stale|start"))
    }

    @Test
    fun `a step line that only starts late is silenced and toned and the lines behind it are re-spoken`() {
        val q = ready()
        val km = q.say("km", 1_000)
        val go = q.say("Go", 1_100, boundary = true)
        val next = q.say("next", 1_200)
        val firstAttempt = next.attempts
        q.utteranceStarted(km.id, now = 1_100)
        q.utteranceDone(km.id, 9_000)
        q.drainLog()
        val out = q.utteranceStarted(go.id, now = 9_100)
        assertEquals(Action.Silence, out[0])
        assertTrue(out[1] is Action.Tone)
        assertEquals(listOf("next"), speaks(out))
        assertTrue(next.attempts > firstAttempt)
        assertEquals(listOf("toned:stale|Go"), outcomes(q))
        assertEquals(1, q.inFlightCount)
        // The silenced line's late onStop finds nothing.
        assertTrue(q.utteranceStopped(go.id, 9_200).isEmpty())
    }

    @Test
    fun `a step line that starts in time is spoken`() {
        val q = ready()
        val go = q.say("Go", 1_000, boundary = true)
        assertTrue(q.utteranceStarted(go.id, now = 1_400).isEmpty())
        q.utteranceDone(go.id, 2_000)
        assertEquals(listOf("spoken|Go"), outcomes(q))
    }

    @Test
    fun `a step line on a frozen engine is toned not retried`() {
        val q = ready()
        q.say("Go", 1_000, boundary = true)
        val out = q.watchdog(7_000)
        assertTrue(out.any { it is Action.Tone })
        assertTrue(speaks(q.engineInit(true, 7_500)).isEmpty())
    }

    @Test
    fun `lines forgotten on release are noted`() {
        val q = ready()
        q.say("one", 100)
        q.engineStarting(200)
        q.submit("two", "two", 300)
        q.drainLog()
        q.clear()
        assertEquals(listOf("dropped:released|two", "dropped:released|one"), outcomes(q))
    }

    @Test
    fun `a line the engine has not confirmed is noted when the run stops`() {
        val q = ready()
        q.say("stop", 100)
        q.noteUnfinished()
        assertEquals(listOf("unconfirmed:sent|stop"), outcomes(q))
    }

    private fun faults(q: SpeechQueue) = q.drainLog().filter { it.outcome.startsWith("toned") }.map { it.engineFault }

    @Test
    fun `a line gone stale waiting for the engine is an engine fault`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("Go", "start", 100, boundary = true)
        q.watchdog(3_200)
        assertEquals(listOf(true), faults(q))
    }

    @Test
    fun `giving up on the engine is an engine fault`() {
        val q = SpeechQueue(maxRecreates = 0)
        q.engineStarting(0)
        q.engineInit(false, 1)
        q.submit("x", "km", 10)
        assertEquals(listOf(true), faults(q))
    }

    @Test
    fun `a stale step line behind a speaking line is silenced and toned by the watchdog`() {
        val q = ready()
        val km = q.say("km", 1_000)
        q.say("Go", 1_100, boundary = true)
        q.utteranceStarted(km.id, now = 1_100)
        q.drainLog()
        assertTrue(q.watchdog(4_000).isEmpty())
        val out = q.watchdog(4_200)
        assertEquals(Action.Silence, out.first())
        assertEquals(listOf("Go"), out.filterIsInstance<Action.Tone>().map { it.item.text })
        assertEquals(listOf<Action>(Action.Finish(km)), out.filterIsInstance<Action.Finish>())
        assertEquals(0, q.inFlightCount)
        val log = q.drainLog()
        // The cut line has the one outcome, not "spoken" as well.
        assertEquals(listOf("toned:stale|Go", "cut:step|km"), log.map { "${it.outcome}|${it.tag}" })
        assertTrue(log.none { it.engineFault })
    }

    @Test
    fun `a step line's age counts from when it was asked for`() {
        val q = ready()
        val out = q.submit("Go", "start", 4_000, boundary = true, askedAt = 500)
        assertTrue(out.single() is Action.Tone)
        assertEquals(listOf("toned:stale|start"), outcomes(q))
    }

    @Test
    fun `a held line is noted when the run stops`() {
        val q = SpeechQueue()
        q.engineStarting(0)
        q.submit("Run saved", "stop", 10)
        q.drainLog()
        q.noteUnfinished()
        assertEquals(listOf("unconfirmed:held|stop"), outcomes(q))
    }

    @Test
    fun `a step line being said is never cut for a stale one behind it`() {
        val q = ready()
        val recover = q.say("Recover", 1_000, boundary = true)
        q.say("Go", 1_100, boundary = true)
        q.utteranceStarted(recover.id, now = 1_100)
        assertTrue(q.watchdog(4_200).none { it == Action.Silence })
        assertEquals(2, q.inFlightCount)
    }

    @Test
    fun `a step line behind a speaking one is toned on its turn`() {
        val q = ready()
        val recover = q.say("Recover", 1_000, boundary = true)
        val go = q.say("Go", 1_100, boundary = true)
        q.utteranceStarted(recover.id, now = 1_100)
        q.utteranceDone(recover.id, 4_300)
        q.drainLog()
        val out = q.utteranceStarted(go.id, now = 4_400)
        assertEquals(Action.Silence, out.first())
        assertEquals(listOf("Go"), out.filterIsInstance<Action.Tone>().map { it.item.text })
        assertEquals(listOf("toned:stale|Go"), outcomes(q))
    }

    @Test
    fun `a speaking line the player flushes is logged as cut`() {
        val q = ready()
        val a = q.say("briefing", 100)
        q.utteranceStarted(a.id, now = 100)
        q.drainLog()
        q.flushed("quiet_flush", dropHeld = false)
        assertEquals(listOf("cut:quiet_flush|briefing"), outcomes(q))
    }

    @Test
    fun `a speaking line forgotten on release is logged as cut`() {
        val q = ready()
        val a = q.say("km", 100)
        q.utteranceStarted(a.id, now = 100)
        q.drainLog()
        q.clear()
        assertEquals(listOf("cut:released|km"), outcomes(q))
    }

    @Test
    fun `a speaking line lost with its engine is logged as cut`() {
        val q = ready()
        val a = q.say("km", 100)
        val b = q.say("two", 110)
        q.utteranceStarted(a.id, now = 120)
        q.drainLog()
        q.utteranceError(b.id, 200)
        assertTrue(outcomes(q).contains("cut:engine_replaced|km"))
    }

    @Test
    fun `a line still speaking when the run stops is unconfirmed, once`() {
        val q = ready()
        val a = q.say("stop", 100)
        q.utteranceStarted(a.id, now = 100)
        q.drainLog()
        q.noteUnfinished()
        assertEquals(listOf("unconfirmed:speaking|stop"), outcomes(q))
        q.clear()
        assertTrue(outcomes(q).isEmpty())
    }

    // ---- a km line said in beats, with a silence between them ----

    private val gap = 2_500L
    private val beats = listOf("pace 5:07.", "2nd, 4 seconds behind.", "Zone 3.")

    private fun beatQueue(): SpeechQueue = SpeechQueue().also {
        it.engineStarting(0)
        it.engineInit(true, 10)
        it.drainLog()
    }

    private fun kmLine(q: SpeechQueue, now: Long = 1_000L) =
        q.submit("3 k.", "km:3", now, beats = beats, gapMs = gap).single() as Action.Speak

    private fun finishBeat(q: SpeechQueue, speak: Action.Speak, at: Long): List<Action> {
        q.utteranceStarted(speak.item.id, now = at - 500)
        return q.utteranceDone(speak.item.id, at)
    }

    @Test
    fun `beats are said one by one with a gap between and the line ends once`() {
        val q = beatQueue()
        val first = kmLine(q)
        assertEquals("3 k.", first.item.text)

        val g1 = finishBeat(q, first, 3_000).single() as Action.Gap
        assertEquals(gap, g1.ms)
        assertTrue("nothing is logged while the line is still going", outcomes(q).isEmpty())

        val second = q.gapElapsed(first.item.id, 5_500).single() as Action.Speak
        assertEquals("pace 5:07.", second.item.text)
        val g2 = finishBeat(q, second, 7_000).single() as Action.Gap
        assertEquals(gap, g2.ms)

        val third = q.gapElapsed(first.item.id, 9_500).single() as Action.Speak
        assertEquals("2nd, 4 seconds behind.", third.item.text)
        assertTrue(finishBeat(q, third, 11_000).single() is Action.Gap)

        val last = q.gapElapsed(first.item.id, 13_500).single() as Action.Speak
        assertEquals("Zone 3.", last.item.text)
        val end = finishBeat(q, last, 14_500)
        assertTrue(end.single() is Action.Finish)
        assertEquals(listOf("spoken|km:3"), outcomes(q))
        assertEquals(0, q.inFlightCount)
    }

    @Test
    fun `every beat has its own utterance id so a late callback of an earlier beat is ignored`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        val second = q.gapElapsed(first.item.id, 5_500).single() as Action.Speak
        assertTrue(first.utteranceId != second.utteranceId)
        // A duplicate onDone of beat 1 arrives while beat 2 is being said.
        assertTrue(q.utteranceDone(first.item.id, 5_600, attempt = 1).isEmpty())
        assertEquals(1, q.inFlightCount)
    }

    @Test
    fun `pause or mute in the gap ends the line with no more beats`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        val out = q.cancelBeats("paused")
        assertEquals(listOf(Action.Finish(first.item)), out)
        assertTrue("the timer firing late finds nothing", q.gapElapsed(first.item.id, 5_500).isEmpty())
        assertEquals(listOf("cut:paused|km:3"), outcomes(q))
    }

    @Test
    fun `pause while a beat is being said lets it finish and drops the rest`() {
        val q = beatQueue()
        val first = kmLine(q)
        q.utteranceStarted(first.item.id, now = 1_100)
        assertTrue(q.cancelBeats("paused").isEmpty())
        val end = q.utteranceDone(first.item.id, 2_000)
        assertTrue("no gap follows", end.single() is Action.Finish)
        assertEquals(listOf("trimmed:paused|km:3", "spoken|km:3"), outcomes(q))
    }

    @Test
    fun `a step cue in the gap speaks at once and the km line does not come back after it`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        val out = q.submit("Go. Rep 2", "cue:go", 4_000, tone = true, accent = true, boundary = true)
        assertEquals(listOf("Go. Rep 2"), speaks(out))
        assertTrue(out.contains(Action.Finish(first.item)))
        assertTrue(q.gapElapsed(first.item.id, 5_500).isEmpty())
        assertEquals(listOf("cut:preempted|km:3"), outcomes(q))
    }

    @Test
    fun `a step cue while a beat is being said cuts it and is said at once`() {
        val q = beatQueue()
        val first = kmLine(q)
        q.utteranceStarted(first.item.id, now = 1_100)
        val out = q.submit("Go", "cue:go", 1_500, boundary = true)
        assertEquals(Action.Silence, out.first())
        assertTrue(out.contains(Action.Finish(first.item)))
        assertEquals(listOf("Go"), speaks(out))
        assertTrue(q.gapElapsed(first.item.id, 4_500).isEmpty())
        assertEquals(listOf("cut:step|km:3"), outcomes(q))
    }

    @Test
    fun `a step cue re-hands what the engine held behind the km beat`() {
        val q = beatQueue()
        val first = kmLine(q)
        q.utteranceStarted(first.item.id, now = 1_100)
        val behind = q.submit("Paused", "announce", 1_200, tone = false).single() as Action.Speak
        val out = q.submit("Go", "cue:go", 1_500, boundary = true)
        assertEquals(listOf("Paused", "Go"), speaks(out))
        assertEquals(1, out.count { it is Action.Finish })
        assertEquals(behind.item.id, (out.filterIsInstance<Action.Speak>().first()).item.id)
    }

    @Test
    fun `another line queued behind a beat ends the km line when that beat is done`() {
        val q = beatQueue()
        val first = kmLine(q)
        q.utteranceStarted(first.item.id, now = 1_100)
        val other = q.submit("GPS weak", "announce", 1_500).single() as Action.Speak
        val end = q.utteranceDone(first.item.id, 2_000)
        assertEquals(listOf(Action.Finish(first.item)), end)
        assertTrue(q.gapElapsed(first.item.id, 4_500).isEmpty())
        assertEquals("GPS weak", other.item.text)
        assertEquals(listOf("cut:preempted|km:3"), outcomes(q))
    }

    @Test
    fun `pause drops a later beat that was refused and is waiting for the engine`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        val second = q.gapElapsed(first.item.id, 5_500).single() as Action.Speak
        // The engine refuses beat 2: it is held for the re-created engine.
        assertTrue(q.speakResult(second.item, false, 5_501).contains(Action.Recreate))
        assertEquals(1, q.heldCount)
        val out = q.cancelBeats("paused", 6_000)
        assertEquals(0, q.heldCount)
        assertTrue(out.contains(Action.Finish(second.item)))
        assertTrue("nothing is said once the engine is back", speaks(q.engineInit(true, 6_500)).isEmpty())
        assertTrue(outcomes(q).contains("dropped:paused|km:3"))
    }

    @Test
    fun `pause drops a later beat that was handed to the engine and has not started`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        val second = q.gapElapsed(first.item.id, 5_500).single() as Action.Speak
        val out = q.cancelBeats("paused", 5_501)
        assertEquals(Action.Silence, out.first())
        assertTrue(out.contains(Action.Finish(second.item)))
        assertEquals(0, q.inFlightCount)
    }

    @Test
    fun `pause during the first beat leaves it to finish`() {
        val q = beatQueue()
        val first = kmLine(q)
        // Handed to the engine, not started: the first beat is not a "later beat", so it is trimmed, not cut.
        assertTrue(q.cancelBeats("paused", 1_100).isEmpty())
        assertEquals(1, q.inFlightCount)
    }

    @Test
    fun `a nudge waits while a km line is in beats and for its own silence after it`() {
        val q = beatQueue()
        assertEquals(false, q.chainActive())
        val first = kmLine(q)
        assertEquals(true, q.chainActive())
        assertEquals(null, q.quietForMs(1_500))
        finishBeat(q, first, 3_000)
        assertEquals("in the gap", true, q.chainActive())
        q.cancelBeats("paused")
        assertEquals(false, q.chainActive())
        assertEquals("said 1.5 s ago", 1_500L, q.quietForMs(4_500))
    }

    @Test
    fun `a flush in the gap ends the line`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        val out = q.flushed("briefing_cut", dropHeld = true)
        assertEquals(listOf(Action.Finish(first.item)), out)
        assertTrue(q.gapElapsed(first.item.id, 5_500).isEmpty())
        assertEquals(listOf("cut:briefing_cut|km:3"), outcomes(q))
    }

    @Test
    fun `release in the gap logs the line once`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        q.clear()
        assertTrue(q.gapElapsed(first.item.id, 5_500).isEmpty())
        assertEquals(listOf("cut:released|km:3"), outcomes(q))
    }

    @Test
    fun `a gap whose timer never comes back is ended by the watchdog`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        assertTrue(q.watchdog(6_000).isEmpty())
        assertEquals(listOf(Action.Finish(first.item)), q.watchdog(3_000 + gap + 5_000))
        assertEquals(listOf("cut:gap_stuck|km:3"), outcomes(q))
    }

    @Test
    fun `the next beat waits for a starting engine instead of being lost`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        q.engineStarting(4_000)
        assertTrue(q.gapElapsed(first.item.id, 5_500).isEmpty())
        assertEquals(1, q.heldCount)
        assertEquals(listOf("pace 5:07."), speaks(q.engineInit(true, 5_800)))
    }

    @Test
    fun `a beat whose timer came back far too late is dropped not said`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        // The looper stalled: the gap timer fires 67 s late.
        val out = q.gapElapsed(first.item.id, 70_000)
        assertEquals(listOf(Action.Finish(first.item)), out)
        assertEquals(listOf("cut:gap_late|km:3"), outcomes(q))
    }

    @Test
    fun `a beat stopped from outside while it was being said does not chain the next one`() {
        val q = beatQueue()
        val first = kmLine(q)
        q.utteranceStarted(first.item.id, now = 1_100)
        val out = q.utteranceStopped(first.item.id, 1_500)
        assertTrue(out.none { it is Action.Gap })
        assertEquals(0, q.inFlightCount)
        assertTrue(q.gapElapsed(first.item.id, 4_000).isEmpty())
    }

    @Test
    fun `release after the stop journal logs the gapping line once`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        q.noteUnfinished()
        q.clear()
        assertEquals(listOf("unconfirmed:gap|km:3"), outcomes(q))
    }

    @Test
    fun `a line without beats is unchanged`() {
        val q = beatQueue()
        val speak = q.submit("1 k done", "km:1", 1_000).single() as Action.Speak
        q.utteranceStarted(speak.item.id, now = 1_100)
        assertTrue(q.utteranceDone(speak.item.id, 2_000).single() is Action.Finish)
        assertEquals(listOf("spoken|km:1"), outcomes(q))
    }

    @Test
    fun `the player's in-flight count stays up across the gaps so the focus is held and ends at zero once`() {
        val q = beatQueue()
        val p = Player(q)
        val item = p.submitBeats("3 k.", "km:3", 1_000, beats, gap)!!
        p.run(q.utteranceDone(item.id, 2_000))
        assertEquals("in the first gap", 1, p.inFlight)
        p.run(q.gapElapsed(item.id, 4_500))
        p.run(q.utteranceDone(item.id, 6_000))
        assertEquals("in the second gap", 1, p.inFlight)
        p.run(q.gapElapsed(item.id, 8_500))
        p.run(q.utteranceDone(item.id, 10_000))
        p.run(q.gapElapsed(item.id, 12_500))
        p.run(q.utteranceDone(item.id, 14_000))
        assertEquals(0, p.inFlight)
        assertEquals(listOf("3 k.", "pace 5:07.", "2nd, 4 seconds behind.", "Zone 3."), p.texts)
    }

    @Test
    fun `a plain line is not a km chain even when a gap is passed - a step cue does not cut it`() {
        val q = beatQueue()
        val plain = q.submit("Go. Rep 1", "cue:go", 1_000, boundary = true, gapMs = gap).single() as Action.Speak
        q.utteranceStarted(plain.item.id, now = 1_100)
        assertEquals(false, q.chainActive())
        val out = q.submit("Rep 1 done", "cue:end", 1_500, boundary = true, gapMs = gap)
        assertTrue("the first line is not cut", out.none { it == Action.Silence || it == Action.Finish(plain.item) })
        assertEquals(1, q.inFlightCount - 1)
    }

    @Test
    fun `a line already journaled as unconfirmed at stop logs no second outcome`() {
        val q = beatQueue()
        val first = kmLine(q)
        finishBeat(q, first, 3_000)
        q.noteUnfinished()
        q.cancelBeats("paused")
        assertEquals(listOf("unconfirmed:gap|km:3"), outcomes(q))
    }
}
