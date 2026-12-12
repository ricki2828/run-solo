package app.runsolo.core.contract

import app.runsolo.core.live.CompareKind
import app.runsolo.core.live.CompareResult
import app.runsolo.core.live.CooperProjection
import app.runsolo.core.live.CoachPrompter
import app.runsolo.core.live.CueComposer
import app.runsolo.core.live.GoalCoach
import app.runsolo.core.live.GoalMargin
import app.runsolo.core.live.KmFacts
import app.runsolo.core.live.LiveWords
import app.runsolo.core.live.PlaceFacts
import app.runsolo.core.live.VoiceCoach
import app.runsolo.core.model.CueKind
import app.runsolo.core.model.CueProfile
import app.runsolo.core.model.LiveBoard
import app.runsolo.core.model.LiveBoardKind
import app.runsolo.core.model.LiveContext
import app.runsolo.core.model.LiveEntry
import app.runsolo.core.model.Phase
import app.runsolo.core.model.RecoveryStyle
import app.runsolo.core.model.RunMode
import app.runsolo.core.model.SessionSpec
import app.runsolo.core.model.Step
import app.runsolo.core.model.StepKind
import app.runsolo.core.model.TargetKind
import app.runsolo.core.model.Units
import app.runsolo.core.record.CueWords
import app.runsolo.core.record.RecorderCore
import app.runsolo.core.record.StartBriefing
import app.runsolo.core.record.SummaryWords
import app.runsolo.core.replay.ReplayScenarios
import app.runsolo.core.testio.File

/**
 * Phase 4 T4 voice-copy snapshot: every line the recorder can say, one per template branch, with
 * the longest numbers where a number varies, as `id<TAB>words<TAB>text`. A copy change shows up
 * as a diff of this file in review; [VoiceCopyFixtureTest] also holds every line to the 16-word
 * budget and the copy rules. The nudge lines are the engine's (`CoachingRules`), as the T4
 * contexts carry them.
 */
object VoiceCopyFixture {
    const val FILE = "src/test/fixtures/voice/voice_copy.tsv"

    fun lines(): List<Pair<String, String>> {
        val out = ArrayList<Pair<String, String>>()
        fun add(id: String, text: String?) {
            if (text != null) out.add(id to text)
        }

        val fourByFour = SessionSpec.norwegian4x4()
        val jog = Step(StepKind.recovery, TargetKind.time, 60, RecoveryStyle.jog, 1)
        val distance = fourByFour.copy(
            templateId = "400s", name = "8 × 400 m",
            steps = listOf(Step(StepKind.work, TargetKind.distance, 400, RecoveryStyle.run, 1), jog),
        )
        val short = fourByFour.copy(cueProfile = CueProfile.short)
        fun cue(kind: CueKind, spec: SessionSpec?, phase: Phase, step: Int?, value: Double? = null, index: Int? = null, rep: Int = 1) =
            CueWords.text(kind, value, spec, phase, rep, step, index)

        // Cue words (CueWords), by branch.
        add("cue.start.time-rep", cue(CueKind.start, fourByFour, Phase.work, 0, rep = 4))
        add("cue.start.distance-rep", cue(CueKind.start, distance.copy(steps = List(20) { distance.steps[0].copy(rep = it + 1) }), Phase.work, 0, rep = 20))
        add("cue.start.short-rep", cue(CueKind.start, short, Phase.work, 0))
        add("cue.start.cooper", cue(CueKind.start, SessionSpec.COOPER, Phase.work, 0))
        add("cue.start.goal-distance", cue(CueKind.start, SessionSpec.goalDistance(21_098, "Half").copy(spokenName = "Half marathon"), Phase.work, 0))
        add("cue.start.goal-time", cue(CueKind.start, SessionSpec.goalTime(4_500, "1 h 15").copy(spokenName = "1 hour 15 minutes"), Phase.work, 0))
        add("cue.start.event", cue(CueKind.start, ReplayScenarios.PARKRUN, Phase.work, 0))
        add("cue.start.recover", cue(CueKind.start, fourByFour, Phase.recovery, 1))
        add("cue.start.short-recover", cue(CueKind.start, short, Phase.recovery, 1))
        add("cue.start.walk", cue(CueKind.start, fourByFour.copy(steps = listOf(fourByFour.steps[0], jog.copy(style = RecoveryStyle.walk))), Phase.recovery, 1))
        add("cue.start.stand", cue(CueKind.start, fourByFour.copy(steps = listOf(fourByFour.steps[0], jog.copy(style = RecoveryStyle.stand))), Phase.recovery, 1))
        add("cue.halfway", cue(CueKind.halfway, fourByFour, Phase.work, 0))
        add("cue.thirty-seconds", cue(CueKind.thirtySeconds, fourByFour, Phase.work, 0))
        add("cue.ten-seconds", cue(CueKind.tenSeconds, fourByFour, Phase.work, 0))
        add("cue.phase-end.cooldown", cue(CueKind.phaseEnd, fourByFour, Phase.cooldown, null))
        add("cue.phase-end.cooper", cue(CueKind.phaseEnd, SessionSpec.COOPER, Phase.cooldown, null))
        add("cue.phase-end.cooldown-over", cue(CueKind.phaseEnd, fourByFour, Phase.cooldown, null, value = CueWords.COOLDOWN_OVER))
        add("cue.stop", cue(CueKind.stop, fourByFour, Phase.none, null))
        add("cue.distance-to-go", cue(CueKind.distanceToGo, distance, Phase.work, 0))
        // A goal's to-go line carries the pace (§G goal compares): the longest clock, over an hour.
        add("cue.distance-to-go.goal", cue(CueKind.distanceToGo, SessionSpec.goalDistance(42_195, "Marathon"), Phase.work, 0, value = 17_999_000.0))
        add("cue.last-rep", cue(CueKind.lastRep, fourByFour, Phase.work, 0))
        add("cue.minute-mark.1", cue(CueKind.minuteMark, SessionSpec.COOPER, Phase.work, 0, value = 1.0))
        add("cue.minute-mark.11", cue(CueKind.minuteMark, SessionSpec.COOPER, Phase.work, 0, value = 11.0))
        add("cue.projection.target", cue(CueKind.projection, ReplayScenarios.PARKRUN, Phase.work, 0, value = 7_199_000.0, index = 4))
        add("cue.projection.cooper", CooperProjection.cue(11, 9_999.0))
        // A plan easy or long run's planned-minutes lines (PlannedTimeCues).
        add("cue.planned.halfway", CueWords.PLANNED_HALFWAY)
        add("cue.planned.to-go", CueWords.plannedToGo(5))

        // Free run km splits (LiveWords.kmSplit).
        add("km.split", LiveWords.kmSplit(3, 920_000, 307_000))
        // A goal km with its place line (§G, 11-Dec): the km replaces "On pace for", the longest two-digit case.
        val goalBase = LiveWords.goalKm(41)
        add(
            "km.goal",
            CueComposer.compose(
                goalBase,
                LiveWords.compare(
                    CompareResult(
                        "be:42195", "Marathon", CompareKind.distance, 41, rank = 10, of = 21, deltaMs = 137_000,
                        place = PlaceFacts(upGapMs = 17_000, upPaceMs = 359_000, downGapMs = 21_000, downPaceMs = 399_000, avgPaceMs = 369_000),
                    ),
                    room = CueComposer.MAX_WORDS - CueComposer.words(goalBase),
                ),
            ).text!!,
        )
        // The timed 5 km's km (12-Dec): its board place leads, as on a goal.
        add(
            "km.event",
            CueComposer.compose(
                LiveWords.goalKm(4),
                LiveWords.compare(
                    CompareResult(
                        "parkrun:c", "5K time trial", CompareKind.distance, 4, rank = 1, of = 21, deltaMs = -59_000,
                        place = PlaceFacts(downGapMs = 59_000, downPaceMs = 599_000, avgPaceMs = 299_000),
                    ),
                    room = CueComposer.MAX_WORDS - CueComposer.words(LiveWords.goalKm(4)),
                ),
            ).text,
        )
        // With the place line leading, a goal's progress and to-go lines have no projected finish (12-Dec).
        add("cue.projection.goal-place-leads", CueWords.text(CueKind.projection, 2_630_000.0, SessionSpec.goalDistance(8_000, "8K"), Phase.work, 1, 0, 6, placeLeads = true))
        add("cue.projection.goal-quarter-place-leads", CueWords.text(CueKind.projection, 3_000_000.0, SessionSpec.goalDistance(10_000, "10K"), Phase.work, 1, 0, app.runsolo.core.record.CueScheduler.QUARTER_INDEX, placeLeads = true))
        add("cue.distance-to-go.goal-place-leads", CueWords.text(CueKind.distanceToGo, 17_999_000.0, SessionSpec.goalDistance(42_195, "Marathon"), Phase.work, 1, 0, placeLeads = true))
        add("km.split.whole-minutes", LiveWords.kmSplit(2, 600_000, 300_000))
        add("km.split.over-an-hour", LiveWords.kmSplit(12, 3_845_000, 320_000))
        add("km.split.longest", LiveWords.kmSplit(10, 7_199_000, 599_000))
        add("km.split.no-pace", LiveWords.kmSplit(4, 1_220_000, null))

        // Live compares (LiveWords.compare), every branch.
        fun r(kind: CompareKind, rank: Int, of: Int, label: String = "10K", index: Int = 20, deltaMs: Long? = null, deltaSec: Double? = null, deltaVo2: Double? = null, value: Double? = null) =
            LiveWords.compare(CompareResult("k", label, kind, index, rank, of, deltaMs, deltaSec, deltaVo2, value))

        // The place line (11-Dec): gaps and paces in seconds, 0 = none; [room] what the km cue leaves (a Free km split
        // is up to 7 words, a goal's "41 k." 2), [push] false after an ease off.
        fun place(rank: Int, of: Int, up: Int? = null, upPace: Int = 0, down: Int? = null, downPace: Int = 0, avg: Int = 599, room: Int = 9, push: Boolean = true) =
            LiveWords.compare(
                CompareResult(
                    "k", "10K", CompareKind.distance, 3, rank, of, deltaMs = 0,
                    place = PlaceFacts(
                        upGapMs = up?.let { it * 1_000L }, upPaceMs = upPace.takeIf { it > 0 }?.let { it * 1_000L },
                        downGapMs = down?.let { it * 1_000L }, downPaceMs = downPace.takeIf { it > 0 }?.let { it * 1_000L },
                        avgPaceMs = avg * 1_000L,
                    ),
                ),
                room = room,
                push = push,
            )
        add("compare.distance.place-goal", place(9, 21, up = 999, upPace = 599, down = 59, room = 14))
        add("compare.distance.place-free", place(9, 21, up = 999, upPace = 599, down = 999, downPace = 599))
        add("compare.distance.place-first", place(1, 21, down = 999, downPace = 599))
        add("compare.distance.place-last", place(10, 10, up = 999, upPace = 599))
        add("compare.distance.place-out-of-reach", place(9, 21, up = 999, upPace = 120, down = 999, downPace = 599))
        add("compare.distance.place-last-out-of-reach", place(10, 10, up = 999, upPace = 120))
        add("compare.distance.place-level", place(2, 21, up = 0, upPace = 599, down = 0))
        add("compare.distance.place-board-end", place(9, 21, up = 59, down = 59, room = 14))
        add("compare.distance.place-board-end-free", place(9, 21, up = 999, down = 999))
        add("compare.distance.place-ease", place(9, 21, up = 999, upPace = 599, down = 59, downPace = 599, room = 6, push = false))
        // 12-Dec review: past 10th no place is named (the live board carries the top 10 and the newest 10); at 10th no "11th".
        add("compare.distance.outside-top-10", place(20, 21, up = 999, upPace = 599, down = 999, downPace = 599))
        add("compare.distance.place-10th", place(10, 21, up = 999, upPace = 599, down = 999, downPace = 599, room = 14))
        add("compare.distance.place-1s", place(3, 7, up = 1, upPace = 599, down = 1, room = 14))
        add("compare.distance.one-other-up", place(1, 2, down = 999, downPace = 599))
        add("compare.distance.one-other-behind", place(2, 2, up = 999, upPace = 599))
        add("compare.distance.one-other-level", place(1, 2, down = 0))
        add("compare.intervals.best", r(CompareKind.intervals, 1, 21, deltaSec = -9.0))
        add("compare.intervals.rank", r(CompareKind.intervals, 20, 21, deltaSec = 9.0))
        add("compare.intervals.rank-1-rep", r(CompareKind.intervals, 2, 21, index = 1, deltaSec = 9.0))
        add("compare.intervals.one-other-ahead", r(CompareKind.intervals, 1, 2, deltaSec = -9.0))
        add("compare.intervals.one-other-behind", r(CompareKind.intervals, 2, 2, deltaSec = 9.0))
        add("compare.intervals.one-other-level", r(CompareKind.intervals, 1, 2, deltaSec = 0.2))
        add("compare.cooper.best", r(CompareKind.cooper, 1, 21, deltaVo2 = 3.0))
        add("compare.cooper.second", r(CompareKind.cooper, 2, 21, deltaVo2 = -1.0))
        add("compare.cooper.third", r(CompareKind.cooper, 3, 21, deltaVo2 = -1.0))
        add("compare.cooper.rank", r(CompareKind.cooper, 20, 21, deltaVo2 = -30.0))
        add("compare.cooper.last-up", r(CompareKind.cooper, 1, 2, deltaVo2 = 30.0))
        add("compare.cooper.last-down", r(CompareKind.cooper, 2, 2, deltaVo2 = -30.0))
        add("compare.cooper.last-level", r(CompareKind.cooper, 1, 2, deltaVo2 = 0.2))
        add("compare.target.up", r(CompareKind.target, 1, 1, label = "predicted", deltaMs = -999_000, value = 7_199_000.0))
        add("compare.target.behind", r(CompareKind.target, 1, 1, label = "target", deltaMs = 999_000, value = 7_199_000.0))
        add("compare.target.level", r(CompareKind.target, 1, 1, label = "predicted", deltaMs = 0, value = 1_380_000.0))

        // The goal-reached line (GoalCoach): distance and time goals, with and without a new best.
        fun goal(spec: SessionSpec, end: RecorderCore.StepEnd, ctx: LiveContext?) =
            GoalCoach(spec, ctx).atCue(CueKind.phaseEnd, Phase.cooldown, end)?.text
        val tenK = SessionSpec.goalDistance(10_000, "10K")
        val board = LiveBoard(
            "be:10000", "10K", LiveBoardKind.distance, 10_000.0,
            listOf(LiveEntry("a", 0, fromStartSplitsMs = List(10) { (it + 1) * 300_000L }, finalMetric = 3_000_000.0)),
        )
        add("goal.distance", goal(tenK, RecorderCore.StepEnd(0, 2_952_000, 10_000.0), null))
        add("goal.distance.new-best", goal(tenK, RecorderCore.StepEnd(0, 2_952_000, 10_000.0), LiveContext(listOf(board), builtAtMs = 0, engineVersion = 3)))
        add("goal.distance.marathon", goal(SessionSpec.goalDistance(42_195, "Marathon"), RecorderCore.StepEnd(0, 17_999_000, 42_195.0), null))
        add("goal.time", goal(SessionSpec.goalTime(1_800, "30 min").copy(spokenName = "30 minutes"), RecorderCore.StepEnd(0, 1_800_000, 7_210.0), null))
        // 12-Dec: a finish that is not a new best names its place, up to 10th; the longest numbers.
        val ten = LiveBoard(
            "be:21097", "Half", LiveBoardKind.distance, 21_097.5,
            (0 until 12).map { i -> LiveEntry("h$i", 0, fromStartSplitsMs = List(21) { (it + 1) * 300_000L }, finalMetric = 6_000_000.0 + i * 60_000) },
        )
        val halfSpoken = SessionSpec.goalDistance(21_098, "Half").copy(spokenName = "Half marathon")
        val halfBoard = LiveContext(listOf(ten), builtAtMs = 0, engineVersion = 3)
        add("goal.distance.place", goal(halfSpoken, RecorderCore.StepEnd(0, 6_539_000, 21_098.0), halfBoard))
        val pair = LiveContext(listOf(ten.copy(entries = ten.entries.take(2))), builtAtMs = 0, engineVersion = 3)
        add("goal.distance.place-level", goal(halfSpoken, RecorderCore.StepEnd(0, 6_000_400, 21_098.0), pair))
        add(
            "goal.time.place",
            goal(
                SessionSpec.goalTime(1_800, "30 min").copy(spokenName = "30 minutes"), RecorderCore.StepEnd(0, 1_800_000, 6_200.0),
                LiveContext(listOf(LiveBoard("be:t1800", "30 min", LiveBoardKind.distanceInTime, entries = listOf(6_300.0, 6_100.0).mapIndexed { i, m -> LiveEntry("t$i", 0, cooperMinuteM = emptyList(), finalMetric = m) })), builtAtMs = 0, engineVersion = 3),
            ),
        )
        add("goal.distance.miles", goal(SessionSpec.goalDistance(12_070, "7.5 mi").copy(spokenName = "7.5 miles"), RecorderCore.StepEnd(0, 3_599_000, 12_070.0), null))

        // The timed 5 km's end line (#83): against its course board, no cool-down.
        val course = LiveContext(
            listOf(
                LiveBoard(
                    "${SessionSpec.EVENT_ID}:c", "5K time trial", LiveBoardKind.distance, 5_000.0,
                    listOf(LiveEntry("a", 0, fromStartSplitsMs = List(5) { (it + 1) * 288_000L }, finalMetric = 1_440_000.0)),
                ),
            ),
            builtAtMs = 0, engineVersion = 3,
        )
        val event = ReplayScenarios.PARKRUN
        add("event.end.new-best", goal(event, RecorderCore.StepEnd(0, 1_420_000, 5_000.0), course))
        add("event.end.seconds-off", goal(event, RecorderCore.StepEnd(0, 1_499_000, 5_000.0), course))
        add("event.end.one-second-off", goal(event, RecorderCore.StepEnd(0, 1_441_000, 5_000.0), course))
        add("event.end.level", goal(event, RecorderCore.StepEnd(0, 1_440_000, 5_000.0), course))
        add("event.end.no-board", goal(event, RecorderCore.StepEnd(0, 1_440_000, 5_000.0), null))

        // The spoken summaries at the start and end of a run (SummaryWords): one per mode, the
        // longest numbers where a number varies. The verdict words are the result screen's own.
        val tenKSpoken = SessionSpec.goalDistance(10_000, "10K").copy(spokenName = "10 K")
        add("summary.start.trail", SummaryWords.start(RunMode.trail, null, Units.km, "Kastro loop", 6_210.0, 231.0))
        add("summary.start.trail-miles", SummaryWords.start(RunMode.trail, null, Units.mi, "Kastro loop", 6_210.0, 231.0))
        add("summary.start.trail-no-climb", SummaryWords.start(RunMode.trail, null, Units.km, "Kastro loop", 6_210.0, null))
        add("summary.start.trail-long-name", SummaryWords.start(RunMode.trail, null, Units.km, "Mount Wellington summit via the old pipe track and back", 16_210.0, 1_231.0))
        add("summary.start.trail-no-route", SummaryWords.start(RunMode.trail, null, Units.km))
        add("summary.start.4x4", SummaryWords.start(RunMode.intervals, fourByFour, Units.km))
        add("summary.start.free", SummaryWords.start(RunMode.free, null, Units.km))
        add("summary.start.free-goal-distance", SummaryWords.start(RunMode.free, tenKSpoken, Units.km))
        add("summary.start.free-goal-distance-miles", SummaryWords.start(RunMode.free, SessionSpec.goalDistance(42_195, "Marathon"), Units.mi))
        add("summary.start.free-goal-time", SummaryWords.start(RunMode.free, SessionSpec.goalTime(4_500, "1 h 15"), Units.km))
        add("summary.start.event", SummaryWords.start(RunMode.intervals, ReplayScenarios.PARKRUN, Units.km))
        add("summary.end.stats", SummaryWords.end(5_200.0, 2_460_000, Units.km))
        add("summary.end.climb", SummaryWords.end(5_200.0, 2_460_000, Units.km, climbM = 230.0))
        add("summary.end.miles", SummaryWords.end(5_000.0, 1_800_000, Units.mi, climbM = 230.0))
        add("summary.end.over-an-hour", SummaryWords.end(42_195.0, 17_999_000, Units.km, climbM = 1_230.0))
        add("summary.end.no-pace-4x4", SummaryWords.end(5_200.0, 2_460_000, Units.km, verdict = "Faster. New best Norwegian 4x4.", withPace = false))
        add("summary.start.trail-emoji-name", SummaryWords.start(RunMode.trail, null, Units.km, "Kastro \uD83C\uDFC3 loop https://x.co", 6_210.0, 231.0))
        add("summary.end.verdict-trail-faster", SummaryWords.end(6_210.0, 2_460_000, Units.km, climbM = 231.0, verdict = "Faster on this trail, 2 minutes 10 quicker than last time."))
        add("summary.end.verdict-no-change", SummaryWords.end(5_000.0, 1_500_000, Units.km, verdict = "No real change."))
        add("summary.end.verdict-4x4-best", SummaryWords.end(5_200.0, 2_460_000, Units.km, verdict = "Faster. New best Norwegian 4x4."))

        // The start briefing (StartBriefing, C2b A2): templates with slots, filled on the device in the runner's units.
        // The app's own templates are `StartBriefing.fallback` in lib/state/start_briefing.dart (its test holds the exact
        // strings, so a change there shows up here); the coach's arrive from the server (the last two are samples).
        // Each is held to the briefing's 40 words on the RENDERED text.
        fun brief(id: String, template: String, slots: StartBriefing.Slots, units: Units = Units.km) = add(id, StartBriefing.render(template, slots, units))
        val norwegian = "{session}. Warm up as long as you like. Then {reps}, hard but even, holding {pace}. Jog the recoveries."
        val nor = StartBriefing.Slots(session = "Norwegian 4 by 4", paceSecPerKm = 288.0, reps = 4)
        val norFast = nor.copy(paceSecPerKm = 235.0)
        val longLine = "Start patient and steady, and save something for the last third."
        val easyLine = "Keep it relaxed and conversational. If you cannot chat, ease off."
        val qualityLine = "{session}. Today is {reps}. Hold {pace} on each one and jog the recoveries."
        brief("briefing.norwegian-4x4", norwegian, nor)
        brief("briefing.norwegian-4x4-miles", norwegian, nor, Units.mi)
        brief("briefing.norwegian-4x4-pace-under-4", norwegian, norFast)
        brief("briefing.norwegian-4x4-pace-under-4-miles", norwegian, norFast, Units.mi)
        brief("briefing.norwegian-4x4-no-pace", "{session}. Warm up as long as you like. Then {reps}, hard but even. Jog the recoveries.", nor)
        brief("briefing.reps-and-pace", qualityLine, StartBriefing.Slots(session = "6 by 400 metres", paceSecPerKm = 288.0, reps = 6))
        brief("briefing.pace-only-whole-minutes", "{session}. Hold {pace} on each one and jog the recoveries.", StartBriefing.Slots(session = "Tempo intervals", paceSecPerKm = 300.0))
        brief("briefing.no-numbers", "{session}. Run each one hard but even and jog the recoveries.", StartBriefing.Slots(session = "Pyramid"))
        brief("briefing.easy-minutes", "Easy run, {minutes}. $easyLine", StartBriefing.Slots(minutes = 40))
        brief("briefing.easy", "Easy run. $easyLine", StartBriefing.Slots())
        brief("briefing.long-minutes", "Long run, {minutes}. $longLine", StartBriefing.Slots(minutes = 90))
        brief("briefing.long-distance", "Long run, {distance} or more. $longLine", StartBriefing.Slots(distanceM = 15_000.0))
        brief("briefing.long-distance-miles", "Long run, {distance} or more. $longLine", StartBriefing.Slots(distanceM = 15_000.0), Units.mi)
        brief("briefing.long", "Long run. $longLine", StartBriefing.Slots())
        brief("briefing.coach-template", "Easy day, {minutes} at a relaxed effort. Nice and conversational, and settle in.", StartBriefing.Slots(minutes = 40))
        brief("briefing.coach-template-quality", "Today is {session}. Warm up as long as you like, then {reps} at {pace}. Recover well.", nor)

        // A goal run with a target time (VoiceCoach status and CoachPrompter): where he stands against the goal clock, no orders.
        val t2430 = 1_470_000L
        add("goal.status.ahead-shrinking", GoalMargin.phrase(20_000, -8_000, t2430))
        add("goal.status.ahead-growing", GoalMargin.phrase(20_000, 9_000, t2430))
        add("goal.status.ahead-holding", GoalMargin.phrase(10_000, 1_000, t2430))
        add("goal.status.behind-holding", GoalMargin.phrase(-10_000, 0, t2430))
        add("goal.status.behind-slipping", GoalMargin.phrase(-10_000, -8_000, t2430))
        add("goal.status.behind-closing", GoalMargin.phrase(-10_000, 8_000, t2430))
        add("goal.status.level", GoalMargin.phrase(1_000, 0, t2430))
        add("goal.status.level-slipping", GoalMargin.phrase(1_000, -4_000, t2430))
        add("goal.status.first-km", GoalMargin.phrase(20_000, null, t2430))
        add("goal.status.first-predicted", GoalMargin.phrase(20_000, null, t2430, predicted = true))
        add("goal.status.first-predicted-level", GoalMargin.phrase(1_000, null, t2430, predicted = true))
        add("goal.status.longest", GoalMargin.phrase(119_000, -8_000, 5_279_000))
        add("goal.status.far-behind", GoalMargin.phrase(-458_000, -8_000, t2430))
        // Zone changes (VoiceCoach): up, then down once held and spaced.
        val zones = VoiceCoach(VoiceCoach.Config(true, zoneBottomsBpm = listOf(114.0, 133.0, 152.0, 171.0)))
        val zoneLines = (0..400).mapNotNull { s ->
            val hr = if (s < 200) 140.0 else 120.0
            zones.tick(VoiceCoach.Input(s * 1_000L, 0, s * 1_000L, null, hr, null, 0, false))?.text
        }
        add("zone.change.up", zoneLines[0])
        add("zone.change.down", zoneLines[1])
        // Ease off on a goal run: the projected finish as a plain projection, and a clear pace change. No target in any of it.
        add("ease.projection", CueWords.text(CueKind.projection, 1_854_000.0, SessionSpec.goalDistance(5_000, "5K"), Phase.work, 1, 0, 3, easeProjection = true))
        add("ease.projection-hours", CueWords.text(CueKind.projection, 5_279_000.0, SessionSpec.goalDistance(21_098, "Half"), Phase.work, 1, 0, 18, easeProjection = true))
        add("ease.distance-to-go", CueWords.text(CueKind.distanceToGo, 5_279_000.0, SessionSpec.goalDistance(21_098, "Half"), Phase.work, 1, 0, null, easeProjection = true))
        add("ease.pace-slower", VoiceCoach.paceChangeLine(slower = true, secs = 20))
        add("ease.pace-faster", VoiceCoach.paceChangeLine(slower = false, secs = 20))
        // Prompts: a km before (to learn the margin), then the km that asks. Facts: km, gap, label, proxy, goal m, behind, chase, goal ms.
        fun goalPrompt(prevBehind: Long, behind: Long, goalM: Double): String? {
            val p = CoachPrompter()
            fun km(k: Int, b: Long) = p.atKm(KmFacts(k, null, "5K", false, goalM, b, true, t2430), k * 300_000L, k * 1_000.0 + 2)
            km(2, prevBehind)
            return km(3, behind)?.text
        }
        add("prompt.goal.last2k-ahead-shrinking", goalPrompt(-20_000, -12_000, 5_000.0))
        add("prompt.goal.last2k-behind-slipping", goalPrompt(10_000, 18_000, 5_000.0))
        add("prompt.goal.behind-slipping", goalPrompt(10_000, 30_000, 10_000.0))

        // Nudges (engine-owned lines, as packed into the LiveContext).
        add("nudge.fast-start", ReplayScenarios.T4.FAST_START_5K)
        add("nudge.rep-fade", ReplayScenarios.T4.REP_FADE)
        add("nudge.hr-drift", ReplayScenarios.T4.HR_DRIFT)

        // Quest completions: the app builds these (QuestDef.liveLine) and packs them in LiveQuest.line, so Kotlin only
        // says them. Kept here so the budget and copy rules hold for them too.
        add("quest.climb-month", "1100 metres climbed this month. Quest done.")
        add("quest.distance-month", "120 kilometres run this month. Quest done.")
        add("quest.trail-visits", "Saddle number five. Quest done.")
        add("quest.trail-visits-long-name", "Mount Wellington Summit number eight. Quest done.")
        add("quest.climb-best", "Best ever up the climb. Quest done.")
        return out
    }

    fun render(): String = lines().joinToString("") { (id, text) -> "$id\t${CueComposer.words(text)}\t$text\n" }

    fun write(file: File = File(FILE)) {
        file.parentFile.mkdirs()
        file.writeText(render())
    }
}
