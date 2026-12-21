package app.runsolo.platform

import android.content.Context
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** The guardrail fields survive the prefs round trip, and a later set (even a clear) never leaves yesterday's flag behind. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class VoiceCoachGuardrailPrefsTest {
    private val context: Context = RuntimeEnvironment.getApplication()

    private fun cfg(guard: Boolean?, hi: Double?) =
        VoiceCoachConfig(enabled = true, full = true, slowerIsFine = false, recoveryGuardrail = guard, strainTargetHi = hi)

    @Test
    fun `the flag and the strain target round trip`() {
        val api = RecorderApiImpl(context)
        api.setVoiceCoach(cfg(true, 14.5))
        val back = api.voiceCoachFromPrefs()!!
        assertTrue(back.recoveryGuardrail)
        assertEquals(14.5, back.strainTargetHi)
    }

    @Test
    fun `a later set without them clears both`() {
        val api = RecorderApiImpl(context)
        api.setVoiceCoach(cfg(true, 14.5))
        api.setVoiceCoach(cfg(null, null))
        val back = api.voiceCoachFromPrefs()!!
        assertFalse(back.recoveryGuardrail)
        assertNull(back.strainTargetHi)
    }

    @Test
    fun `an out of range strain target reads as absent`() {
        val api = RecorderApiImpl(context)
        api.setVoiceCoach(cfg(false, 99.0))
        assertNull(api.voiceCoachFromPrefs()!!.strainTargetHi)
    }
}
