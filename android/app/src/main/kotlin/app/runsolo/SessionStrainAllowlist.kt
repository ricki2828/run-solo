package app.runsolo

/**
 * Who may push a session strain to Run Supreme: Health Supreme, by exact package
 * name, signed by its release key. Debug-signed Health builds are not listed, so
 * they are refused. SHA-256 of the signing certificate, lowercase hex, no colons;
 * public, from the contract (`session_strain_v1.json` callerCertSha256).
 */
object SessionStrainAllowlist {
    const val HS_PACKAGE = "xyz.taiaroa.healthsupreme"
    val HS_CERTS: Set<String> = setOf(
        "e69b802ea5b499d3bd8304c299625ebee56ef9988587fb0f2008b2c2af8b854c",
    )
}
