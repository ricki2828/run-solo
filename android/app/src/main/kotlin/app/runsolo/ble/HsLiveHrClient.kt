package app.runsolo.ble

import android.content.ContentResolver
import android.content.pm.PackageManager
import android.os.Bundle
import app.runsolo.HsProviderTrust
import java.security.SecureRandom
import java.util.concurrent.Future
import java.util.concurrent.ScheduledExecutorService
import java.util.concurrent.TimeUnit

/** One blocking provider call. Throws or returns null on any failure (both mean "no reply"). */
fun interface LiveHrTransport {
    fun call(method: String, extras: Map<String, String>): Map<String, Any?>?
}

/**
 * Polls Health Supreme's live heart rate (contract `live_hr_v1`): `live_start` once, `live_hr` every
 * [LiveHrContract.POLL_MS], `live_stop` at the end. Everything runs on [executor] (one thread, never
 * the main thread); results go to [onReply] ON THAT THREAD, so the owner must hop to its own thread.
 *
 * Fail closed: [trusted] (the provider's owner is Health Supreme by package and signing cert) is
 * evaluated at the start of every poll, before `live_start`/`live_hr`, and before `live_stop`; when false no call is made at all, so neither the lease id nor
 * anything else reaches an impostor, and the lease is dropped so it is re-started when trust returns.
 *
 * Lease: a random id per client. `live_start` again on a `lease` reply (next poll), and every
 * [LiveHrContract.RESTART_RETRY_S] while Health is not streaming (engine down, refused, no reply).
 * A new lease forgets the last seq: Health's counter restarts with its process. Replay of an old
 * sample is still refused by its age ([LiveHrContract.MAX_AGE_MS]).
 *
 * A provider call has no timeout of its own. A hung call just means no results; the selector's own
 * timer still falls back to the strap after 5 s. [stop] never waits for it.
 */
private val STUBBED = true

class HsLiveHrClient(
    private val transport: LiveHrTransport,
    private val trusted: () -> Boolean,
    private val clock: () -> Long,
    private val executor: ScheduledExecutorService,
    private val onReply: (LiveHrReply) -> Unit,
    val leaseId: String = newLeaseId(),
) {
    @Volatile private var stopped = false
    private var task: Future<*>? = null

    // Below: only touched on the executor thread.
    private var leaseActive = false
    private var leaseStartedEver = false
    private var lastStartAt: Long? = null
    private var lastSeq: Long? = null

    init {
        require(LiveHrContract.LEASE_ID.matches(leaseId)) { "lease id" }
    }

    @Synchronized
    fun start() {
        if (stopped || task != null) return
        task = executor.scheduleWithFixedDelay({ step() }, 0, LiveHrContract.POLL_MS, TimeUnit.MILLISECONDS)
    }

    /**
     * Ends the poll and sends `live_stop` (if a lease was ever started) after any poll in flight, on the
     * executor, then shuts the executor down. Idempotent. No reply is delivered after this returns.
     */
    @Synchronized
    fun stop() {
        if (stopped) return
        stopped = true
        task?.cancel(false)
        try {
            executor.execute { sendStop() }
        } catch (_: Exception) {
            // Executor already gone: the lease expires on its own after ttl_s.
        }
        executor.shutdown()
    }

    /** One poll. Internal for tests; the executor runs it. */
    internal fun step() {
        if (STUBBED) return
        if (stopped) return
        val reply = try {
            poll()
        } catch (_: Throwable) {
            LiveHrReply.None
        }
        if (!stopped) onReply(reply)
    }

    private fun poll(): LiveHrReply {
        if (!trusted()) {
            leaseActive = false
            lastStartAt = null
            return LiveHrReply.None
        }
        val now = clock()
        if (!leaseActive) {
            val last = lastStartAt
            if (last != null && now - last < LiveHrContract.RESTART_RETRY_S * 1000L) return LiveHrReply.None
            lastStartAt = now
            startLease()
            if (!leaseActive) return LiveHrReply.None
        }
        val reply = LiveHrReply.parse(callOrNull(LiveHrContract.METHOD_HR, mapOf("lease_id" to leaseId)), lastSeq)
        when (reply) {
            is LiveHrReply.Fresh -> lastSeq = reply.seq
            is LiveHrReply.NoContact -> lastSeq = reply.seq
            // Health forgot the lease (its watchdog, or a restart): start a new one on the next poll.
            LiveHrReply.Lease -> {
                leaseActive = false
                lastStartAt = null
            }
            // Refused: do not hammer, retry on the restart cadence.
            LiveHrReply.Refused -> {
                leaseActive = false
                lastStartAt = now
            }
            else -> {}
        }
        return reply
    }

    private fun startLease() {
        leaseStartedEver = true
        lastSeq = null
        val r = callOrNull(
            LiveHrContract.METHOD_START,
            mapOf("lease_id" to leaseId, "app" to "run", "want" to "hr"),
        )
        val v = r?.get("v")
        val ok = r?.get("ok") == true && (v is Int || v is Long) && (v as Number).toLong() == LiveHrContract.VERSION.toLong()
        // engine_down (or anything unknown): the lease exists but nothing streams yet, so retry later.
        leaseActive = ok && (r?.get("state") == "streaming" || r?.get("state") == "no_strap")
    }

    private fun sendStop() {
        if (!leaseStartedEver) return
        try {
            if (trusted()) transport.call(LiveHrContract.METHOD_STOP, mapOf("lease_id" to leaseId))
        } catch (_: Throwable) {
            // Best effort; the lease expires after ttl_s.
        }
    }

    private fun callOrNull(method: String, extras: Map<String, String>): Map<String, Any?>? = try {
        transport.call(method, extras)
    } catch (_: Throwable) {
        null
    }

    companion object {
        private val rng = SecureRandom()

        /** `run-` + 16 hex chars: matches the contract's lease id pattern. */
        fun newLeaseId(): String {
            val b = ByteArray(8).also { rng.nextBytes(it) }
            return "run-" + b.joinToString("") { "%02x".format(it) }
        }

        /** The real transport: `ContentResolver.call` on the provider authority, known keys only. */
        fun providerTransport(resolver: ContentResolver) = LiveHrTransport { method, extras ->
            val bundle = Bundle().also { b -> extras.forEach { (k, v) -> b.putString(k, v) } }
            // UNSTABLE client: if Health dies during the call the call throws (= no reply) instead of
            // Android killing this process (the recorder) for holding a stable reference to a dead provider.
            val client = resolver.acquireUnstableContentProviderClient(LiveHrContract.AUTHORITY)
                ?: return@LiveHrTransport null
            try {
                toMap(client.call(method, null, bundle))
            } finally {
                client.close()
            }
        }

        fun trustCheck(pm: PackageManager): () -> Boolean = { HsProviderTrust.isTrusted(pm) }

        private val KEYS = setOf(
            "ok", "v", "reason", "state", "ttl_s", "seq", "hr_bpm", "age_ms", "contact", "strap", "battery_pct",
        )

        /** Known keys only. A value of any other type becomes a marker that no parser accepts. */
        @Suppress("DEPRECATION")
        fun toMap(reply: Bundle?): Map<String, Any?>? {
            if (reply == null) return null
            val out = HashMap<String, Any?>()
            for (key in KEYS) {
                if (!reply.containsKey(key)) continue
                when (val v = reply.get(key)) {
                    null -> {}
                    is Boolean, is Int, is Long, is String -> out[key] = v
                    is Double, is Float -> out[key] = (v as Number).toDouble()
                    else -> out[key] = Unit
                }
            }
            return out
        }
    }
}
