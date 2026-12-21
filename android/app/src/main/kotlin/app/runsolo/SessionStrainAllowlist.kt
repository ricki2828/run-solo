package app.runsolo

import android.content.pm.PackageManager
import android.os.Build
import java.security.MessageDigest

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

    /** SHA-256 of every signing cert of [pkg] (lowercase hex), or null when it is not installed. */
    @Suppress("DEPRECATION")
    fun certDigests(pm: PackageManager, pkg: String): Set<String>? = try {
        val sigs = if (Build.VERSION.SDK_INT >= 28) {
            pm.getPackageInfo(pkg, PackageManager.GET_SIGNING_CERTIFICATES)
                .signingInfo?.apkContentsSigners
        } else {
            pm.getPackageInfo(pkg, PackageManager.GET_SIGNATURES).signatures
        }
        sigs?.map { sig ->
            MessageDigest.getInstance("SHA-256").digest(sig.toByteArray())
                .joinToString("") { "%02x".format(it) }
        }?.toSet()
    } catch (e: PackageManager.NameNotFoundException) {
        null
    }
}
