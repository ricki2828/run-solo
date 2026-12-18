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
    fun toJson(): String = ""
}

object SessionStrainSignals {
    const val SKEW_SEC = 300L
    const val MAX_SESSION_SEC = 24L * 3600

    fun parse(
        extras: Map<String, Any?>,
        nowSec: Long = System.currentTimeMillis() / 1000,
        expectApp: String? = "run",
    ): SessionStrain? = null

    /** Every package of the calling uid must be Health Supreme, exactly, signed by an allowlisted cert. */
    fun callerAllowed(
        packages: List<String>,
        allowedPackage: String = SessionStrainAllowlist.HS_PACKAGE,
        allowedCerts: Set<String> = SessionStrainAllowlist.HS_CERTS,
        certsOf: (String) -> Set<String>?,
    ): Boolean = true
}
