import 'dart:math' as math;

import '../import/run_bundle.dart';
import '../model/run_file.dart';
import '../model/session_spec.dart';
import '../model/sidecar.dart';
import '../run_mode.dart';
import 'analysis.dart';
import 'effort_gate.dart';
import 'elevation.dart';
import 'fitness_hero.dart';
import 'leaderboards.dart';
import 'live_figures.dart';
import 'live_plan.dart';
import 'metrics.dart';
import 'run_identity.dart';
import 'run_times.dart';
import 'run_zone.dart';
import 'trace.dart';
import 'trail_verdict.dart';
import 'true_pace.dart';

/// Is VO2 getting better or worse, read from ordinary runs? At the same heart
/// rate, faster = fitter. A line under the VO2 number (3-Dec design) and the
/// backtest read it; it never changes the VO2 figure.

/// One whole km as the index keeps it: mean heart rate, time and the hills
/// factor. The max HR band and the heat are applied when read.
class TrendSplit {
  const TrendSplit(this.hr, this.seconds, [this.gradeFactor]);

  final double hr;
  final double seconds;

  /// Null without barometer elevation.
  final double? gradeFactor;

  List<num?> toJson() => [
    double.parse(hr.toStringAsFixed(1)),
    double.parse(seconds.toStringAsFixed(1)),
    gradeFactor == null ? null : double.parse(gradeFactor!.toStringAsFixed(4)),
  ];

  factory TrendSplit.fromJson(Object? j) {
    final l = j! as List;
    return TrendSplit(
      (l[0] as num).toDouble(),
      (l[1] as num).toDouble(),
      (l[2] as num?)?.toDouble(),
    );
  }
}

/// One eligible km: mean heart rate and true-pace speed (hills and heat out).
class TrendKm {
  const TrendKm(this.hr, this.speedMps);

  final double hr;
  final double speedMps;
}

/// One run's eligible km.
class TrendRun {
  const TrendRun(this.date, this.kms);

  /// The run's local start.
  final DateTime date;
  final List<TrendKm> kms;
}

enum TrendVerdict { up, down, steady, notEnough }

/// The change between a baseline and a recent set of runs.
class TrendResult {
  const TrendResult({
    required this.baseRuns,
    required this.baseKm,
    required this.recentRuns,
    required this.recentKm,
    required this.verdict,
    this.change,
    this.low,
    this.high,
    this.reason,
    this.slowerWithHr = false,
    this.hrOverlap,
  });

  final int baseRuns;
  final int baseKm;
  final int recentRuns;
  final int recentKm;
  final TrendVerdict verdict;

  /// VO2 points, recent against baseline (+ = fitter), with its 80% range.
  final double? change;
  final double? low;
  final double? high;

  /// Why there is no reading.
  final String? reason;

  /// The fit found pace getting slower as heart rate rose (drift, heat): the
  /// reading deserves less trust.
  final bool slowerWithHr;

  /// How many beats the two periods' heart rate ranges share; null without a
  /// reading. Under [Vo2Trend.thinOverlapBpm] the fit leans on its slope.
  final double? hrOverlap;
}

/// The comparison itself. Thresholds are judgement calls, untested on real
/// data.
abstract final class Vo2Trend {
  static const int periodDays = 42;
  static const int minRuns = 4;
  static const int minKm = 15;

  /// A change smaller than this is noise, whatever its range says.
  static const double minChange = 1.5;
  static const double thinOverlapBpm = 10;
  static const int resamples = 2000;

  /// Eligible km sit in this band of max HR.
  static const double hrFrom = 0.65;
  static const double hrTo = 0.85;
  static const int minRunMs = 20 * 60 * 1000;

  /// [vo2] is the last measured figure. Fits speed against heart rate with
  /// one shared slope and one level per period; the change is the difference
  /// in running cost between the levels at the mean heart rate. The range resamples whole runs (km of
  /// one run share a day's heat, sleep and strap). [seed] keeps it the same
  /// on every call.
  static TrendResult compare(
    List<TrendRun> base,
    List<TrendRun> recent, {
    required double vo2,
    int seed = 1,
  }) {
    int count(List<TrendRun> runs) => runs.fold(0, (n, r) => n + r.kms.length);
    final baseKm = count(base), recentKm = count(recent);
    TrendResult none(String reason) => TrendResult(
      baseRuns: base.length,
      baseKm: baseKm,
      recentRuns: recent.length,
      recentKm: recentKm,
      verdict: TrendVerdict.notEnough,
      reason: reason,
    );
    final short = [
      if (base.length < minRuns || baseKm < minKm) 'the baseline',
      if (recent.length < minRuns || recentKm < minKm) 'the recent period',
    ];
    if (short.isNotEmpty) {
      return none(
        'needs $minRuns runs and $minKm eligible km in ${short.join(' and ')}',
      );
    }
    final b = [for (final r in base) ...r.kms];
    final r = [for (final run in recent) ...run.kms];
    double lowest(List<TrendKm> k) => k.map((e) => e.hr).reduce(math.min);
    double highest(List<TrendKm> k) => k.map((e) => e.hr).reduce(math.max);
    final overlap =
        math.min(highest(b), highest(r)) - math.max(lowest(b), lowest(r));
    if (overlap < 0) {
      return none('the two periods share no heart rate range');
    }
    var sum = 0.0;
    for (final k in [...b, ...r]) {
      sum += k.hr;
    }
    final atHr = sum / (b.length + r.length);
    final fit = _fit(b, r, atHr);
    if (fit == null) return none('the heart rates do not allow a fit');
    final rng = math.Random(seed);
    List<TrendKm> draw(List<TrendRun> runs) => [
      for (var i = 0; i < runs.length; i++)
        ...runs[rng.nextInt(runs.length)].kms,
    ];
    final changes = <double>[];
    for (var i = 0; i < resamples; i++) {
      final f = _fit(draw(base), draw(recent), atHr);
      if (f != null) changes.add(f.$1 * vo2);
    }
    if (changes.isEmpty) return none('the heart rates do not allow a fit');
    changes.sort();
    final low = changes[(0.1 * (changes.length - 1)).floor()];
    final high = changes[(0.9 * (changes.length - 1)).ceil()];
    final change = fit.$1 * vo2;
    return TrendResult(
      baseRuns: base.length,
      baseKm: baseKm,
      recentRuns: recent.length,
      recentKm: recentKm,
      change: change,
      low: low,
      high: high,
      slowerWithHr: fit.$2 < 0,
      hrOverlap: overlap,
      verdict: low > 0 && change >= minChange
          ? TrendVerdict.up
          : high < 0 && change <= -minChange
          ? TrendVerdict.down
          : TrendVerdict.steady,
    );
  }

  /// The oxygen cost of running at [mps] (Daniels-Gilbert, ml/kg/min).
  static double cost(double mps) {
    final v = 60 * mps;
    return -4.60 + 0.182258 * v + 0.000104 * v * v;
  }

  /// (fractional change in running cost at [atHr], shared slope), or null.
  static (double, double)? _fit(
    List<TrendKm> base,
    List<TrendKm> recent,
    double atHr,
  ) {
    var sxx = 0.0, sxy = 0.0;
    (double, double) centre(List<TrendKm> kms) {
      var h = 0.0, v = 0.0;
      for (final k in kms) {
        h += k.hr;
        v += k.speedMps;
      }
      h /= kms.length;
      v /= kms.length;
      for (final k in kms) {
        sxx += (k.hr - h) * (k.hr - h);
        sxy += (k.hr - h) * (k.speedMps - v);
      }
      return (h, v);
    }

    final (bh, bv) = centre(base);
    final (rh, rv) = centre(recent);
    if (sxx <= 0) return null;
    final slope = sxy / sxx;
    final was = bv + slope * (atHr - bh);
    final now = rv + slope * (atHr - rh);
    if (was <= 0 || cost(was) <= 0) return null;
    return (cost(now) / cost(was) - 1, slope);
  }

  /// The run's whole km from km 2 (warm-up off) with heart rate and no
  /// pause or gap. [goal] is a goal run's one step: km past it are cool-down
  /// and left out.
  static List<TrendSplit> splits(RunFile run, {SessionStep? goal}) {
    final s = run.samples;
    if (s.length < 2) return const [];
    final trace = Trace(s);
    final elevation = RunElevation.of(run);
    final from = s.first.distM;
    final marks = <int>[];
    var i = 1;
    for (var k = 1; from + k * 1000.0 <= s.last.distM; k++) {
      final target = from + k * 1000.0;
      while (s[i].distM < target) {
        i++;
      }
      final a = s[i - 1], b = s[i];
      final f = b.distM > a.distM
          ? (target - a.distM) / (b.distM - a.distM)
          : 1.0;
      marks.add((a.tMs + (b.tMs - a.tMs) * f).round());
    }
    final stops = [...run.pauses, ...run.gaps];
    final endMs = goal?.target == TargetKind.time ? goal!.value * 1000 : null;
    final wholeKm = goal?.target == TargetKind.distance
        ? goal!.value ~/ 1000
        : null;
    final out = <TrendSplit>[];
    for (var k = 1; k < marks.length; k++) {
      final t0 = marks[k - 1], t1 = marks[k];
      // marks[k] ends km k + 1.
      if (wholeKm != null && k + 1 > wholeKm) break;
      if (endMs != null && t1 > endMs) break;
      if (t1 <= t0 || stops.any((p) => p.t0Ms < t1 && p.t1Ms > t0)) continue;
      var n = 0, withHr = 0, sum = 0;
      for (final x in trace.between(t0, t1)) {
        n++;
        final hr = x.hr;
        if (hr == null) continue;
        withHr++;
        sum += hr;
      }
      if (n == 0 || withHr * 2 < n) continue;
      out.add(
        TrendSplit(
          sum / withHr,
          (t1 - t0) / 1000,
          elevation?.gradeFactorBetweenMs(t0, t1),
        ),
      );
    }
    return out;
  }

  /// The recorded goal's one step, null for any other run. Read from the
  /// file, so a goal run later re-tagged as Free still stops at its goal.
  /// (A file cannot hold a session on a run recorded as Free.)
  static SessionStep? goalStep(RunFile run) {
    final s = run.session;
    return s != null && s.isGoal && s.workSteps.length == 1
        ? s.workSteps.single
        : null;
  }

  /// What the index keeps for a run: its [splits] when it is an outdoor run
  /// of 20 minutes or more with heart rate. Which run types count is decided
  /// on read, because a run can be re-tagged. The caller leaves out runs with
  /// weak GPS.
  static List<TrendSplit> keptSplits(RunFile run) =>
      run.onTreadmill || !run.hasHr || RunTimes.movingMs(run) < minRunMs
      ? const []
      : splits(run, goal: goalStep(run));

  /// The splits at [hrFrom] to [hrTo] of [maxHr], at true pace.
  static List<TrendKm> band(
    List<TrendSplit> splits, {
    required double maxHr,
    double? slowdown,
  }) => [
    for (final s in splits)
      if (s.hr >= hrFrom * maxHr && s.hr <= hrTo * maxHr)
        TrendKm(
          s.hr,
          1000 /
              TruePace.factors(
                gradeFactor: s.gradeFactor,
                slowdown: slowdown,
              ).applyForScore(s.seconds),
        ),
  ];

  static List<TrendKm> eligibleKm(
    RunFile run, {
    required double maxHr,
    double? slowdown,
    SessionStep? goal,
  }) => band(
    splits(run, goal: goal),
    maxHr: maxHr,
    slowdown: slowdown,
  );

  /// A candidate's eligible km, or null: free and goal road runs only.
  static TrendRun? runOf(LiveCandidate c, {required double maxHr}) {
    final i = c.input;
    final road =
        i.mode == RunMode.free ||
        (i.mode == RunMode.intervals &&
            ComparisonKey.isGoal(i.comparisonKey ?? ''));
    if (!road || i.onBelt) return null;
    final kms = band(
      c.derived.live.trendSplits,
      maxHr: maxHr,
      slowdown: i.heatFraction,
    );
    return kms.isEmpty
        ? null
        : TrendRun(RunIdentity.localStart(i.date, i.utcOffsetMin), kms);
  }

  /// The last [periodDays] up to and including [date] against the
  /// [periodDays] before.
  static TrendResult rolling(
    List<TrendRun> eligible, {
    required DateTime date,
    required double vo2,
  }) {
    const period = Duration(days: periodDays);
    final mid = date.subtract(period);
    return compare(
      between(eligible, mid.subtract(period), mid),
      between(eligible, mid, date.add(const Duration(seconds: 1))),
      vo2: vo2,
    );
  }

  static List<TrendRun> between(
    List<TrendRun> runs,
    DateTime from,
    DateTime to,
  ) => [
    for (final r in runs)
      if (!r.date.isBefore(from) && r.date.isBefore(to)) r,
  ];

  /// The trend as of [now] from the index, or null: no usable max HR, no
  /// measured VO2, or a run in the two periods whose derived data is still
  /// from an older build (a half-rebuilt index would mislead).
  static TrendResult? latest(
    Iterable<LiveCandidate> runs, {
    required DateTime now,
    required EffortHr hr,
  }) {
    if (!hr.usable) return null;
    final from = now.subtract(const Duration(days: 2 * periodDays));
    if (runs.any(
      (c) =>
          RunIdentity.localStart(
            c.input.date,
            c.input.utcOffsetMin,
          ).isAfter(from) &&
          !c.derived.isCurrent,
    )) {
      return null;
    }
    final hero = FitnessHero.latest(runs, now: now, hr: hr);
    if (hero == null) return null;
    return rolling(
      [for (final c in runs) ?runOf(c, maxHr: hr.maxHr!)],
      date: now,
      vo2: hero.vo2,
    );
  }

  /// The line under the VO2 number, or null: too little data, or a reading
  /// to be wary of (thin heart rate overlap, pace falling as HR rose).
  static String? line(TrendResult? r) {
    final change = r?.change;
    if (r == null || change == null || r.verdict == TrendVerdict.notEnough) {
      return null;
    }
    if (r.slowerWithHr || (r.hrOverlap ?? 0) < thinOverlapBpm) return null;
    final said = switch (r.verdict) {
      TrendVerdict.up => 'up about ${change.abs().round()}',
      TrendVerdict.down => 'down about ${change.abs().round()}',
      TrendVerdict.steady || TrendVerdict.notEnough => 'no change',
    };
    return 'Your steady runs suggest $said in the last 6 weeks.';
  }
}

/// What the trend would have said on one date.
class TrendWeek {
  const TrendWeek({
    required this.date,
    this.vo2,
    this.source,
    this.baseFrom,
    this.baseTo,
    this.recentFrom,
    this.result,
    this.rolling,
  });

  final DateTime date;

  /// The last test or hard effort on [date]; null before the first.
  final double? vo2;

  /// "Cooper test", "5K".
  final String? source;
  final DateTime? baseFrom;
  final DateTime? baseTo;

  /// Never before [baseTo]: a run is in one period only.
  final DateTime? recentFrom;

  /// Since the last test or hard effort. Null while the recent period has not
  /// started.
  final TrendResult? result;

  /// The other mode: the last 42 days against the 42 before, whatever the
  /// hard efforts. Null only before the first test or hard effort (the points
  /// need a measured VO2).
  final TrendResult? rolling;
}

/// The weekly replay over an exported history.
class Vo2Backtest {
  const Vo2Backtest._({
    required this.weeks,
    required this.runs,
    required this.used,
    required this.leftOut,
    required this.maxHr,
  });

  /// Oldest first, the last one dated "now".
  final List<TrendWeek> weeks;

  /// Runs read, and those with at least one eligible km.
  final int runs;
  final int used;

  /// Why the others gave nothing, with how many.
  final Map<String, int> leftOut;
  final double maxHr;

  static Vo2Backtest of(
    Iterable<RunBundle> bundles, {
    required int maxHr,
    required DateTime now,
  }) {
    final byId = {for (final b in bundles) b.id: b};
    final ordered = byId.values.toList()
      ..sort((a, b) => a.run.start.compareTo(b.run.start));
    const engine = RunEngine();
    final profile = UserProfile(maxHr: maxHr);
    final hr = EffortHr(maxHr.toDouble());
    final candidates = <LiveCandidate>[];
    final eligible = <TrendRun>[];
    final leftOut = <String, int>{};
    void skip(String why) => leftOut[why] = (leftOut[why] ?? 0) + 1;
    for (final bundle in ordered) {
      final run = bundle.run;
      final sidecar = bundle.sidecar ?? RunSidecar(runId: run.id);
      final a = engine.analyze(
        run,
        sidecar: sidecar,
        profile: profile,
        now: run.end.toUtc(),
      );
      final offset = RunZone.resolve(
        run,
        zoneId: sidecar.zoneId,
        stampedOffsetMin: sidecar.utcOffsetMin,
      )?.offsetMin;
      candidates.add(
        _candidate(run, a, offset, eased: sidecar.goalTarget?.eased ?? false),
      );
      if (run.onTreadmill) {
        skip('treadmill');
      } else if (a.mode != RunMode.free && !_isGoal(a)) {
        // A goal run is continuous running, stored under the intervals mode.
        skip('not a free or goal road run (${a.mode.name})');
      } else if (a.indoor || a.noisy) {
        skip('GPS too weak');
      } else if (RunTimes.movingMs(run) < Vo2Trend.minRunMs) {
        skip('under 20 minutes');
      } else if (!run.hasHr) {
        skip('no heart rate');
      } else {
        final kms = Vo2Trend.eligibleKm(
          run,
          maxHr: maxHr.toDouble(),
          slowdown: a.weather?.heat?.fraction,
          goal: Vo2Trend.goalStep(run),
        );
        if (kms.isEmpty) {
          skip('no km at 65-85% of max HR after the first');
        } else {
          final local = RunIdentity.localStart(run.start, offset);
          eligible.add(TrendRun(local, kms));
        }
      }
    }
    final dates = <DateTime>[];
    if (ordered.isNotEmpty) {
      final first = ordered.first.run.start;
      for (
        var d = now;
        d.isAfter(first);
        d = d.subtract(const Duration(days: 7))
      ) {
        dates.add(d);
      }
    }
    return Vo2Backtest._(
      weeks: [
        for (final d in dates.reversed) _week(d, candidates, eligible, hr),
      ],
      runs: ordered.length,
      used: eligible.length,
      leftOut: leftOut,
      maxHr: maxHr.toDouble(),
    );
  }

  static bool _isGoal(RunAnalysis a) =>
      a.mode == RunMode.intervals &&
      a.session?.isGoal == true &&
      a.session!.workSteps.length == 1;

  static TrendWeek _week(
    DateTime date,
    List<LiveCandidate> candidates,
    List<TrendRun> eligible,
    EffortHr hr,
  ) {
    final hero = FitnessHero.latest(
      [
        for (final c in candidates)
          if (!RunIdentity.localStart(
            c.input.date,
            c.input.utcOffsetMin,
          ).isAfter(date))
            c,
      ],
      now: date,
      hr: hr,
    );
    if (hero == null) return TrendWeek(date: date);
    const period = Duration(days: Vo2Trend.periodDays);
    final baseFrom = hero.asOf;
    final baseTo = baseFrom.add(period);
    final back = date.subtract(period);
    final recentFrom = back.isAfter(baseTo) ? back : baseTo;
    List<TrendRun> between(DateTime from, DateTime to) =>
        Vo2Trend.between(eligible, from, to);
    // Both modes count a run up to and including [date].
    final end = date.add(const Duration(seconds: 1));
    return TrendWeek(
      date: date,
      rolling: Vo2Trend.rolling(eligible, date: date, vo2: hero.vo2),
      vo2: hero.vo2,
      source: hero.sourceLabel,
      baseFrom: baseFrom,
      baseTo: baseTo.isBefore(date) ? baseTo : date,
      recentFrom: recentFrom.isBefore(date) ? recentFrom : null,
      result: recentFrom.isBefore(date)
          ? Vo2Trend.compare(
              between(baseFrom, baseTo),
              between(recentFrom, end),
              vo2: hero.vo2,
            )
          : null,
    );
  }

  /// What the app's index would hold for this run, as far as the effort gate
  /// reads it.
  static LiveCandidate _candidate(
    RunFile run,
    RunAnalysis a,
    int? offsetMin, {
    bool eased = false,
  }) {
    final derived = RunDerived.of(run, a);
    final cooper = a.cooper;
    final test = cooper != null && cooper.valid && !cooper.onTreadmill
        ? cooper
        : null;
    final trailMs = a.mode == RunMode.trail
        ? TrailScore.movingMs(
            distanceM: run.distanceM,
            movingMs: RunTimes.movingMs(run),
            elevSrc: run.elevSrc,
          )
        : null;
    return LiveCandidate(
      BoardInput(
        runId: run.id,
        date: run.start,
        utcOffsetMin: offsetMin,
        mode: a.mode,
        comparisonKey: a.comparisonKey,
        efforts: derived.bestEfforts.efforts,
        distances: derived.bestEfforts.distances,
        cooperVo2: test?.estimate?.vo2,
        cooperVo2Adj: test?.vo2Adjusted,
        heatFraction: a.weather?.heat?.fraction,
        gradeFactor: a.truePace?.factors.grade ?? 1,
        trailDistanceM: trailMs == null ? null : run.distanceM,
        trailMovingMs: trailMs,
        runDistanceM: run.distanceM,
        onBelt: run.onTreadmill,
        goalEased: eased,
      ),
      derived,
    );
  }

  static const _months = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', //
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  static String _day(DateTime d) => '${d.day} ${_months[d.month - 1]}';

  static String _signed(double v) {
    final n = v.round();
    return n > 0 ? '+$n' : '$n';
  }

  static String _points(double v) {
    final n = v.abs().round();
    return '$n ${n == 1 ? 'point' : 'points'}';
  }

  static const int _column = 30;

  static String _row(String label, String since, String rolling) =>
      '  ${label.padRight(10)}${since.padRight(_column)}| $rolling';

  static String _period(DateTime from, DateTime to, int runs, int km) =>
      '${_day(from)}-${_day(to)}, ${runs}r ${km}km';

  static String _change(TrendResult? r) {
    final change = r?.change;
    return change == null
        ? '-'
        : '${_signed(change)} (${_signed(r!.low!)} to ${_signed(r.high!)})';
  }

  static String _said(TrendResult? r) => switch (r?.verdict) {
    TrendVerdict.up => 'up about ${_points(r!.change!)}',
    TrendVerdict.down => 'down about ${_points(r!.change!)}',
    TrendVerdict.steady => 'holding steady',
    TrendVerdict.notEnough || null => 'nothing to say',
  };

  /// The plain-text report, both modes side by side: whole numbers only.
  String report() {
    final out = StringBuffer()
      ..writeln('VO2 trend backtest (max HR ${maxHr.round()})')
      ..writeln('Runs read: $runs. Runs with eligible km: $used.')
      ..writeln('A = since the last test or hard effort.')
      ..writeln('B = the last 42 days against the 42 before.')
      ..writeln('Change is VO2 points with its 80% range.');
    for (final e in leftOut.entries) {
      out.writeln('  left out, ${e.key}: ${e.value}');
    }
    const period = Duration(days: Vo2Trend.periodDays);
    for (final w in weeks) {
      out
        ..writeln()
        ..writeln('Week to ${_day(w.date)} ${w.date.year}');
      final vo2 = w.vo2;
      if (vo2 == null) {
        out.writeln('  Nothing to say: no test or hard effort yet.');
        continue;
      }
      out.writeln(
        '  Last measured: VO2 ${vo2.round()}, ${w.source} on '
        '${_day(w.baseFrom!)}',
      );
      final a = w.result, b = w.rolling!;
      final mid = w.date.subtract(period);
      out
        ..writeln(_row('', 'A', 'B'))
        ..writeln(
          _row(
            'Baseline',
            a == null
                ? '${_day(w.baseFrom!)}-${_day(w.baseTo!)}'
                : _period(w.baseFrom!, w.baseTo!, a.baseRuns, a.baseKm),
            _period(mid.subtract(period), mid, b.baseRuns, b.baseKm),
          ),
        )
        ..writeln(
          _row(
            'Recent',
            a == null
                ? 'not started'
                : _period(w.recentFrom!, w.date, a.recentRuns, a.recentKm),
            _period(mid, w.date, b.recentRuns, b.recentKm),
          ),
        )
        ..writeln(_row('Change', _change(a), _change(b)))
        ..writeln(_row('Verdict', _said(a), _said(b)));
      final whyA = a == null
          ? 'still inside the ${Vo2Trend.periodDays} days of that baseline'
          : a.reason;
      if (whyA != null) out.writeln('  A: $whyA.');
      if (b.reason != null) out.writeln('  B: ${b.reason}.');
      for (final (name, r) in [('A', a), ('B', b)]) {
        final overlap = r?.hrOverlap;
        if (overlap != null && overlap < Vo2Trend.thinOverlapBpm) {
          out.writeln(
            '  $name caution: the periods share only ${overlap.round()} bpm '
            'of heart rate range.',
          );
        }
        if (r != null && r.slowerWithHr) {
          out.writeln(
            '  $name caution: pace got slower as heart rate rose in these km.',
          );
        }
      }
    }
    return out.toString();
  }
}
