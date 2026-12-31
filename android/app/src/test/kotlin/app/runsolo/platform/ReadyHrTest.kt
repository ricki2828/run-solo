package app.runsolo.platform

import android.content.Context
import android.os.Handler
import android.os.Looper
import app.runsolo.ble.BleHolder
import app.runsolo.ble.HrLinkStatus
import app.runsolo.ble.HrSourceSelector
import app.runsolo.ble.HsHrFeed
import app.runsolo.ble.HsLiveHrClient
import app.runsolo.ble.LiveHrReply
import app.runsolo.ble.ReadyHr
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.Units
import app.runsolo.record.RecorderService
import app.runsolo.record.RecordingSession
import java.io.File
import java.time.Duration
import java.util.concurrent.Executors
import org.junit.After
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
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config
import org.robolectric.shadows.ShadowStatFs

/**
 * Start/Ready with Health Supreme holding the strap: the chip read only the direct strap link, which is never opened then,
 * so it said CONNECTING for good although the run got its heart rate after GO.
 */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class ReadyHrTest {
    private class FakeStrap : StrapScreenWant {
        var wants = 0
        var releases = 0
        override fun wants() { wants++ }
        override fun releases() { releases++ }
    }

    private val context: Context = RuntimeEnvironment.getApplication()
    private val looper = Looper.getMainLooper()
    private var now = 1_000L
    private var seq = 0L
    private var feeds = 0
    private var emit: (LiveHrReply) -> Unit = {}
    private val strap = FakeStrap()
    private val none = HrLinkStatus(false, null)

    private val api = RecorderApiImpl(context, strap, readyFeed = { sink ->
        feeds++
        HsHrFeed(HrSourceSelector({ now }, sink), Handler(looper), { onReply ->
            emit = onReply
            HsLiveHrClient(
                transport = { _, _ -> null },
                trusted = { false }, // the real poll thread makes no calls
                clock = { now },
                executor = Executors.newSingleThreadScheduledExecutor { r -> Thread(r).also { it.isDaemon = true } },
                onReply = {},
            )
        })
    })

    @Before
    fun setUp() {
        // Robolectric reports an empty disk: every start would be refused as low on storage.
        ShadowStatFs.registerStats(context.filesDir.path, 1_000_000, 1_000_000, 1_000_000)
    }

    @After
    fun tearDown() {
        RecorderService.pending?.abortStart() // its recorder thread and tick end with the test
        RecorderService.pending = null
        api.stopStrapHunt()
        shadowOf(looper).idleFor(Duration.ofSeconds(10))
        // The process-wide strap client keeps this test's context (and its trail file): the next test class needs its own.
        BleHolder::class.java.getDeclaredField("client").apply { isAccessible = true }.set(null, null)
    }

    private fun fresh(bpm: Int) {
        emit(LiveHrReply.Fresh(bpm, ++seq, 10))
        shadowOf(looper).idle()
    }

    private fun pass(ms: Long) {
        repeat((ms / 1_000).toInt()) {
            now += 1_000
            shadowOf(looper).idleFor(Duration.ofMillis(1_000))
        }
    }

    private fun shown() = ReadyHr.current?.status(none) ?: none

    @Test
    fun `Ready shows the heart rate Health Supreme has, and leaves the strap alone`() {
        api.startStrapHunt()
        assertEquals(none, shown())
        fresh(72)
        assertEquals(HrLinkStatus(true, 72), shown())
        assertEquals(0, strap.wants)
        val status = BleApiImpl(context).bleStatus()
        assertTrue(status.connected)
        assertEquals(72L, status.lastHr)
    }

    @Test
    fun `strap off the wrist is linked with no reading`() {
        api.startStrapHunt()
        fresh(72)
        emit(LiveHrReply.NoContact(++seq))
        shadowOf(looper).idle()
        assertEquals(HrLinkStatus(true, null), shown())
    }

    @Test
    fun `a heart rate that stops coming does not stay on the chip`() {
        api.startStrapHunt()
        fresh(72)
        pass(3_000)
        assertNull(shown().bpm)
        pass(15_000)
        assertFalse(shown().connected)
    }

    @Test
    fun `no sample for 5 s asks for the strap, once, and shows the strap's own link`() {
        api.startStrapHunt()
        pass(4_000)
        assertEquals(0, strap.wants)
        pass(6_000)
        assertEquals(1, strap.wants)
        assertEquals(HrLinkStatus(true, 88), ReadyHr.current!!.status(HrLinkStatus(true, 88)))
        repeat(10) { fresh(70) } // Health is back for good: the strap is Health's again
        assertEquals(1, strap.releases)
        assertEquals(HrLinkStatus(true, 70), shown())
        // The strap's link lingers a few seconds after Health is back: its last bpm never stands in for Health's silence.
        emit(LiveHrReply.NoContact(++seq))
        shadowOf(looper).idle()
        assertEquals(HrLinkStatus(true, null), ReadyHr.current!!.status(HrLinkStatus(true, 88)))
    }

    @Test
    fun `one stray Health sample does not replace a working strap`() {
        api.startStrapHunt()
        pass(6_000)
        fresh(72)
        assertEquals(HrLinkStatus(true, 135), ReadyHr.current!!.status(HrLinkStatus(true, 135)))
    }

    @Test
    fun `back on Ready within the handover, the strap is let go and Health is asked first again`() {
        api.startStrapHunt()
        pass(6_000)
        assertEquals(null, api.start(RecordMode.TREADMILL, null, app.runsolo.platform.Units.KM, null, null, null).error)
        api.stopStrapHunt()
        RecorderService.pending!!.abortStart() // discarded at once
        RecorderService.pending = null
        api.startStrapHunt()
        assertEquals(1, strap.wants)
        assertEquals(1, strap.releases)
        assertEquals(2, feeds)
    }

    @Test
    fun `a Start opened over a run leaves the handover running`() {
        api.startStrapHunt()
        pass(6_000)
        assertEquals(null, api.start(RecordMode.TREADMILL, null, app.runsolo.platform.Units.KM, null, null, null).error)
        api.stopStrapHunt()
        api.startStrapHunt()
        assertEquals(1, feeds)
        shadowOf(looper).idleFor(Duration.ofMillis(6_000))
        assertEquals(1, strap.releases)
    }

    @Test
    fun `asked for in the background, it waits for the app to be in front`() {
        api.inFront = false
        api.startStrapHunt()
        assertEquals(0, feeds)
        api.inFront = true
        assertEquals(1, feeds)
    }

    @Test
    fun `changing the setting over Ready asks again, and does nothing off Ready`() {
        api.refreshStrapHunt()
        assertEquals(0, feeds)
        api.startStrapHunt()
        api.refreshStrapHunt()
        assertEquals(2, feeds)
        assertNotNull(ReadyHr.current)
    }

    @Test
    fun `asking twice makes one feed, and leaving Ready ends it`() {
        api.startStrapHunt()
        api.startStrapHunt()
        assertEquals(1, feeds)
        fresh(72)
        api.stopStrapHunt()
        assertNull(ReadyHr.current)
        assertFalse(BleApiImpl(context).bleStatus().connected)
        api.startStrapHunt() // back in front
        assertEquals(2, feeds)
        assertNotNull(ReadyHr.current)
    }

    @Test
    fun `during a run no second Health lease is taken`() {
        RecorderService.pending = RecordingSession(context, "r1", RunMode.treadmill, null, Units.km, null, volumeKeyLaps = false)
        api.startStrapHunt()
        assertEquals(0, feeds)
        assertNull(ReadyHr.current)
    }

    @Test
    fun `GO ends Ready's lease before the run, and keeps a strap Ready connected until the run asks for it`() {
        api.startStrapHunt()
        pass(6_000)
        assertEquals(1, strap.wants)
        val r = api.start(RecordMode.TREADMILL, null, app.runsolo.platform.Units.KM, null, null, null)
        assertEquals(null, r.error)
        assertNull(ReadyHr.current)
        api.stopStrapHunt() // the screens go
        assertEquals(0, strap.releases)
        shadowOf(looper).idleFor(Duration.ofMillis(4_000))
        assertEquals(0, strap.releases)
        shadowOf(looper).idleFor(Duration.ofMillis(2_000))
        assertEquals(1, strap.releases)
    }

    @Test
    fun `a run that cannot start gives Ready its heart rate back`() {
        api.startStrapHunt()
        pass(6_000)
        assertEquals(1, strap.wants)
        File(context.filesDir, "journals").writeText("") // a file where the folder must go: the journal cannot open
        val r = api.start(RecordMode.TREADMILL, null, app.runsolo.platform.Units.KM, null, null, null)
        assertEquals(StartError.START_FAILED, r.error)
        assertEquals("a second feed, for the Ready still on screen", 2, feeds)
        assertEquals(1, strap.releases)
        assertNotNull(ReadyHr.current)
        fresh(71)
        assertEquals(HrLinkStatus(true, 71), shown())
    }
}
