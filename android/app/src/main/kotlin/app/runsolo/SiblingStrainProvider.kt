package app.runsolo

import android.content.ContentProvider
import android.content.ContentValues
import android.content.pm.PackageManager
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.Process
import java.security.MessageDigest

/**
 * Health Supreme scores a run from band heart rate and pushes the strain here:
 * `ContentResolver.call(content://<applicationId>.hs, "session_strain", null, extras)`;
 * contract: test/fixtures/session_strain_v1.json.
 *
 * Exported because another app must be able to call it. That is safe because nothing is
 * trusted from the caller but the payload's shape: the caller's uid is read from Binder (not
 * the payload), mapped to its packages, and every package must be exactly Health Supreme
 * with an allowlisted signing cert ([SessionStrainAllowlist]); anything else is refused
 * before the Bundle is read. It appends a validated, bounded record to [SessionStrainQueue],
 * answers only `{ok}` (or `{ok:false, reason}`), and query/insert/update/delete do nothing.
 * Android starts this process for the call, so it works while Run is closed.
 */
class SiblingStrainProvider : ContentProvider() {
    override fun onCreate(): Boolean = true

    @Suppress("DEPRECATION")
    override fun call(method: String, arg: String?, extras: Bundle?): Bundle? {
        if (method != METHOD) return null
        val ctx = context ?: return reject("caller")
        val uid = Binder.getCallingUid()
        if (uid == Process.myUid()) return reject("caller")
        val pm = ctx.packageManager
        // Every package of the uid is checked; a named calling package must be one of them.
        val packages = SessionStrainSignals.packagesToCheck(
            pm.getPackagesForUid(uid)?.toList().orEmpty(),
            callingPackage,
        )
        if (!SessionStrainSignals.callerAllowed(packages) { pkg -> certDigests(pm, pkg) }) {
            return reject("caller")
        }
        val map = HashMap<String, Any?>()
        try {
            if (extras != null) {
                for (key in extras.keySet()) map[key] = extras.get(key)
            }
        } catch (e: RuntimeException) {
            return reject("payload")
        }
        val strain = SessionStrainSignals.parse(map) ?: return reject("payload")
        return try {
            SessionStrainBridge.queue(ctx).append(strain.toJson())
            SessionStrainBridge.poke()
            Bundle().apply { putBoolean("ok", true) }
        } catch (e: java.io.IOException) {
            reject("payload")
        }
    }

    private fun reject(reason: String) = Bundle().apply {
        putBoolean("ok", false)
        putString("reason", reason)
    }

    @Suppress("DEPRECATION")
    private fun certDigests(pm: PackageManager, pkg: String): Set<String>? = try {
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

    // A call-only provider: no data is served.
    override fun query(uri: Uri, projection: Array<out String>?, selection: String?,
                       selectionArgs: Array<out String>?, sortOrder: String?): Cursor? = null
    override fun getType(uri: Uri): String? = null
    override fun insert(uri: Uri, values: ContentValues?): Uri? = null
    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<out String>?): Int = 0
    override fun update(uri: Uri, values: ContentValues?, selection: String?,
                        selectionArgs: Array<out String>?): Int = 0

    companion object {
        const val METHOD = "session_strain"
    }
}
