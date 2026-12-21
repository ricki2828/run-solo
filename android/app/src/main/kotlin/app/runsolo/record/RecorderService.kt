package app.runsolo.record

import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.util.Log
import androidx.core.app.ServiceCompat
import app.runsolo.core.model.LapSource
import app.runsolo.platform.FaultEvent
import app.runsolo.platform.FaultKind
import app.runsolo.platform.RecorderEventBus

/**
 * The foreground service that owns a run (plan §3, B2): `foregroundServiceType="location"`,
 * `START_NOT_STICKY`, started only from the visible Activity via [RecorderApiImpl] — a sticky
 * restart from the background would throw on Android 14+, so recovery happens on app open.
 *
 * The [RecordingSession] is created by the Activity before the service starts (so `start`
 * can return the run id synchronously) and handed over through [pending]; the service
 * supplies the foreground notification, the wake lock and the sensors, and finalises on Stop.
 */
class RecorderService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null
    private lateinit var notification: RecorderNotification
    private val main = Handler(Looper.getMainLooper())

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        notification = RecorderNotification(this).also { it.createChannel() }
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        // Only ACTION_START from the Activity starts this service (notification actions are
        // broadcasts). Every startForegroundService start must reach startForeground, so a
        // start with nothing to do goes foreground for an instant and stops.
        if (intent?.action == ACTION_START) startRun() else finishWithoutRun()
        return START_NOT_STICKY
    }

    private fun finishWithoutRun() {
        if (session != null) return
        try {
            ServiceCompat.startForeground(
                this,
                RecorderNotification.NOTIFICATION_ID,
                notification.buildIdle(),
                ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION,
            )
        } catch (e: Exception) {
            Log.w(TAG, "startForeground (idle) failed: $e")
        }
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun startRun() {
        val s = pending ?: session
        pending = null
        if (s == null) {
            Log.w(TAG, "ACTION_START with no session")
            finishWithoutRun()
            return
        }
        session = s
        s.onNotificationChanged = { refreshNotification() } // NotificationManager is thread-safe
        s.onReplayFinished = { main.post { stopRun() } } // called on the recorder thread; Service calls belong on main
        s.onAutoStop = { main.post { stopRun() } }
        try {
            ServiceCompat.startForeground(
                this,
                RecorderNotification.NOTIFICATION_ID,
                notification.build(s.notificationContent()),
                // Treadmill has no GPS. Android 14+ checks location permission for a location FGS
                // and knows specialUse; Android 10-13 doesn't know specialUse and doesn't check, so
                // keep location there rather than rely on ServiceCompat masking an unknown type.
                if (s.indoor && Build.VERSION.SDK_INT >= 34) {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                } else {
                    ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION
                },
            )
        } catch (e: Exception) {
            // Android 14+: location FGS refused (permission revoked between check and start, or
            // started from the background). Nothing was recorded yet: a new run is discarded, a
            // resumed run keeps its journal for the next recover(). Never finalise.
            Log.e(TAG, "startForeground failed", e)
            session = null
            s.abortStart()
            val msg = if (s.resumed) "Could not restart recording; the run is kept for recovery: ${e.message}" else "Could not start recording: ${e.message}"
            RecorderEventBus.emit(FaultEvent(kind = FaultKind.START_FAILED, message = msg))
            stopSelf()
            return
        }
        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
        wakeLock = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "runsolo:record").also { it.acquire() }
        val prefs = getSharedPreferences(PREFS, Context.MODE_PRIVATE)
        s.attachSensors(
            preferRawGps = prefs.getBoolean(PREF_RAW_GPS, false),
            cuesEnabled = prefs.getBoolean(PREF_CUES, true),
        )
        Log.i(TAG, "recording ${s.runId} replay=${s.isReplay}")
    }

    private fun refreshNotification() {
        val s = session ?: return
        try {
            notification.update(s.notificationContent())
        } catch (e: Exception) {
            Log.w(TAG, "notification update failed: $e")
        }
    }

    /** Stop → finalise (journal → run file) → drop the foreground state. Idempotent. */
    fun stopRun(): String? {
        val s = session ?: return null
        session = null
        val path = s.stop()
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
        return path
    }

    /** DISCARD: as [stopRun], but the run is thrown away (no run file, journal deleted). */
    fun discardRun(): Boolean {
        val s = session ?: return false
        session = null
        s.discardRun()
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
        return true
    }

    override fun onDestroy() {
        // Normally after stopRun. If the system tears the service down while a run is on, the
        // journal is fsynced and closed and the session dropped, so status() says idle and the
        // next app open offers recovery from the journal instead of a "recording" ghost.
        session?.let {
            Log.w(TAG, "service destroyed mid-run ${it.runId}; journal kept for recovery")
            it.suspend()
        }
        session = null
        wakeLock?.let { if (it.isHeld) it.release() }
        wakeLock = null
        if (instance === this) instance = null
        super.onDestroy()
    }

    companion object {
        const val TAG = "RunSolo/service"
        const val ACTION_START = "app.runsolo.action.START"
        const val ACTION_LAP = "app.runsolo.action.LAP"
        const val ACTION_PAUSE = "app.runsolo.action.PAUSE"
        const val ACTION_RESUME = "app.runsolo.action.RESUME"
        const val ACTION_STOP = "app.runsolo.action.STOP"
        const val ACTION_MUTE_TIPS = "app.runsolo.action.MUTE_TIPS"
        const val PREFS = "runsolo.settings"
        const val PREF_RAW_GPS = "rawGps"
        const val PREF_CUES = "cues"

        /** Settings → Voice → "Pause music for spoken coaching" (default on). */
        const val PREF_PAUSE_MUSIC = "pauseMusic"
        const val PREF_VOLUME_KEY_LAPS = "volumeKeyLaps"
        const val PREF_KM_SPLITS = "kmSplits"

        /** The km check-in's metrics (comma-separated `CheckInMetric.key`s) and zone bottoms (zones 2..5), see [RecorderApiImpl.checkInFromPrefs]. */
        const val PREF_CHECKIN = "checkInMetrics"
        const val PREF_CHECKIN_ZONES = "checkInZones"
        const val PREF_SPOKEN_SUMMARY = "spokenSummary"
        const val PREF_AUTO_PAUSE = "autoPause"

        /** Voice coaching (`VoiceCoachConfig`), one pref per field; see [RecorderApiImpl.voiceCoachFromPrefs]. */
        const val PREF_VC_ON = "voiceCoachOn"
        const val PREF_VC_FULL = "voiceCoachFull"
        const val PREF_VC_SLOWER_OK = "voiceCoachSlowerOk"
        const val PREF_VC_PACE = "voiceCoachPace"
        const val PREF_VC_BAND = "voiceCoachBand"
        const val PREF_VC_BOTTOMS = "voiceCoachBottoms"
        const val PREF_VC_ZONE = "voiceCoachZone"
        const val PREF_VC_PLAN_KIND = "voiceCoachPlanKind"
        const val PREF_VC_PLAN_MINUTES = "voiceCoachPlanMinutes"
        const val PREF_VC_BRIEFING = "voiceCoachBriefing"
        const val PREF_VC_BRIEFING_FALLBACK = "voiceCoachBriefingFallback"
        const val PREF_VC_PLAN_DIST = "voiceCoachPlanDistance"
        const val PREF_VC_REPS = "voiceCoachReps"
        const val PREF_VC_SESSION = "voiceCoachSession"
        const val PREF_VC_RECOVERY_GUARD = "voiceCoachRecoveryGuardrail"
        const val PREF_VC_STRAIN_HI = "voiceCoachStrainTargetHi"

        /** The run id whose start line has been spoken (see `StartSpoken`): a restored or resumed session never speaks it again. */
        const val PREF_START_SPOKEN = "startSpokenRun"

        /** Session handed from the Activity to the service on ACTION_START. Main thread only. */
        @Volatile
        var pending: RecordingSession? = null

        /** The run in progress, if any. Main thread only. */
        @Volatile
        var session: RecordingSession? = null

        @Volatile
        var instance: RecorderService? = null
    }
}
