package app.runsolo.core.elevation

/**
 * Mean of the elevations over the last [windowM] metres of distance: what [ClimbTracker] reads, so
 * sample-to-sample jitter is averaged out before the dead band sees it (the dead band alone books
 * about a metre of "climb" a second off noise just over its threshold). Twin of the Dart
 * `DistanceMean`; the live total and the finished run agree.
 *
 * A stopped runner adds samples at one distance, so the window also holds at most [MAX_SAMPLES]
 * (about 30 s at 1 Hz): stair repeats still book. Costs: a turnaround is rounded off (about
 * grade x 6 m per peak or trough on the barometer window), the last ~half a window of a run is not
 * booked, and [GradeWindow] still reads raw elevation.
 */
class DistanceMean(private val windowM: Double) {
    private data class P(val d: Double, val e: Double)

    private val pts = ArrayDeque<P>()
    private var sum = 0.0

    fun offer(distM: Double, elevM: Double): Double {
        pts.addLast(P(distM, elevM))
        sum += elevM
        while (pts.size > 1 && (pts.first().d < distM - windowM || pts.size > MAX_SAMPLES)) {
            sum -= pts.removeFirst().e
        }
        return sum / pts.size
    }

    /** After a pause: the walk to the cafe is not averaged into the run. */
    fun reset() {
        pts.clear()
        sum = 0.0
    }

    companion object {
        const val BARO_WINDOW_M = 25.0
        const val GPS_WINDOW_M = 50.0
        const val MAX_SAMPLES = 30

        fun windowFor(src: ElevSource): Double = if (src == ElevSource.baro) BARO_WINDOW_M else GPS_WINDOW_M
    }
}
