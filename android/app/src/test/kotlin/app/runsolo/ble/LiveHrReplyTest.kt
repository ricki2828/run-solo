package app.runsolo.ble

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config

/** Every case of `test/fixtures/live_hr_v1.json` through [LiveHrReply.parse], and the constants against the fixture. */
@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class LiveHrReplyTest {
    @Test
    fun `constants equal the fixture`() {
        val c = LiveHrFixture.json.getJSONObject("constants")
        assertEquals(c.getInt("ttl_s"), LiveHrContract.TTL_S)
        assertEquals(c.getLong("poll_ms"), LiveHrContract.POLL_MS)
        assertEquals(c.getLong("max_age_ms"), LiveHrContract.MAX_AGE_MS)
        assertEquals(c.getLong("fallback_after_ms"), LiveHrContract.FALLBACK_AFTER_MS)
        assertEquals(c.getInt("switch_back_after_fresh"), LiveHrContract.SWITCH_BACK_AFTER_FRESH)
        assertEquals(c.getInt("restart_retry_s"), LiveHrContract.RESTART_RETRY_S)
        assertEquals(c.getLong("hr_min"), LiveHrContract.HR_MIN)
        assertEquals(c.getLong("hr_max"), LiveHrContract.HR_MAX)
        assertEquals(c.getString("lease_id_pattern"), LiveHrContract.LEASE_ID.pattern)
        assertEquals(LiveHrFixture.json.getJSONObject("provider").getString("authority"), LiveHrContract.AUTHORITY)
        val methods = LiveHrFixture.json.getJSONObject("provider").getJSONArray("methods")
        assertEquals(
            listOf(LiveHrContract.METHOD_START, LiveHrContract.METHOD_HR, LiveHrContract.METHOD_STOP),
            (0 until methods.length()).map { methods.getString(it) },
        )
    }

    @Test
    fun `every fresh case is fresh with the expected bpm`() {
        val cases = LiveHrFixture.array("sample_fresh")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val r = LiveHrReply.parse(LiveHrFixture.map(c.getJSONObject("reply")), LiveHrFixture.lastSeq(c))
            assertTrue("${c.getString("name")}: $r", r is LiveHrReply.Fresh)
            assertEquals(c.getString("name"), c.getInt("expect_hr"), (r as LiveHrReply.Fresh).bpm)
        }
    }

    @Test
    fun `every not-fresh case maps to its kind`() {
        val cases = LiveHrFixture.array("sample_not_fresh")
        assertTrue(cases.isNotEmpty())
        for (c in cases) {
            val r = LiveHrReply.parse(LiveHrFixture.map(c.optJSONObject("reply")), LiveHrFixture.lastSeq(c))
            val expected = when (val kind = c.getString("kind")) {
                "stale" -> LiveHrReply.Stale::class
                "none" -> LiveHrReply.None::class
                "no_contact" -> LiveHrReply.NoContact::class
                "invalid" -> LiveHrReply.Invalid::class
                "lease" -> LiveHrReply.Lease::class
                "refused" -> LiveHrReply.Refused::class
                else -> error("unknown kind $kind")
            }
            assertEquals(c.getString("name"), expected, r::class)
        }
    }

    @Test
    fun `start reject cases are never a lease id the client would send`() {
        // The client only ever sends a pattern-valid lease id, app=run, want=hr; the fixture's rejects are Health's side.
        repeat(50) { assertTrue(LiveHrContract.LEASE_ID.matches(HsLiveHrClient.newLeaseId())) }
        for (c in LiveHrFixture.array("start_reject")) {
            val e = c.getJSONObject("extras")
            val id = e.opt("lease_id")
            val sendable = id is String && LiveHrContract.LEASE_ID.matches(id) && e.optString("app") == "run" && e.optString("want") == "hr"
            assertEquals(c.getString("name"), false, sendable)
        }
    }

    @Test
    fun `no contact keeps its seq and a replayed no contact is stale`() {
        val m = mapOf("ok" to true, "v" to 1, "seq" to 7L, "hr_bpm" to 70, "age_ms" to 10, "contact" to false)
        assertEquals(LiveHrReply.NoContact(7), LiveHrReply.parse(m, 6))
        assertEquals(LiveHrReply.Stale, LiveHrReply.parse(m, 7))
    }

    @Test
    fun `doubles and other types are not numbers`() {
        val base = mapOf("ok" to true, "v" to 1, "seq" to 7, "hr_bpm" to 140, "age_ms" to 10, "contact" to true)
        assertTrue(LiveHrReply.parse(base, 6) is LiveHrReply.Fresh)
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("hr_bpm" to 140.0), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("age_ms" to 1.5), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("seq" to "7"), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("seq" to -1), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("v" to "1"), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("ok" to "true"), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("contact" to 1), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(mapOf("v" to 1), 6))
        assertEquals(LiveHrReply.Invalid, LiveHrReply.parse(base + ("hr_bpm" to Unit), 6))
    }
}
