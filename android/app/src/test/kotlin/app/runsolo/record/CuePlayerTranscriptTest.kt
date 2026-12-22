package app.runsolo.record

import android.speech.tts.TextToSpeech
import app.runsolo.core.json.Json
import app.runsolo.core.live.LiveCoach
import java.io.File
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowTextToSpeech

/**
 * The real player against the core-jvm T4 transcripts, on trace time as in a replay: a km line's nudge must come at the
 * second the transcript has. The emulator replays check this too, but not on every PR.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CuePlayerTranscriptTest {
    private var trace = 0L
    private val cues = CuePlayer(RuntimeEnvironment.getApplication(), wallClock = false) { trace }

    @After
    fun release() {
        CuePlayer.holdSpeechUntil = 0L
        cues.release()
    }

    private fun said(kind: String): List<Pair<Long, String>> {
        val path = "core-jvm/src/test/fixtures/transcripts/$kind.json"
        val file = listOf("../$path", "android/$path").map(::File).firstOrNull { it.exists() }
            ?: error("$path not found from ${File(".").absolutePath}")
        return (Json.parseObject(file.readText())["said"] as List<*>).map {
            val line = it as Map<*, *>
            (line["t"] as Number).toLong() to line["text"] as String
        }
    }

    /** Plays the km line before [nudge] in [kind]'s transcript, then ticks once a second until the player says the nudge. */
    private fun check(kind: String, nudge: String) {
        val lines = said(kind)
        val i = lines.indexOfFirst { it.second.startsWith(nudge) }
        val (kmAt, km) = lines[i - 1]
        // "4 k, 19 minutes 4, pace 4:54." and "2nd. 4 seconds off 1st, 4:41 takes it.": the two beats of the line.
        val (split, place) = Regex("(.*pace \\d+:\\d+\\.) (.*)").matchEntire(km)!!.destructured
        trace = kmAt
        cues.play(null, split, place, nudge = LiveCoach.Nudge("rule", 1, lines[i].second))
        var saidAt: Long? = null
        while (saidAt == null && trace < kmAt + 30_000) {
            trace += 1_000
            if (cues.dueNudge() != null) saidAt = trace
        }
        assertEquals(kind, lines[i].first, saidAt)
    }

    @Test
    fun `the player says each km nudge at the second its transcript has`() {
        CuePlayer.holdSpeechUntil = 0L
        cues.init()
        shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).onInitListener.onInit(TextToSpeech.SUCCESS)
        check("t4-free-5k-fast", "Fast start.")
        check("t4-free-10k-fade", "Heart rate's up")
    }
}
