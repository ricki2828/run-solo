import '../model/run_file.dart' show Units;
import '../model/session_spec.dart';
import 'run_identity.dart';
import 'effort_gate.dart';
import 'event_names.dart';
import 'fitness_hero.dart';
import 'goal.dart';
import 'leaderboards.dart';
import 'live_plan.dart';
import 'effort_note.dart';
import 'predictor.dart';

/// Every prediction input the index holds (PD2): one run's inputs from its
/// board input and derived data, never its run file. The local date is the
/// run's start where it was run ("from your 5K on Sat 12 Sep").
List<PredictionInput> predictionInputsOf(Iterable<LiveCandidate> runs) => [
  // An eased goal run is an easy run: it offers no reading.
  for (final c in runs)
    if (!c.input.goalEased)
      ...PredictionInput.ofDerived(
        runId: c.input.runId,
        localDate: RunIdentity.localStart(c.input.date, c.input.utcOffsetMin),
        mode: c.input.mode,
        comparisonKey: c.input.comparisonKey,
        efforts: c.derived.bestEfforts,
        heatFraction: c.input.heatFraction,
        gradeFactor: c.input.gradeFactor,
        trailCounts: c.input.trailMovingMs != null,
        kmHr: c.derived.live.kmHr,
      ),
];

/// The target a Start card shows and the live compare races (plan §3.4,
/// §G; PD2): the event's prediction or fresh course PB (switchable), or a
/// goal's target. [liveDistanceM] and [liveTargetMs] are what native gets
/// as `LiveTarget` (even splits); null for a time goal, which has a line
/// but no time-for-distance target.
class StartTarget {
  const StartTarget({
    required this.line,
    this.alternativeLine,
    this.liveDistanceM,
    this.liveTargetMs,
    this.predicted = true,
    this.alternative,
    this.sourceText,
  });

  /// What a goal target is read from, "5K on 26 Oct" (the effort as run);
  /// null for an event or a PB.
  final String? sourceText;

  /// "Target 24:30 (predicted)", "Target 24:12 (your PB)", "Target about
  /// 1:40:02 (1:38:33 to 1:40:47), estimate", "Target 5.93 km (predicted)".
  final String line;

  /// The other choice when both a prediction and a fresh PB exist (A10.10:
  /// switchable); tap swaps to [alternative].
  final String? alternativeLine;
  final StartTarget? alternative;

  final double? liveDistanceM;
  final int? liveTargetMs;

  /// True for an estimate, false for "your PB".
  final bool predicted;

  /// The target for a Start with [spec] (the event or a goal) over the
  /// runs the index holds, or null (other sessions, no qualifying run).
  static StartTarget? forSession(
    SessionSpec? spec, {
    required Iterable<LiveCandidate> runs,
    required DateTime now,
    required EventNames names,
    required EffortHr hr,
    String? courseKey,
  }) {
    if (spec == null) return null;
    final t = _forSession(
      spec,
      runs: runs,
      now: now,
      names: names,
      hr: hr,
      courseKey: courseKey,
    );
    return t == null ? null : _guarded(t, runs, now: now, names: names, hr: hr);
  }

  /// A target may not be more than this share faster than the runner's best
  /// real effort near its distance (11-Dec: "predictions are far too fast").
  static const double guardMargin = 0.02;

  /// "Near": an effort from half to twice the target distance.
  static const double guardNearRatio = 2.0;

  /// Every road effort the runner has run, as run, whether the gate could
  /// judge it or not (no HR, no usable max HR, a high Cooper as reference):
  /// what the fallback and the guard read. A run its own heart rate calls
  /// easy is a jog, never a target, so it is left out.
  static List<PredictionInput> _realInputs(
    Iterable<LiveCandidate> runs,
    DateTime now,
    EffortHr hr,
  ) => realInputs(runs, now: now, hr: hr);

  /// The runner's own recent road efforts as run (jogs by heart rate left
  /// out), for the Home and race-card estimates when no run counts as hard.
  static List<PredictionInput> realInputs(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    required EffortHr hr,
  }) {
    final jogs = FitnessHero.hrEasyRunIds(runs, hr: hr);
    return [
      for (final i in predictionInputsOf(runs.where(FitnessHero.setsVo2)))
        if (!i.date.isAfter(now) && !jogs.contains(i.runId)) i,
    ];
  }

  /// The fastest time over [metres] that the runner's own efforts near that
  /// distance (any age, as run, Riegel) support, less [guardMargin]; null
  /// with no such effort.
  static ({double seconds, PredictionInput source})? _floor(
    double metres,
    Iterable<LiveCandidate> runs,
    DateTime now,
    EffortHr hr,
  ) {
    PredictionInput? best;
    double? bestT;
    for (final i in _realInputs(runs, now, hr)) {
      if (i.distanceM < metres / guardNearRatio ||
          i.distanceM > metres * guardNearRatio) {
        continue;
      }
      final t = Predictor.riegel(
        i.elapsedMs / 1000,
        i.distanceM,
        metres,
        Predictor.exponent,
      );
      if (bestT == null || t < bestT) {
        best = i;
        bestT = t;
      }
    }
    if (best == null) return null;
    return (seconds: bestT! * (1 - guardMargin), source: best);
  }

  /// [t], or the floor when [t] is meaningfully faster than the runner's own
  /// efforts near the distance (an old reading, a Cooper test). Time goals
  /// have no time to cap, and a PB is a real result: both pass through.
  static StartTarget _guarded(
    StartTarget t,
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    required EventNames names,
    required EffortHr hr,
  }) {
    final metres = t.liveDistanceM, ms = t.liveTargetMs;
    // A course PB is a real result (its official time can beat any GPS
    // effort): never capped.
    if (metres == null || ms == null || !t.predicted) return t;
    final floor = _floor(metres, runs, now, hr);
    if (floor == null || ms / 1000 >= floor.seconds) return t;
    final i = floor.source;
    final from =
        '${Prediction.sourceNameOf(i, names, Units.km)} on '
        '${Prediction.dateOf(i.date)}';
    return StartTarget(
      line:
          'Target ${Prediction.clock(floor.seconds)} (predicted), '
          'from your $from',
      sourceText: from,
      liveDistanceM: metres,
      liveTargetMs: (floor.seconds * 1000).round(),
      // The other choice (a course PB) is still a tap away.
      alternativeLine: t.alternativeLine,
      alternative: t.alternative,
    );
  }

  static StartTarget? _forSession(
    SessionSpec spec, {
    required Iterable<LiveCandidate> runs,
    required DateTime now,
    required EventNames names,
    required EffortHr hr,
    String? courseKey,
  }) {
    // Hard efforts first (the VO2 effort gate). With none in the window,
    // the fastest recent road effort as run (11-Dec): a real recent run
    // beats an old reading, which is used only with no recent run at all.
    final inputs = FitnessHero.qualifyingInputs(runs, hr: hr);
    final real = _realInputs(runs, now, hr);
    final predictor = Predictor(names: names);
    if (spec.templateId == SessionSpec.parkrunId) {
      Prediction? predictFrom(List<PredictionInput> from) => predictor.predict(
        PredictionTarget.parkrun,
        from,
        now: now,
        // Raced on the day, in the day's conditions (as the goal target).
        asRun: true,
      );
      final prediction = predictFrom(inputs) ?? predictFrom(real);
      BoardRun? pb;
      if (courseKey != null) {
        // The target is a time on the clock: the fastest actual finish, not
        // the fastest true pace.
        final board = Leaderboards.fold([
          for (final c in runs)
            if (c.input.comparisonKey == courseKey) c.input,
        ], trueRanked: false)[courseKey];
        pb = board?.pb;
      }
      final pbMs = pb == null ? null : (pb.metric * 1000).round();
      final chosen = ParkrunTarget.choose(
        prediction: prediction,
        coursePbMs: pbMs,
        coursePbDate: pb?.date,
        now: now,
      );
      if (chosen == null) {
        return _carried(spec, runs, real, now: now, names: names, hr: hr);
      }
      StartTarget of(double seconds, bool fromPb) => StartTarget(
        line: fromPb
            ? 'Target ${Prediction.clock(seconds)} (your PB)'
            : prediction!.targetLine,
        liveDistanceM: 5000,
        liveTargetMs: (seconds * 1000).round(),
        predicted: !fromPb,
      );
      final main = of(chosen.seconds, chosen.fromPb);
      // Both exist: the other one is a tap away (A10.10).
      final other = chosen.fromPb
          ? (prediction == null ? null : of(prediction.seconds, false))
          : (pbMs != null && pb != null ? of(pbMs / 1000, true) : null);
      return StartTarget(
        line: main.line,
        liveDistanceM: main.liveDistanceM,
        liveTargetMs: main.liveTargetMs,
        predicted: main.predicted,
        alternativeLine: other?.line,
        alternative: other,
      );
    }
    if (spec.isGoal) {
      final t =
          predictor.goalTarget(spec, inputs, now: now) ??
          predictor.goalTarget(spec, real, now: now);
      if (t == null) {
        return _carried(spec, runs, real, now: now, names: names, hr: hr);
      }
      return StartTarget(
        line: t.line,
        sourceText: t.sourceName.isEmpty
            ? null
            : '${t.sourceName} on ${Prediction.dateOf(t.source.date)}',
        liveDistanceM: t.kind == GoalKind.distance
            ? spec.workSteps.single.value.toDouble()
            : null,
        liveTargetMs: t.kind == GoalKind.distance
            ? (t.value * 1000).round()
            : null,
      );
    }
    return null;
  }

  /// No road run in the window at all: the latest reading that ever
  /// qualified, on the VDOT scale ([FitnessHero.raceSeconds]), labelled with
  /// its age. Beyond 10 km still needs a run that long at some point
  /// ([inputs]: every real effort, any age).
  static StartTarget? _carried(
    SessionSpec spec,
    Iterable<LiveCandidate> runs,
    List<PredictionInput> inputs, {
    required DateTime now,
    required EventNames names,
    required EffortHr hr,
  }) {
    final hero = FitnessHero.latest(runs, now: now, names: names, hr: hr);
    if (hero == null) return null;
    bool allowed(double metres) =>
        metres <= GoalTarget.longFromM ||
        inputs.any((i) => i.distanceM >= GoalTarget.minLongInputM);
    final from = hero.carriedFrom(now);
    // What the server keeps: no comma, so no age.
    final source = hero.carriedSource;
    final double metres;
    if (spec.templateId == SessionSpec.parkrunId) {
      metres = 5000;
    } else {
      if (spec.workSteps.length != 1) return null;
      final w = spec.workSteps.single;
      if (w.target != TargetKind.distance) {
        // A time goal: the distance whose race time is that long.
        var lo = 800.0, hi = 60000.0;
        for (var i = 0; i < 40; i++) {
          final mid = (lo + hi) / 2;
          final t = hero.raceSeconds(mid);
          if (t == null) return null;
          if (t < w.value) {
            lo = mid;
          } else {
            hi = mid;
          }
        }
        if (!allowed(lo)) return null;
        return StartTarget(
          line:
              'Target ${(lo / 1000).toStringAsFixed(2)} km (predicted), '
              'from your $from',
          sourceText: source,
        );
      }
      metres = w.value.toDouble();
    }
    if (!allowed(metres)) return null;
    final seconds = hero.raceSeconds(metres);
    if (seconds == null) return null;
    return StartTarget(
      line: 'Target ${Prediction.clock(seconds)} (predicted), from your $from',
      sourceText: source,
      liveDistanceM: metres,
      liveTargetMs: (seconds * 1000).round(),
    );
  }
}

/// The target a goal run had at its start, rebuilt later (the companion
/// upload): from the runs the index held before it began, as of its start,
/// so the run itself and anything after it never feed it. [start] is the
/// instant, [startLocal] the same as the wall clock the inputs use. Null for any
/// session but a goal, or with nothing to go on.
StartTarget? goalTargetAtStart(
  SessionSpec? spec, {
  required Iterable<LiveCandidate> runs,
  required String runId,
  required DateTime start,
  required DateTime startLocal,
  required EventNames names,
  required EffortHr hr,
}) {
  if (spec == null || !spec.isGoal) return null;
  return StartTarget.forSession(
    spec,
    runs: [
      for (final c in runs)
        if (c.input.runId != runId && c.input.date.isBefore(start.toUtc())) c,
    ],
    now: startLocal,
    names: names,
    hr: hr,
  );
}

/// The Home ESTIMATED TIMES card (design A10.4; PD2): rows, the source
/// line, and the empty or stale line when there is nothing current.
class HomeEstimates {
  const HomeEstimates._({
    this.rows = const [],
    this.sourceLines = const [],
    this.message,
  });

  static const String title = 'ESTIMATED TIMES';
  static const String emptyLine =
      'Run 3 km or more to see your estimated times.';

  /// Newer runs were easy efforts, so they did not move the times. [asOf] is
  /// the run the times come from.
  static String easyStaleLine(DateTime asOf, DateTime now) {
    final days = now.difference(asOf).inDays;
    final age = days < 7
        ? 'in the last week'
        : days < 14
        ? '1 week ago'
        : FitnessHero.ageText(asOf, now);
    return 'Easy runs do not count. Run 3 km or more at a steady effort to '
        'refresh your estimated times. The last one was $age.';
  }

  /// Nothing counted, and no run can fairly be called easy (no HR, or a
  /// pause or gap the note explains).
  static const String hardEmptyLine =
      'Run 3 km or more in the last 6 weeks to see your estimated times.';

  /// Every run so far was an easy effort (the VO2 effort gate).
  static const String easyEmptyLine =
      'Easy runs do not count. Run 3 km or more at a steady effort to see '
      'your estimated times.';

  final List<HomeEstimateRow> rows;

  /// "From your 5K on Sat 12 Sep · in cool conditions"; one line per
  /// distinct source (usually one).
  final List<String> sourceLines;

  /// The empty or stale line, instead of rows.
  final String? message;

  static HomeEstimates of(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    required EventNames names,
    required EffortHr hr,
    bool includeEvent = false,
    Units units = Units.km,
  }) {
    final note = EffortNote.latest(runs, now: now, units: units);
    final inputs = FitnessHero.qualifyingInputs(runs, hr: hr);
    final predictor = Predictor(names: names);
    var all = predictor.predictAll(
      inputs,
      now: now,
      includeParkrun: includeEvent,
    );
    // No hard effort in the window: the runner's own recent runs, as run
    // (11-Dec: estimates come from recent runs, not an old reading). An
    // easy-by-HR jog never counts; the reading is the last resort.
    var basis = HomeEstimateBasis.hardEffort;
    if (all.isEmpty) {
      basis = HomeEstimateBasis.asRun;
      all = predictor.predictAll(
        StartTarget.realInputs(runs, now: now, hr: hr),
        now: now,
        includeParkrun: includeEvent,
      );
    }
    if (all.isEmpty) {
      // Never blank once there has been a result: the latest reading, with
      // its age.
      final hero = FitnessHero.latest(runs, now: now, names: names, hr: hr);
      if (hero != null) {
        final rows = <HomeEstimateRow>[];
        for (final t in [
          PredictionTarget.k5,
          PredictionTarget.k10,
          if (includeEvent) PredictionTarget.parkrun,
        ]) {
          final seconds = hero.raceSeconds(t.metres);
          if (seconds == null) continue;
          final time = Prediction.clock(seconds);
          rows.add(
            HomeEstimateRow(
              label: t == PredictionTarget.parkrun
                  ? 'Your ${names.parkrun}'
                  : t.labelFor(names),
              time: time,
              semantics: 'Estimated ${t.labelFor(names)} $time',
              basis: HomeEstimateBasis.carried,
            ),
          );
        }
        if (rows.isNotEmpty) {
          // The latest reading is the newest that counted, so anything run
          // after it was left out by the effort gate.
          final easyIds = FitnessHero.easyRunIds(runs, now: now, hr: hr);
          final easyAfter = predictionInputsOf(runs.where(FitnessHero.setsVo2))
              .any(
                (i) =>
                    easyIds.contains(i.runId) &&
                    i.distanceM >= Predictor.minInputM &&
                    i.date.isAfter(hero.asOf),
              );
          return HomeEstimates._(
            rows: rows,
            sourceLines: [
              'From your ${hero.carriedFrom(now)}',
              if (easyAfter) easyStaleLine(hero.asOf, now),
              if (note != null && note.date.isAfter(hero.asOf)) '${note.line}.',
            ],
          );
        }
      }
      // Runs that only the effort gate left out say so, not "run 3 km".
      final long = [
        for (final i in predictionInputsOf(runs.where(FitnessHero.setsVo2)))
          if (i.distanceM >= Predictor.minInputM) i.runId,
      ];
      final easyIds = FitnessHero.easyRunIds(runs, now: now, hr: hr);
      final empty = long.isEmpty
          ? emptyLine
          : long.any(easyIds.contains)
          ? easyEmptyLine
          : hardEmptyLine;
      return HomeEstimates._(
        message: note == null ? empty : '${note.line}. $empty',
      );
    }
    final order = [
      PredictionTarget.k5,
      PredictionTarget.k10,
      PredictionTarget.parkrun,
    ];
    final rows = [
      for (final t in order)
        if (all[t] case final p?) HomeEstimateRow.of(p, names, basis: basis),
    ];
    final sources = <String>[];
    for (final t in order) {
      final p = all[t];
      if (p == null) continue;
      final s = homeSourceLine(p);
      if (!sources.contains(s)) sources.add(s);
    }
    // A newer run that did not count says why, under the source line.
    if (note != null &&
        all.values.every((p) => note.date.isAfter(p.source.date))) {
      sources.add('${note.line}.');
    }
    return HomeEstimates._(rows: rows, sourceLines: sources);
  }

  static const _days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  /// "From your 5K on Sat 12 Sep", plus " · flat, cool day" when the input
  /// was taken to true pace.
  static String homeSourceLine(Prediction p) {
    final d = p.source.date;
    final name = p.sourceName;
    final when = '${_days[d.weekday - 1]} ${d.day} ${_months[d.month - 1]}';
    return 'From your $name on $when'
        '${p.source.heatAdjusted ? ' · flat, cool day' : ''}';
  }
}

/// Where a Home estimate came from: two estimates are only comparable (a
/// change in fitness) when both have the same basis and different source
/// runs.
enum HomeEstimateBasis {
  /// The predictor, from a run in the window the effort gate counted hard.
  hardEffort,

  /// The predictor, from the runner's own recent runs as run (no hard run in
  /// the window). Times are still True Pace (the predictor's flat, cool
  /// time), as for [hardEffort].
  asRun,

  /// The latest fitness reading carried forward (nothing to predict from);
  /// never a change in fitness.
  carried,
}

/// One ESTIMATED TIMES row: "5K   24:30", read as "Estimated 5K 24:30",
/// with the band on tap.
class HomeEstimateRow {
  const HomeEstimateRow({
    required this.label,
    required this.time,
    required this.semantics,
    this.band,
    this.basis,
    this.sourceRunId,
  });

  factory HomeEstimateRow.of(
    Prediction p,
    EventNames names, {
    HomeEstimateBasis? basis,
  }) => HomeEstimateRow(
    label: p.target == PredictionTarget.parkrun
        ? 'Your ${names.parkrun}'
        : p.target.labelFor(names),
    time: Prediction.clock(p.seconds),
    semantics: p.headline,
    // Same distance as the source: the band is one time, so none.
    band: Prediction.clock(p.lowSeconds) == Prediction.clock(p.highSeconds)
        ? null
        : p.band,
    basis: basis,
    sourceRunId: p.source.runId,
  );

  final String label;
  final String time;

  /// "Estimated 5K 24:30".
  final String semantics;

  /// "24:10 to 24:55", or null when it rounds to one time (a 5K from a
  /// 5K).
  final String? band;

  /// How the time was found; null when the caller did not say.
  final HomeEstimateBasis? basis;

  /// The run the time was predicted from; null for a carried reading.
  final String? sourceRunId;
}
