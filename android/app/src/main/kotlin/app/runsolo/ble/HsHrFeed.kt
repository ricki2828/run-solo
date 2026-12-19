package app.runsolo.ble

import android.content.Context
import android.content.SharedPreferences
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import app.runsolo.BuildConfig
import app.runsolo.HsProviderTrust
import app.runsolo.core.model.HrReading
import java.util.concurrent.Executors

/**
 * One recording's Health-Supreme-backed heart rate: the [HsLiveHrClient] poll (background thread), the
 * [HrSourceSelector] (main thread) and the 1 Hz timer that drives the selector's fallback. Created
 * only when the setting is on and Health is trusted ([HsLiveHrSetting]); with it off none of this exists.
 *
 * Every event reaches the selector through the main handler; [stop] is callable from any thread and
 * makes everything already posted a no-op, so nothing reaches the recorder after the run is finished.
 * Source switches are written to [BleTrail] only (never the run journal).
 */
class HsHrFeed(
    private val selector: HrSourceSelector,
    private val main: Handler,
    clientFactory: ((LiveHrReply) -> Unit) -> HsLiveHrClient,
    private val tickMs: Long = LiveHrContract.POLL_MS,
) {
    @Volatile private var stopped = false
    private var startedOnce = false
    private val client: HsLiveHrClient = clientFactory { reply -> main.post { route(reply) } }

    /** Give this to the strap client; its callbacks are forwarded to the selector. */
    val bleListener = object : BleHrClient.Listener {
        override fun onReading(reading: HrReading) {
            main.post { if (!stopped) selector.onBleReading(reading) }
        }

        override fun onNoContact() {
            main.post { if (!stopped) selector.onBleNoContact() }
        }

        override fun onLink(connected: Boolean) {
            main.post { if (!stopped) selector.onBleLink(connected) }
        }
    }

    private val tick = object : Runnable {
        override fun run() {
            if (stopped) return
            selector.tick()
            main.postDelayed(this, tickMs)
        }
    }

    private fun route(reply: LiveHrReply) {
        if (stopped) return
        when (reply) {
            is LiveHrReply.Fresh -> selector.onHsFresh(reply.bpm)
            is LiveHrReply.NoContact -> selector.onHsNoContact()
            else -> selector.onHsNotFresh()
        }
    }

    /** Main thread. Once only; a stopped feed never starts. */
    fun start() {
        if (stopped || startedOnce) return
        startedOnce = true
        selector.start()
        main.postDelayed(tick, tickMs)
        client.start()
    }

    /** Any thread, idempotent. Sends `live_stop` (off this thread) and silences everything queued. */
    fun stop() {
        if (stopped) return
        stopped = true
        main.removeCallbacks(tick)
        selector.stop()
        client.stop()
    }

    companion object {
        fun create(context: Context, sink: HrSink): HsHrFeed {
            val app = context.applicationContext
            val trail = BleTrail(app)
            val clock = { SystemClock.elapsedRealtime() }
            val selector = HrSourceSelector(clock, sink, note = { trail.note(it) })
            return HsHrFeed(selector, Handler(Looper.getMainLooper()), { onReply ->
                HsHrFeed.newClient(app, clock, onReply)
            })
        }

        private fun newClient(app: Context, clock: () -> Long, onReply: (LiveHrReply) -> Unit) = HsLiveHrClient(
            transport = HsLiveHrClient.providerTransport(app.contentResolver),
            trusted = HsLiveHrClient.trustCheck(app.packageManager),
            clock = clock,
            executor = Executors.newSingleThreadScheduledExecutor { r ->
                Thread(r, "hs-live-hr").also { it.isDaemon = true }
            },
            onReply = onReply,
        )
    }
}

/**
 * "Use Health Supreme for strap HR". The user's choice is stored only when they make one: absent =
 * default, which is ON exactly when Health Supreme is installed and cert-verified AND this is a build that
 * may use the bus ([BuildConfig.HS_LIVE_HR]: dogfood only for now). A forced ON cannot
 * override an unverified Health (the client would refuse every call anyway); a forced OFF always wins.
 * Stored where the recorder (a foreground service in this process) reads it; the Dart toggle writes it
 * through the `app.runsupreme/health_app` channel.
 */
object HsLiveHrSetting {
    const val PREF_OVERRIDE = "hsLiveHrOverride"

    /** The user's explicit choice, or null when they have not made one. */
    fun userChoice(prefs: SharedPreferences): Boolean? =
        if (prefs.contains(PREF_OVERRIDE)) prefs.getBoolean(PREF_OVERRIDE, true) else null

    fun setOverride(prefs: SharedPreferences, value: Boolean?) {
        // commit(): a run starting right after the tap must read the new value.
        prefs.edit().also { if (value == null) it.remove(PREF_OVERRIDE) else it.putBoolean(PREF_OVERRIDE, value) }.commit()
    }

    /** [verified]: Health Supreme is installed and passed the package + signing-cert pin and the build may use the bus. */
    fun resolve(choice: Boolean?, verified: Boolean): Boolean = verified && choice != false

    /** This build may use the bus at all. Injected in tests (CI runs the play flavour). */
    val buildAllows: Boolean get() = BuildConfig.HS_LIVE_HR

    fun enabled(prefs: SharedPreferences, verified: Boolean): Boolean = resolve(userChoice(prefs), verified)

    /** For the Dart toggle: available (installed + pinned), the effective value, and the user's choice. Off the main thread. */
    fun state(context: Context, prefs: SharedPreferences): Map<String, Any?> {
        val verified = buildAllows && HsProviderTrust.isTrusted(context.applicationContext.packageManager)
        return mapOf("available" to verified, "enabled" to enabled(prefs, verified), "override" to userChoice(prefs))
    }
}

/** The toggle's state lookup on ONE process-wide worker (FIFO, never an Activity's thread or reference). */
object HsLiveHrState {
    private val io = Executors.newSingleThreadExecutor { r -> Thread(r, "hs-live-hr-state").also { it.isDaemon = true } }
    private val main = Handler(Looper.getMainLooper())

    fun fetch(context: Context, prefs: SharedPreferences, done: (Map<String, Any?>) -> Unit) {
        val app = context.applicationContext
        io.execute {
            val state = HsLiveHrSetting.state(app, prefs)
            main.post { done(state) }
        }
    }
}
