package app.runsolo

import android.content.Context
import android.os.Bundle
import java.util.concurrent.Executors

/**
 * Health Supreme sibling signal, contract v1 (`sibling_signal_v1.json`): one
 * `ContentResolver.call` on Health Supreme's exported provider. Health
 * identifies the caller by Binder uid, so the extras hold no secrets.
 * Fire and forget: runs on its own thread, never throws; Health Supreme not
 * installed (or refusing) is a no-op.
 */
object SiblingSignal {
    const val AUTHORITY = "xyz.taiaroa.healthsupreme.siblings"
    const val METHOD = "sibling_session"
    private val io = Executors.newSingleThreadExecutor()

    /** Dart sends ints that may arrive as Int or Long; the contract wants int `v`, long timestamps. */
    fun toBundle(args: Map<*, *>): Bundle? {
        val b = Bundle()
        for ((k, v) in args) {
            val key = k as? String ?: return null
            when (key) {
                "v" -> b.putInt(key, (v as? Number)?.toInt() ?: return null)
                "start_ts", "end_ts", "sent_at" -> b.putLong(key, (v as? Number)?.toLong() ?: return null)
                "app", "id", "event", "kind" -> b.putString(key, v as? String ?: return null)
                else -> return null
            }
        }
        return b
    }

    fun send(context: Context, args: Map<*, *>) {
        val extras = toBundle(args) ?: return
        val resolver = context.applicationContext.contentResolver
        io.execute {
            try {
                // UNSTABLE client: with a stable one Android kills this process (the recorder)
                // when Health dies during the call.
                resolver.acquireUnstableContentProviderClient(AUTHORITY)?.use { it.call(METHOD, null, extras) }
            } catch (_: Throwable) {
                // Not installed, killed mid-call, or refused: nothing to do.
            }
        }
    }
}
