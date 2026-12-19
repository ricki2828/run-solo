package app.runsolo.core.live

/**
 * Advisory voice guardrails from Health Supreme's readiness brief (Wave 2A slice 3, #14). They only
 * SAY something: nothing here changes the plan, the target, the zones or the recording.
 *
 * v1 has one line: [Kind.recovery], one calm line near the start suggesting an easy effort, when the
 * app decided at Start that recovery is low (or the illness watch is on) and the run is not already
 * easy. The decision and the brief's staleness rule are the app's (`VoiceCoachPlan`): an absent or
 * stale brief arrives here as `recoveryGuardrail = false`, never as a guess. The strain target
 * ([VoiceCoach.Config.strainTargetHi]) is carried but not spoken: there is no live strain in v1.
 *
 * Silence rules, all of them required for a line ([next]):
 *  - voice coaching on at full detail (`config.full`), else nothing;
 *  - the live HR is fresh ([Input.hr] non-null: the recorder passes null for a reading over 2 s old or
 *    no contact, inside the 3 s `HrSourceSelector` bound);
 *  - a coachable stretch of a single-stretch run ([Input.coachable], [Input.stretch]): never in a
 *    rep session's work segments, warm-up, recovery or cool-down;
 *  - not in the first [FIRST_SILENT_MS] of active time, nor the last [LAST_SILENT_MS] of a part or of
 *    the planned time (when the end is known);
 *  - [Input.quiet]: nothing else is being said or queued (the caller computes it from the speech clock,
 *    the budget gap, a waiting prompt or nudge, and any other coaching line due this tick);
 *  - rate: at most one line per [MIN_GAP_MS] and [MAX_PER_RUN] per run.
 *
 * [next] never changes state. The caller offers the line to the talk budget and calls [said] only when
 * the budget let it through, so a dropped offer burns no counter and the line is offered again.
 * The line, once said, is never said again this run; a restore ([restoredAt]) counts as said (the
 * counters are not persisted, and a repeat after a kill is worse than a missed line).
 * Time is the session clock (monotonic) for gaps and the recorder's active time for the windows.
 */
class LiveGuardrails(private val config: VoiceCoach.Config) {
    enum class Kind(val text: String) {
        recovery("Recovery's low today. Keep this one easy."),
    }

    data class Line(val kind: Kind, val text: String)

    /**
     * One tick. [t] the session clock, [activeMs] the active time, [hr] the live heart rate (null = stale or none),
     * [coachable] a coachable segment, [stretch] a single-stretch run (no rep session), [msToPhaseEnd] null = unknown
     * or open-ended, [quiet] nothing else speaks now.
     */
    data class Input(
        val t: Long,
        val activeMs: Long,
        val hr: Double?,
        val coachable: Boolean,
        val stretch: Boolean,
        val msToPhaseEnd: Long?,
        val quiet: Boolean,
    )

    private val spokenAt = ArrayList<Long>()
    private val said = HashSet<Kind>()

    /** The line to offer now, or null. No state changes. */
    fun next(i: Input): Line? {
        if (!config.full || !config.recoveryGuardrail) return null
        if (Kind.recovery in said) return null
        if (i.hr == null || !i.coachable || !i.stretch || !i.quiet) return null
        if (i.activeMs < FIRST_SILENT_MS || i.activeMs > RECOVERY_WINDOW_END_MS) return null
        if (i.msToPhaseEnd != null && i.msToPhaseEnd <= LAST_SILENT_MS) return null
        val plannedMin = config.plannedMinutes
        if (config.plannedKind != null && plannedMin != null && plannedMin * 60_000L - i.activeMs <= LAST_SILENT_MS) return null
        if (!rateAllows(i.t)) return null
        return Line(Kind.recovery, Kind.recovery.text)
    }

    /** The rate limit alone: fewer than [MAX_PER_RUN] lines said so far, and none in the last [MIN_GAP_MS] before [t]. */
    fun rateAllows(t: Long): Boolean {
        if (spokenAt.size >= MAX_PER_RUN) return false
        val last = spokenAt.lastOrNull()
        return last == null || t - last >= MIN_GAP_MS
    }

    /** [kind] was actually said at session time [t]. */
    fun said(kind: Kind, t: Long) {
        said.add(kind)
        spokenAt.add(t)
    }

    /**
     * A resume after a kill at session time [t]: the run is mid-way, so the line counts as said (never repeated) and
     * as one of the run's [MAX_PER_RUN] lines, since the counters are not persisted and it may well have been spoken.
     */
    fun restoredAt(activeMs: Long, t: Long) {
        if (activeMs >= FIRST_SILENT_MS) said(Kind.recovery, t)
    }

    companion object {
        /** Nothing in the first 30 s of active time. */
        const val FIRST_SILENT_MS = 30_000L

        /** "Near the start": the recovery line is only for the first 3 minutes of active time. */
        const val RECOVERY_WINDOW_END_MS = 180_000L

        /** Nothing in the last 60 s of a part or of the planned time. */
        const val LAST_SILENT_MS = 60_000L

        /** At most one guardrail line per 5 minutes... */
        const val MIN_GAP_MS = 5 * 60_000L

        /** ...and 3 per run. */
        const val MAX_PER_RUN = 3
    }
}
