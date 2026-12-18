package app.runsolo.record

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import app.runsolo.core.live.CueComposer
import app.runsolo.core.live.SpeechClock
import app.runsolo.core.model.CueKind
import java.time.Duration
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotSame
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowTextToSpeech

/**
 * A km line is said in beats (distance/time/pace, the place, the extras) with a real 2.5 s silence between them
 * (Ricki, 18-Dec-2026): the silence is the player's own timer, the line stays in flight across it so the music is
 * paused once and not released between beats, and pause, mute or a step cue end it cleanly.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CuePlayerBeatsTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val audio = shadowOf(context.getSystemService(Context.AUDIO_SERVICE) as AudioManager)
    private lateinit var cues: CuePlayer

    @Before
    fun start() {
        CuePlayer.holdSpeechUntil = 0L
        audio.setIsMusicActive(true)
        audio.setActivePlaybackConfigurationsFor(listOf(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).build()))
        cues = CuePlayer(context)
        cues.init()
        shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).onInitListener.onInit(TextToSpeech.SUCCESS)
        idle()
    }

    @After
    fun release() {
        CuePlayer.holdSpeechUntil = 0L
        cues.release()
    }

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun advanceMs(ms: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofMillis(ms))

    private fun spoken() = shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).spokenTextList.toList()

    private fun gain() = audio.lastAudioFocusRequest.audioFocusRequest.focusGain

    private fun givenBack() = audio.lastAbandonedAudioFocusRequest === audio.lastAudioFocusRequest.audioFocusRequest

    private fun km() = cues.play(null, "3 k, 15 minutes 20, pace 5:07.", "2nd, 4 seconds behind.", tail = "Zone 3.", key = "km:3")

    private val b1 = "3 k, 15 minutes 20, pace 5:07."
    private val b2 = "2nd, 4 seconds behind."
    private val b3 = "Zone 3."

    @Test
    fun `the km line is said in three beats 2_5 s apart`() {
        km()
        idle()
        assertEquals(listOf(b1), spoken())
        advanceMs(2_400)
        assertEquals("not before the gap is over", listOf(b1), spoken())
        advanceMs(200)
        assertEquals(listOf(b1, b2), spoken())
        advanceMs(2_300) // beat 2 was said at 2.5 s; beat 3 is due at 5.0 s
        assertEquals("not before the second gap is over", listOf(b1, b2), spoken())
        advanceMs(300)
        assertEquals(listOf(b1, b2, b3), spoken())
        assertEquals(CueComposer.BEAT_GAP_MS, 2_500L)
        assertEquals(listOf("spoken"), cues.drainOutcomes().map { it.outcome }.filter { it == "spoken" })
    }

    @Test
    fun `the music is paused once for the whole line and given back after the last beat`() {
        km()
        idle()
        val request = audio.lastAudioFocusRequest.audioFocusRequest
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        advanceMs(1_200) // in the first gap
        assertTrue("not released in the gap", !givenBack())
        assertEquals("still a pause, not a duck", AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        advanceMs(1_400) // beat 2 started
        advanceMs(2_000) // in the second gap
        assertTrue("not released in the second gap", !givenBack())
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        assertSame("one focus request, not one per beat", request, audio.lastAudioFocusRequest.audioFocusRequest)
        advanceMs(5_000)
        assertEquals(listOf(b1, b2, b3), spoken())
        assertTrue(givenBack())
    }

    @Test
    fun `a pause in the gap says no more beats and gives the music back`() {
        km()
        idle()
        advanceMs(1_000)
        cues.dropNudge()
        idle()
        advanceMs(10_000)
        assertEquals(listOf(b1), spoken())
        assertTrue(givenBack())
        assertEquals(listOf("cut:paused"), cues.drainOutcomes().map { it.outcome }.filter { it.startsWith("cut:") })
    }

    @Test
    fun `a step cue in the gap is said at once and the km line does not come back`() {
        km()
        idle()
        advanceMs(1_000)
        cues.play(CueKind.phaseEnd, "Go. Rep 2")
        idle()
        assertEquals(listOf(b1, "Go. Rep 2"), spoken())
        advanceMs(10_000)
        assertEquals(listOf(b1, "Go. Rep 2"), spoken())
        assertTrue(givenBack())
    }

    @Test
    fun `the stop cue in a gap ends the km line`() {
        km()
        idle()
        advanceMs(1_000)
        cues.play(CueKind.stop, "Run saved")
        idle()
        advanceMs(10_000)
        assertEquals(listOf(b1, "Run saved"), spoken())
    }

    @Test
    fun `turning the cues off in the gap says no more beats`() {
        km()
        idle()
        advanceMs(1_000)
        cues.enabled = false
        advanceMs(10_000)
        assertEquals(listOf(b1), spoken())
        assertTrue(givenBack())
    }

    @Test
    fun `the countdown in a gap ends the km line`() {
        km()
        idle()
        advanceMs(1_000)
        cues.play(CueKind.countdown, null)
        advanceMs(10_000)
        assertEquals(listOf(b1), spoken())
    }

    @Test
    fun `the speech clock counts the silences so a following cue knows when the line is done`() {
        val before = SystemClock.elapsedRealtime()
        km()
        val words = (b1 + " " + b2 + " " + b3).split(" ").size
        assertEquals(before + words * SpeechClock.MS_PER_WORD + 2 * CueComposer.BEAT_GAP_MS, cues.speechBusyUntil)
    }

    @Test
    fun `a line that cuts the km line in its gap takes the unsaid beats out of the clock`() {
        km()
        idle()
        advanceMs(1_000) // in the first gap; the line was estimated to end about 5 s later
        val busyBefore = cues.speechBusyUntil
        cues.announce("Paused")
        idle()
        val t = SystemClock.elapsedRealtime()
        assertTrue("busy until ${cues.speechBusyUntil} now $t", cues.speechBusyUntil < busyBefore)
        assertTrue("only the new line's words remain", cues.speechBusyUntil <= t + 2 * SpeechClock.MS_PER_WORD)
    }

    @Test
    fun `hard effort keeps the pauses`() {
        cues.hardEffort = true
        km()
        idle()
        advanceMs(2_600)
        assertEquals(listOf(b1, b2), spoken())
    }

    @Test
    fun `a compare that is not wanted leaves a plain one beat line`() {
        cues.play(null, "3 k, 15 minutes 20, pace 5:07.", null, key = "km:3")
        idle()
        advanceMs(10_000)
        assertEquals(listOf(b1), spoken())
        assertTrue(givenBack())
    }

    @Test
    fun `a structure cue with a compare stays one utterance`() {
        cues.play(CueKind.phaseEnd, "Rep 2 done.", "Faster than rep 1.")
        idle()
        advanceMs(10_000)
        assertEquals(listOf("Rep 2 done. Faster than rep 1."), spoken())
        assertNotSame(null, audio.lastAbandonedAudioFocusRequest)
    }
}
