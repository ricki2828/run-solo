package app.runsolo

import android.content.pm.PackageManager

/**
 * Is the app that owns Health Supreme's provider authority really Health Supreme? Another app can
 * claim the authority when Health is not installed, so the owner is resolved and checked (exact
 * package name AND signing cert, [SessionStrainAllowlist]) before ANY call that carries data.
 * Fails closed: not installed, not visible, unknown cert, or any error is "not trusted".
 */
object HsProviderTrust {
    const val AUTHORITY = "xyz.taiaroa.healthsupreme.siblings"

    fun isTrusted(pm: PackageManager): Boolean = isTrusted(
        ownerOf = { pm.resolveContentProvider(AUTHORITY, 0)?.packageName },
        certsOf = { pkg -> SessionStrainAllowlist.certDigests(pm, pkg) },
    )

    /** The decision itself, free of Android so it can be tested with spoofed owners and certs. */
    internal fun isTrusted(ownerOf: () -> String?, certsOf: (String) -> Set<String>?): Boolean = try {
        val owner = ownerOf()
        owner != null && SessionStrainSignals.callerAllowed(listOf(owner), certsOf = certsOf)
    } catch (_: Throwable) {
        false
    }
}
