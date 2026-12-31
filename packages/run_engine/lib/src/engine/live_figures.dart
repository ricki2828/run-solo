import '../model/run_file.dart';
import '../run_mode.dart';
import 'analysis.dart';
import 'best_efforts.dart';
import 'elevation.dart';
import 'cooper_projection.dart';
import 'effort_gate.dart';
import 'trace.dart';
import 'vo2_trend.dart';

/// A nudge the recorder spoke, from the journal's `cue_fired` lines (plan
/// §3.5, WARN-5): the engine blocks the same rule at the same km or rep on
/// the next run. Finalise copies them into the run file (`nudges_fired`).
class FiredNudge {
  const FiredNudge(this.rule, this.index);

  final String rule;

  /// The km (distance runs) or rep (intervals) it fired at.
  final int index;

  List<Object> toJson() => [rule, index];

  static FiredNudge fromJson(Object? j) {
    final l = j! as List;
    return FiredNudge(l[0] as String, l[1] as int);
  }
}

/// Per-run figures live compare races against (plan §3.1, BLOCK-2): stored
/// in the index next to the board data, used only live, never by boards or
/// verdicts.
class LiveFigures {
  const LiveFigures({
    this.repPacesSecPerKm = const [],
    this.cooperMinuteM = const [],
    this.kmHr = const [],
    this.wholeHr = const [],
    this.trendSplits = const [],
  });

  static const LiveFigures none = LiveFigures();

  /// Per work rep, in order: **untrimmed** lap distance ÷ lap moving time,
  /// s/km, the way native computes a rep live, not I3's trimmed headline.
  /// Lap edges are placed by interpolating the distance stream at the lap's
  /// time (never the stored lap distance, which runs before LV0 wrote one
  /// sample late; P2-a). A rep I3 marks unclean is null; live compare drops
  /// a prior with a null among reps 1..r.
  final List<double?> repPacesSecPerKm;

  /// Cooper: cumulative distance at each whole minute 1..12 of the test,
  /// from [CooperProjection.minuteDistances] (the one implementation the
  /// personal fade curve also uses). Always 12 values or empty: a paused,
  /// short or unusable test gives none (LC1 requires 12 points).
  final List<double> cooperMinuteM;

  /// Mean HR over each whole km from the Start press, aligned with
  /// [RunBestEfforts.fromStartSplitsMs] (same length; null for a km with no
  /// HR). Empty without from-start splits. For the HR-drift nudge (CR1).
  final List<double?> kmHr;

  /// Trail runs only: HR by km over the whole run, on whole km of distance
  /// (the remainder as a last span), each with its length on the run clock.
  /// A Trail run races no distance board, so it has no [kmHr] (that needs
  /// from-Start splits); the VO2 effort gate reads this instead. Empty
  /// without HR or for any other mode.
  final List<HrSpan> wholeHr;

  /// For the VO2 trend line: [Vo2Trend.keptSplits].
  final List<TrendSplit> trendSplits;

  static LiveFigures of(
    RunFile run,
    RunAnalysis a, {
    List<int> fromStartSplitsMs = const [],
  }) {
    if (a.indoor || a.noisy) return none;
    final trace = Trace(run.samples);
    return LiveFigures(
      repPacesSecPerKm: a.mode == RunMode.intervals && a.intervals != null
          ? [
              for (final r in a.intervals!.reps)
                r.clean ? _lapPace(run, trace, r.lap.t0Ms, r.lap.t1Ms) : null,
            ]
          : const [],
      cooperMinuteM: a.mode == RunMode.cooper
          ? CooperProjection.minuteDistances(run) ?? const []
          : const [],
      kmHr: run.hasHr
          ? [
              for (var k = 0; k < fromStartSplitsMs.length; k++)
                _kmHr(
                  trace,
                  k == 0 ? 0 : fromStartSplitsMs[k - 1],
                  fromStartSplitsMs[k],
                ),
            ]
          : const [],
      trendSplits: Vo2Trend.keptSplits(run),
      wholeHr: a.mode == RunMode.trail && run.hasHr
          ? wholeHrOf(run.samples, pauses: run.pauses)
          : const [],
    );
  }

  /// HR over each whole km of distance from the first sample, then the
  /// remainder; a km with HR on under half its samples is left out.
  static List<HrSpan> wholeHrOf(
    List<Sample> s, {
    List<Span> pauses = const [],
  }) {
    final trace = Trace(s);
    if (s.length < 2) return const [];
    final out = <HrSpan>[];
    var from = s.first.tMs;
    var k = 1;
    void close(int to) {
      if (to <= from) return;
      final hr = _kmHr(trace, from, to);
      // On moving time: a long stop cannot inflate the coverage.
      var paused = 0;
      for (final p in pauses) {
        final lo = p.t0Ms > from ? p.t0Ms : from;
        final hi = p.t1Ms < to ? p.t1Ms : to;
        if (hi > lo) paused += hi - lo;
      }
      if (hr != null && to - from - paused > 0) {
        out.add(HrSpan(hr, to - from - paused));
      }
      from = to;
    }

    for (var i = 1; i < s.length; i++) {
      if (s[i].distM < s.first.distM + k * 1000.0) continue;
      close(s[i].tMs);
      while (s[i].distM >= s.first.distM + k * 1000.0) {
        k++;
      }
    }
    close(s.last.tMs);
    return out;
  }

  /// Mean HR over one km, the rule native mirrors live (CR1, shared with
  /// rs-native-opus): the plain mean of the 1 Hz samples with `t` in
  /// `[aMs, bMs)` that carry HR, null when fewer than half of the samples
  /// in the km carry HR (a strap dropout says nothing about drift).
  static double? _kmHr(Trace trace, int aMs, int bMs) {
    var n = 0;
    var withHr = 0;
    var sum = 0.0;
    for (final s in trace.between(aMs, bMs)) {
      n++;
      if (s.hr == null) continue;
      withHr++;
      sum += s.hr!;
    }
    if (n == 0 || withHr * 2 < n) return null;
    return sum / withHr;
  }

  static double? _lapPace(RunFile run, Trace trace, int t0, int t1) {
    final metres = trace.distAt(t1) - trace.distAt(t0);
    var paused = 0;
    for (final p in run.pauses) {
      final lo = p.t0Ms > t0 ? p.t0Ms : t0;
      final hi = p.t1Ms < t1 ? p.t1Ms : t1;
      if (hi > lo) paused += hi - lo;
    }
    final seconds = (t1 - t0 - paused) / 1000;
    if (metres <= 0 || seconds <= 0) return null;
    return seconds / metres * 1000;
  }

  Map<String, Object?> toJson() => {
    'rep_paces_s_per_km': [
      for (final p in repPacesSecPerKm)
        p == null ? null : double.parse(p.toStringAsFixed(2)),
    ],
    'cooper_minute_m': [
      for (final m in cooperMinuteM) double.parse(m.toStringAsFixed(1)),
    ],
    'km_hr': [
      for (final h in kmHr)
        h == null ? null : double.parse(h.toStringAsFixed(1)),
    ],
    if (wholeHr.isNotEmpty)
      'whole_hr': [
        for (final h in wholeHr) [double.parse(h.hr.toStringAsFixed(1)), h.ms],
      ],
    if (trendSplits.isNotEmpty)
      'trend_km': [for (final s in trendSplits) s.toJson()],
  };

  factory LiveFigures.fromJson(Map<String, Object?> j) => LiveFigures(
    repPacesSecPerKm: [
      for (final p in (j['rep_paces_s_per_km'] as List? ?? const []))
        (p as num?)?.toDouble(),
    ],
    cooperMinuteM: [
      for (final m in (j['cooper_minute_m'] as List? ?? const []))
        (m as num).toDouble(),
    ],
    kmHr: [
      for (final h in (j['km_hr'] as List? ?? const []))
        (h as num?)?.toDouble(),
    ],
    trendSplits: [
      for (final k in (j['trend_km'] as List? ?? const []))
        TrendSplit.fromJson(k),
    ],
    wholeHr: [
      for (final h in (j['whole_hr'] as List? ?? const []))
        HrSpan(((h as List)[0] as num).toDouble(), (h[1] as num).toInt()),
    ],
  );
}

/// Everything Phase 4 derives per run for the index (plan §3.1 data model):
/// best efforts and from-start splits, live figures and the nudges the run
/// fired. Rebuilt with the entry; an `engineVersion` bump rebuilds it.
class RunDerived {
  const RunDerived({
    required this.bestEfforts,
    this.live = LiveFigures.none,
    this.nudgesFired = const [],
    this.version = currentVersion,
  });

  /// Bumped whenever the derived data gains something history needs (the
  /// index keeps derived data across rebuilds, W5b, so without a bump no
  /// past run would ever reach a new board). Stores refill any entry built
  /// at an older version, in the background, once.
  /// - 1: anything written without a version (LB1/LB2, and CR1's per-km
  ///   HR from #56, which merged before versioning existed).
  /// - 2: reserved (never written; G1 took 3 after #56 merged first).
  /// - 3: GOAL boards (§G): half, marathon, 30/60 min distance, from-Start
  ///   to 42 km; with CR1's `kmHr`.
  /// - 4: PD2, the whole-run prediction input (`RunBestEfforts.wholeRun*`).
  /// - 5: continuous 5K/10K windows from INT runs without detected reps;
  ///   rebuild old runs so MID can see valid evidence from those traces.
  /// - 6: True Pace: every best effort carries the hills factor of its
  ///   window, so boards rank hills and heat taken out; rebuild old runs.
  /// - 7: a 5K/10K goal run bridges a short pause or gap, Trail runs keep
  ///   their 5K/10K windows for MID, and a run that went far enough but has
  ///   no 5K/10K carries `RunBestEfforts.miss`; rebuild old runs.
  /// - 8: a GPS dropout of up to a minute no longer cuts the 5K/10K/half/
  ///   marathon windows (bridged, see `BestEffortFinder.maxBridgedGpsGapMs`),
  ///   and a dropout miss says how long the GPS was gone; rebuild old runs so
  ///   MID and Estimated Times credit them.
  /// - 9: a best effort carries `gpsGapMs`, the GPS dropout time it bridged
  ///   (Counted runs list); rebuild old runs so they show the note.
  /// - 10: the from-start splits the live compare races bridge a short GPS
  ///   dropout like the 5K/10K windows do, so a best run that held one is a
  ///   usable base; rebuild old runs.
  /// - 11: a Trail run keeps its HR by km (`LiveFigures.wholeHr`) for the
  ///   VO2 effort gate; rebuild old runs.
  /// - 12: a road run keeps its km with HR (`LiveFigures.trendSplits`) for
  ///   the VO2 trend line; rebuild old runs.
  /// - 13: a clean whole run within 0.5% under 5 km counts as a 5K
  ///   (pro-rated to 5000 m; phone GPS under-reads); rebuild old runs so
  ///   the 5K board and MID credit them.
  /// - 14: a 5K/10K goal run with a short GPS dropout both at the start and
  ///   across the goal mark counts, Start to the first fix past the goal;
  ///   rebuild old runs so the 5K board has them.
  static const int currentVersion = 14;

  /// The version this data was built at; JSON without one is 1.
  final int version;

  bool get isCurrent => version >= currentVersion;

  final RunBestEfforts bestEfforts;
  final LiveFigures live;
  final List<FiredNudge> nudgesFired;

  static RunDerived of(
    RunFile run,
    RunAnalysis a, {
    List<FiredNudge>? nudgesFired,
    BestEffortFinder finder = const BestEffortFinder(),
  }) {
    final efforts = finder.find(run, a).withGradeFactors(RunElevation.of(run));
    return RunDerived(
      bestEfforts: efforts,
      live: LiveFigures.of(
        run,
        a,
        fromStartSplitsMs: efforts.fromStartSplitsMs,
      ),
      // The run file's spoken nudges (finalise copies them from the journal).
      nudgesFired: nudgesFired ?? run.nudgesFired,
    );
  }

  Map<String, Object?> toJson() => {
    'v': version,
    'best_efforts': bestEfforts.toJson(),
    'live': live.toJson(),
    'nudges_fired': [for (final n in nudgesFired) n.toJson()],
  };

  factory RunDerived.fromJson(Map<String, Object?> j) => RunDerived(
    version: (j['v'] as int?) ?? 1,
    bestEfforts: RunBestEfforts.fromJson(
      j['best_efforts']! as Map<String, Object?>,
    ),
    live: LiveFigures.fromJson(
      (j['live'] as Map<String, Object?>?) ?? const {},
    ),
    nudgesFired: [
      for (final n in (j['nudges_fired'] as List? ?? const []))
        FiredNudge.fromJson(n),
    ],
  );
}
