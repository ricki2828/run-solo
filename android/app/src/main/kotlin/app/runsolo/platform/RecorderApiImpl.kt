package app.runsolo.platform

import app.runsolo.ble.BleHolder
import app.runsolo.ble.HrSink
import app.runsolo.ble.HsHrFeed
import app.runsolo.ble.ReadyHr
import app.runsolo.core.live.CheckInMetric
import app.runsolo.core.live.CheckInPlan
import app.runsolo.core.live.VoiceLevel
import app.runsolo.core.live.VoiceCoach
import app.runsolo.core.model.LiveContext as CoreLiveContext
import app.runsolo.core.route.FollowRoute as CoreFollowRoute
import android.Manifest
import android.content.Context
import android.os.SystemClock
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import android.util.Log
import androidx.core.content.ContextCompat
import app.runsolo.BuildConfig
import app.runsolo.core.fs.JvmFileSystem
import app.runsolo.core.journal.JournalReplay
import app.runsolo.core.journal.Replay
import app.runsolo.core.model.SessionSpec as CoreSpec
import app.runsolo.core.record.RecorderCore
import app.runsolo.core.record.CueWords
import app.runsolo.core.record.SummaryWords
import app.runsolo.core.reconcile.Reconciler
import app.runsolo.core.run.Finaliser
import app.runsolo.core.run.JournalMigration
import app.runsolo.core.run.RunPaths
import app.runsolo.record.CuePlayer
import app.runsolo.record.ExitDiagnostics
import app.runsolo.record.GpsProbe
import app.runsolo.record.LocationSource
import app.runsolo.record.RecorderService
import app.runsolo.record.RecordingSession
import app.runsolo.record.ReplayRunner
import java.util.TimeZone
import java.util.UUID

/**
 * `RecorderApi` backed by [RecorderService]. Lives in the Activity so `start` runs while it is
 * visible (B2). Every method is idempotent (plan §2): the UI may be recreated mid-run.
 */
/** What the Start/Ready screen asks of the saved HR strap, apart from GPS: want it (hunt and connect) / let it go. */
interface StrapScreenWant {
    fun wants()
    fun releases()
}

/** The real strap: [BleHolder]'s client, owner "start" (it lets go [app.runsolo.ble.BleHrClient]'s 5 s after nobody wants it). */
private class BleStrapScreenWant(private val context: Context) : StrapScreenWant {
    override fun wants() = BleHolder.client(context).startScreenWants()
    override fun releases() = BleHolder.client(context).startScreenReleases()
}

class RecorderApiImpl(
    private val context: Context,
    private val strap: StrapScreenWant = BleStrapScreenWant(context),
    /** Tests: whether Health Supreme counts as installed and verified (null = the real check). */
    private val hsVerified: (() -> Boolean)? = null,
    private val hsBuildAllows: Boolean = app.runsolo.ble.HsLiveHrSetting.buildAllows,
    /** Tests: the Health-backed feed Start/Ready uses (null = the real one, when the setting allows it). */
    private val readyFeed: ((HrSink) -> HsHrFeed)? = null,
) : RecorderApi {
    private val fs = JvmFileSystem(context.filesDir.toPath())
    private val prefs = context.getSharedPreferences(RecorderService.PREFS, Context.MODE_PRIVATE)

    private fun active(): RecordingSession? = RecorderService.session ?: RecorderService.pending

    /** Pre-start GPS readiness for the Start screen (main thread; see [GpsProbe]). */
    private val probe by lazy {
        GpsProbe(
            hasPermission = { granted(Manifest.permission.ACCESS_FINE_LOCATION) },
            source = { LocationSource.create(context, prefs.getBoolean(RecorderService.PREF_RAW_GPS, false)) },
            emit = { RecorderEventBus.emit(it) },
        )
    }

    /** The GPS probe runs while a run that uses GPS is on Start/Ready. It no longer carries the strap (see [startStrapHunt]). */
    override fun startGpsProbe() {
        probe.start()
    }

    override fun stopGpsProbe() {
        probe.stop()
    }

    /**
     * Start/Ready is on screen: the saved HR strap is wanted, so GO finds it connected. For every run type, a treadmill
     * run (no GPS, no probe) included: it was tied to the GPS probe (#336), so an indoor run never hunted the strap.
     * The strap is let go of 5 s after the last want ends ([app.runsolo.ble.BleHrClient]).
     */
    override fun startStrapHunt() {
        hunting = true
        if (!inFront || readyHr != null) return
        // With the Health Supreme bus on, Health owns the strap: a direct connect here would compete with it
        // (single-connection straps). Ready asks Health, as the run will; the strap is only started by the
        // selector's fallback, after 5 s without a sample.
        val makeFeed = readyFeed ?: hsHrFeedFactory()
        when {
            makeFeed == null -> wantStrap()
            // A run owns the heart rate: a second Health lease would take the recorder's away.
            active() != null -> Unit
            else -> {
                if (strapHeld) releaseStrap() // from a Ready just before: the new feed decides again
                readyHr = ReadyHr(::wantStrap, ::releaseStrap, makeFeed).also { it.start() }
            }
        }
    }

    override fun stopStrapHunt() {
        hunting = false
        stopReadyHr()
        when {
            strapHandover != null -> Unit
            // The run's own feed asks for the strap only after 5 s without Health: hold the link Ready made until then.
            strapHeld && active() != null -> strapHandover = Runnable { releaseStrap() }.also { main.postDelayed(it, STRAP_HANDOVER_MS) }
            else -> releaseStrap()
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private var hunting = false // Start/Ready wants a heart rate
    private var readyHr: ReadyHr? = null
    private var strapHeld = false // the direct strap is wanted for Start/Ready
    private var strapHandover: Runnable? = null

    /** Whether the Activity is started: Start/Ready asks nothing of Health or the strap from the background. */
    internal var inFront = true
        set(value) {
            field = value
            if (value && hunting) startStrapHunt() // asked for while in the background
        }

    /** The "Use Health Supreme for strap HR" choice changed while Start/Ready may be underneath: ask again by the new rule. */
    internal fun refreshStrapHunt() {
        if (!hunting || active() != null) return
        stopStrapHunt()
        startStrapHunt()
    }

    private fun wantStrap() {
        cancelStrapHandover()
        strapHeld = true
        strap.wants()
    }

    private fun releaseStrap() {
        cancelStrapHandover()
        strapHeld = false
        strap.releases()
    }

    private fun cancelStrapHandover() {
        strapHandover?.let { main.removeCallbacks(it) }
        strapHandover = null
    }

    private fun stopReadyHr() {
        readyHr?.stop()
        readyHr = null
    }

    /** Ready's lease ends before the run takes its own; a run that did not start gives Ready its heart rate back. */
    private fun handOverHr(start: () -> StartResult): StartResult {
        val had = readyHr != null
        stopReadyHr()
        return start().also { if (had && it.error != null) startStrapHunt() }
    }

    /** Whether the Start/Ready GPS probe is requesting fixes (tests). */
    internal val gpsProbeRunning: Boolean get() = probe.running

    private fun granted(p: String) = ContextCompat.checkSelfPermission(context, p) == PackageManager.PERMISSION_GRANTED

    /** Plan §3: fine (not approximate) location, system location on, ≥ 50 MB free. */
    private fun precondition(treadmill: Boolean = false): StartError? {
        if (!treadmill) {
        val fine = granted(Manifest.permission.ACCESS_FINE_LOCATION)
        val coarse = granted(Manifest.permission.ACCESS_COARSE_LOCATION)
        if (!fine && !coarse) return StartError.NO_FINE_PERMISSION
        if (!fine) return StartError.APPROXIMATE_ONLY
        val lm = context.getSystemService(Context.LOCATION_SERVICE) as LocationManager
        if (!lm.isLocationEnabled) return StartError.LOCATION_OFF
        }
        val free = try {
            StatFs(context.filesDir.path).availableBytes
        } catch (_: Exception) {
            Long.MAX_VALUE
        }
        if (free < MIN_FREE_BYTES) return StartError.LOW_STORAGE
        return null
    }

    /** See [StartGuard]: a failed resume keeps the journal; only a brand-new run is discarded. */
    private fun begin(session: RecordingSession, startStep: (RecordingSession) -> Unit): StartResult =
        StartGuard.begin(
            session = session,
            register = { RecorderService.pending = it },
            startStep = startStep,
            launch = { launch(it) },
            log = { msg, e -> Log.e(TAG, msg, e) },
        )

    private fun launch(session: RecordingSession): StartResult {
        RecorderService.pending = session
        val intent = Intent(context, RecorderService::class.java).setAction(RecorderService.ACTION_START)
        try {
            ContextCompat.startForegroundService(context, intent)
        } catch (e: Exception) {
            // Android 14+ refuses a location FGS started from the background. A new run is discarded
            // (nothing recorded, no file); a resumed run keeps its journal for the next recover().
            Log.e(TAG, "startForegroundService failed", e)
            RecorderService.pending = null
            session.abortStart()
            return StartResult(runId = null, error = StartGuard.failureError(session, StartError.FGS_NOT_ALLOWED))
        }
        return StartResult(runId = session.runId, error = null)
    }

    /**
     * The spec the core will run, or null when [RecorderCore.unsupported] refuses it (invalid,
     * wrong for the mode, or needing an I2 feature). Checked before anything is started, so a
     * refused session leaves no journal.
     */
    private fun coreSpec(mode: app.runsolo.core.model.RunMode, spec: SessionSpec?): Result<CoreSpec?> {
        val core = try {
            spec?.toCore()
        } catch (e: IllegalArgumentException) {
            return Result.failure(e)
        }
        // An intervals run with no session only exists as an old by-feel 4x4 journal; never start one.
        if (mode == app.runsolo.core.model.RunMode.intervals && core == null) return Result.failure(IllegalArgumentException("intervals needs a session"))
        RecorderCore.unsupported(mode, core)?.let { return Result.failure(IllegalArgumentException(it)) }
        return Result.success(core)
    }

    private fun newSession(mode: app.runsolo.core.model.RunMode, spec: CoreSpec?, units: Units, replay: ReplayRunner?, liveContext: CoreLiveContext?, route: CoreFollowRoute?, treadmillInclinePct: Double? = null): RecordingSession =
        RecordingSession(context, UUID.randomUUID().toString(), mode, spec, units.toCore(), replay, volumeKeyLaps(mode), liveContext, route, treadmillInclinePct)
            .also { it.kmSplits = prefs.getBoolean(RecorderService.PREF_KM_SPLITS, true) }
            .also { it.spokenSummary = prefs.getBoolean(RecorderService.PREF_SPOKEN_SUMMARY, true) }
            .also { it.voiceCoach = voiceCoachFromPrefs() }
            .also { if (replay == null) it.checkIn = checkInFromPrefs() }
            .also { it.autoPause = prefs.getBoolean(RecorderService.PREF_AUTO_PAUSE, true) }
            .also { if (replay == null) it.hsHrFeedFactory = hsHrFeedFactory() }

    /**
     * Volume-key laps are a Laps-run feature only (W8): the user's setting, default on, applies
     * to Laps; the 4x4 laps itself automatically and Free takes no laps, so neither ever takes
     * the volume keys from the user's music, whatever the setting says.
     */
    internal fun volumeKeyLaps(mode: app.runsolo.core.model.RunMode): Boolean =
        mode == app.runsolo.core.model.RunMode.laps && prefs.getBoolean(RecorderService.PREF_VOLUME_KEY_LAPS, mode.volumeKeyLapsDefault)

    /**
     * "Use Health Supreme for strap HR": a factory for the Health-backed heart rate, or null (the strap
     * only, exactly as before) when the setting is off or Health Supreme is not installed and verified, or this build may not use the bus (Play).
     */
    internal fun hsHrFeedFactory(
        buildAllows: Boolean = hsBuildAllows,
        verified: () -> Boolean = hsVerified ?: { app.runsolo.HsProviderTrust.isTrusted(context.packageManager) },
    ): ((app.runsolo.ble.HrSink) -> app.runsolo.ble.HsHrFeed)? {
        if (!buildAllows) return null
        if (app.runsolo.ble.HsLiveHrSetting.userChoice(prefs) == false) return null
        if (!app.runsolo.ble.HsLiveHrSetting.enabled(prefs, verified())) return null
        return { sink -> app.runsolo.ble.HsHrFeed.create(context, sink) }
    }

    private fun startWith(mode: RecordMode, spec: SessionSpec?, units: Units, replay: ((CoreSpec?) -> ReplayRunner?)?, liveContext: LiveContext? = null, route: FollowRoute? = null, treadmillInclinePct: Double? = null): StartResult {
        probe.stop() // the run's own location request takes over
        active()?.let { return StartResult(runId = it.runId, error = null) }
        val coreMode = mode.toCore()
        val coreSpec = coreSpec(coreMode, spec).getOrElse {
            Log.w(TAG, "start refused: $it")
            return StartResult(runId = null, error = StartError.UNSUPPORTED_SESSION)
        }
        // The belt is for sessions only (a free treadmill run is its own mode), and the incline must be a real percent.
        if (treadmillInclinePct != null) {
            val sessionOk = coreMode == app.runsolo.core.model.RunMode.intervals || coreMode == app.runsolo.core.model.RunMode.cooper
            if (!sessionOk || !treadmillInclinePct.isFinite() || treadmillInclinePct < 0 || treadmillInclinePct > 15) {
                Log.w(TAG, "start refused: treadmill surface for $coreMode at $treadmillInclinePct")
                return StartResult(runId = null, error = StartError.UNSUPPORTED_SESSION)
            }
        }
        precondition(coreMode == app.runsolo.core.model.RunMode.treadmill || treadmillInclinePct != null)?.let { return StartResult(runId = null, error = it) }
        val runner = replay?.let { make -> make(coreSpec) ?: return StartResult(runId = null, error = StartError.REPLAY_UNAVAILABLE) }
        // A context that breaks the contract never blocks Start: the run is just silent (WARN-3).
        val coreContext = liveContext?.let { ctx ->
            try {
                ctx.toCore()
            } catch (e: IllegalArgumentException) {
                Log.w(TAG, "start: live context dropped: $e")
                null
            }
        }
        // A route that breaks the contract never blocks Start either: the run just follows nothing.
        val coreRoute = route?.let { r ->
            try {
                r.toCore()
            } catch (e: IllegalArgumentException) {
                Log.w(TAG, "start: route dropped: $e")
                null
            }
        }
        // A T4 replay kind brings its own context (the debug intent has no app to build one).
        val session = newSession(coreMode, coreSpec, units, runner, coreContext ?: runner?.context, coreRoute, treadmillInclinePct)
        return handOverHr {
            begin(session) {
                it.startNew(device = "${Build.MANUFACTURER} ${Build.MODEL}", app = BuildConfig.VERSION_NAME, tz = TimeZone.getDefault().id)
            }
        }
    }

    /** [liveContext]: the live compare's history (Phase 4 §3.2), journaled after the header. */
    override fun start(mode: RecordMode, spec: SessionSpec?, units: Units, liveContext: LiveContext?, route: FollowRoute?, treadmillInclinePct: Double?): StartResult =
        startWith(mode, spec, units, null, liveContext, route, treadmillInclinePct)

    override fun startReplay(mode: RecordMode, spec: SessionSpec?, units: Units, replay: ReplayConfig): StartResult {
        if (!BuildConfig.REPLAY_ENABLED) return StartResult(runId = null, error = StartError.REPLAY_UNAVAILABLE)
        return startWith(mode, spec, units, replay = { s -> ReplayRunner.create(context, replay.fixture, replay.speed, s) })
    }

    override fun resumeRecovered(runId: String): StartResult {
        probe.stop()
        active()?.let { return StartResult(runId = it.runId, error = if (it.runId == runId) null else StartError.ALREADY_RUNNING) }
        if (!RunPaths.isSafeId(runId) || !fs.exists(RunPaths.journal(runId))) return StartResult(runId = null, error = StartError.NO_SUCH_JOURNAL)
        val replayed = try {
            JournalReplay.read(fs.readBytes(RunPaths.journal(runId)))
        } catch (e: Exception) {
            // Includes NewerJournal: a journal from a newer app cannot be resumed here (and is never discarded).
            Log.w(TAG, "resume: unreadable journal $runId: $e")
            return StartResult(runId = null, error = StartError.NO_SUCH_JOURNAL)
        }
        precondition(replayed.header.indoor)?.let { return StartResult(runId = null, error = it) }
        return handOverHr { begin(resumeSession(runId, replayed)) { it.startResumed(replayed) } }
    }

    /** The session [resumeRecovered] continues: the journaled live context comes back with the run (BLOCK-1), so it keeps comparing. */
    internal fun resumeSession(runId: String, replayed: Replay): RecordingSession {
        val h = replayed.header
        return RecordingSession(context, runId, h.mode, h.session, h.units, null, volumeKeyLaps(h.mode), replayed.liveContext, replayed.route, h.treadmillInclinePct)
            .also { it.kmSplits = prefs.getBoolean(RecorderService.PREF_KM_SPLITS, true) }
            .also { it.spokenSummary = prefs.getBoolean(RecorderService.PREF_SPOKEN_SUMMARY, true) }
            .also { it.voiceCoach = voiceCoachFromPrefs() }
            .also { it.checkIn = checkInFromPrefs() }
            .also { it.hsHrFeedFactory = hsHrFeedFactory() }
            .also { it.autoPause = prefs.getBoolean(RecorderService.PREF_AUTO_PAUSE, true) }
    }

    override fun pause() {
        active()?.pause()
    }

    override fun resume() {
        active()?.resume()
    }

    override fun lap(source: LapSource) {
        active()?.lap(source.toCore())
    }

    override fun answerPrompt(promptId: Long, optionIndex: Long) {
        active()?.answerPrompt(promptId.toInt(), optionIndex.toInt())
    }

    override fun startReps() {
        active()?.startReps()
    }

    override fun setTreadmillDistance(distanceM: Double) { active()?.setTreadmillDistance(distanceM) ?: error("No active run") }

    override fun addTreadmillMark(distanceM: Double): List<Double> = active()?.addTreadmillMark(distanceM) ?: error("No active run")

    override fun undoRepDone() { active()?.undoRepDone() }

    override fun undoTreadmillMark(): List<Double> = active()?.undoTreadmillMark() ?: error("No active run")

    override fun stop(): String? {
        val svc = RecorderService.instance
        val path = if (svc != null && RecorderService.session != null) {
            svc.stopRun()
        } else {
            val s = active() ?: return null
            RecorderService.pending = null
            RecorderService.session = null
            s.stop()
        }
        return path?.let { RunPaths.runIdFromFileName(it.substringAfterLast('/')) }
    }

    /** DISCARD on the finish screen: the live run goes, journal and all; no run file. */
    override fun discardRun(): Boolean {
        val svc = RecorderService.instance
        if (svc != null && RecorderService.session != null) return svc.discardRun()
        val s = active() ?: return false
        RecorderService.pending = null
        RecorderService.session = null
        s.discardRun()
        return true
    }

    override fun status(): RecorderStatus = active()?.status() ?: RecorderStatus(
        state = RecorderState.IDLE,
        runId = null,
        mode = RecordMode.FREE,
        laps = emptyList(),
        elapsedMs = 0,
        lapIndex = 0,
        gpsFix = false,
        hrConnected = false,
        phase = Phase.NONE,
        repIndex = 0,
        phaseRemainingMs = 0,
        spec = null,
        journalOk = true,
    )

    override fun recover(): List<OrphanJournal> {
        val now = System.currentTimeMillis()
        val activeId = active()?.runId
        // Phase-1 journals lived under runs/<id>/; move them first so they are offered too (one-shot, crash-safe).
        try {
            val moved = JournalMigration(fs).migrate()
            if (moved.isNotEmpty()) Log.i(TAG, "migrated ${moved.size} legacy journal(s): ${moved.map { it.id }}")
        } catch (e: Exception) {
            Log.w(TAG, "legacy journal migration failed: $e")
        }
        return Reconciler(fs).orphans(now, activeRunId = activeId).map { o ->
            var endedPaused = false
            var elapsed = 0L
            if (o.readable) {
                try {
                    val r = JournalReplay.read(fs.readBytes(RunPaths.journal(o.runId)))
                    endedPaused = r.isPaused
                    elapsed = r.endT
                } catch (_: Exception) {
                }
            }
            // Diagnose the kill now and cache it (W11): the prefs that anchor it are pruned at stop,
            // and run detail asks `exitDiagnosis(runId)` long after the run was finalised.
            ExitDiagnostics.cacheForRecovery(context, o.runId)
            OrphanJournal(
                runId = o.runId,
                lastLineAgeMs = o.lastLineAgeMs,
                mode = o.mode.toPigeon(),
                readable = o.readable,
                newer = o.newer,
                endedPaused = endedPaused,
                elapsedMs = elapsed,
            )
        }.also { Log.i(TAG, "recover: ${it.size} orphan(s) ${it.map { o -> o.runId }}") }
    }

    override fun finalise(runId: String): String? {
        if (!RunPaths.isSafeId(runId)) return null
        return when (val out = Finaliser(fs).finalise(runId, System.currentTimeMillis(), activeRunId = active()?.runId)) {
            is Finaliser.Outcome.Done -> out.path.also { Log.i(TAG, "finalised orphan $runId → $it") }
            is Finaliser.Outcome.Corrupt -> {
                Log.w(TAG, "finalise $runId: corrupt (${out.reason})")
                null
            }
            else -> null
        }
    }

    override fun discardJournal(runId: String) {
        if (!RunPaths.isSafeId(runId) || runId == active()?.runId) return
        if (fs.exists(RunPaths.runFile(runId)) || fs.exists(RunPaths.runFile(runId, RunPaths.ARCHIVE_DIR))) return
        val journal = RunPaths.journal(runId)
        if (fs.exists(journal)) {
            // A journal from a newer app is never discarded (plan §18.7 W6): a later build reads it.
            val newer = try {
                JournalReplay.read(fs.readBytes(journal))
                false
            } catch (_: JournalReplay.NewerJournal) {
                true
            } catch (_: Exception) {
                false
            }
            if (newer) {
                Log.w(TAG, "discardJournal $runId refused: written by a newer app")
                return
            }
        }
        fs.deleteRecursively(RunPaths.journalDir(runId))
    }

    override fun setCues(enabled: Boolean) {
        prefs.edit().putBoolean(RecorderService.PREF_CUES, enabled).apply()
        active()?.setCues(enabled)
    }

    override fun setKmSplits(enabled: Boolean) {
        // commit(), not apply(): the next start() may come from a new process.
        prefs.edit().putBoolean(RecorderService.PREF_KM_SPLITS, enabled).commit()
        active()?.kmSplits = enabled
    }

    override fun setCheckIn(metrics: List<String>, zoneBottomsBpm: List<Double>?) {
        // commit(), not apply(): the next start() may come from a new process.
        prefs.edit()
            .putString(RecorderService.PREF_CHECKIN, metrics.joinToString(","))
            .putString(RecorderService.PREF_CHECKIN_ZONES, zoneBottomsBpm?.joinToString(","))
            .commit()
    }

    /** The km check-in the app set (also read on a resume); null = never set, so the plain km split. An empty choice says no km line. */
    internal fun checkInFromPrefs(): CheckInPlan? {
        val raw = prefs.getString(RecorderService.PREF_CHECKIN, null) ?: return null
        val zones = prefs.getString(RecorderService.PREF_CHECKIN_ZONES, null)?.split(",")?.mapNotNull { it.toDoubleOrNull() }?.takeIf { it.size == 4 }
        val keys = raw.split(",").filter { it.isNotEmpty() }
        // The Voice detail rides the metric list as a reserved `voice:` key (TEMPORARY, until a real Pigeon field); an app without it gets the default.
        return CheckInPlan(CheckInMetric.parse(keys), zones, VoiceLevel.fromMetricKeys(keys) ?: VoiceLevel.DEFAULT)
    }

    override fun setSpokenSummary(enabled: Boolean) {
        // commit(), not apply(): the next start() may come from a new process.
        prefs.edit().putBoolean(RecorderService.PREF_SPOKEN_SUMMARY, enabled).commit()
    }

    override fun setVoiceCoach(config: VoiceCoachConfig) {
        // commit(), not apply(): the next start() may come from a new process.
        prefs.edit()
            .putBoolean(RecorderService.PREF_VC_ON, config.enabled)
            .putBoolean(RecorderService.PREF_VC_FULL, config.full)
            .putBoolean(RecorderService.PREF_VC_SLOWER_OK, config.slowerIsFine)
            .putString(RecorderService.PREF_VC_PACE, config.targetPaceSecPerKm?.toString())
            .putString(RecorderService.PREF_VC_BAND, config.bandSecPerKm?.toString())
            .putString(RecorderService.PREF_VC_BOTTOMS, config.zoneBottomsBpm?.joinToString(","))
            .putInt(RecorderService.PREF_VC_ZONE, config.plannedMaxZone?.toInt() ?: 0)
            .putString(RecorderService.PREF_VC_PLAN_KIND, config.plannedKind)
            .putInt(RecorderService.PREF_VC_PLAN_MINUTES, config.plannedMinutes?.toInt() ?: 0)
            .putString(RecorderService.PREF_VC_BRIEFING, config.briefingTemplate)
            .putString(RecorderService.PREF_VC_BRIEFING_FALLBACK, config.briefingFallback)
            .putString(RecorderService.PREF_VC_PLAN_DIST, config.plannedDistanceM?.toString())
            .putInt(RecorderService.PREF_VC_REPS, config.reps?.toInt() ?: 0)
            .putString(RecorderService.PREF_VC_SESSION, config.sessionName)
            // Every set writes both, a clear included: yesterday's low-recovery decision must not outlive a run with no brief.
            .putBoolean(RecorderService.PREF_VC_RECOVERY_GUARD, config.recoveryGuardrail == true)
            .putString(RecorderService.PREF_VC_STRAIN_HI, config.strainTargetHi?.toString())
            .commit()
    }

    override fun setCoachSlowdown(slowdown: Double?) {
        active()?.coachSlowdown = slowdown
    }

    /** The coaching the app set before this run started (also read on a resume); null = off or never set. */
    internal fun voiceCoachFromPrefs(): VoiceCoach.Config? {
        if (!prefs.getBoolean(RecorderService.PREF_VC_ON, false)) return null
        val bottoms = prefs.getString(RecorderService.PREF_VC_BOTTOMS, null)?.split(",")?.mapNotNull { it.toDoubleOrNull() }?.takeIf { it.size == 4 }
        return VoiceCoach.Config(
            full = prefs.getBoolean(RecorderService.PREF_VC_FULL, true),
            targetPaceSecPerKm = prefs.getString(RecorderService.PREF_VC_PACE, null)?.toDoubleOrNull(),
            bandSecPerKm = prefs.getString(RecorderService.PREF_VC_BAND, null)?.toDoubleOrNull() ?: VoiceCoach.DEFAULT_BAND_SEC,
            slowerIsFine = prefs.getBoolean(RecorderService.PREF_VC_SLOWER_OK, false),
            zoneBottomsBpm = bottoms,
            plannedMaxZone = prefs.getInt(RecorderService.PREF_VC_ZONE, 0).takeIf { it in 1..4 && bottoms != null },
            // Prefs written before these existed read as absent: no planned-time lines.
            plannedKind = prefs.getString(RecorderService.PREF_VC_PLAN_KIND, null),
            plannedMinutes = prefs.getInt(RecorderService.PREF_VC_PLAN_MINUTES, 0).takeIf { it > 0 },
            // The start briefing: prefs written before it existed read as absent (the usual start line).
            briefingTemplate = prefs.getString(RecorderService.PREF_VC_BRIEFING, null),
            briefingFallback = prefs.getString(RecorderService.PREF_VC_BRIEFING_FALLBACK, null),
            plannedDistanceM = prefs.getString(RecorderService.PREF_VC_PLAN_DIST, null)?.toDoubleOrNull(),
            reps = prefs.getInt(RecorderService.PREF_VC_REPS, 0).takeIf { it > 0 },
            sessionName = prefs.getString(RecorderService.PREF_VC_SESSION, null),
            // Prefs written before the guardrail existed read as off.
            recoveryGuardrail = prefs.getBoolean(RecorderService.PREF_VC_RECOVERY_GUARD, false),
            strainTargetHi = prefs.getString(RecorderService.PREF_VC_STRAIN_HI, null)?.toDoubleOrNull()?.takeIf { it.isFinite() && it in 0.0..21.0 },
        )
    }

    /** The end-of-run line on a player of its own (the run's is gone): words from [SummaryWords], released once said. */
    override fun speakRunSummary(distanceM: Double, timeMs: Long, climbM: Double?, verdict: String?, units: Units, includePace: Boolean) {
        val on = prefs.getBoolean(RecorderService.PREF_CUES, true) && prefs.getBoolean(RecorderService.PREF_SPOKEN_SUMMARY, true)
        if (!on) return
        val text = SummaryWords.end(distanceM, timeMs, units.toCore(), climbM, verdict, includePace)
        CuePlayer(context).apply {
            enabled = true
            init()
            announceSummary(text, thenRelease = true)
        }
    }

    /** The Ready countdown's speech: a player of its own, no recording session, no recorder state. */
    private var countdownCues: CuePlayer? = null

    override fun prepareCountdownVoice() {
        if (countdownCues != null) return
        countdownCues = CuePlayer(context).apply {
            enabled = true
            init()
        }
    }

    override fun speakCountdownBeat(beat: Long) {
        val word = CueWords.countdownBeat(beat.toInt()) ?: return
        val cues = countdownCues ?: return
        val spoke = cues.speakIfReady(word)
        // The recorder's start line (its own engine) waits for the "Go" to finish.
        if (beat <= 0L && spoke) CuePlayer.holdSpeechUntil = SystemClock.elapsedRealtime() + CuePlayer.GO_HOLD_MS
        // The "Go" is the last line: let it finish, then let go of the engine.
        if (beat <= 0L) {
            countdownCues = null
            cues.releaseWhenIdle()
        }
    }

    override fun stopCountdownVoice() {
        countdownCues?.release()
        countdownCues = null
    }

    override fun routeSince(fromIndex: Long): List<Double> =
        active()?.routeSince(fromIndex.coerceIn(0, Int.MAX_VALUE.toLong()).toInt()) ?: emptyList()

    override fun followedRoute(): FollowRoute? = active()?.followedRoute()?.toPigeon()

    override fun setAutoPause(enabled: Boolean) {
        // commit(), not apply(): the next start() may come from a new process.
        prefs.edit().putBoolean(RecorderService.PREF_AUTO_PAUSE, enabled).commit()
        active()?.autoPause = enabled
    }

    override fun muteTips() {
        active()?.muteTips()
    }

    override fun setVolumeKeyLaps(enabled: Boolean) {
        // commit(), not apply(): the next start() may come from a new process.
        prefs.edit().putBoolean(RecorderService.PREF_VOLUME_KEY_LAPS, enabled).commit()
    }

    override fun listRunFiles(): Map<String, String> = Reconciler(fs).scan().associate { it.id to it.path }

    override fun exitDiagnosis(runId: String): ExitDiagnosis = ExitDiagnostics.diagnose(context, runId)

    companion object {
        const val TAG = "RunSolo/api"
        const val MIN_FREE_BYTES = 50L * 1024 * 1024

        /** Past the run's own 5 s wait for Health (checked once a second), with the client's 5 s linger on top. */
        const val STRAP_HANDOVER_MS = 5_000L
    }
}
