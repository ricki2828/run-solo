package app.runsolo.record

import android.content.Context
import android.os.Handler
import android.os.Looper
import app.runsolo.ble.BleTrail
import app.runsolo.ble.HrSink
import app.runsolo.ble.HrSourceSelector
import app.runsolo.ble.HsHrFeed
import app.runsolo.ble.HsLiveHrClient
import app.runsolo.core.model.HrReading
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.Units
import java.io.File
import java.util.concurrent.Executors
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.RuntimeEnvironment
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The recorder's side of the Health-Supreme-backed HR: nothing outlives its source, nothing runs after finish. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [34])
class RecordingSessionHsHrTest {
    private val context: Context = RuntimeEnvironment.getApplication()
    private var sink: HrSink? = null

    private fun session(): RecordingSession {
        val s = RecordingSession(context, "hs-hr-1", RunMode.treadmill, null, Units.km, null, volumeKeyLaps = false)
        s.hsHrFeedFactory = { snk ->
            sink = snk
            HsHrFeed(
                HrSourceSelector({ 0L }, snk),
                Handler(Looper.getMainLooper()),
                { onReply ->
                    HsLiveHrClient(
                        transport = { _, _ -> null },
                        trusted = { false },
                        clock = { 0L },
                        executor = Executors.newSingleThreadScheduledExecutor { r -> Thread(r).also { it.isDaemon = true } },
                        onReply = onReply,
                    )
                },
            )
        }
        s.startNew("d", "a", "UTC")
        s.attachSensors(preferRawGps = false, cuesEnabled = false)
        return s
    }

    private fun trail(): String =
        File(context.filesDir, BleTrail.FILE).takeIf { it.exists() }?.readText().orEmpty()

    @Test
    fun `losing the link clears the shown bpm`() {
        val s = session()
        sink!!.reading(HrReading(1, 150))
        assertEquals(150, s.notificationContent().hr)
        sink!!.link(false)
        assertNull(s.notificationContent().hr)
    }

    @Test
    fun `no contact clears the shown bpm`() {
        val s = session()
        sink!!.reading(HrReading(1, 150))
        sink!!.noContact()
        assertNull(s.notificationContent().hr)
    }

    @Test
    fun `after finish, startBle stopBle and readings do nothing`() {
        val s = session()
        s.discardRun()
        shadowOf(Looper.getMainLooper()).idle()
        sink!!.startBle()
        sink!!.stopBle()
        sink!!.reading(HrReading(1, 150))
        shadowOf(Looper.getMainLooper()).idle()
        assertFalse(trail().contains("want run"))
    }

    @Test
    fun `while recording, startBle wants the strap`() {
        session()
        sink!!.startBle()
        shadowOf(Looper.getMainLooper()).idle()
        assertEquals(true, trail().contains("want run"))
    }
}
