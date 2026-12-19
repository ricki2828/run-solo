package app.runsolo

/**
 * Which incoming intents carry a `runsupreme://` link worth applying.
 *
 * An activity relaunched from Recents (after the process died, even days later) is handed
 * its task's original intent again, flagged LAUNCHED_FROM_HISTORY. That is not a new link
 * and must not replay.
 */
object LinkIntent {
    const val ACTION_VIEW = "android.intent.action.VIEW"
    const val SCHEME = "runsupreme"

    /** `Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY`. */
    const val FLAG_LAUNCHED_FROM_HISTORY = 0x00100000

    fun accept(action: String?, scheme: String?, flags: Int): Boolean =
        action == ACTION_VIEW &&
            scheme == SCHEME &&
            flags and FLAG_LAUNCHED_FROM_HISTORY == 0
}
