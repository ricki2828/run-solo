package app.runsolo.ble

import android.os.Handler
import android.os.Looper
import app.runsolo.core.model.HrReading
import java.util.concurrent.Executors
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

/** The feed's thread hop and its silence after stop. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class HsHrFeedTest {
    private class Rec : HrSink {
        val events = mutableListOf<String>()
        override fun reading(reading: HrReading) { events += "hr:${reading.bpm}" }
        override fun noContact() { events += "nocontact" }
        override fun link(connected: Boolean) { events += "link:$connected" }
        override fun startBle() { events += "startBle" }
        override fun stopBle() { events += "stopBle" }
    }

    private val looper = Looper.getMainLooper()
    private var now = 1_000L
    private val rec = Rec()
    private var emit: ((LiveHrReply) -> Unit)? = null
    private val transportCalls = mutableListOf<String>()

    private fun feed(): HsHrFeed {
        val sel = HrSourceSelector({ now }, rec)
        return HsHrFeed(sel, Handler(looper), { onReply ->
            emit = onReply
            HsLiveHrClient(
                transport = { m, _ -> transportCalls += m; null },
                trusted = { false }, // the real poll thread makes no calls
                clock = { now },
                executor = Executors.newSingleThreadScheduledExecutor { r -> Thread(r).also { it.isDaemon = true } },
                onReply = {},
            )
        })
    }

    @Test
    fun `a reply from the poll thread reaches the sink on the main looper`() {
        val f = feed()
        f.start()
        emit!!(LiveHrReply.Fresh(141, 1, 10))
        assertTrue(rec.events.isEmpty()) // not yet: posted to main
        shadowOf(looper).idle()
        assertEquals(listOf("hr:141", "link:true"), rec.events)
        f.stop()
    }

    @Test
    fun `after stop nothing reaches the sink, including what was already posted`() {
        val f = feed()
        f.start()
        emit!!(LiveHrReply.Fresh(141, 1, 10))
        f.bleListener.onReading(HrReading(now, 99))
        f.stop()
        shadowOf(looper).idle()
        assertTrue(rec.events.isEmpty())
        emit!!(LiveHrReply.Fresh(142, 2, 10))
        f.bleListener.onLink(true)
        shadowOf(looper).idle()
        assertTrue(rec.events.isEmpty())
        assertTrue(transportCalls.isEmpty()) // untrusted: no call ever left the client
    }

    @Test
    fun `the 1 Hz timer drives the fallback and stops with the feed`() {
        val f = feed()
        f.start()
        now += 5_000
        shadowOf(looper).idleFor(java.time.Duration.ofMillis(1_000))
        assertEquals(listOf("startBle"), rec.events.filter { it == "startBle" })
        f.stop()
        now += 60_000
        shadowOf(looper).idleFor(java.time.Duration.ofMillis(5_000))
        assertEquals(1, rec.events.count { it == "startBle" })
    }

    @Test
    fun `start is once only and a stopped feed never starts`() {
        val f = feed()
        f.stop()
        f.start()
        now += 6_000
        shadowOf(looper).idleFor(java.time.Duration.ofMillis(2_000))
        assertTrue(rec.events.isEmpty())
    }
}
