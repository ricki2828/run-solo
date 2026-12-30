package app.runsolo.core.live

import app.runsolo.core.journal.JournalLine
import app.runsolo.core.journal.RunEvent
import app.runsolo.core.model.CueKind
import app.runsolo.core.model.CueProfile
import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveBoardKind
import app.runsolo.core.model.LiveContext
import app.runsolo.core.model.LiveTarget
import app.runsolo.core.model.NudgePlan
import app.runsolo.core.model.Phase
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.model.StepKind
import app.runsolo.core.model.TargetKind
import app.runsolo.core.record.RecorderCore
import kotlin.math.abs
import kotlin.math.floor

/**
 * The live "you vs you" for one run (Phase 4 §3.2, LV1): decides when a compare fires and what
 * it says, from the [LiveContext] the engine packed at Start. Pure and JVM-tested; the shell
 * speaks [Fire.text], journals a `cue_fired` line and sends `CompareEvent`.
 *
 * Firing rules:
 *  - only with a cue that already speaks: a Free / Laps km (the km cue is spoken only when it has
 *    a compare, so a run with no context stays as quiet as before), a rep end in intervals (the
 *    recovery's start cue, or the cool-down cue after the last rep), a Cooper minute (rank at 3,
 *    6 and 9 only), a km of a distance step with a target (parkrun);
 *  - never on a `short` profile rep except after the final rep; one compare per cue;
 *  - each (board, point) fires once: journaled `cue_fired` lines are done after a restore, and a
 *    point that passed while the process was dead is dropped, never spoken late ([resumeAt]).
 * Free / Laps race the 5K board for km 1–5 and the 10K board for km 6–10; nothing after 10 km.
 */
class LiveCoach(
    private val context: LiveContext?,
    private val mode: RunMode,
    private val spec: SessionSpec?,
    fired: Collection<JournalLine.CueFired> = emptyList(),
) {
    /** "Mute tips" for this run: compares still fire (overlay, journal) but are not spoken. */
    var muted: Boolean = context?.coachingMuted ?: false

    /**
     * One compare. [text] is what to append to the cue; [overlay] is false when a recovery is under
     * 20 s (voice only); [base], when spoken, replaces the cue's own words (a goal km says "3 k."
     * instead of "On pace for 1:28:00").
     */
    data class Fire(val result: CompareResult, val text: String, val overlay: Boolean = true, val speak: Boolean = true, val base: String? = null) {
        val key: String get() = result.boardKey
        val index: Int get() = result.index
    }

    private val done = HashSet<String>().apply {
        for (f in fired) if (f.kind == JournalLine.FiredKind.compare) add(doneKey(f.key, f.index))
    }
    private val livePaces = ArrayList<Double?>()
    private var lastKm = 0

    /**
     * The Start choice's coach: a Free run, or a distance goal, whose context carries `coachChoice`. Null = the
     * runner was not asked, so every compare below speaks as it always did.
     */
    private val chase: ChaseCoach? = ChaseCoach.of(
        choice = CoachChoice.parse(context?.coachChoice),
        freeRun = mode == RunMode.free && spec?.steps.isNullOrEmpty(),
        goalDistanceM = spec?.takeIf { it.isGoal }?.steps?.firstOrNull()?.takeIf { it.target == TargetKind.distance }?.value?.toDouble(),
        monthFurthestM = context?.monthFurthestM,
        fired = fired,
    )

    /** The km facts the prompt rules read, left by the chase path at a whole km; [takeKmFacts] hands them over once. */
    private var kmFacts: KmFacts? = null

    fun takeKmFacts(): KmFacts? = kmFacts.also { kmFacts = null }

    /** The rep an interval session just finished (rep, reps), left at a rep end for the between-reps prompt; [takeRepEnd] hands it over once. */
    private var repEnd: Pair<Int, Int>? = null

    fun takeRepEnd(): Pair<Int, Int>? = repEnd.also { repEnd = null }

    /** The choice this run was started with (`chase` / `steady`), or null; the run file records it. */
    val coachChoice: CoachChoice? get() = chase?.choice

    /** [cue] was spoken and journaled: the chase policy counts it. */
    fun chaseSaid(cue: ChaseCue) {
        chase?.said(cue)
    }

    /** The last half km mark said or passed (mark h = h km + 500 m); -1 = none yet. */
    private var lastHalf = -1
    private val halfNews = HalfKmNews()

    /** Climb (m) at the last whole km, to read this km's gain; null after a restore (unknown for one km). */
    private var climbAtLastKm: Double? = 0.0

    /** "Best start to this session you've had" is said once a run (#79 review), not after every rep it holds. */
    private var bestStartSaid = false

    /** Active run ms at the last whole km (null after a restore until the next km), for the split pace. */
    private var lastKmActiveMs: Long? = 0

    /** Settings → Voice → "Km splits" (default on): Free runs say each km. */
    var kmSplits: Boolean = true

    /**
     * Settings → Voice → "Check-in": what a Free or Trail km line says. Null (a replay, a goal's cool-down, or
     * never set) = the legacy [LiveWords.kmSplit] word for word.
     */
    var checkIn: CheckInPlan? = null

    /** A GOAL run past its goal (§G): the open cool-down says km splits and nothing else. */
    var goalReached: Boolean = false
        private set

    /** The goal was reached at [distanceM] / [activeMs] (or, after a restore, is already behind): km splits count on from there. */
    fun goalReachedAt(distanceM: Double, activeMs: Long?) {
        goalReached = true
        lastKm = maxOf(lastKm, floor(distanceM / 1_000).toInt())
        lastKmActiveMs = activeMs
    }

    /** A whole km of a Free or Laps run: the split to say ([base], Free only) and its compare, if any. */
    data class KmCue(
        val km: Int,
        val base: String?,
        val fire: Fire?,
        val nudge: Nudge? = null,
        val tail: String? = null,
        /** [CueSlot.km], or [CueSlot.halfKm] for a news-only half km line (then [fire] and [nudge] are null). */
        val slot: CueSlot = CueSlot.km,
        /** The [TalkBudget] key: `km:<n>`, or `halfKm:<item>` for a half km. */
        val key: String = "km:$km",
        /** The chase line for this km (the runner's Start choice), said after the split; its [fire] is then overlay-free and silent. */
        val chase: ChaseCue? = null,
    )

    /**
     * An intervals run with a board to race: a rep ended by a manual lap holds its following cue
     * until the lap's interpolated distance is known ([app.runsolo.core.record.LapDispatch]), up to
     * a second; every other run speaks its cues at once.
     */
    val holdsRepEndCues: Boolean get() = mode == RunMode.intervals && context?.boards?.any { it.kind == LiveBoardKind.intervals } == true

    /** Anything to compare at all (the notification offers "Mute tips" only then). */
    val active: Boolean get() = context != null && (context.boards.isNotEmpty() || context.target != null || !context.cooperHistory.isNullOrEmpty())

    /** Live untrimmed rep paces so far (s/km, null = unclean), for the rep-end compare. */
    val repPaces: List<Double?> get() = livePaces

    /** After a restore: every km already passed is done, so none is spoken late. */
    fun resumeAt(distanceM: Double) {
        lastKm = maxOf(lastKm, floor(distanceM / 1_000).toInt())
        lastHalf = maxOf(lastHalf, halfIndex(distanceM))
        climbAtLastKm = null // this km's gain spans the dark gap: not known
        lastKmActiveMs = null // the next km's split pace spans the dark gap: not said
        kmHr.clean = false // and its HR was not seen whole
    }

    /** A session with no warm-up begins step 1 at Start, from 0 m; otherwise the warm-up lap starts it. */
    private var stepStartD: Double? = if (spec?.warmupSeconds == 0) 0.0 else null
    private var stepStartActiveMs = 0L
    private var stepHadGap = false

    /**
     * A lap was published: [step] = what it did to the steps ([RecorderCore.lapStep]),
     * [totalDistanceM] / [activeMs] = the run's cumulative live distance and active time at it.
     * A lap that ended a work step adds that rep's live untrimmed pace: the step's distance over
     * its active time, from the lap that started the step, so a 0 s recovery (no lap) or a
     * volume-key lap mid-rep (ends nothing) never shifts the reps (#48 review P1). A rep that
     * spanned a kill gap is null, unclean, as I3 and LB2 treat it; so is one with no distance.
     */
    fun lapEnded(step: RecorderCore.LapStep?, totalDistanceM: Double, activeMs: Long) {
        val s = spec ?: return
        if (s.steps.isEmpty() || step == null) return
        val ended = step.endedStep?.let { s.steps.getOrNull(it) }
        if (ended?.kind == StepKind.work) {
            val d0 = stepStartD
            val d = d0?.let { totalDistanceM - it } ?: 0.0
            val ms = activeMs - stepStartActiveMs
            livePaces.add(if (d0 == null || stepHadGap || d < 1.0 || ms <= 0) null else ms / 1_000.0 / (d / 1_000))
        }
        if (step.startsStep) {
            stepStartD = totalDistanceM
            stepStartActiveMs = activeMs
            stepHadGap = false
        }
    }

    /** A kill gap (the process was dead) inside the current step: its rep, if it is one, is unclean. */
    fun gap() {
        stepHadGap = true
    }

    /**
     * After a restore: the reps before the kill, in journal order, each by the step its lap ended
     * ([core] replayed the laps, so [RecorderCore.lapStep] holds them); a gap marks the step it
     * falls in unclean, the resume's own gap (journaled first) included. [lapTotals] = the run's
     * cumulative (distance m, active ms) at each journaled lap.
     */
    fun restoreReps(events: List<RunEvent>, core: RecorderCore, lapTotals: List<Pair<Double, Long>>) {
        var i = 0
        for (e in events) {
            when (e) {
                is RunEvent.Gap -> gap()
                is RunEvent.Lap -> {
                    lapTotals.getOrNull(i)?.let { (d, a) -> lapEnded(core.lapStep(i), d, a) }
                    i++
                }
                else -> Unit
            }
        }
    }

    /**
     * Free / Laps: the tick moved the distance from [prevD] at [prevT] to [d] at [t]; a whole km
     * crossed here (at its interpolated time; [activeAt] maps a time to active run ms). A Free run
     * says the split ("3 k, 15 minutes 20, pace 5:07.") with the rank appended when a board has
     * one; a Laps run says nothing at a km (it has no km cue), so its compare is overlay only.
     * Two kms in one tick (a catch-up) give only the last. Compares stop after 10 km.
     * With a [checkIn] the km line is its distance / time / pace parts and [KmCue.tail] the extra
     * metrics ([snap] reads them at the mark; called once per km).
     */
    fun onTick(prevT: Long, prevD: Double, t: Long, d: Double, hr: Int? = null, snap: (() -> CheckInSnapshot?)? = null, activeAt: (Long) -> Long): KmCue? {
        val goalCooldown = goalReached && spec?.isGoal == true
        if (!goalCooldown && (spec?.steps?.isNotEmpty() == true || (mode != RunMode.free && mode != RunMode.laps && mode != RunMode.trail))) return null
        val km = floor(d / 1_000).toInt()
        val level = checkIn?.level ?: VoiceLevel.everything
        val coachPlan = checkIn?.takeIf { it.level == VoiceLevel.coach && !goalCooldown && (mode == RunMode.free || mode == RunMode.trail) && kmSplits }
        val half = if (coachPlan != null && km <= lastKm) halfKm(coachPlan, prevD, d, snap) else null
        if (km <= lastKm || d <= prevD) {
            kmHr.add(hr)
            return half
        }
        val skipped = km > lastKm + 1
        // Kms passed in one tick after an earlier km was seen: a GPS jump (from Start it is a catch-up, as before).
        val jumped = skipped && lastKm > 0
        lastKm = km
        lastHalf = maxOf(lastHalf, halfIndex(d))
        val mark = km * 1_000.0
        val tk = if (prevD >= mark) prevT else prevT + ((mark - prevD) / (d - prevD) * (t - prevT)).toLong()
        val active = activeAt(tk)
        val splitMs = lastKmActiveMs?.takeIf { !skipped }?.let { active - it }
        lastKmActiveMs = active
        // This tick's sample is at or after the crossing: it opens the next km's HR.
        val hrMean = kmHr.close(clean = !skipped)
        kmHr.add(hr)
        // A goal's open cool-down says km splits only: no compare, no nudge.
        val splitsOn = (mode == RunMode.free || mode == RunMode.trail || goalCooldown) && kmSplits
        val plan = checkIn?.takeIf { splitsOn && !goalCooldown }
        val fire = if (goalCooldown) null else compareAtKm(km, active, jumped, splitMs)
        // A catch-up past several kms (a GPS jump or dropout) interpolates the crossing: no gap is worth saying then.
        val chaseCue = if (goalCooldown) null else chaseAtKm(km, active, skipped, splitMs)
        val snapNow = if (plan != null && plan.level != VoiceLevel.minimal) snap?.invoke() else null
        val gain = snapNow?.climbM?.let { c -> climbAtLastKm?.let { c - it } }
        snapNow?.climbM?.let { climbAtLastKm = it }
        val spoken = plan?.let {
            when (it.level) {
                VoiceLevel.everything -> CheckInWords.build(it, km, active, splitMs, snapNow)
                VoiceLevel.coach -> CoachWords.km(it, km, active, splitMs, snapNow, mode == RunMode.trail, gain, fire?.takeIf { f -> f.speak }?.text)
                VoiceLevel.minimal -> CoachWords.minimal(it, km)
            }
        }
        if (plan != null && plan.level == VoiceLevel.coach) halfNews.noteKm(snapNow)
        val base = if (!splitsOn) null else if (plan == null) LiveWords.kmSplit(km, active, splitMs) else spoken?.base
        val nudge = if (mode == RunMode.free && kmSplits && level != VoiceLevel.minimal) kmNudge(km, active, splitMs, hrMean) else null
        return KmCue(km, base, fire, nudge, spoken?.tail, chase = chaseCue).takeIf { it.base != null || it.fire != null || it.chase != null }
    }

    private fun halfIndex(d: Double): Int = floor((d - 500) / 1_000).toInt()

    /** A half km mark crossed in this tick: the news-only line, or null (nothing new, or a catch-up past several). */
    private fun halfKm(plan: CheckInPlan, prevD: Double, d: Double, snap: (() -> CheckInSnapshot?)?): KmCue? {
        val h = halfIndex(d)
        if (h <= lastHalf || d <= prevD) return null
        val skipped = h > lastHalf + 1
        lastHalf = h
        if (skipped) return null
        val line = halfNews.line(plan, snap?.invoke(), d, mode == RunMode.trail) ?: return null
        return KmCue(h, line.text, null, slot = CueSlot.halfKm, key = line.key)
    }

    // ---- nudges (CR1): the engine's thresholds against live figures ----

    /**
     * A nudge, said as its own line after the cue it belongs to ([NudgeFollowUp]); [rule] and
     * [index] key its `cue_fired` line. Offered, not claimed: it is done only once [nudgeSaid].
     */
    data class Nudge(val rule: String, val index: Int, val text: String)

    /**
     * [n] was actually spoken (and journaled): its rule is done for this run, restore included.
     * Each rule speaks at most once per run (founder 26-Sep: HR drift at every km, rep fade after
     * every rep, was nagging).
     */
    fun nudgeSaid(n: Nudge) {
        saidRules.add(n.rule)
    }

    private fun nudgeKey(rule: String, index: Int) = "$rule:$index"

    /** Rules already spoken this run (the journal's `cf` nudge lines after a restore). */
    private val saidRules = HashSet<String>().apply {
        for (f in fired) if (f.kind == JournalLine.FiredKind.nudge) add(f.key)
    }

    /**
     * Live HR over the current km, the engine's kmHr rule (#56): the plain mean of the HR-bearing
     * samples with t in [start of the km, its end), km 1 from Start; null when under half the
     * samples carry HR, or the km was not seen whole (a catch-up tick, a restore).
     */
    private class KmHr {
        private var sum = 0.0
        private var withHr = 0
        private var samples = 0
        var clean = true

        fun add(hr: Int?) {
            samples++
            if (hr != null && hr > 0) {
                withHr++
                sum += hr
            }
        }

        fun close(clean: Boolean): Double? {
            val mean = if (this.clean && clean && samples > 0 && withHr * 2 >= samples) sum / withHr else null
            sum = 0.0
            withHr = 0
            samples = 0
            this.clean = true
            return mean
        }
    }

    private val kmHr = KmHr()

    /** At a Free run's km: a fast first km (km 1), else HR up for the pace (km ≥ firstKm). One per km. */
    private fun kmNudge(km: Int, activeAtKm: Long, splitMs: Long?, hrMean: Double?): Nudge? {
        if (muted) return null
        val plan = context?.nudges ?: return null
        if (km == 1) plan.fastStart?.let { r -> if (activeAtKm < r.km1MaxMs) return claimNudge(NudgePlan.FAST_START, 1, r.text) }
        val r = plan.hrDrift ?: return null
        if (splitMs == null || hrMean == null || !r.firesAt(km, splitMs / 1_000.0, hrMean)) return null
        return claimNudge(NudgePlan.HR_DRIFT, km, r.text)
    }

    /**
     * At a rep end (the cue [atCue] would compare on): rep r ≥ 3 slower than rep 1 by more than
     * the plan's limit for r. Never on a short-profile rep before the last, never in a Cooper.
     */
    fun nudgeAtCue(kind: CueKind, phase: Phase): Nudge? {
        if (muted || mode != RunMode.intervals) return null
        val s = spec ?: return null
        if (s.isGoal) return null
        if (!isRepEnd(kind, phase, s)) return null
        val rep = livePaces.size
        if (!repFadeDue(s, rep)) return null
        return claimNudge(NudgePlan.REP_FADE, rep, context!!.nudges!!.repFade!!.text)
    }

    /** The rep-fade nudge would fire at the end of [rep] (and has not spoken this run). */
    private fun repFadeDue(s: SessionSpec, rep: Int): Boolean {
        if (muted || rep < 3 || (s.cueProfile == CueProfile.short && rep != s.reps)) return false
        val rule = context?.nudges?.repFade ?: return false
        val limit = rule.maxDropSecPerKm.getOrNull(rep - 1) ?: return false
        val first = livePaces[0] ?: return false
        val now = livePaces[rep - 1] ?: return false
        return now - first > limit && claimNudge(NudgePlan.REP_FADE, rep, rule.text) != null
    }

    private fun isRepEnd(kind: CueKind, phase: Phase, s: SessionSpec) =
        (kind == CueKind.start && phase == Phase.recovery) || (kind == CueKind.phaseEnd && phase == Phase.cooldown && s.steps.isNotEmpty())

    /** A nudge whose rule has not spoken this run, not blocked by the last run (a dropped one stays unsaid). */
    private fun claimNudge(rule: String, index: Int, text: String): Nudge? {
        if (rule in saidRules || context?.nudges?.blocked?.contains(nudgeKey(rule, index)) == true) return null
        return Nudge(rule, index, text)
    }

    /** Voice detail Minimal: the km word and structure cues only, so no compare line is ever said (the overlay still shows it). */
    private val minimalVoice: Boolean get() = checkIn?.level == VoiceLevel.minimal

    private fun compareAtKm(km: Int, active: Long, jumped: Boolean = false, splitMs: Long? = null): Fire? {
        if (context == null || km > 10) return null
        val boardM = if (km <= 5) 5_000.0 else 10_000.0
        val board = context.boards.firstOrNull { it.kind == LiveBoardKind.distance && it.targetM == boardM }
        // The chase's jump guard (a GPS jump, and the km it spills into): a place read off a jumped time is wrong,
        // so nothing is compared at that km.
        val distrust = jumped || (splitMs != null && !ChaseCompare.plausible(1, splitMs, board))
        val trust = !distrust && !placeSpill
        placeSpill = distrust
        if (!trust || board == null) return null
        val r = LiveCompare.distance(board, km, active) ?: return null
        if (!claim(r)) return null
        // The place line rides a km split of up to 7 words. With "steady" chosen at Start nothing compares, so the
        // card steps aside too; with "chase" the place line is the one line for the km ([placeKm]).
        val placed = placeAllowed
        // Past 10th no place is said (12-Dec): the split and the chase line speak as with no board; the card stays.
        val speak = !muted && mode == RunMode.free && kmSplits && !minimalVoice && placed && nameable(r)
        val text = LiveWords.compare(r, room = CueComposer.MAX_WORDS - KM_SPLIT_WORDS)
        if (speak) placeLine = PlaceLine(km, r, KM_SPLIT_WORDS, push = true)
        return Fire(r, text, overlay = placed, speak = speak)
    }

    /** The last km's time was distrusted (a jump): the next km's place is skipped too. */
    private var placeSpill = false

    /** The km and active ms of the last goal km the place line read (0, 0 = Start), for its jump guard. */
    private var placeCueKm = 0
    private var placeCueMs = 0L

    /** No Start choice, or "chase": the place line may speak ("steady" asked for no comparison). */
    private val placeAllowed: Boolean get() = chase == null || chase.choice == CoachChoice.chase

    /** A place line said at [km]: its compare, the words of the km cue it rides, and whether it may push. */
    private class PlaceLine(val km: Int, val result: CompareResult, val baseWords: Int, val push: Boolean, val words: ((Int) -> String)? = null)

    /** The place the runner was last told, by a km line or a call between marks: what "Down to 3rd" is measured from. */
    var placeTold: Int? = null
        private set

    /** The place was said outside a km line ([PlaceWatch]). */
    fun placeSaid(rank: Int) {
        placeTold = rank
    }

    /** The goal's or the event's last km split (ms), left at its km cue for the pace calls; [takeKmSplit] hands it over once. */
    private var kmSplit: Long? = null

    fun takeKmSplit(): Long? = kmSplit.also { kmSplit = null }

    /** The board to watch between the km marks: a distance goal's or the event's, unless "steady" asked for no comparison. */
    fun watchBoard(): LiveBoard? {
        val s = spec ?: return null
        if (!(s.isGoal || s.isEvent) || !placeAllowed) return null
        return placeBoard(s)?.takeIf { it.entries.isNotEmpty() }
    }

    /** Whether a place may be said now: not muted, not Minimal, not easing off, the goal still ahead. */
    val placeSpeaks: Boolean get() = !muted && !minimalVoice && !easeMode && !goalReached

    /** Whether pace changes may be said now (Steady too: a pace compares nothing). */
    val paceSpeaks: Boolean get() = placeSpeaks && (spec?.isGoal == true || spec?.isEvent == true)

    /** The split ending at km [index], [activeMs] from Start; null when the km before was not seen. */
    private fun splitAt(index: Int, activeMs: Long): Long? {
        val split = if (index == splitKm + 1) activeMs - splitMs else null
        if (index > splitKm) {
            splitKm = index
            splitMs = activeMs
        }
        return split?.takeIf { it >= ChaseCompare.MIN_KM_MS }?.also { kmSplit = it }
    }

    private var splitKm = 0
    private var splitMs = 0L

    /**
     * The place line said at a km, so the chase line for that km does not say a second gap: in chase mode the runner
     * hears one line a km, and it names the next place, not the all-time best.
     */
    private var placeLine: PlaceLine? = null

    /**
     * The chase line [cue] at [km] once the place line has spoken there: the gap lines (vs the best) go; the last 2 km
     * line keeps its "2 k to go." and carries the place line, re-worded to fit beside it (bare when nothing fits).
     */
    private fun withPlace(cue: ChaseCue?, km: Int): ChaseCue? {
        val p = placeLine ?: return cue
        if (cue == null || p.km != km) return cue
        return when (cue.kind) {
            ChaseKind.ahead, ChaseKind.behind, ChaseKind.slipping -> null
            ChaseKind.last2k -> {
                val bare = cue.shortText ?: cue.text
                val room = CueComposer.MAX_WORDS - p.baseWords - CueComposer.words(bare)
                val text = p.words?.invoke(room) ?: LiveWords.compare(p.result, room = room, push = p.push)
                if (CueComposer.words(text) > room) ChaseCue(ChaseKind.last2k, km, bare) else ChaseCue(ChaseKind.last2k, km, "$bare $text", shortText = bare)
            }
            // One line a km: the place line spoke (and the furthest would be journaled as said without being heard).
            ChaseKind.furthest -> null
        }
    }

    /** A Free run's board for [km]: the 5K for km 1 to 5, the 10K for km 6 to 10. */
    private fun freeBoard(km: Int): LiveBoard? {
        if (context == null || km > 10) return null
        val boardM = if (km <= 5) 5_000.0 else 10_000.0
        return context.boards.firstOrNull { it.kind == LiveBoardKind.distance && it.targetM == boardM }
    }

    /**
     * The chase line for a whole km of a Free run, or null: no Start choice, not a spoken Free km, or nothing to say.
     * Spoken only where the km line is ([kmSplits], not muted, not Minimal): the line rides it.
     */
    private fun chaseAtKm(km: Int, activeMs: Long, skipped: Boolean, splitMs: Long?): ChaseCue? {
        val c = chase ?: return null
        if (mode != RunMode.free || muted || !kmSplits || minimalVoice) return null
        val board = freeBoard(km)
        val distrust = skipped || (splitMs != null && !ChaseCompare.plausible(1, splitMs, board))
        // A jump spills into the next km (the time it moved is still in that km's split): no gap there either.
        val trustTime = !distrust && !chaseSpill
        chaseSpill = distrust
        val gap = board?.takeIf { trustTime }?.let { ChaseCompare.vsBest(it, km, activeMs) }
        val chasing = c.choice == CoachChoice.chase
        kmFacts = KmFacts(km, gap?.deltaMs?.takeIf { chasing }, board?.pbSplitsLabel ?: board?.label, gap?.proxy == true, null, null, chasing)
        return withPlace(c.atKm(km, gap, board?.pbSplitsLabel ?: board?.label), km)
    }

    /**
     * A distance goal's target time (the context's target, when it is for the goal's own distance); null on every
     * other run. Gates the goal-time wording: the prompts ([KmFacts.goalTimeMs]) and the voice status ([VoiceCoach.GoalProgress]).
     */
    val goalTarget: LiveTarget?
        get() = if (easeMode) null else goalTargetAtStart

    /** The goal's target as Start's context carried it, kept after an ease off (the status and the upload still name it). */
    val goalTargetAtStart: LiveTarget?
        get() {
            val s = spec?.takeIf { it.isGoal } ?: return null
            val step = s.steps.firstOrNull()?.takeIf { it.target == TargetKind.distance } ?: return null
            return context?.target?.takeIf { abs(it.distanceM - step.value) < 1.0 }
        }

    /**
     * Ease off on a goal run (the runner picked it at the falling-behind question): for the rest of the run there is no
     * goal time, no PB chase and no prompt. [goalTarget] is gone, so no status, prompt or compare can state a gap; the
     * voice says the zone, the projected finish and a clear pace change only ([VoiceCoach.enterEase]).
     */
    var easeMode = false
        private set

    /** Enters the ease mode; false (nothing changes) off a distance goal, or once the goal is reached. */
    fun enterEase(): Boolean {
        if (spec?.isGoal != true || goalReached) return false
        easeMode = true
        kmFacts = null
        return true
    }

    /** After a restore: the journal held an ease off on this goal run. */
    fun restoreEase(on: Boolean) {
        if (on && spec?.isGoal == true) easeMode = true
    }

    /**
     * What [VoiceCoach] needs on a goal run with a target time at [distanceM] / [activeMs]; null on every other run and
     * once the goal is reached (the cool-down says km splits only).
     */
    fun goalProgress(distanceM: Double, activeMs: Long): VoiceCoach.GoalProgress? =
        goalTarget?.takeIf { !goalReached }?.let { VoiceCoach.GoalProgress(it, distanceM, activeMs, placeLeadsAt(distanceM)) }

    /**
     * The km place line speaks on this run (voice coaching, 12-Dec: "where I sit on my board" leads, not the estimated
     * time): a distance goal or the event with a board that has a past run, the place allowed (no Start choice, or
     * "chase"), tips not muted, not Minimal, not easing off. Then the goal-time status steps aside ([VoiceCoach]) and
     * the goal lines leave out the projected finish ([app.runsolo.core.record.CueWords]). With nothing to rank on the
     * time lines stay: they are all there is to say. [distanceM] = where the run is: the place is read at the last
     * whole km, so a board whose runs have no split there (a goal board keeps short ghosts) leaves the time lines on,
     * and so does a last place read past 10th (none is said there).
     */
    fun placeLeadsAt(distanceM: Double): Boolean {
        val s = spec ?: return false
        if (!(s.isGoal || s.isEvent) || muted || minimalVoice || easeMode || !placeAllowed || placeBeyond) return false
        val km = maxOf(1, floor(distanceM / 1_000).toInt())
        return placeBoard(s)?.entries?.any { (it.fromStartSplitsMs?.size ?: 0) >= km } == true
    }

    /** The board a goal or the event races at each km: the goal's own (by key), the event's course board, else its 5K. */
    private fun placeBoard(s: SessionSpec): LiveBoard? {
        val step = s.steps.firstOrNull()?.takeIf { it.target == TargetKind.distance } ?: return null
        val boards = context?.boards ?: return null
        if (s.isGoal) {
            val key = GoalCoach.boardKey(step)
            return boards.firstOrNull { it.kind == LiveBoardKind.distance && it.key == key }
        }
        return boards.firstOrNull { it.kind == LiveBoardKind.distance && it.targetM == step.value.toDouble() }
    }

    /** The km and active ms of the last goal km cue seen (0, 0 = Start), for the jump guard. */
    private var chaseCueKm = 0

    /** The last km's time was distrusted (a jump): the next km's gap is skipped too. */
    private var chaseSpill = false
    private var chaseCueMs = 0L

    /**
     * The chase line for a km of a distance goal (the km projection cue it rides; [stepElapsedMs] = active ms from
     * Start, a goal has no warm-up), or null. The base is the goal's own board.
     */
    fun chaseAtCue(kind: CueKind, index: Int?, stepElapsedMs: Long): ChaseCue? {
        val c = chase ?: return null
        val s = spec ?: return null
        // index < 1: a goal's 75% line (CueScheduler.QUARTER_INDEX), not a km; it must not move the jump guard.
        if (!s.isGoal || kind != CueKind.projection || index == null || index < 1 || goalReached || muted || minimalVoice) return null
        val step = s.steps.firstOrNull()?.takeIf { it.target == TargetKind.distance } ?: return null
        val key = GoalCoach.boardKey(step)
        val board = context?.boards?.firstOrNull { it.kind == LiveBoardKind.distance && it.key == key }
        // The same jump guard as the Free km: the span since the last km cue must be running pace.
        val distrust = !ChaseCompare.plausible(index - chaseCueKm, stepElapsedMs - chaseCueMs, board)
        val trust = !distrust && !chaseSpill
        chaseSpill = distrust
        chaseCueKm = index
        chaseCueMs = stepElapsedMs
        // Ease off: no PB chase, no target facts and so no prompt either. The jump guard above still ran.
        if (easeMode) {
            kmFacts = null
            return null
        }
        val gap = board?.takeIf { trust }?.let { ChaseCompare.vsBest(it, index, stepElapsedMs) }
        val chasing = c.choice == CoachChoice.chase
        val behind = (goalTarget ?: context?.target)?.takeIf { trust }?.let { LiveCompare.target(it, index, stepElapsedMs)?.deltaMs }
        kmFacts = KmFacts(
            index, gap?.deltaMs?.takeIf { chasing }, board?.pbSplitsLabel ?: board?.label, gap?.proxy == true,
            step.value.toDouble(), behind, chasing, goalTarget?.targetMs,
        )
        return withPlace(c.atKm(index, gap, board?.pbSplitsLabel ?: board?.label), index)
    }

    /**
     * A cue the core emitted ([kind], [index] = its minute or km, [value] = its projection), with
     * the core already past it ([phase], [stepIndex] = what comes next). [stepElapsedMs] = active
     * ms into the current step; [nextDurationMs] = the length of a timed step starting now.
     */
    fun atCue(kind: CueKind, index: Int?, value: Double?, phase: Phase, stepIndex: Int?, stepElapsedMs: Long, nextDurationMs: Long?): Fire? {
        // A rep ended in an interval session (a preset, never a goal): the between-reps prompt reads it, board or not.
        val sp = spec
        if (sp != null && mode == RunMode.intervals && !sp.isGoal && sp.steps.isNotEmpty() && !muted && !minimalVoice && isRepEnd(kind, phase, sp)) {
            repEnd = livePaces.size to sp.reps
        }
        context ?: return null
        val s = spec ?: return null
        // A GOAL run (§G) is one step, not reps: its end is the goal line (GoalCoach); a km of a
        // distance goal races the goal's own board at that split, as a Free run's km races the 5K.
        if (s.isGoal) return goalKm(kind, index, s, stepElapsedMs)
        // Rep end: the recovery's start, or the cool-down cue after the last rep.
        val repEnd = isRepEnd(kind, phase, s)
        if (repEnd && mode == RunMode.intervals) {
            val rep = livePaces.size
            val last = rep == s.reps
            if (s.cueProfile == CueProfile.short && !last) return null
            val board = context.boards.firstOrNull { it.kind == LiveBoardKind.intervals } ?: return null
            val r = LiveCompare.intervals(board, livePaces, rep) ?: return null
            if (!claim(r)) return null
            val recoveryStep = stepIndex?.let { s.steps.getOrNull(it) }
            val shortRecovery = !last && recoveryStep?.target != TargetKind.distance && (nextDurationMs ?: Long.MAX_VALUE) < SHORT_RECOVERY_MS
            // "Best start to this session" (#79 review): said once, and never on the rep a fade
            // nudge fires (the two contradict). The overlay still shows the rank.
            val bestLine = r.of > 2 && r.rank == 1
            val quiet = bestLine && (bestStartSaid || repFadeDue(s, rep))
            if (bestLine && !quiet && !muted) bestStartSaid = true
            return Fire(r, LiveWords.compare(r), overlay = !shortRecovery, speak = !muted && !quiet && !minimalVoice)
        }
        if (kind != CueKind.projection || index == null || value == null) return null
        val eventSplit = if (s.isEvent && index >= 1) splitAt(index, stepElapsedMs) else null
        if (s.cueProfile == CueProfile.cooper) {
            if (index !in COOPER_RANK_MINUTES) return null
            val r = LiveCompare.cooper(context.cooperHistory.orEmpty(), index, CooperProjection.vo2(value)) ?: return null
            if (!claim(r)) return null
            return Fire(r, LiveWords.compare(r), speak = !muted && !minimalVoice)
        }
        // A km of a distance step (the event). Its board's place leads (12-Dec), as on a goal: "2 k. 1st. 10 seconds
        // clear of 2nd, 5:03 holds it." The card stays the target's even split it always showed (a live screen); the
        // target is said only when there is no place to say.
        val tr = context.target?.let { LiveCompare.target(it, index, stepElapsedMs) }
        // Past 10th no place: the target line speaks as it did before (12-Dec review).
        val pr = if (s.isEvent) placeAt(s, index, stepElapsedMs)?.takeIf { nameable(it) } else null
        val r = tr ?: pr ?: return null
        if (!claim(r)) return null
        val speak = !muted && !minimalVoice
        if (pr != null) {
            val base = LiveWords.goalKm(index, eventSplit)
            val text = LiveWords.goalPlace(pr, placeTold, CueComposer.MAX_WORDS - CueComposer.words(base))
            if (speak) placeTold = pr.rank
            return Fire(r, text, overlay = tr != null, speak = speak, base = base)
        }
        return Fire(r, LiveWords.compare(r), speak = speak)
    }

    /**
     * Where the run sits on [s]'s board ([placeBoard]) at km [index], [activeMs] from Start, or null: no board, a km
     * already read, or a time the jump guard distrusts (the span since the last km cue must be running pace).
     */
    private fun placeAt(s: SessionSpec, index: Int, activeMs: Long): CompareResult? {
        val board = placeBoard(s) ?: return null
        // A km already read (a repeat cue) says nothing and leaves the guard as it was.
        if (index <= placeCueKm) return null
        val distrust = !ChaseCompare.plausible(index - placeCueKm, activeMs - placeCueMs, board)
        val trust = !distrust && !placeSpill
        placeSpill = distrust
        placeCueKm = index
        placeCueMs = activeMs
        if (!trust) return null
        return LiveCompare.distance(board, index, activeMs)?.also { placeBeyond = !nameable(it) }
    }

    /** The last place read on a goal or the event was past 10th: no place line, so the time lines speak ([placeLeadsAt]). */
    private var placeBeyond = false

    /**
     * A place the voice may name: one past run ("your best"), or 10th or better ([GoalCoach.HONEST_PLACE]). The live board
     * carries the top 10 and the newest 10, chosen by finish; a km ranks on the split there, so a mid-run "10th" or lower
     * is best-effort (a run not carried may have been quicker at that km). Past 10th nothing is said.
     */
    private fun nameable(r: CompareResult): Boolean = r.of <= 2 || r.rank <= GoalCoach.HONEST_PLACE

    /**
     * A whole km of a distance goal ([index] = the km, [activeMs] = active ms from Start: a goal
     * has no warm-up) against the goal's board, by key ([GoalCoach.boardKey]): "3 k. 2nd. 12
     * seconds off 1st, 5:20 takes it. 8 seconds clear of 3rd." Entries without a split at this
     * km sit it out. No board, no split, or muted: the cue keeps its own "On pace for …". After
     * an ease off only the place behind and the pace that holds it: never a pace to go faster.
     */
    private fun goalKm(kind: CueKind, index: Int?, s: SessionSpec, activeMs: Long): Fire? {
        if (kind != CueKind.projection || index == null || index < 1 || goalReached) return null
        val split = splitAt(index, activeMs)
        val r = placeAt(s, index, activeMs) ?: return null
        val named = nameable(r)
        // Easing off: only a place to hold is news; with nobody behind, or past 10th, there is nothing to say.
        if (easeMode && (r.place?.downGapMs == null || !named)) return null
        if (!claim(r)) return null
        // Easing off, the cue keeps its own line (the projected finish) and the hold line rides it when it fits.
        val base = if (easeMode) null else LiveWords.goalKm(index, split)
        val room = if (easeMode) EASE_PLACE_WORDS else CueComposer.MAX_WORDS - CueComposer.words(base)
        val told = placeTold
        val words: ((Int) -> String)? = if (easeMode) null else { n -> LiveWords.goalPlace(r, told, n) }
        val text = words?.invoke(room) ?: LiveWords.compare(r, room = room, push = false)
        val placed = placeAllowed
        // Past 10th the place is not said: the cue keeps its own line (the progress and finish, [placeLeadsAt] false).
        val speak = !muted && !minimalVoice && placed && named
        if (speak) {
            placeLine = PlaceLine(index, r, CueComposer.words(base), push = !easeMode, words = words)
            placeTold = r.rank
        }
        // Easing off showed no card before; the hold line is voice only (the card would name the place above).
        return Fire(r, text, overlay = placed && !easeMode, speak = speak, base = base)
    }

    private fun claim(r: CompareResult): Boolean = done.add(doneKey(r.boardKey, r.index))

    private fun doneKey(key: String, index: Int) = "$key#$index"

    companion object {
        /** The longest km split the place line rides ([LiveWords.kmSplit]: "12 k, 1 hour 4, pace 5:20."). */
        const val KM_SPLIT_WORDS = 7

        /** After an ease off the hold line is short ("2nd. 20 seconds clear of 3rd."), riding the cue's own line. */
        const val EASE_PLACE_WORDS = 6

        /** A recovery shorter than this gets the compare in voice only, no overlay card (§3.2). */
        const val SHORT_RECOVERY_MS = 20_000L

        /** Cooper ranks against past tests only at these minutes (the projection speaks every minute). */
        val COOPER_RANK_MINUTES = setOf(3, 6, 9)
    }
}
