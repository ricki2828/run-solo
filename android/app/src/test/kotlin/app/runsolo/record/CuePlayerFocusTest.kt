package app.runsolo.record

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioManager
import android.os.Looper
import android.os.SystemClock
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import app.runsolo.core.model.CueKind
import java.time.Duration
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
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

/** Spoken lines pause playing music, tones only duck it, and the focus is always given back. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class CuePlayerFocusTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val audio = shadowOf(context.getSystemService(Context.AUDIO_SERVICE) as AudioManager)
    private lateinit var cues: CuePlayer

    @Before
    fun start() {
        CuePlayer.holdSpeechUntil = 0L
        audio.setIsMusicActive(true)
        playing(AudioAttributes.USAGE_MEDIA)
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

    private fun playing(usage: Int) = audio.setActivePlaybackConfigurationsFor(listOf(AudioAttributes.Builder().setUsage(usage).build()))

    private fun idle() = shadowOf(Looper.getMainLooper()).idle()

    private fun advance(seconds: Long) = shadowOf(Looper.getMainLooper()).idleFor(Duration.ofSeconds(seconds))

    private fun spoken() = shadowOf(ShadowTextToSpeech.getLastTextToSpeechInstance()).spokenTextList

    private fun gain() = audio.lastAudioFocusRequest.audioFocusRequest.focusGain

    private fun assertGivenBack() = assertSame(audio.lastAudioFocusRequest.audioFocusRequest, audio.lastAbandonedAudioFocusRequest)

    private fun pauseSetting(on: Boolean) {
        context.getSharedPreferences(RecorderService.PREFS, Context.MODE_PRIVATE).edit()
            .putBoolean(RecorderService.PREF_PAUSE_MUSIC, on).commit()
    }

    @Test
    fun `a spoken line pauses playing music by default and gives the focus back`() {
        cues.announce("Hello there")
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        idle()
        assertTrue(spoken().contains("Hello there"))
        assertGivenBack()
    }

    @Test
    fun `with the setting off a spoken line only ducks`() {
        pauseSetting(false)
        cues.announce("Hello there")
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK, gain())
        idle()
        assertGivenBack()
    }

    @Test
    fun `with no music playing a spoken line only ducks`() {
        audio.setIsMusicActive(false)
        cues.announce("Hello there")
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK, gain())
    }

    @Test
    fun `countdown tones only duck and give the focus back`() {
        cues.play(CueKind.countdown, null)
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK, gain())
        advance(4)
        assertGivenBack()
    }

    @Test
    fun `a spoken line during the countdown asks again for a pause`() {
        cues.play(CueKind.countdown, null)
        cues.announce("Go now")
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        advance(4)
        assertGivenBack()
    }

    @Test
    fun `a denied focus request still says the line and is logged`() = refused(AudioManager.AUDIOFOCUS_REQUEST_FAILED)

    @Test
    fun `a delayed focus request still says the line and is logged`() = refused(AudioManager.AUDIOFOCUS_REQUEST_DELAYED)

    @Test
    fun `a started line that never finishes does not keep the music paused`() {
        val tts = ShadowTextToSpeech.getLastTextToSpeechInstance()
        val real = shadowOf(tts).utteranceProgressListener
        // The engine takes the line and then says nothing more than that it started.
        tts.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) {}

            override fun onDone(utteranceId: String?) {}

            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) {}
        })
        cues.announce("Hello there")
        real.onStart("cue-1.1")
        idle()
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        // Two words at 400 ms plus the 3 s margin.
        advance(5)
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK, gain())
    }

    @Test
    fun `the pause is asked for after the countdown's Go hold, not before`() {
        CuePlayer.holdSpeechUntil = SystemClock.elapsedRealtime() + CuePlayer.GO_HOLD_MS
        cues.announce("Hello there")
        assertNull(audio.lastAudioFocusRequest)
        advance(2)
        assertEquals(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT, gain())
        assertGivenBack()
    }

    @Test
    fun `the journal's music flag ignores our own guidance audio`() {
        playing(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        cues.drainOutcomes()
        cues.announce("Hello there")
        val outcomes = cues.drainOutcomes().map { it.outcome }
        assertTrue(outcomes.toString(), outcomes.any { it.startsWith("line:m=0 out=") })
    }

    private fun refused(response: Int) {
        cues.drainOutcomes()
        audio.setNextFocusRequestResponse(response)
        cues.announce("Hello there")
        idle()
        assertTrue(spoken().contains("Hello there"))
        val outcomes = cues.drainOutcomes().map { it.outcome }
        assertTrue(outcomes.toString(), "focus_denied" in outcomes)
        assertTrue(outcomes.toString(), "spoken" in outcomes)
        assertTrue(outcomes.toString(), outcomes.any { it.startsWith("line:m=1 out=") })
    }
}
