package app.runsolo.ble

import android.content.Context
import app.runsolo.platform.RecorderApiImpl
import app.runsolo.record.RecorderService
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.annotation.Config

/** "Use Health Supreme for strap HR": default resolution, persistence, and OFF never reaching the Health code. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class HsLiveHrSettingTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private val prefs get() = context.getSharedPreferences(RecorderService.PREFS, Context.MODE_PRIVATE)

    @Before
    fun clear() {
        prefs.edit().clear().commit()
    }

    @Test
    fun `default resolution table`() {
        // override, verified -> enabled
        assertTrue(HsLiveHrSetting.resolve(null, true)) // installed + pinned -> ON
        assertFalse(HsLiveHrSetting.resolve(null, false)) // not installed, or pin fails -> OFF
        assertFalse(HsLiveHrSetting.resolve(false, true)) // user forced OFF wins
        assertFalse(HsLiveHrSetting.resolve(false, false))
        assertTrue(HsLiveHrSetting.resolve(true, true))
        assertFalse(HsLiveHrSetting.resolve(true, false)) // a forced ON cannot make an unverified Health trusted
    }

    @Test
    fun `the user's choice persists and null clears it`() {
        assertNull(HsLiveHrSetting.userChoice(prefs))
        HsLiveHrSetting.setOverride(prefs, false)
        assertEquals(false, HsLiveHrSetting.userChoice(prefs))
        assertFalse(HsLiveHrSetting.enabled(prefs, true))
        HsLiveHrSetting.setOverride(prefs, true)
        assertEquals(true, HsLiveHrSetting.userChoice(prefs))
        HsLiveHrSetting.setOverride(prefs, null)
        assertNull(HsLiveHrSetting.userChoice(prefs))
        assertTrue(HsLiveHrSetting.enabled(prefs, true))
    }

    @Test
    fun `OFF never constructs a feed and never even checks Health`() {
        HsLiveHrSetting.setOverride(prefs, false)
        var checked = 0
        val factory = RecorderApiImpl(context).hsHrFeedFactory(buildAllows = true) { checked++; true }
        assertNull(factory)
        assertEquals(0, checked)
    }

    @Test
    fun `a build that may not use the bus (Play) never builds a feed or checks Health`() {
        var checked = 0
        assertNull(RecorderApiImpl(context).hsHrFeedFactory(buildAllows = false) { checked++; true })
        assertEquals(0, checked)
    }

    @Test
    fun `an unverified Health gives the strap-only path`() {
        assertNull(RecorderApiImpl(context).hsHrFeedFactory(buildAllows = true) { false })
        HsLiveHrSetting.setOverride(prefs, true)
        assertNull(RecorderApiImpl(context).hsHrFeedFactory(buildAllows = true) { false })
    }

    @Test
    fun `installed and pinned gives a factory by default, and it builds a feed lazily`() {
        val factory = RecorderApiImpl(context).hsHrFeedFactory(buildAllows = true) { true }
        assertNotNull(factory) // nothing is built until a recording attaches its sensors
    }

    @Test
    fun `no Health Supreme in the test environment reads as unavailable`() {
        val state = HsLiveHrSetting.state(context, prefs)
        assertEquals(false, state["available"])
        assertEquals(false, state["enabled"])
        assertNull(state["override"])
    }
}
