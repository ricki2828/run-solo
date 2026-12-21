package app.runsolo.ble

import app.runsolo.core.model.HrReading
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** The source rules of `live_hr_v1` with a fake monotonic clock. */
class HrSourceSelectorTest {
    private class Rec : HrSink {
        val events = mutableListOf<String>()
        val readings = mutableListOf<HrReading>()
        override fun reading(reading: HrReading) { readings += reading; events += "hr:${reading.bpm}" }
        override fun noContact() { events += "nocontact" }
        override fun link(connected: Boolean) { events += "link:$connected" }
        override fun startBle() { events += "startBle" }
        override fun stopBle() { events += "stopBle" }
        fun count(e: String) = events.count { it == e }
    }

    private var now = 1_000L
    private lateinit var rec: Rec
    private lateinit var sel: HrSourceSelector
    private val notes = mutableListOf<String>()

    @Before
    fun setUp() {
        now = 1_000L
        rec = Rec()
        notes.clear()
        sel = HrSourceSelector({ now }, rec, { notes += it })
        sel.start()
    }

    private fun advance(ms: Long) { now += ms }

    /** One second of HS fresh samples. */
    private fun hsFresh(bpm: Int = 140) { advance(1000); sel.onHsFresh(bpm); sel.tick() }
    private fun hsMiss() { advance(1000); sel.onHsNotFresh(); sel.tick() }

    @Test
    fun `fresh Health samples are used and connect the link`() {
        hsFresh(140)
        assertEquals(listOf("hr:140", "link:true"), rec.events)
        assertEquals(HrSourceSelector.Source.HS, sel.source)
        assertEquals(0, rec.count("startBle"))
    }

    @Test
    fun `the strap starts at exactly fallback_after_ms and not a millisecond before`() {
        hsFresh()
        val lastFresh = now
        advance(LiveHrContract.FALLBACK_AFTER_MS - 1)
        sel.tick()
        assertEquals(0, rec.count("startBle"))
        advance(1)
        sel.tick()
        assertEquals(1, rec.count("startBle"))
        assertEquals(HrSourceSelector.Source.STRAP, sel.source)
        assertEquals(LiveHrContract.FALLBACK_AFTER_MS, now - lastFresh)
        // Once only, however long Health stays silent.
        repeat(5) { advance(1000); sel.tick() }
        assertEquals(1, rec.count("startBle"))
    }

    @Test
    fun `Health never delivering starts the strap 5 s after the run began`() {
        advance(4999); sel.tick()
        assertEquals(0, rec.count("startBle"))
        advance(1); sel.tick()
        assertEquals(1, rec.count("startBle"))
    }

    @Test
    fun `on the strap its readings are used and Health samples are not`() {
        hsFresh()
        advance(5000); sel.tick()
        sel.onBleLink(true)
        advance(200); sel.onBleReading(HrReading(now, 150))
        advance(300); sel.onHsFresh(99)
        assertEquals(listOf(150), rec.readings.filter { it.bpm != 140 }.map { it.bpm })
    }

    @Test
    fun `flap suppression - Health needs 10 consecutive fresh samples to take over again`() {
        hsFresh()
        advance(5000); sel.tick()
        sel.onBleLink(true)
        // 9 fresh, one miss: the count restarts.
        repeat(9) { advance(1000); sel.onBleReading(HrReading(now, 150)); sel.onHsFresh(120) }
        assertEquals(HrSourceSelector.Source.STRAP, sel.source)
        advance(1000); sel.onHsNotFresh()
        repeat(9) { advance(1000); sel.onBleReading(HrReading(now, 150)); sel.onHsFresh(120) }
        assertEquals(HrSourceSelector.Source.STRAP, sel.source)
        assertEquals(0, rec.count("stopBle"))
        // The 10th in a row switches back and releases the strap.
        advance(1000); sel.onBleReading(HrReading(now, 150)); sel.onHsFresh(121)
        assertEquals(HrSourceSelector.Source.HS, sel.source)
        assertEquals(1, rec.count("stopBle"))
        assertEquals(121, rec.readings.last().bpm)
        assertTrue(notes.any { it.contains("Health Supreme") })
    }

    @Test
    fun `no contact and stale polls also reset the streak`() {
        hsFresh()
        advance(5000); sel.tick()
        repeat(9) { advance(1000); sel.onHsFresh(120) }
        advance(1000); sel.onHsNoContact()
        repeat(9) { advance(1000); sel.onHsFresh(120) }
        assertEquals(HrSourceSelector.Source.STRAP, sel.source)
        advance(1000); sel.onHsFresh(120)
        assertEquals(HrSourceSelector.Source.HS, sel.source)
    }

    @Test
    fun `reconnect recovery - Health returns after the fallback while the strap is silent`() {
        hsFresh()
        advance(5000); sel.tick()
        // The strap hunt delivers nothing; Health comes back: its samples are used straight away.
        advance(1000); sel.onHsFresh(133)
        assertEquals(133, rec.readings.last().bpm)
        assertEquals(HrSourceSelector.Source.STRAP, sel.source)
        repeat(9) { advance(1000); sel.onHsFresh(133) }
        assertEquals(HrSourceSelector.Source.HS, sel.source)
        assertEquals(1, rec.count("stopBle"))
    }

    @Test
    fun `stale Health polls for over 5 s fall back automatically`() {
        hsFresh()
        repeat(4) { hsMiss() }
        assertEquals(0, rec.count("startBle"))
        hsMiss()
        assertEquals(1, rec.count("startBle"))
    }

    @Test
    fun `no contact from Health is reported while Health is the source, not on the strap`() {
        hsFresh()
        advance(1000); sel.onHsNoContact()
        assertEquals(1, rec.count("nocontact"))
        advance(5000); sel.tick()
        advance(1000); sel.onHsNoContact()
        assertEquals(1, rec.count("nocontact"))
        sel.onBleReading(HrReading(now, 90))
        sel.onBleNoContact()
        assertEquals(2, rec.count("nocontact"))
    }

    @Test
    fun `both lost - link drops only after Health is gone and the strap had its grace`() {
        hsFresh()
        val lastFresh = now
        advance(5000); sel.tick() // strap hunt starts, never links
        assertFalse(rec.events.contains("link:false"))
        advance(HrSourceSelector.BLE_GRACE_MS - 1); sel.tick()
        assertFalse(rec.events.contains("link:false"))
        advance(1); sel.tick()
        assertEquals(1, rec.count("link:false"))
        assertTrue(now - lastFresh >= LiveHrContract.FALLBACK_AFTER_MS + HrSourceSelector.BLE_GRACE_MS)
        // Health recovering reconnects the link.
        advance(1000); sel.onHsFresh(130)
        assertEquals("link:true", rec.events.last { it.startsWith("link:") })
    }

    @Test
    fun `strap off the wrist with no direct strap link is no contact, never a disconnect`() {
        hsFresh()
        repeat(60) { advance(1000); sel.onHsNoContact(); sel.tick() }
        assertEquals(0, rec.count("link:false"))
        // Health keeps answering (no contact), so only the strap hunt starts; the link never reports lost.
        assertEquals(1, rec.count("startBle"))
    }

    @Test
    fun `a run with no strap and no Health samples emits no link events at all`() {
        repeat(60) { advance(1000); sel.onHsNotFresh(); sel.tick() }
        assertEquals(1, rec.count("startBle"))
        assertEquals(emptyList<String>(), rec.events.filter { it.startsWith("link:") })
    }

    @Test
    fun `a poll landing before the tick still hands over without dropping the link`() {
        hsFresh()
        advance(LiveHrContract.FALLBACK_AFTER_MS)
        sel.onHsNotFresh() // the poll beats the 1 Hz tick
        assertEquals(1, rec.count("startBle"))
        assertEquals(0, rec.count("link:false"))
        sel.tick()
        assertEquals(0, rec.count("link:false"))
        assertEquals(listOf("link:true"), rec.events.filter { it.startsWith("link:") })
    }

    @Test
    fun `a strap disconnect during the hunt does not hide recovering Health samples`() {
        hsFresh()
        advance(5000); sel.tick()
        advance(100); sel.onBleNoContact() // never linked: not a strap delivering
        advance(100); sel.onHsFresh(133)
        assertEquals(133, rec.readings.last().bpm)
    }

    @Test
    fun `strap linking keeps the link up after Health drops`() {
        hsFresh()
        advance(5000); sel.tick()
        sel.onBleLink(true)
        repeat(30) { advance(1000); sel.tick() }
        assertEquals(0, rec.count("link:false"))
        // The strap goes: Health is long gone and the grace is spent, so both are lost.
        sel.onBleLink(false)
        assertEquals(1, rec.count("link:false"))
    }

    @Test
    fun `Health going quiet clears the shown bpm after max_age, once`() {
        hsFresh(150)
        advance(LiveHrContract.MAX_AGE_MS - 1); sel.tick()
        assertEquals(0, rec.count("nocontact"))
        advance(1); sel.tick()
        assertEquals(1, rec.count("nocontact"))
        advance(1000); sel.tick()
        assertEquals(1, rec.count("nocontact"))
    }

    @Test
    fun `a stale poll clears the shown bpm too`() {
        hsFresh(150)
        advance(LiveHrContract.MAX_AGE_MS); sel.onHsNotFresh()
        assertEquals(1, rec.count("nocontact"))
    }

    @Test
    fun `no contact right after a passed-through Health sample on the strap still clears`() {
        hsFresh()
        advance(5000); sel.tick() // strap hunt, silent
        advance(100); sel.onHsFresh(133) // passed through
        val before = rec.count("nocontact")
        advance(100); sel.onHsNoContact()
        assertEquals(before + 1, rec.count("nocontact"))
    }

    @Test
    fun `a failed strap hunt disconnect does not clear a recovering Health sample`() {
        hsFresh()
        advance(5000); sel.tick()
        advance(100); sel.onHsFresh(133)
        val before = rec.count("nocontact")
        advance(100); sel.onBleNoContact() // never linked, never delivered
        assertEquals(before, rec.count("nocontact"))
    }

    @Test
    fun `a strap that was delivering can report no contact`() {
        hsFresh()
        advance(5000); sel.tick()
        sel.onBleLink(true)
        advance(100); sel.onBleReading(HrReading(now, 150))
        val before = rec.count("nocontact")
        advance(100); sel.onBleNoContact()
        assertEquals(before + 1, rec.count("nocontact"))
    }

    @Test
    fun `events before start and after stop do nothing`() {
        val r = Rec()
        val s = HrSourceSelector({ now }, r)
        s.onHsFresh(140); s.tick(); s.onBleReading(HrReading(now, 1))
        assertEquals(emptyList<String>(), r.events)
        s.start(); s.stop()
        s.onHsFresh(140); s.tick(); s.onHsNoContact(); s.onBleLink(true)
        assertEquals(emptyList<String>(), r.events)
    }
}
