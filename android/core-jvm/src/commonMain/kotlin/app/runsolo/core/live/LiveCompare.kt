package app.runsolo.core.live

import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveEntry
import app.runsolo.core.model.LiveTarget

enum class CompareKind { distance, intervals, cooper, target }

/**
 * One live comparison (Phase 4 §3.2): what the voice appends and `CompareEvent` shows. [rank] is
 * this run's place among itself and the [of] − 1 entries compared (entries without the figure
 * for this point are left out); lower time, pace or a higher VO2 ranks first.
 */
data class CompareResult(
    val boardKey: String,
    val boardLabel: String,
    val kind: CompareKind,
    /** The km, rep or minute this compare belongs to. */
    val index: Int,
    val rank: Int,
    val of: Int,
    /** distance / target: live − best entry (or the target's even split) in ms; negative = ahead. */
    val deltaMs: Long? = null,
    /** intervals: live mean rep pace 1..r − the best prior's, s/km; negative = faster. */
    val deltaSecPerKm: Double? = null,
    /** cooper: projected VO2 − the best past test; positive = better. */
    val deltaVo2: Double? = null,
    /**
     * cooper: the projected VO2; target: the target time in ms; distance: the gap in ms to the neighbouring place
     * (2nd or lower: to the place above, >= 0; 1st: to 2nd, <= 0), null with no neighbour (the overlay card's line).
     */
    val value: Double? = null,
    /** distance: the places either side ([PlaceFacts]); null on every other kind. */
    val place: PlaceFacts? = null,
    /**
     * distance: false when the board holds a quicker finish than every run compared at this km (one whose splits stop
     * short of it), so a lone compared run is not called "your best".
     */
    val holdsBest: Boolean = true,
)

/**
 * Where the runner sits on their own board at a km, F1-timing style (B2, 5-Dec; restated 11-Dec): the gap to the
 * next place up and the pace over the rest of the board's distance that takes it, the cushion over the place behind
 * and the pace that holds it. Places are the board's own past runs at the same km; the pace is what beats that run's
 * finish. A pace is null when there is no distance left, or none would do (the finish is already out of reach).
 */
data class PlaceFacts(
    /** Live minus the next place up at this km, ms (>= 0); null when 1st. */
    val upGapMs: Long? = null,
    /** The pace (ms a km) over the rest that beats the next place up's finish; null as above. */
    val upPaceMs: Long? = null,
    /** The place behind at this km minus live, ms (>= 0); null when last. */
    val downGapMs: Long? = null,
    /** The slowest pace (ms a km) over the rest that still beats the place behind's finish. */
    val downPaceMs: Long? = null,
    /** The live run's average pace so far (ms a km): taking a place needing much more than this is not offered. */
    val avgPaceMs: Long? = null,
)

/**
 * The comparisons, pure (no history in Kotlin: the engine packed the boards into the
 * LiveContext). A ghost compare against each entry's own figures at the same point, so no fade
 * model is needed and a fast start is never flattered.
 */
object LiveCompare {
    /**
     * At km [km], live active time [activeMs] from Start vs each entry's `fromStartSplitsMs[km − 1]` (WARN-1), with
     * the places either side ([PlaceFacts]): the paces read each neighbour's finish ([LiveEntry.finalMetric]) over
     * what is left of the board's distance.
     */
    fun distance(board: LiveBoard, km: Int, activeMs: Long): CompareResult? {
        // Places and paces on one clock, from Start: an entry's finish is its own split at the board's distance
        // (scaled for a part km); only an entry whose splits stop short falls back to its board time
        // ([LiveEntry.finalMetric], a best-effort window that may start after a warm-up, so quicker: conservative).
        val boardM = board.targetM?.takeIf { it.isFinite() && it >= 1_000.0 }
        fun finishOf(e: LiveEntry): Double {
            val n = boardM?.let { (it / 1_000.0).toInt() } ?: return e.finalMetric
            val at = e.fromStartSplitsMs?.getOrNull(n - 1) ?: return e.finalMetric
            return at * boardM / (n * 1_000.0)
        }
        val priors = board.entries.mapNotNull { e -> e.fromStartSplitsMs?.getOrNull(km - 1)?.let { it to finishOf(e) } }
        if (priors.isEmpty()) return null
        val up = priors.filter { it.first < activeMs }.maxByOrNull { it.first }
        val down = priors.filter { it.first >= activeMs }.minByOrNull { it.first }
        val leftKm = board.targetM?.takeIf { it.isFinite() }?.let { (it - km * 1_000.0) / 1_000.0 }?.takeIf { it >= MIN_LEFT_KM }
        fun paceTo(finish: Double): Long? {
            val left = leftKm ?: return null
            val pace = ((finish - activeMs) / left).toLong()
            return pace.takeIf { it in MIN_PACE_MS..MAX_PACE_MS }
        }
        val place = PlaceFacts(
            upGapMs = up?.let { activeMs - it.first },
            upPaceMs = up?.let { paceTo(it.second) },
            downGapMs = down?.let { it.first - activeMs },
            downPaceMs = down?.let { paceTo(it.second) },
            avgPaceMs = if (km > 0) activeMs / km else null,
        )
        val neighbour = place.upGapMs ?: place.downGapMs?.let { -it }
        return CompareResult(
            board.key, board.label, CompareKind.distance, km,
            rank = 1 + priors.count { it.first < activeMs }, of = priors.size + 1, deltaMs = activeMs - priors.minOf { it.first },
            value = neighbour?.toDouble(), place = place,
            holdsBest = board.entries
                .filter { it.fromStartSplitsMs?.getOrNull(km - 1) != null }
                .minOf { it.finalMetric } <= board.entries.minOf { it.finalMetric },
        )
    }

    /** Under this much of the board left (km), no pace is said: the place is settled by the clock. */
    const val MIN_LEFT_KM = 0.2

    /** A pace faster than this (2:00 a km) or slower than [MAX_PACE_MS] (20:00) is no pace to give. */
    const val MIN_PACE_MS = 120_000L
    const val MAX_PACE_MS = 1_200_000L

    /**
     * After rep [rep]: the mean of the live untrimmed rep paces over the clean reps 1..rep vs each
     * entry's mean over the same reps (`liveRepPacesSecPerKm`). A live rep with a kill gap in it
     * is null (unclean, review P2): it gets no compare of its own and is left out of every later
     * mean on both sides, so the reps after a restore still compare (BLOCK-2 keeps the rule that
     * unclean paces never count). An entry with fewer reps, or a null at any rep used, is dropped
     * for this rep.
     */
    fun intervals(board: LiveBoard, livePaces: List<Double?>, rep: Int): CompareResult? {
        if (rep < 1 || livePaces.size < rep || livePaces[rep - 1] == null) return null
        val used = (0 until rep).filter { livePaces[it] != null }
        val liveMean = used.sumOf { livePaces[it]!! } / used.size
        val priors = board.entries.mapNotNull { e ->
            val p = e.liveRepPacesSecPerKm ?: return@mapNotNull null
            if (p.size < rep || used.any { p[it] == null }) null else used.sumOf { p[it]!! } / used.size
        }
        if (priors.isEmpty()) return null
        return CompareResult(
            board.key, board.label, CompareKind.intervals, rep,
            rank = 1 + priors.count { it < liveMean }, of = priors.size + 1, deltaSecPerKm = liveMean - priors.min(),
        )
    }

    /** At minute [minute] of a Cooper, the projected VO2 vs every past test's (`cooperHistory`). */
    fun cooper(history: List<Double>, minute: Int, vo2: Double): CompareResult? {
        if (history.isEmpty()) return null
        return CompareResult(
            "cooper", "Cooper", CompareKind.cooper, minute,
            rank = 1 + history.count { it > vo2 }, of = history.size + 1, deltaVo2 = vo2 - history.max(), value = vo2,
        )
    }

    /** At km [km] of the target distance, [elapsedMs] into it vs the target's even split. */
    fun target(target: LiveTarget, km: Int, elapsedMs: Long): CompareResult? {
        if (km * 1_000.0 >= target.distanceM) return null
        val split = (target.targetMs * (km * 1_000.0 / target.distanceM)).toLong()
        return CompareResult(
            "target", if (target.predicted) "predicted" else "target", CompareKind.target, km,
            rank = 1, of = 1, deltaMs = elapsedMs - split, value = target.targetMs.toDouble(),
        )
    }
}
