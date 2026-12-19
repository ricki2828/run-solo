package app.runsolo.ble

/**
 * The receiver rules of the `live_hr_v1` contract (`test/fixtures/live_hr_v1.json`), pure: one
 * `live_hr` reply in, one verdict out. Every malformed shape fails closed (never a heart rate).
 *
 * Values are the raw reply values; only whole numbers ([Int]/[Long]) count as numbers, so a string
 * or a double where a number belongs is [Invalid]. Fixture constants live in [LiveHrContract].
 */
sealed class LiveHrReply {
    /** A new, in-range, in-time sample with skin contact. */
    data class Fresh(val bpm: Int, val seq: Long, val ageMs: Long) : LiveHrReply()

    /** A real sample but old, or a sample already seen (same or lower seq). Not information about now. */
    data object Stale : LiveHrReply()

    /** Health has no sample (cold engine, strap searching), or there was no reply at all. */
    data object None : LiveHrReply()

    /** A new sample with the strap off the wrist. Never shown as a heart rate. */
    data class NoContact(val seq: Long) : LiveHrReply()

    /** Wrong version, wrong type, out-of-range value, missing required field. */
    data object Invalid : LiveHrReply()

    /** `ok:false, reason:lease`: the lease is unknown or expired; Run must `live_start` again. */
    data object Lease : LiveHrReply()

    /** `ok:false` for any other reason (`caller`, `payload`, or unknown). Nothing was done. */
    data object Refused : LiveHrReply()

    companion object {
        /** [lastSeq]: the last accepted seq, or null before the first. */
        fun parse(reply: Map<String, Any?>?, lastSeq: Long?): LiveHrReply {
            if (STUBBED) return Invalid
            if (reply == null) return None
            val ok = reply["ok"] as? Boolean ?: return Invalid
            if (!ok) return if (reply["reason"] == "lease") Lease else Refused
            if (whole(reply["v"]) != LiveHrContract.VERSION.toLong()) return Invalid
            // No hr_bpm at all: Health has nothing for us right now (not an error, not zero).
            if (!reply.containsKey("hr_bpm")) return None
            val bpm = whole(reply["hr_bpm"]) ?: return Invalid
            if (bpm < LiveHrContract.HR_MIN || bpm > LiveHrContract.HR_MAX) return Invalid
            val age = whole(reply["age_ms"]) ?: return Invalid
            if (age < 0) return Invalid
            val contact = reply["contact"] as? Boolean ?: return Invalid
            val seq = whole(reply["seq"]) ?: return Invalid
            if (seq < 0) return Invalid
            // Replayed or too old: the same sample served twice, or Health stopped hearing the strap.
            if (age > LiveHrContract.MAX_AGE_MS || (lastSeq != null && seq <= lastSeq)) return Stale
            if (!contact) return NoContact(seq)
            return Fresh(bpm.toInt(), seq, age)
        }

        private val STUBBED = true

        private fun whole(v: Any?): Long? = when (v) {
            is Int -> v.toLong()
            is Long -> v
            else -> null
        }
    }
}

/** Constants of the contract; a test asserts they equal the fixture's `constants`. */
object LiveHrContract {
    const val AUTHORITY = "xyz.taiaroa.healthsupreme.siblings"
    const val VERSION = 1
    const val METHOD_START = "live_start"
    const val METHOD_HR = "live_hr"
    const val METHOD_STOP = "live_stop"
    const val TTL_S = 15
    const val POLL_MS = 1000L
    const val MAX_AGE_MS = 3000L
    const val FALLBACK_AFTER_MS = 5000L
    const val SWITCH_BACK_AFTER_FRESH = 10
    const val RESTART_RETRY_S = 10
    const val HR_MIN = 30L
    const val HR_MAX = 230L
    val LEASE_ID = Regex("^[A-Za-z0-9_-]{8,64}$")
}
