package app.runsolo.core.record

import app.runsolo.core.model.CueKind

/**
 * Cue points for one timed or measured phase (plan §3/§6, Phase 3 §3.6). [CuePoint.at] is
 * active milliseconds into the phase for a time phase and metres into it for a distance step.
 * Every list starts with `start` (except the warm-up/cool-down edges) and ends with `phaseEnd`,
 * which also fires the auto-lap.
 */
object CueScheduler {
    /** A goal's km this close to the goal is left out; the `distanceToGo` line carries the pace (§G). */
    const val GOAL_FINAL_KM_M = 250L

    data class CuePoint(val kind: CueKind, val at: Long)

    /**
     * [RecorderCore.Output.Cue.index] of a goal's 75% progress line (scheduled as a second `halfway` point) when it falls between two km (a km line is said at
     * a whole km; the 75% mark of a 10 km goal is 7.5 km). Not a km: [CueWords] says "three quarters" for it.
     */
    const val QUARTER_INDEX = -75

    /** The point a goal's three-quarter mark falls on, in metres. */
    fun quarterAt(targetM: Long): Long = targetM * 3 / 4

    /** True when [at] is the goal's standalone 75% point of [targetM] (not on, or near, a km line). */
    fun isStandaloneQuarter(targetM: Long, at: Long): Boolean =
        targetM >= 3_000 && at == quarterAt(targetM) && !nearKm(at, targetM)

    private fun nearKm(at: Long, targetM: Long): Boolean {
        var km = 1_000L
        while (km < targetM) {
            if (kotlin.math.abs(km - at) <= GOAL_FINAL_KM_M) return true
            km += 1_000
        }
        return false
    }

    /** Minutes of a 12-minute Cooper test that speak the projected score instead of the minute (Phase 4 §3.3: every minute 2–11). */
    val COOPER_PROJECTION_MINUTES = (2..11).toList()

    /** Standard profile, time step: `start` at 0, `halfway`, `thirtySeconds` at duration − 30 s, `tenSeconds` at − 10 s, a 3-2-1 `countdown` at − 3 s, `phaseEnd`. For 4:00 that is 0:00, 2:00, 3:30, 3:50, 3:57, 4:00; the −30 s and −10 s cues are dropped when they would not come after halfway (steps ≤ 60 s drop −30 s, ≤ 20 s drop −10 s). */
    fun forPhase(durationMs: Long): List<CuePoint> {
        require(durationMs > 0)
        val points = ArrayList<CuePoint>()
        points.add(CuePoint(CueKind.start, 0))
        val half = durationMs / 2
        points.add(CuePoint(CueKind.halfway, half))
        val thirty = durationMs - 30_000
        if (thirty > half) points.add(CuePoint(CueKind.thirtySeconds, thirty))
        val ten = durationMs - 10_000
        if (ten > half) points.add(CuePoint(CueKind.tenSeconds, ten))
        if (durationMs > 3_000) points.add(CuePoint(CueKind.countdown, durationMs - 3_000))
        points.add(CuePoint(CueKind.phaseEnd, durationMs))
        return points
    }

    /** Short profile (steps under a minute, 30/30s): `start`, a 3-2-1 `countdown`, `phaseEnd`. No halfway chatter. */
    fun short(durationMs: Long): List<CuePoint> {
        require(durationMs > 0)
        val points = ArrayList<CuePoint>()
        points.add(CuePoint(CueKind.start, 0))
        if (durationMs > 3_000) points.add(CuePoint(CueKind.countdown, durationMs - 3_000))
        points.add(CuePoint(CueKind.phaseEnd, durationMs))
        return points
    }

    /**
     * Cooper profile (the 12-minute test): `start`, a `minuteMark` at 1:00, the `projection`
     * each minute 2–11 instead of the minute (the core suppresses it while GPS is weak), a
     * 3-2-1 `countdown`, `phaseEnd`.
     */
    fun cooper(durationMs: Long): List<CuePoint> {
        require(durationMs > 0)
        val points = ArrayList<CuePoint>()
        points.add(CuePoint(CueKind.start, 0))
        var m = 1
        while (m * 60_000L < durationMs) {
            points.add(CuePoint(if (m in COOPER_PROJECTION_MINUTES) CueKind.projection else CueKind.minuteMark, m * 60_000L))
            m++
        }
        if (durationMs > 3_000) points.add(CuePoint(CueKind.countdown, durationMs - 3_000))
        points.add(CuePoint(CueKind.phaseEnd, durationMs))
        return points.sortedBy { it.at }
    }

    /**
     * Distance step, in metres: `start`, `halfway` for ≥ 800 m, `distanceToGo` 100 m out for
     * ≥ 300 m, a `projection` (finish time) at each whole km of a step ≥ 3 km, `phaseEnd` at the
     * target. Stable order when two land on the same metre (halfway before a km projection).
     * A [goal] has no km within [GOAL_FINAL_KM_M] of the goal (the Half's km 21 is 98 m out, the
     * marathon's km 42 195 m): its to-go line says the pace instead, one line, not two.
     */
    fun distance(targetM: Long, goal: Boolean = false): List<CuePoint> {
        require(targetM > 0)
        val points = ArrayList<CuePoint>()
        points.add(CuePoint(CueKind.start, 0))
        if (targetM >= 800) points.add(CuePoint(CueKind.halfway, targetM / 2))
        if (targetM >= 3_000) {
            var km = 1_000L
            while (km < targetM) {
                if (!goal || targetM - km >= GOAL_FINAL_KM_M) points.add(CuePoint(CueKind.projection, km))
                km += 1_000
            }
        }
        // A goal also says where it stands at 75% (the km line carries it when a km is within 250 m of that mark). It rides a second `halfway`
        // point, which the recorder turns into the progress line (a `projection` point would read as a km).
        if (goal && targetM >= 3_000 && !nearKm(quarterAt(targetM), targetM)) points.add(CuePoint(CueKind.halfway, quarterAt(targetM)))
        if (targetM >= 300) points.add(CuePoint(CueKind.distanceToGo, targetM - 100))
        points.add(CuePoint(CueKind.phaseEnd, targetM))
        return points.sortedBy { it.at }
    }

    /** A fixed warm-up or cool-down: `thirtySeconds` before the end when it is over a minute, then `phaseEnd`. */
    fun edge(durationMs: Long): List<CuePoint> {
        require(durationMs > 0)
        val points = ArrayList<CuePoint>()
        if (durationMs > 60_000) points.add(CuePoint(CueKind.thirtySeconds, durationMs - 30_000))
        points.add(CuePoint(CueKind.phaseEnd, durationMs))
        return points
    }
}
