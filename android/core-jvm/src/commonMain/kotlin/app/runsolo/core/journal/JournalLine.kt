package app.runsolo.core.journal

import app.runsolo.core.model.CueKind
import app.runsolo.core.model.LapSource
import app.runsolo.core.model.LiveContext
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.model.Units
import app.runsolo.core.route.FollowRoute

/**
 * One NDJSON line of `runs/<id>/journal.ndjson`.
 *
 * Every line carries `t` = device monotonic millis (from `elapsedRealtimeNanos`, never wall
 * clock) and `w` = wall-clock epoch millis. `t` drives the run timeline; `w` is only used to
 * size a kill→resume gap and to age an orphaned journal, because `elapsedRealtime` restarts
 * at zero after a reboot.
 */
sealed class JournalLine {
    abstract val t: Long
    abstract val w: Long

    data class Header(
        override val t: Long,
        override val w: Long,
        val id: String,
        val device: String,
        val app: String,
        val tz: String,
        val mode: RunMode,
        /** The full expanded session (schema 3), so restore needs nothing else. */
        val session: SessionSpec?,
        val units: Units,
        /**
         * The session runs on a treadmill at this incline (percent, 0 = flat; 3 stands for "3 or more"). Null = outdoors.
         * Header key `ti`, left out when null: an older build reads the key as unknown and ignores it.
         */
        val treadmillInclinePct: Double? = null,
    ) : JournalLine() {
        /** No GPS anywhere: a free treadmill run, or a session run on the belt. */
        val indoor: Boolean get() = mode == RunMode.treadmill || treadmillInclinePct != null
    }

    /**
     * One 1 Hz tick. With a fix: the raw location (nothing is filtered before journaling so
     * acceptance is repeatable). Without a fix (treadmill, tunnel, GPS dropout): lat/lon/acc
     * null, so elapsed time and HR are still recorded and the engine can see the fix ratio.
     */
    data class Sample(
        override val t: Long,
        override val w: Long,
        val lat: Double?,
        val lon: Double?,
        val altM: Double?,
        val accuracyM: Double?,
        val speedMps: Double?,
        val hr: Int?,
        /** The barometer's pressure at this tick, hPa (elevation, schema 5); null = no sensor or no reading. */
        val hpa: Double? = null,
    ) : JournalLine() {
        val hasFix: Boolean get() = lat != null && lon != null && accuracyM != null

        companion object {
            fun noFix(t: Long, w: Long, hr: Int?, hpa: Double? = null) = Sample(t, w, null, null, null, null, null, hr, hpa)
        }
    }

    data class TreadmillDistance(override val t: Long, override val w: Long, val metres: Double) : JournalLine() {
        init { require(metres.isFinite() && metres > 0 && metres <= 500_000) }
    }

    /**
     * Treadmill: the runner double-tapped a distance marker. [activeMs] is the moving time (pauses
     * excluded) when it was marked. Distances only grow; an undo line drops the latest mark.
     */
    data class TreadmillMark(override val t: Long, override val w: Long, val distanceM: Double, val activeMs: Long) : JournalLine() {
        init { require(distanceM.isFinite() && distanceM > 0 && distanceM <= 500_000 && activeMs >= 0) }
    }

    /** Treadmill: UNDO took the latest [TreadmillMark] back. */
    data class TreadmillMarkUndo(override val t: Long, override val w: Long) : JournalLine()

    data class Lap(override val t: Long, override val w: Long, val source: LapSource) : JournalLine()

    /**
     * `lu`: the latest [Lap] was taken back (treadmill REP DONE mis-tap, UNDO). Replay drops that lap from the
     * timeline, so the rebuilt session is back inside the rep it ended. An older build reads it as a bad line and
     * skips it (it would keep the lap).
     */
    data class LapUndo(override val t: Long, override val w: Long) : JournalLine()

    data class Pause(override val t: Long, override val w: Long) : JournalLine()

    data class Resume(override val t: Long, override val w: Long) : JournalLine()

    /**
     * The recorder paused itself: the runner stopped (a traffic light). Same effect on the clock
     * as [Pause] (active time stops), but distance keeps counting and it is a different kind of
     * span in the run file. An older build reads these as bad lines and skips them.
     */
    data class AutoPause(override val t: Long, override val w: Long) : JournalLine()

    /** The runner moved again after an [AutoPause]. */
    data class AutoResume(override val t: Long, override val w: Long) : JournalLine()

    data class Cue(override val t: Long, override val w: Long, val kind: CueKind) : JournalLine()

    /**
     * Written first thing on resume after a process kill. [t] is the NEW monotonic time base;
     * [wallGapMs] is how long the run was dark (wall clock, clamped ≥ 0). Replay rebases the
     * timeline so run time continues across the gap and the engine sees an explicit `gaps[]` span.
     */
    data class Gap(override val t: Long, override val w: Long, val wallGapMs: Long) : JournalLine()

    /** HR link state; lets the recovery UI know whether a strap was paired. */
    data class HrLink(override val t: Long, override val w: Long, val connected: Boolean) : JournalLine()

    /**
     * `live_context` (Phase 4 §3.2, BLOCK-1): the [LiveContext] passed to `start()`, written
     * straight after the header when there is one, so `restore()` keeps comparing after a kill.
     * No line (older build, or a null context) = a silent run. Not a run event.
     */
    data class LiveContextLine(override val t: Long, override val w: Long, val context: LiveContext) : JournalLine()

    /**
     * `cue_fired`: one live compare or nudge that was spoken ([key] = board key or nudge rule,
     * [index] = km, rep or minute, [atMs] = run time of its trigger). Restore marks these done, so
     * none repeats; a point that passed while the process was dead is dropped, never spoken
     * late. Not a run event.
     */
    data class CueFired(
        override val t: Long,
        override val w: Long,
        val kind: FiredKind,
        val key: String,
        val index: Int,
        val atMs: Long,
    ) : JournalLine()

    /** [voice] = what became of one spoken line ([key] = `outcome|tag`, e.g. `spoken|km:3`, `held:engine_starting|km:3`, `dropped:stale|km:3`, `toned:retries_exhausted|km:3`, `cut:<why>|km:3` = ended part way, `unconfirmed:held|sent|speaking` = unfinished when the run stopped; [index] counts them), so a silent run can be diagnosed afterwards; [chase] = a chase line was spoken ([key] = its `ChaseKind` name, [index] = the km); an older build cannot read the line and skips it. */
    enum class FiredKind { compare, nudge, chase, voice }

    /**
     * `pr`: a mid-run two-button prompt was answered or timed out ([CoachPrompter]). [trigger] is its `PromptKind` key,
     * [options] the two answers offered (first = single headset press), [choice] the pick (`hold` on a timeout),
     * [source] `tap`, `headset` or `timeout`, [km] the whole km (or the rep) it fell on, [openedAtMs] and [atMs] run
     * time. Restore counts it toward the cap and the spacing and keeps its effect. An older build reads it as a bad
     * line and skips it. Not a run event.
     */
    data class PromptResolved(
        override val t: Long,
        override val w: Long,
        val id: Int,
        val trigger: String,
        val km: Int,
        val options: List<String>,
        val choice: String,
        val source: String,
        val openedAtMs: Long,
        val atMs: Long,
        /** Retired (27-Oct re-aim, replaced by the ease mode of 28-Oct): still read from older journals, never written, ignored. */
        val retargetMs: Long? = null,
    ) : JournalLine()

    /**
     * `tm`: "Mute tips" was tapped (notification or app, LV2). Restore keeps the run muted, so a
     * kill never brings the compare speech and nudges back. An older build reads it as a bad line
     * and skips it. Not a run event.
     */
    data class TipsMuted(override val t: Long, override val w: Long) : JournalLine()

    /**
     * `qd`: the quest [questId] was completed this run (in-run "quest done", quests spec §4). Written when
     * the beat fires, so `restore()` never fires or toasts it again. An older build reads it as a bad line
     * and skips it. Not a run event.
     */
    data class QuestDone(override val t: Long, override val w: Long, val questId: String) : JournalLine()

    /**
     * `route`: the route being followed (Follow a route), written straight after the header (and the live
     * context) when the run follows one, so `restore()` keeps following it after a kill. No line (older build,
     * or no route) = a run that follows nothing. An older build reads it as a bad line and skips it. Not a run event.
     */
    data class RouteLine(override val t: Long, override val w: Long, val route: FollowRoute) : JournalLine()
}
