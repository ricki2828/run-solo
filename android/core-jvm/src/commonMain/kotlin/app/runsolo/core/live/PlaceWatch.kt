package app.runsolo.core.live

import app.runsolo.core.model.LiveBoard
import app.runsolo.core.record.CueWords
import kotlin.math.abs
import kotlin.math.floor
import kotlin.math.roundToLong

/**
 * Where the runner stands on their board between the km marks (30-Dec: two places can go inside one km). Past runs hold a time per km, so each is read as an even pace inside a km: a gap between marks is an
 * estimate, a few seconds out. A new place counts only once it has held for [HOLD_MS]. Pure; the recorder ticks it.
 */
class PlaceWatch(private val board: LiveBoard) {
    /** The held place among [of] (the runner included), the gaps (ms, never negative) to the runs either side, and what to call a [lone] other run. */
    data class State(val rank: Int, val of: Int, val upGapMs: Long?, val downGapMs: Long?, val lone: String? = null)

    enum class Kind { change, caught, catching }

    data class Event(val kind: Kind, val from: Int, val state: State, val leftM: Double?)

    private class Ghost(val m: DoubleArray, val ms: LongArray, val best: Boolean) {
        fun at(d: Double): Long? {
            if (d < 0 || d > m.last()) return null
            var i = 1
            while (i < m.size - 1 && m[i] < d) i++
            return ms[i - 1] + ((ms[i] - ms[i - 1]) * (d - m[i - 1]) / (m[i] - m[i - 1])).toLong()
        }
    }

    private val boardM = board.targetM?.takeIf { it.isFinite() }

    private val quickest = board.entries.minOfOrNull { it.finalMetric }

    private val ghosts: List<Ghost> = board.entries.mapNotNull { e ->
        val s = e.fromStartSplitsMs?.takeIf { it.isNotEmpty() } ?: return@mapNotNull null
        val m = ArrayList<Double>().apply { add(0.0) }
        val ms = ArrayList<Long>().apply { add(0L) }
        s.forEachIndexed { i, v ->
            if (v <= ms.last()) return@mapNotNull null
            m.add((i + 1) * 1_000.0)
            ms.add(v)
        }
        // A board that does not end on a whole km (7.5 mi): the run's finish closes it.
        if (boardM != null && boardM > m.last() && boardM - m.last() < 1_000.0 && e.finalMetric > ms.last()) {
            m.add(boardM)
            ms.add(e.finalMetric.toLong())
        }
        Ghost(m.toDoubleArray(), ms.toLongArray(), e.finalMetric == quickest)
    }

    private var lone: String? = null
    private var rank: Int? = null
    private var of = 0
    private var candidate = 0
    private var candidateSince = 0L
    private var lastD = 0.0
    private var lastMs = 0L
    private var distrustUntil = 0L
    private var nearKm = -1
    private var history = ArrayDeque<Triple<Long, Long?, Long?>>()

    var state: State? = null
        private set

    /** One tick at [distanceM] after [activeMs] (pauses out). Call it only while recording. */
    fun tick(distanceM: Double, activeMs: Long): Event? {
        val dM = distanceM - lastD
        val dMs = activeMs - lastMs
        lastD = distanceM
        lastMs = activeMs
        // A GPS jump moves the place, not the runner: start over quietly once it has settled.
        if (dM > JUMP_M && dMs * 1_000.0 / dM < ChaseCompare.MIN_KM_MS) {
            distrustUntil = activeMs + SETTLE_MS
            forget()
        }
        if (distanceM < START_M || activeMs < distrustUntil || (boardM != null && distanceM > boardM)) return null
        val racing = ghosts.filter { it.at(distanceM) != null }
        lone = racing.singleOrNull()?.let { if (it.best) "your best" else "a past run" }
        val times = racing.mapNotNull { it.at(distanceM) }.sorted()
        if (times.isEmpty()) {
            forget()
            return null
        }
        val raw = 1 + times.count { it < activeMs }
        val held = rank
        // The first reading, or a past run with no more splits left the race: a new base, not a pass.
        if (held == null || of != times.size + 1) {
            forget()
            rank = raw
            of = times.size + 1
            candidate = raw
            state = stateAt(raw, times, activeMs)
            return null
        }
        if (raw != candidate) {
            candidate = raw
            candidateSince = activeMs
        }
        if (raw != held && activeMs - candidateSince >= HOLD_MS) {
            rank = raw
            history.clear()
            val s = stateAt(raw, times, activeMs)
            state = s
            // The pass itself was the news: no "closing" call on top of it in the same km.
            nearKm = floor(distanceM / 1_000).toInt()
            return Event(Kind.change, held, s, left(distanceM))
        }
        val s = stateAt(held, times, activeMs)
        state = s
        if (raw != held) return null
        return near(s, distanceM, activeMs)
    }

    /** A place about to change: the gap, closing as it has over [LOOKBACK_MS], is gone within [CATCH_MS]. At most one a km. */
    private fun near(s: State, distanceM: Double, activeMs: Long): Event? {
        history.addLast(Triple(activeMs, s.upGapMs, s.downGapMs))
        while (history.size > 1 && activeMs - history.first().first > LOOKBACK_MS) history.removeFirst()
        val then = history.first()
        val km = floor(distanceM / 1_000).toInt()
        if (km == nearKm || activeMs - then.first < LOOKBACK_MS - 2_000) return null
        fun closing(now: Long?, was: Long?) = 
            now != null && was != null && now in 1_000..NEAR_MS && was - now >= CLOSED_MS && now * LOOKBACK_MS <= (was - now) * CATCH_MS
        val kind = when {
            closing(s.downGapMs, then.third) -> Kind.caught
            closing(s.upGapMs, then.second) -> Kind.catching
            else -> return null
        }
        nearKm = km
        return Event(kind, s.rank, s, left(distanceM))
    }

    private fun left(d: Double) = boardM?.let { it - d }

    private fun stateAt(r: Int, times: List<Long>, now: Long) = State(
        r, times.size + 1,
        upGapMs = times.getOrNull(r - 2)?.let { maxOf(0L, now - it) },
        downGapMs = times.getOrNull(r - 1)?.let { maxOf(0L, it - now) },
        lone = lone,
    )

    private fun forget() {
        rank = null
        state = null
        history.clear()
    }

    companion object {
        /** Places before this mean nothing: a fast first minute is not a lead. */
        const val START_M = 500.0
        const val HOLD_MS = 10_000L
        const val NEAR_MS = 15_000L
        const val CLOSED_MS = 2_500L
        const val LOOKBACK_MS = 80_000L
        const val CATCH_MS = 150_000L
        const val SETTLE_MS = 30_000L
        const val JUMP_M = 30.0

        /** Losing a place is two long buzzes, gaining one three short: told apart in a pocket. */
        val DOWN_BUZZ = longArrayOf(0, 500, 200, 500)
        val UP_BUZZ = longArrayOf(0, 120, 90, 120, 90, 120)
    }
}

/** A clear, held change of pace between the km marks: "Slowed to 6:50. Average 6:05." Pure. */
class PaceShift {
    private val m = ArrayDeque<Double>()
    private val ms = ArrayDeque<Long>()
    private var ref: Double? = null
    private var offSince: Long? = null
    private var lastSaidMs = Long.MIN_VALUE / 2

    /** The km line said this pace (ms a km): what the runner now knows. */
    fun told(paceMs: Long) {
        ref = paceMs.toDouble()
        offSince = null
    }

    /** The line due now, or null. [quiet] false (speech queued): it waits, it is not lost. */
    fun tick(distanceM: Double, activeMs: Long, quiet: Boolean): String? {
        if (m.isNotEmpty() && distanceM - m.last() > PlaceWatch.JUMP_M && (activeMs - ms.last()) * 1_000.0 / (distanceM - m.last()) < ChaseCompare.MIN_KM_MS) {
            m.clear()
            ms.clear()
            offSince = null
        }
        m.addLast(distanceM)
        ms.addLast(activeMs)
        while (m.size > 2 && distanceM - m[1] >= WINDOW_M) {
            m.removeFirst()
            ms.removeFirst()
        }
        val span = distanceM - m.first()
        // Before the first km line, or after a restore: the average so far is what the runner goes by.
        val base = ref ?: run {
            if (distanceM >= PlaceWatch.START_M) ref = activeMs * 1_000.0 / distanceM
            return null
        }
        if (span < WINDOW_M) return null
        val pace = (activeMs - ms.first()) * 1_000.0 / span
        if (abs(pace - base) < SHIFT_MS) {
            offSince = null
            return null
        }
        val since = offSince ?: activeMs.also { offSince = it }
        val inKm = distanceM % 1_000
        // Beside a km mark the km line says the pace.
        if (activeMs - since < HOLD_MS || activeMs - lastSaidMs < EVERY_MS || inKm < EDGE_M || inKm > 1_000 - EDGE_M || !quiet) return null
        val slower = pace > base
        lastSaidMs = activeMs
        ref = pace
        offSince = null
        val now = CueWords.clock((pace / 5_000).roundToLong() * 5_000.0)
        return "${if (slower) "Slowed to" else "Quicker now,"} $now. Average ${CueWords.clock(activeMs * 1_000.0 / distanceM)}."
    }

    companion object {
        const val WINDOW_M = 200.0
        const val SHIFT_MS = 20_000.0
        const val HOLD_MS = 15_000L
        const val EVERY_MS = 120_000L
        const val EDGE_M = 150.0
    }
}
