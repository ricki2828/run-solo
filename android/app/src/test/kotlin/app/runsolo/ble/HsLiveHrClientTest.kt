package app.runsolo.ble

import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The lease, retry and fail-closed rules of [HsLiveHrClient], one poll at a time on a fake clock. */
class HsLiveHrClientTest {
    private class Call(val method: String, val extras: Map<String, String>)

    private inner class Rig(
        var trust: Boolean = true,
        startReply: Map<String, Any?>? = STREAMING,
    ) {
        val calls = mutableListOf<Call>()
        val replies = mutableListOf<LiveHrReply>()
        var now = 10_000L
        var start: Map<String, Any?>? = startReply
        var hr: Map<String, Any?>? = sample(1)
        var throwOn: String? = null
        val client = HsLiveHrClient(
            transport = { method, extras ->
                calls += Call(method, extras)
                if (throwOn == method) throw IllegalStateException("boom")
                when (method) {
                    "live_start" -> start
                    "live_hr" -> hr
                    else -> mapOf("ok" to true, "v" to 1)
                }
            },
            trusted = { trust },
            clock = { now },
            executor = Executors.newSingleThreadScheduledExecutor { run -> Thread(run, "hs-rig").also { it.isDaemon = true } },
            onReply = { replies += it },
        )

        fun step(advanceMs: Long = 1000) { now += advanceMs; client.step() }
        fun methods() = calls.map { it.method }
    }

    private fun sample(seq: Long, bpm: Int = 140, age: Int = 100, contact: Boolean = true): Map<String, Any?> =
        mapOf("ok" to true, "v" to 1, "seq" to seq, "hr_bpm" to bpm, "age_ms" to age, "contact" to contact, "strap" to "connected")

    @Test
    fun `first poll starts the lease with the contract extras then reads the sample`() {
        val r = Rig()
        r.step()
        assertEquals(listOf("live_start", "live_hr"), r.methods())
        val e = r.calls[0].extras
        assertEquals(setOf("lease_id", "app", "want"), e.keys)
        assertEquals("run", e["app"])
        assertEquals("hr", e["want"])
        assertTrue(LiveHrContract.LEASE_ID.matches(e["lease_id"]!!))
        assertEquals(mapOf("lease_id" to e["lease_id"]), r.calls[1].extras)
        assertTrue(r.replies.single() is LiveHrReply.Fresh)
    }

    @Test
    fun `the lease id is random per client`() {
        val ids = (1..20).map { Rig().client.leaseId }.toSet()
        assertEquals(20, ids.size)
    }

    @Test
    fun `a repeated seq is stale, a newer one fresh`() {
        val r = Rig()
        r.step()
        r.step()
        r.hr = sample(2); r.step()
        assertEquals(
            listOf(LiveHrReply.Fresh::class, LiveHrReply.Stale::class, LiveHrReply.Fresh::class),
            r.replies.map { it::class },
        )
    }

    @Test
    fun `a lease reply starts a new lease on the next poll and forgets the old seq`() {
        val r = Rig()
        r.step() // seq 1 accepted
        r.hr = mapOf("ok" to false, "reason" to "lease")
        r.step()
        assertEquals(LiveHrReply.Lease, r.replies.last())
        r.calls.clear()
        r.hr = sample(1) // a restarted Health counts from 0/1 again
        r.step()
        assertEquals(listOf("live_start", "live_hr"), r.methods())
        assertTrue(r.replies.last() is LiveHrReply.Fresh)
    }

    @Test
    fun `engine down - no live_hr, and live_start again every restart_retry_s`() {
        val r = Rig(startReply = mapOf("ok" to true, "v" to 1, "state" to "engine_down", "ttl_s" to 15))
        r.step()
        assertEquals(listOf("live_start"), r.methods())
        assertEquals(LiveHrReply.None, r.replies.last())
        r.step(9_000)
        assertEquals(listOf("live_start"), r.methods())
        r.step(999)
        assertEquals(listOf("live_start"), r.methods())
        r.step(1) // 10.0 s after the first attempt
        assertEquals(listOf("live_start", "live_start"), r.methods())
        // Health wakes up: the next retry streams.
        r.start = STREAMING
        r.step(10_000)
        assertEquals(listOf("live_start", "live_start", "live_start", "live_hr"), r.methods())
    }

    @Test
    fun `a refused start retries on the same cadence`() {
        val r = Rig(startReply = mapOf("ok" to false, "reason" to "caller"))
        r.step()
        r.step(5_000)
        assertEquals(listOf("live_start"), r.methods())
        r.step(5_000)
        assertEquals(listOf("live_start", "live_start"), r.methods())
    }

    @Test
    fun `a refused live_hr backs off instead of hammering`() {
        val r = Rig()
        r.step()
        r.hr = mapOf("ok" to false, "reason" to "caller")
        r.step()
        r.calls.clear()
        r.step(1_000)
        r.step(1_000)
        assertEquals(emptyList<String>(), r.methods())
        r.step(8_000)
        assertEquals(listOf("live_start", "live_hr"), r.methods())
    }

    @Test
    fun `untrusted provider - zero calls, nothing delivered but none`() {
        val r = Rig(trust = false)
        repeat(30) { r.step() }
        assertEquals(0, r.calls.size)
        assertTrue(r.replies.all { it == LiveHrReply.None })
        r.client.stop()
    }

    @Test
    fun `trust lost mid run - the very next poll sends nothing and the lease restarts when trust returns`() {
        val r = Rig()
        r.step()
        r.calls.clear()
        r.trust = false
        r.step()
        assertEquals(0, r.calls.size)
        r.trust = true
        r.step()
        assertEquals(listOf("live_start", "live_hr"), r.methods())
    }

    @Test
    fun `a throwing transport is none and polling goes on`() {
        val r = Rig()
        r.throwOn = "live_hr"
        r.step()
        assertEquals(LiveHrReply.None, r.replies.last())
        r.throwOn = null
        r.step()
        assertTrue(r.replies.last() is LiveHrReply.Fresh)
    }

    @Test
    fun `malformed replies fail closed`() {
        val r = Rig()
        r.step()
        for (bad in listOf(
            mapOf("ok" to true, "v" to 2, "seq" to 9, "hr_bpm" to 140, "age_ms" to 1, "contact" to true),
            mapOf("ok" to true, "v" to 1, "seq" to 9, "hr_bpm" to "140", "age_ms" to 1, "contact" to true),
            mapOf("ok" to true, "v" to 1, "seq" to 9, "hr_bpm" to 0, "age_ms" to 1, "contact" to true),
            mapOf("ok" to true, "v" to 1, "seq" to 9, "hr_bpm" to 140, "age_ms" to -1, "contact" to true),
            mapOf("v" to 1, "seq" to 9, "hr_bpm" to 140),
        )) {
            r.hr = bad
            r.step()
            assertFalse("$bad", r.replies.last() is LiveHrReply.Fresh)
        }
        // A good sample after all that is still seq 2 > last accepted 1.
        r.hr = sample(2)
        r.step()
        assertTrue(r.replies.last() is LiveHrReply.Fresh)
    }

    @Test
    fun `stop sends live_stop once and nothing after it`() {
        val r = Rig()
        r.step()
        r.client.stop()
        r.client.stop()
        r.client.step() // a poll that was already queued
        awaitIdle(r)
        assertEquals(listOf("live_start", "live_hr", "live_stop"), r.methods())
        assertEquals(r.calls[0].extras["lease_id"], r.calls.last().extras["lease_id"])
        assertEquals(1, r.replies.size)
    }

    @Test
    fun `stop without ever starting sends nothing`() {
        val r = Rig(trust = false)
        r.step()
        r.client.stop()
        awaitIdle(r)
        assertEquals(0, r.calls.size)
    }

    @Test
    fun `stop does not call a provider that is no longer Health Supreme`() {
        val r = Rig()
        r.step()
        r.trust = false
        r.client.stop()
        awaitIdle(r)
        assertEquals(listOf("live_start", "live_hr"), r.methods())
    }

    @Test
    fun `start polls on its own thread and stop ends it`() {
        val latch = java.util.concurrent.CountDownLatch(1)
        val main = Thread.currentThread()
        var threadName: String? = null
        val c = HsLiveHrClient(
            transport = { m, _ -> if (m == "live_start") STREAMING else sample(1) },
            trusted = { true },
            clock = { System.nanoTime() / 1_000_000 },
            executor = Executors.newSingleThreadScheduledExecutor { run -> Thread(run, "hs-test") },
            onReply = { threadName = Thread.currentThread().name; latch.countDown() },
        )
        c.start()
        assertTrue(latch.await(5, TimeUnit.SECONDS))
        c.stop()
        assertEquals("hs-test", threadName)
        assertFalse(main.name == threadName)
    }

    private fun awaitIdle(r: Rig) {
        // stop() shut the executor down after queueing live_stop; wait for it to drain.
        val ex = HsLiveHrClient::class.java.getDeclaredField("executor").also { it.isAccessible = true }.get(r.client) as java.util.concurrent.ExecutorService
        assertTrue(ex.awaitTermination(5, TimeUnit.SECONDS))
    }

    companion object {
        private val STREAMING = mapOf("ok" to true, "v" to 1, "state" to "streaming", "ttl_s" to 15)
    }
}
