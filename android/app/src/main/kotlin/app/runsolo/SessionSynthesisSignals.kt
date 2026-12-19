package app.runsolo

/** A `session_synthesis` payload that passed [SessionSynthesisSignals.parse]. */
data class SessionSynthesis(
    val id: String,
    val startTs: Long,
    val endTs: Long,
    val strain: Double,
    val covered: Double,
    val avgHr: Int?,
    val maxHr: Int?,
    /** Seconds in zones 1..5, all five or null. */
    val zoneS: List<Int>?,
    val hrr60Bpm: Int?,
    val recoveryEtaH: Int?,
    val isFinal: Boolean,
    val scoredAt: Long,
    val sentAt: Long,
) {
    /** One JSON object, built by hand: every field is already validated (the id is `[A-Za-z0-9_-]`,
     *  the numbers finite), and org.json is not in plain JVM tests. Absent optionals are omitted. */
    fun toJson(): String = buildString {
        append("{\"v\":1,\"app\":\"run\",\"id\":\"").append(id)
        append("\",\"start_ts\":").append(startTs).append(",\"end_ts\":").append(endTs)
        append(",\"strain\":").append(strain).append(",\"covered\":").append(covered)
        if (avgHr != null) append(",\"avg_hr\":").append(avgHr)
        if (maxHr != null) append(",\"max_hr\":").append(maxHr)
        if (zoneS != null) append(",\"zone_s\":[").append(zoneS.joinToString(",")).append(']')
        if (hrr60Bpm != null) append(",\"hrr60_bpm\":").append(hrr60Bpm)
        if (recoveryEtaH != null) append(",\"recovery_eta_h\":").append(recoveryEtaH)
        append(",\"final\":").append(isFinal)
        append(",\"scored_at\":").append(scoredAt).append(",\"sent_at\":").append(sentAt).append('}')
    }
}

/**
 * The payload check of [SiblingStrainProvider] for `session_synthesis`, with no Android types so a
 * JVM test can run it. Mirrors lib/platform/session_synthesis.dart and
 * test/fixtures/session_synthesis_v1.json. The caller check is [SessionStrainSignals.callerAllowed]
 * (the same one, run before any extra is read).
 */
object SessionSynthesisSignals {
    private val ID = Regex("^[A-Za-z0-9_-]{8,64}$")

    private fun long(extras: Map<String, Any?>, key: String): Long? = when (val v = extras[key]) {
        is Int -> v.toLong()
        is Long -> v
        else -> null
    }

    /** [ok] false = a present value that is not an Int in range (refused, never read as absent); [value] null with [ok] = absent. */
    private class Opt(val ok: Boolean, val value: Int?)

    private fun optInt(extras: Map<String, Any?>, key: String, lo: Int, hi: Int): Opt {
        if (!extras.containsKey(key) || extras[key] == null) return Opt(true, null)
        val v = extras[key] as? Int ?: return Opt(false, null)
        return if (v < lo || v > hi) Opt(false, null) else Opt(true, v)
    }

    /** Null for anything the contract does not allow, including a payload for another app. */
    fun parse(extras: Map<String, Any?>, nowSec: Long = System.currentTimeMillis() / 1000): SessionSynthesis? {
        if (extras["v"] != 1) return null // an Int, as the contract says
        if (extras["app"] != "run") return null
        val id = extras["id"] as? String ?: return null
        if (!ID.matches(id)) return null
        val start = long(extras, "start_ts") ?: return null
        val end = long(extras, "end_ts") ?: return null
        val scored = long(extras, "scored_at") ?: return null
        val sent = long(extras, "sent_at") ?: return null
        if (start <= 0 || scored <= 0 || sent <= 0) return null
        if (end <= start || end - start > SessionStrainSignals.MAX_SESSION_SEC) return null
        for (t in longArrayOf(start, end, scored, sent)) if (t > nowSec + SessionStrainSignals.SKEW_SEC) return null
        val rawStrain = extras["strain"] as? Double ?: return null
        if (!rawStrain.isFinite() || rawStrain < 0.0 || rawStrain > 21.0) return null
        val strain = if (rawStrain == 0.0) 0.0 else rawStrain // -0.0 is 0.0
        val covered = extras["covered"] as? Double ?: return null
        if (!covered.isFinite() || covered < 0.8 || covered > 1.0) return null
        val avg = optInt(extras, "avg_hr", 30, 250)
        val max = optInt(extras, "max_hr", 30, 250)
        if (!avg.ok || !max.ok) return null
        if (avg.value != null && max.value != null && max.value < avg.value) return null
        val hrr = optInt(extras, "hrr60_bpm", 0, 120)
        val eta = optInt(extras, "recovery_eta_h", 0, 96)
        if (!hrr.ok || !eta.ok) return null
        val zones: List<Int>? = when (val z = extras["zone_s"]) {
            null -> null
            is IntArray -> {
                if (z.size != 5) return null
                var sum = 0L
                for (s in z) {
                    if (s < 0 || s > 86400) return null
                    sum += s
                }
                if (sum > (end - start) + 60) return null
                z.toList()
            }
            else -> return null
        }
        val isFinal = extras["final"] as? Boolean ?: return null
        return SessionSynthesis(id, start, end, strain, covered, avg.value, max.value, zones, hrr.value, eta.value, isFinal, scored, sent)
    }

    /** What the provider does with one `session_synthesis` call. */
    sealed class Outcome {
        /** Refused: [reason] is `caller` or `payload`. Nothing is queued. */
        data class Rejected(val reason: String) : Outcome()

        /** Valid and from Health Supreme: [json] is what to queue. */
        data class Accepted(val json: String) : Outcome()
    }

    /**
     * The whole decision, free of Android: the caller check ([SessionStrainSignals.callerAllowed]) runs
     * FIRST, and [readExtras] (the call's Bundle) is not touched unless it passes, so a refused caller
     * never makes Run read its payload. A null from [readExtras] (an unreadable Bundle) is `payload`.
     */
    fun intake(
        packages: List<String>,
        certsOf: (String) -> Set<String>?,
        readExtras: () -> Map<String, Any?>?,
        nowSec: Long = System.currentTimeMillis() / 1000,
    ): Outcome {
        if (!SessionStrainSignals.callerAllowed(packages, certsOf = certsOf)) return Outcome.Rejected("caller")
        val extras = readExtras() ?: return Outcome.Rejected("payload")
        val parsed = parse(extras, nowSec) ?: return Outcome.Rejected("payload")
        return Outcome.Accepted(parsed.toJson())
    }
}
