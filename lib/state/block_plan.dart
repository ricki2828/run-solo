/// The 4-week progress block on the phone: one plan in
/// `files/state/plan.json`, the runs it is judged against, and the Start
/// preset for each session. The planning rules live in the engine
/// (`block_plan.dart`); nothing here decides anything.
library;

import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../app/format.dart';
import '../platform/gateway.dart';
import 'history_store.dart';
import 'load_guard.dart';
import 'sessions.dart';
import 'settings.dart';

abstract class BlockPlanStore {
  Future<engine.BlockPlan?> load();

  /// Null clears the plan.
  Future<void> save(engine.BlockPlan? plan);
}

class MemoryBlockPlanStore implements BlockPlanStore {
  MemoryBlockPlanStore([this.plan]);
  engine.BlockPlan? plan;

  @override
  Future<engine.BlockPlan?> load() async => plan;

  @override
  Future<void> save(engine.BlockPlan? plan) async => this.plan = plan;
}

/// A missing, damaged or newer file reads as no plan.
class FileBlockPlanStore implements BlockPlanStore {
  FileBlockPlanStore(this.stateDir);
  final Directory stateDir;

  File get file => File('${stateDir.path}/plan.json');

  @override
  Future<engine.BlockPlan?> load() async {
    try {
      if (!await file.exists()) return null;
      return engine.BlockPlan.tryParse(jsonDecode(await file.readAsString()));
    } catch (e) {
      debugPrint('plan: damaged file, no plan ($e)');
      return null;
    }
  }

  @override
  Future<void> save(engine.BlockPlan? plan) async {
    if (plan == null) {
      if (await file.exists()) await file.delete();
      return;
    }
    await stateDir.create(recursive: true);
    final tmp = File(
      '${file.path}.${DateTime.now().microsecondsSinceEpoch}.tmp',
    );
    await tmp.writeAsString(jsonEncode(plan.toJson()), flush: true);
    await tmp.rename(file.path);
  }
}

class BlockPlanController extends ChangeNotifier {
  BlockPlanController(this._store);
  final BlockPlanStore _store;
  engine.BlockPlan? _plan;
  Future<void> _writes = Future.value();

  engine.BlockPlan? get plan => _plan;

  Future<void> load() async {
    _plan = await _store.load();
    notifyListeners();
  }

  /// Tests and the fake APK start with a plan already in place.
  void preload(engine.BlockPlan? plan) => _plan = plan;

  Future<void> create(engine.BlockPlan plan) => _set(plan);

  /// Swap one session for [replacement] (same id), keeping the rest.
  Future<void> swap(engine.BlockSession replacement) {
    final p = _plan;
    if (p == null) return Future.value();
    return _set(p.withSession(replacement));
  }

  Future<void> end() => _set(null);

  Future<void> _set(engine.BlockPlan? plan) {
    _plan = plan;
    notifyListeners();
    return _writes = _writes.then((_) async {
      try {
        await _store.save(plan);
      } catch (e) {
        debugPrint('plan: save failed ($e)');
      }
    });
  }
}

/// What the plan reads from History: index-row fields only.
abstract final class PlanInputs {
  /// The run's start as the wall clock where it was run (its own recorded
  /// offset, not the phone's current zone), as a plain local DateTime so the
  /// plan's day maths compares like with like.
  static DateTime wallClock(RunSummary r) {
    final l = r.localStart;
    return DateTime(l.year, l.month, l.day, l.hour, l.minute, l.second);
  }

  static List<engine.PlanRun> runs(List<RunSummary> all) => [
    for (final r in all)
      if (!r.missing)
        engine.PlanRun(
          id: r.id,
          start: wallClock(r),
          movingMs: r.row?.movingMs ?? r.durationMs,
          distanceM: r.distanceM,
          kind: switch (r.mode) {
            RecordMode.cooper => engine.PlanRunKind.cooper,
            RecordMode.intervals when r.spec?.isGoal != true =>
              engine.PlanRunKind.intervals,
            _ => engine.PlanRunKind.other,
          },
          templateId: r.mode == RecordMode.intervals
              ? (r.spec?.templateId ?? engine.SessionSpec.norwegian4x4Id)
              : null,
          truePaceSecPerKm: r.truePaceSecPerKm,
          plain:
              (r.mode == RecordMode.free ||
                  r.mode == RecordMode.trail ||
                  r.mode == RecordMode.treadmill) &&
              r.spec == null &&
              r.parkrun?.eventTagged != true &&
              r.row?.eventTagged != true,
        ),
  ];
}

/// The settings change that presets Start for a planned session.
abstract final class PlanStart {
  /// Home's "Start Easy run" while the load warning is up: a plain free run.
  /// Always passed as this one tear-off, so Start can tell it was this pick
  /// (voice coaching then watches heart rate against zone 2).
  static AppSettings easyRun(AppSettings s) =>
      s.copyWith(lastMode: RecordMode.free, goalRun: false);

  static AppSettings Function(AppSettings) apply(engine.BlockSession s) {
    switch (s.kind) {
      case engine.BlockKind.interval:
        final id = s.presetId!;
        return (a) => id == engine.SessionSpec.norwegian4x4Id
            ? a.copyWith(
                lastMode: RecordMode.intervals,
                goalRun: false,
                sessionId: id,
                reps: PresetRules.clampReps(s.reps ?? a.reps),
              )
            : a.copyWith(
                lastMode: RecordMode.intervals,
                goalRun: false,
                sessionId: id,
                presetEdits: {
                  ...a.presetEdits,
                  id: PresetEdit(
                    reps: s.reps,
                    recovery: a.presetEdits[id]?.recovery,
                  ),
                },
              );
      case engine.BlockKind.goal:
        final goal = s.goalId ?? 'd5000';
        return (a) => a.copyWith(goalRun: true, goalId: goal);
      case engine.BlockKind.easy:
      case engine.BlockKind.long:
        return (a) => a.copyWith(lastMode: RecordMode.free, goalRun: false);
    }
  }
}

/// Runs and scores as the plan sees them; the one place the view is made.
class PlanContext {
  PlanContext({
    required this.runs,
    required this.scores,
    required this.now,
    this.maxHr = MaxHrRules.fallback,
  });
  final List<RunSummary> runs;
  final Map<engine.IdentityLane, engine.IdentityScore> scores;
  final DateTime now;

  /// For the heart-rate weight of a run in the load check.
  final int maxHr;

  late final List<engine.PlanRun> planRuns = PlanInputs.runs(runs);
  late final engine.BlockBaseline baseline = engine.BlockBaselines.of(
    planRuns,
    scores,
    now: now,
  );

  double? get vdot => baseline.vdot;

  /// This week against the usual one; what Home and Start warn about.
  late final engine.LoadCheck loadCheck = LoadInputs.check(
    runs,
    now: now,
    maxHr: maxHr,
    vdot: vdot,
  );

  /// The plan as it stands: a hot week eases the next sessions while its
  /// warning is active. [loadDismissed] (the runner said they are fine this
  /// week) stops the easing too, so the plan never contradicts a dismissal.
  engine.BlockView? view(
    engine.BlockPlan? plan, {
    bool loadDismissed = false,
  }) => plan == null
      ? null
      : engine.BlockResolver.resolve(
          plan,
          planRuns,
          now: now,
          vdot: vdot,
          load: loadDismissed ? null : loadCheck.flag,
        );
}

/// Every line the plan shows, so the wording lives in one place.
abstract final class PlanText {
  static String dayWord(DateTime date, DateTime now) =>
      engine.dateOnly(date).isAfter(engine.dateOnly(now))
      ? engine.BlockResolver.dayName(date)
      : 'today';

  /// "This week: 2 of 3 done · Next: Norwegian 4x4 Thu".
  static String homeLine(engine.BlockView v, DateTime now) {
    final n = v.next;
    if (v.finished || n == null) {
      return 'Your 4 weeks are done: ${v.doneCount} of ${v.totalCount} sessions.';
    }
    final when = '${n.session.name} ${dayWord(n.date, now)}';
    if (v.nextIsNextWeek) {
      return 'This week: ${v.weekDone} of ${v.weekTotal} done · Next week: $when';
    }
    return 'This week: ${v.weekDone} of ${v.weekTotal} done · Next: $when';
  }

  /// The Home app bar's right side: "Week 2 of 4 · 1 of 3".
  static String barLine(engine.BlockView v) {
    final w = v.currentWeek;
    if (v.finished || w == null) return 'Plan done';
    return 'Week $w of 4 · ${v.weekDone} of ${v.weekTotal}';
  }

  /// How hard to run it, in plain words. With a pace estimate it names the
  /// pace; with none (no scores yet, or a VDOT the pace model cannot place)
  /// it falls back to effort only, so the guidance never just disappears.
  ///
  /// [paces] is the one source of targets (accepted nudges, trail runs); the
  /// plan's own [vdot] is only the fallback before they exist.
  static String targetLine(
    engine.BlockSession s,
    double? vdot,
    Units units, {
    engine.TargetPaces? paces,
  }) {
    final pace = paces?.sessionPace(s) ?? engine.BlockPaces.target(s, vdot);
    if (pace == null) {
      return switch (s.kind) {
        engine.BlockKind.easy ||
        engine.BlockKind.long => 'Easy effort: you can talk in full sentences.',
        engine.BlockKind.goal =>
          'Run it as fast as you can hold. No pace estimate yet.',
        engine.BlockKind.interval =>
          'Hard but even effort. No pace estimate yet: a 5K or a 4x4 sets one.',
      };
    }
    final p = Fmt.paceUnit(pace, units);
    return switch (s.kind) {
      engine.BlockKind.easy ||
      engine.BlockKind.long => 'Easy pace: $p or slower (True Pace estimate).',
      engine.BlockKind.goal =>
        'About ${Fmt.clock((pace * 5000).round())} at $p (True Pace estimate).',
      engine.BlockKind.interval =>
        'Work reps at about $p (True Pace estimate).',
    };
  }

  /// [targetLine] short enough for a row: the figure alone. Null without a
  /// pace estimate; the session's details then say how hard.
  static String? rowTarget(
    engine.BlockSession s,
    double? vdot,
    Units units, {
    engine.TargetPaces? paces,
  }) {
    final pace = paces?.sessionPace(s) ?? engine.BlockPaces.target(s, vdot);
    if (pace == null) return null;
    final p = Fmt.paceUnit(pace, units);
    return switch (s.kind) {
      engine.BlockKind.easy || engine.BlockKind.long => '$p or slower',
      engine.BlockKind.goal => 'About ${Fmt.clock((pace * 5000).round())}, $p',
      engine.BlockKind.interval => '$p target',
    };
  }

  /// "2 done, 1 eased, 1 skipped"; empty before the first.
  static String countLine(engine.BlockView v) {
    final skipped = v.all
        .where((s) => s.status == engine.BlockStatus.missed)
        .length;
    return [
      if (v.doneCount > v.easedCount) '${v.doneCount - v.easedCount} done',
      if (v.easedCount > 0) '${v.easedCount} eased',
      if (skipped > 0) '$skipped skipped',
    ].join(', ');
  }

  /// For a session that was eased: what counts, and from when it is not
  /// called eased ([engine.EasedRun]). Null for plans built before eased runs
  /// counted, or sessions with no eased form.
  static String? easedRule(engine.BlockPlan plan, engine.BlockSession s) {
    final full = engine.EasedRun.fullMinutes(s);
    if (!plan.easedCounts || full == null) return null;
    final hasEasy = plan.sessions.any(
      (o) => o.week == s.week && o.kind == engine.BlockKind.easy,
    );
    final legacy = engine.EasedRun.legacyMinutes(s);
    final pct = s.kind == engine.BlockKind.long
        ? (engine.EasedRun.legacyLongFrom * 100).round()
        : (engine.EasedRun.legacyEasyFrom * 100).round();
    return [
      'A plain run (no laps, goal or event) counts from half the planned '
          'time, and at least ${engine.EasedRun.minMinutes.round()} min'
          '${legacy != null && legacy < full ? '; other steady runs count from $pct%' : ''}.',
      if (s.kind == engine.BlockKind.long && hasEasy)
        'A long run must also be longer than the week\'s easy run.',
      'Under $full min this one is marked eased.',
    ].join(' ');
  }

  /// The day a session stands on: the day it was run, else its suggested day.
  /// Null when that day went by and it is still open: any day left this week.
  static DateTime? rowDate(
    engine.BlockSessionState s,
    List<engine.PlanRun> runs,
    DateTime now,
  ) {
    final ran = _runOf(s, runs);
    if (ran != null) return engine.dateOnly(ran.start);
    final open =
        s.status == engine.BlockStatus.next ||
        s.status == engine.BlockStatus.planned;
    return open && s.date.isBefore(engine.dateOnly(now)) ? null : s.date;
  }

  /// A week's sessions by [rowDate]; one that is overdue stands at today.
  static List<engine.BlockSessionState> weekRows(
    engine.BlockView v,
    int week,
    List<engine.PlanRun> runs,
    DateTime now,
  ) {
    final all = v.weeks[week - 1];
    final at = [
      for (final s in all) rowDate(s, runs, now) ?? engine.dateOnly(now),
    ];
    final order = [for (var i = 0; i < all.length; i++) i]
      ..sort((a, b) {
        final c = at[a].compareTo(at[b]);
        return c != 0 ? c : a.compareTo(b);
      });
    return [for (final i in order) all[i]];
  }

  /// The three weeks shown at once: the one before [now], [now] and the one
  /// after, moved along when [open] is the week left out.
  static List<int> threeWeeks(int now, int open) {
    final first = (now - 1).clamp(1, engine.BlockPlanner.weeks - 2);
    final start = open < first
        ? open
        : open > first + 2
        ? open - 2
        : first;
    return [start, start + 1, start + 2];
  }

  /// "21 Sep to 27 Sep".
  static String weekRange(engine.BlockView v, int week) {
    final from = v.weekStarts[week - 1];
    final end = v.weekEnds[week - 1];
    return '${Fmt.dayMonth(from)} to ${Fmt.dayMonth(engine.addDays(end, -1))}';
  }

  /// "2 of 3 done", or "3 runs" before the first.
  static String weekCount(engine.BlockView v, int week) {
    final all = v.weeks[week - 1];
    final done = all.where((s) => s.status == engine.BlockStatus.done).length;
    final over = all.every((s) => s.status == engine.BlockStatus.missed);
    if (done > 0 || over) return '$done of ${all.length} done';
    return '${all.length} run${all.length == 1 ? '' : 's'}';
  }

  /// [weekCount] with the distance and moving time of the runs that counted.
  static String weekTotals(
    engine.BlockView v,
    int week,
    List<engine.PlanRun> runs,
    Units units,
  ) {
    var metres = 0.0, ms = 0;
    for (final s in v.weeks[week - 1]) {
      final r = _runOf(s, runs);
      metres += r?.distanceM ?? 0;
      ms += r?.movingMs ?? 0;
    }
    return [
      weekCount(v, week),
      if (metres > 0) Fmt.distance(metres, units),
      if (ms > 0) '${(ms / 60000).round()} min',
    ].join(' · ');
  }

  static engine.PlanRun? _runOf(
    engine.BlockSessionState s,
    List<engine.PlanRun> runs,
  ) {
    for (final r in runs) {
      if (r.id == s.runId) return r;
    }
    return null;
  }

  /// The line under a session: the run that did it, why it is easier, or how
  /// hard to run it ([target]). Null when there is nothing to say.
  static String? rowLine(
    engine.BlockSessionState s,
    List<engine.PlanRun> runs,
    Units units, {
    String? target,
  }) {
    final run = _runOf(s, runs);
    if (run != null) {
      // Never rounded up to a time that is not called eased.
      final min = s.eased ? run.minutes.floor() : run.minutes.round();
      return [
        s.eased ? '$min of ${s.session.minutes} min' : '$min min',
        if (run.distanceM > 0) Fmt.distance(run.distanceM, units),
        if (s.eased) 'counts for the week',
      ].join(' · ');
    }
    final lines = [
      if (s.softened) s.session.reason,
      ?target,
    ].where((l) => l.isNotEmpty);
    return lines.isEmpty ? null : lines.join('\n');
  }

  /// "Norwegian 4x4 target 4:38/km": the pace of the block's main session.
  /// Null for a block without one, and with no estimate.
  static String? blockTarget(
    engine.BlockPlan plan,
    double? vdot,
    Units units, {
    engine.TargetPaces? paces,
  }) {
    for (final s in plan.sessions) {
      if (s.role != engine.BlockRole.key ||
          s.kind != engine.BlockKind.interval) {
        continue;
      }
      final pace = paces?.sessionPace(s) ?? engine.BlockPaces.target(s, vdot);
      if (pace == null) return null;
      final name = engine.SessionCatalogue.byId(s.presetId!)?.name ?? s.name;
      return '$name target ${Fmt.paceUnit(pace, units)}';
    }
    return null;
  }

  static String? weekTag(engine.BlockPlan plan, int week) {
    if (plan.sessions.any((s) => s.week == week && s.isTest)) {
      return 'TEST WEEK';
    }
    return engine.BlockPlanner.isLight(plan.lane, week) ? 'LIGHTER WEEK' : null;
  }

  static String shiftLine(int shifts) => shifts == 1
      ? 'A week went by with nothing done, so the plan moved back a week.'
      : 'Weeks went by with nothing done, so the plan moved back $shifts weeks.';
}
