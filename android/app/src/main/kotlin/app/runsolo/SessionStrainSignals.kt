package app.runsolo

/** A `session_strain` payload that passed [SessionStrainSignals.parse]. */
data class SessionStrain(
    val app: String,
    val id: String,
    val startTs: Long,
    val endTs: Long,
    val strain: Double,
    val covered: Double,
    val avgHr: Int?,
    val isFinal: Boolean,
    val scoredAt: Long,
    val sentAt: Long,
) {
    /** One JSON object, built by hand: every field is already validated (the id is
     *  `[A-Za-z0-9_-]`, the numbers finite), and org.json is not in plain JVM tests. */
    fun toJson(): String = buildString {
        append("{\"v\":1,\"app\":\"").append(app).append("\",\"id\":\"").append(id)
        append("\",\"start_ts\":").append(startTs).append(",\"end_ts\":").append(endTs)
        append(",\"strain\":").append(strain).append(",\"covered\":").append(covered)
        if (avgHr != null) append(",\"avg_hr\":").append(avgHr)
        append(",\"final\":").append(isFinal)
        append(",\"scored_at\":").append(scoredAt).append(",\"sent_at\":").append(sentAt).append('}')
    }
}

/**
 * The checks of [SiblingStrainProvider], with no Android types so a JVM test can
 * run them. Mirrors lib/platform/session_strain.dart and test/fixtures/session_strain_v1.json.
 */
object SessionStrainSignals {
    private val ID = Regex("^[A-Za-z0-9_-]{8,64}$")
    const val SKEW_SEC = 300L
    const val MAX_SESSION_SEC = 24L * 3600

    private fun long(extras: Map<String, Any?>, key: String): Long? = when (val v = extras[key]) {
        is Int -> v.toLong()
        is Long -> v
        else -> null
    }

    /**
     * Null for anything the contract does not allow. [expectApp] is the receiver's own
     * app (`run`): a payload for the sibling app is contract-valid but not ours.
     * Pass null to check the contract alone.
     */
    fun parse(
        extras: Map<String, Any?>,
        nowSec: Long = System.currentTimeMillis() / 1000,
        expectApp: String? = "run",
    ): SessionStrain? {
        if (extras["v"] != 1) return null // an Int, as the contract says (not a Long, not 1.0)
        val app = extras["app"] as? String ?: return null
        if (app != "run" && app != "gym") return null
        if (expectApp != null && app != expectApp) return null
        val id = extras["id"] as? String ?: return null
        if (!ID.matches(id)) return null
        val start = long(extras, "start_ts") ?: return null
        val end = long(extras, "end_ts") ?: return null
        val scored = long(extras, "scored_at") ?: return null
        val sent = long(extras, "sent_at") ?: return null
        if (start <= 0 || scored <= 0 || sent <= 0) return null
        if (end <= start || end - start > MAX_SESSION_SEC) return null
        for (t in longArrayOf(start, end, scored, sent)) if (t > nowSec + SKEW_SEC) return null
        val rawStrain = extras["strain"] as? Double ?: return null
        if (!rawStrain.isFinite() || rawStrain < 0.0 || rawStrain > 21.0) return null
        // -0.0 is 0.0: it must never be stored or shown as "-0.0".
        val strain = if (rawStrain == 0.0) 0.0 else rawStrain
        val covered = extras["covered"] as? Double ?: return null
        if (!covered.isFinite() || covered < 0.8 || covered > 1.0) return null
        val hrRaw = extras["avg_hr"]
        val avgHr = when (hrRaw) {
            null -> null
            is Int -> hrRaw
            else -> return null
        }
        if (avgHr != null && (avgHr < 30 || avgHr > 250)) return null
        val isFinal = extras["final"] as? Boolean ?: return null
        return SessionStrain(app, id, start, end, strain, covered, avgHr, isFinal, scored, sent)
    }

    /**
     * The packages to check for a call: ALL of the uid's packages. Where Android names the calling
     * package it must be one of them (else nothing is allowed), but it never narrows the list: a
     * shared-uid sibling could name Health as the caller.
     */
    fun packagesToCheck(uidPackages: List<String>, callingPackage: String?): List<String> =
        if (callingPackage == null || callingPackage in uidPackages) uidPackages else emptyList()

    /**
     * Whether the caller may be believed: [packages] are the packages of the calling uid and
     * [certsOf] their signing-cert digests (null: unreadable). Every package must be exactly
     * [allowedPackage] (no prefix match: `.debug` is refused) with a non-empty cert set inside
     * [allowedCerts]. Anything unknown fails closed.
     */
    fun callerAllowed(
        packages: List<String>,
        allowedPackage: String = SessionStrainAllowlist.HS_PACKAGE,
        allowedCerts: Set<String> = SessionStrainAllowlist.HS_CERTS,
        certsOf: (String) -> Set<String>?,
    ): Boolean {
        if (packages.isEmpty()) return false
        return packages.all { pkg ->
            if (pkg != allowedPackage) return@all false
            val have = certsOf(pkg) ?: return@all false
            have.isNotEmpty() && allowedCerts.containsAll(have)
        }
    }
}
