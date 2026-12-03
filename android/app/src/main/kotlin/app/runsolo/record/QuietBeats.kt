package app.runsolo.record

/**
 * The quiet countdown beats in flight, with when each was asked for. They are not in the [SpeechQueue], and one whose
 * engine never calls back would hold audio focus (music stays ducked), so each is given up after [capMs]. Pure.
 */
class QuietBeats(private val capMs: Long = 5_000L) {
    private val since = ArrayDeque<Long>()

    val count: Int get() = since.size

    fun add(now: Long) {
        since.addLast(now)
    }

    /** A beat ended; false when none was counted (it had already expired). */
    fun done(): Boolean = since.removeFirstOrNull() != null

    /** Gives up the beats older than the cap and says how many. */
    fun expire(now: Long): Int {
        var n = 0
        while (since.isNotEmpty() && now - since.first() >= capMs) {
            since.removeFirst()
            n++
        }
        return n
    }

    /** Forgets every beat and says how many there were. */
    fun clear(): Int = since.size.also { since.clear() }
}
