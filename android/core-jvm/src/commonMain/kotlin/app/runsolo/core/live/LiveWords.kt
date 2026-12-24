package app.runsolo.core.live

import app.runsolo.core.model.CueKind
import app.runsolo.core.record.CueWords
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * What a live compare says (Phase 4 §3.2 copy table): plain, casual, no em dashes. Appended to
 * the cue that already speaks (a km, a rep end, a Cooper minute) by [CueComposer], which keeps
 * the whole cue to [CueComposer.MAX_WORDS]; [LiveWordsTest] fills every template with its
 * longest numbers and checks that it fits.
 */
object LiveWords {
    /**
     * A Free run's km split: "3 k, 15 minutes 20, pace 5:07." (time from Start, pauses and gaps
     * out; the pace of this km, left out when it is unknown, e.g. right after a restore). Over an
     * hour: "12 k, 1 hour 4, pace 5:20." At most 7 words.
     */
    fun kmSplit(km: Int, activeMs: Long, splitMs: Long?): String {
        val pace = splitMs?.takeIf { it > 0 }?.let { ", pace ${CueWords.clock(it.toDouble())}" } ?: ""
        return "$km k, ${duration(activeMs)}$pace."
    }

    /** "15 minutes 20", "1 hour 4", "12 minutes": a run time as said, pauses and gaps out. */
    fun duration(activeMs: Long): String {
        val s = (activeMs / 1_000.0).roundToLong()
        return when {
            s >= 3_600 -> "${s / 3_600} ${if (s / 3_600 == 1L) "hour" else "hours"} ${(s % 3_600) / 60}"
            s % 60 == 0L -> "${s / 60} ${if (s / 60 == 1L) "minute" else "minutes"}"
            else -> "${s / 60} ${if (s / 60 == 1L) "minute" else "minutes"} ${s % 60}"
        }
    }

    /** A distance goal's km, when its compare follows: "3 k." (the compare says the rest). */
    fun goalKm(km: Int): String = "$km k."

    /**
     * The compare's words. [room] is what the cue it rides leaves of the 16-word budget (a distance line picks the
     * longest wording that fits); [push] false (ease off) never offers the pace to take a place, only to hold one.
     */
    fun compare(r: CompareResult, room: Int = CueComposer.MAX_WORDS, push: Boolean = true): String = when (r.kind) {
        CompareKind.distance -> place(r, room, push)
        CompareKind.intervals -> intervals(r)
        CompareKind.cooper -> cooper(r)
        CompareKind.target -> target(r)
    }

    private fun seconds(ms: Long): Long = abs(ms / 1_000.0).roundToLong()

    /** "2nd", "11th", "21st": said as "second", "eleventh", one word each (TTS). */
    fun ordinal(n: Int): String {
        val suffix = if (n % 100 in 11..13) "th" else when (n % 10) { 1 -> "st"; 2 -> "nd"; 3 -> "rd"; else -> "th" }
        return "$n$suffix"
    }

    /**
     * A km against the runner's own board, like F1 timing (B2, 5-Dec; 11-Dec): the place, the gap to the next place
     * up and the pace that takes it, the cushion over the place behind. "2nd. 12 seconds off 1st, 5:20 takes it.
     * 8 seconds clear of 3rd." Only ever the next place up, never the all-time best unless that is the next place.
     * 1st (or no realistic way up, or [push] off) says the cushion and the pace that holds it instead. A board with
     * one past run says "your best", never "1st" or "2nd". The longest wording that fits [room] words.
     */
    private fun place(r: CompareResult, room: Int, push: Boolean): String {
        val p = r.place ?: PlaceFacts()
        fun pace(ms: Long?, verb: String) = ms?.let { ", ${CueWords.clock(it.toDouble())} $verb it" } ?: ""
        fun gapOf(ms: Long) = seconds(ms)
        // A place that needs a pace much quicker than the run so far is not offered (it would only nag).
        val upPace = p.upPaceMs?.takeIf { push && (p.avgPaceMs == null || it >= p.avgPaceMs - UNREALISTIC_MS) }
        val candidates = if (r.of <= 2) {
            // One past run: it is the best (unless a quicker one has no splits here), so no place numbers.
            val whose = if (r.holdsBest) "your best" else "your ${r.boardLabel} pace"
            val up = p.upGapMs
            val down = p.downGapMs
            when {
                up != null && gapOf(up) > 0 -> listOf(
                    "${CueWords.gap(gapOf(up))} off $whose${pace(upPace, "takes")}.",
                    "${CueWords.gap(gapOf(up))} off $whose.",
                )
                down != null && gapOf(down) > 0 -> listOf(
                    "${CueWords.gap(gapOf(down))} up on $whose${pace(p.downPaceMs, "holds")}.",
                    "${CueWords.gap(gapOf(down))} up on $whose.",
                )
                else -> listOf("Level with $whose.")
            }
        } else {
            val head = "${ordinal(r.rank)}."
            val up = p.upGapMs?.let { if (gapOf(it) == 0L) "level with ${ordinal(r.rank - 1)}" else "${CueWords.gap(gapOf(it))} off ${ordinal(r.rank - 1)}" }
            val down = p.downGapMs?.let { if (gapOf(it) == 0L) "level with ${ordinal(r.rank + 1)}" else "${CueWords.gap(gapOf(it))} clear of ${ordinal(r.rank + 1)}" }
            fun cap(s: String) = s.replaceFirstChar { it.uppercase() }
            // No distance left on the board (its last km): no pace either way, so both gaps, the one up first.
            val settled = p.upPaceMs == null && p.downPaceMs == null
            buildList {
                if (settled && push && up != null) {
                    if (down != null) add("$head ${cap(up)}. ${cap(down)}.")
                    add("$head ${cap(up)}.")
                }
                if (up != null && upPace != null) {
                    if (down != null) add("$head ${cap(up)}${pace(upPace, "takes")}. ${cap(down)}.")
                    add("$head ${cap(up)}${pace(upPace, "takes")}.")
                }
                if (down != null) {
                    add("$head ${cap(down)}${pace(p.downPaceMs, "holds")}.")
                    add("$head ${cap(down)}.")
                }
                // Last, with no realistic way up (or easing off): the place and how far off the next one is.
                if (up != null && down == null) add("$head ${cap(up)}.")
                add(head)
            }
        }
        return candidates.firstOrNull { CueComposer.words(it) <= room } ?: candidates.last()
    }

    /** A place needing a pace this much (ms a km) quicker than the run's average so far is out of reach. */
    const val UNREALISTIC_MS = 15_000L

    private fun intervals(r: CompareResult): String {
        val d = r.deltaSecPerKm!!
        return if (r.of > 2) {
            when (r.rank) {
                1 -> "Best start to this session you've had."
                else -> "${ordinal(r.rank)} of ${r.of} after ${r.index} ${if (r.index == 1) "rep" else "reps"}."
            }
        } else {
            when {
                abs(d) < 0.5 -> "Level with your last one so far."
                d < 0 -> "Ahead of your last one so far."
                else -> "Behind your last one so far."
            }
        }
    }

    // One rank pattern with the distance compare (#79 review): "Best of 5 so far.", "2nd of 5 so far."
    private fun cooper(r: CompareResult): String = if (r.of > 2) {
        if (r.rank == 1) "Best of ${r.of} so far." else "${ordinal(r.rank)} of ${r.of} so far."
    } else {
        val gap = r.deltaVo2!!.roundToInt()
        when {
            gap == 0 -> "Level with last time."
            gap > 0 -> "Up $gap on last time."
            else -> "Down ${-gap} on last time."
        }
    }

    private fun target(r: CompareResult): String {
        val d = r.deltaMs!!
        val s = seconds(d)
        val what = "your ${r.boardLabel} ${CueWords.clock(r.value!!)}"
        return when {
            s == 0L -> "Level with $what."
            d < 0 -> "${CueWords.gap(s)} up on $what."
            else -> "${CueWords.gap(s)} behind $what."
        }
    }
}

/**
 * One spoken cue with its extras (WARN-2): at most [MAX_WORDS] words (about 6 s at the TTS
 * rate). Priority base > compare > nudge; an extra that would go over is dropped, never queued
 * as a cue of its own. The recorder no longer appends nudges: a nudge follows the cue as its own
 * line ([NudgeFollowUp], founder 26-Sep), the one exception to "never queued".
 */
object CueComposer {
    const val MAX_WORDS = 16

    /**
     * The digest pause between the points of a km line (Ricki, 18-Dec-2026): distance/time/pace, a pause, the place or
     * compare, a pause, the extras. A nudge follows after the same gap ([NudgeFollowUp.PAUSE_MS]).
     */
    const val BEAT_GAP_MS = 2_500L

    /** [beats]: [text] as the points to say one after another ([BEAT_GAP_MS] apart); their words joined with spaces are [text]. */
    data class Composed(val text: String?, val compareSpoken: Boolean, val nudgeSpoken: Boolean, val beats: List<String> = listOfNotNull(text))

    fun words(s: String?): Int = s?.trim()?.split(Regex("\\s+"))?.count { it.isNotEmpty() } ?: 0

    fun compose(base: String?, compare: String? = null, nudge: String? = null): Composed {
        var text = base
        val beats = ArrayList<String>()
        if (!base.isNullOrBlank()) beats.add(base.trim())
        var withCompare = false
        var withNudge = false
        if (compare != null && words(text) + words(compare) <= MAX_WORDS) {
            text = join(text, compare)
            beats.add(compare.trim())
            withCompare = true
        }
        if (nudge != null && words(text) + words(nudge) <= MAX_WORDS) {
            text = join(text, nudge)
            beats.add(nudge.trim())
            withNudge = true
        }
        return Composed(text, withCompare, withNudge, beats)
    }

    /**
     * What a cue is said as, one entry per beat: a km line ([kind] null in the km slot) in its points and then the [tail];
     * any other cue whole. The player and the transcript fixtures both ask here, so their pauses cannot drift apart.
     */
    fun beats(composed: Composed, kind: CueKind?, slot: CueSlot, tail: String? = null): List<String> {
        if (kind == null && slot == CueSlot.km) return composed.beats + listOfNotNull(tail)
        val head = composed.text ?: return emptyList()
        return listOf(if (tail != null) "${head.trimEnd()} $tail" else head)
    }

    private fun join(a: String?, b: String): String = when {
        a.isNullOrBlank() -> b
        a.trimEnd().endsWith('.') -> "${a.trimEnd()} $b"
        else -> "${a.trimEnd()}. $b"
    }
}
