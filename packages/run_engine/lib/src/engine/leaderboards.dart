import 'dart:math' as math;

import '../model/run_file.dart';
import '../model/session_spec.dart';
import '../model/sidecar.dart' show ParkrunInfo;
import '../run_mode.dart';
import 'best_efforts.dart';
import 'format.dart';
import 'goal.dart';
import 'true_pace.dart';

/// What a board fold needs to know about one run (Phase 4 plan §3.1, LB2).
/// Built by the app from its index entry; the engine never reads files.
class BoardInput {
  const BoardInput({
    required this.runId,
    required this.date,
    this.utcOffsetMin,
    required this.mode,
    this.comparisonKey,
    this.efforts = const {},
    this.distances = const {},
    this.goal,
    this.goalBoardKey,
    this.headlineSecPerKm,
    this.verdictGrade = false,
    this.officialTimeMs,
    this.cooperVo2,
    this.cooperVo2Adj,
    this.heatFraction,
    this.gradeFactor = 1,
    this.headlineGradeFactor = 1,
    this.trailDistanceM,
    this.trailMovingMs,
    this.runDistanceM = 0,
    this.runElapsedMs = 0,
    this.eventClockMs = 0,
    this.onBelt = false,
    this.goalEased = false,
    this.eventTagged = false,
  });

  final String runId;
  final DateTime date;

  /// The runner tagged this finished run as the event (sidecar
  /// [ParkrunInfo.eventTagged]); it ranks on the 5K board like a run
  /// started as the event.
  final bool eventTagged;

  /// An event run: started as the event, or tagged as one afterwards.
  bool get isEvent =>
      eventTagged ||
      (comparisonKey != null && ComparisonKey.isParkrun(comparisonKey!));

  /// UTC offset where the run started (null: the phone's zone), for the
  /// run's own calendar date.
  final int? utcOffsetMin;
  final RunMode mode;
  final String? comparisonKey;
  final Map<BestEffortDistance, BestEffort> efforts;

  /// Most distance per time window (§G time boards).
  final Map<BestTimeWindow, BestDistance> distances;

  /// A GOAL run's result and the board it ranks on
  /// ([GoalCatalogue.boardKeyOf]); only a custom goal's own board is fed
  /// from here, standard goals ride their `be:*` windows.
  final GoalResult? goal;
  final String? goalBoardKey;

  /// I3's headline metric (avg work pace, s/km) for a structured session.
  final double? headlineSecPerKm;

  /// The session has a verdict-grade set (it may serve as a prior).
  final bool verdictGrade;

  /// K1's official parkrun time from the sidecar; wins over the GPS time.
  final int? officialTimeMs;

  /// A valid Cooper test's raw VO2 estimate, and its heat-adjusted twin.
  final double? cooperVo2;
  final double? cooperVo2Adj;

  /// Steady-effort heat slowdown (§18.5; 0.047 = 4.7%); null without
  /// weather or when too hot to adjust (no heat step, see [TruePace]).
  final double? heatFraction;

  /// The whole run's hills factor on pace and time ([TruePace]); 1 without
  /// barometer elevation. Best efforts carry their own
  /// ([BestEffort.gradeFactor]); this one serves whole-run figures (a 15K+
  /// run, a parkrun's official time, a custom goal).
  final double gradeFactor;

  /// The hills factor over a session's work reps ([headlineSecPerKm]).
  final double headlineGradeFactor;

  /// A Trail run's distance and moving time ([TrailScore.movingMs]) when it
  /// counts towards the AEROBIC and LONG lanes, scored at its True Pace
  /// ([factorsFor]); null for every other run and for a trail run too short
  /// or without barometer elevation. Its presence is also the gate for a
  /// Trail run's 5K/10K windows to count for MID and the 5K/10K estimate.
  /// Its 5K/10K windows also sit on the be:5000 / be:10000 boards, as any
  /// run's do.
  final double? trailDistanceM;
  final int? trailMovingMs;

  /// The run's recorded distance, for telling the runner why a long run did
  /// not count ([EffortNote]); 0 when unknown.
  final double runDistanceM;

  /// The run's whole elapsed time (Start press to stop); 0 when unknown. An
  /// event run whose GPS stopped just short of 5 km counts on the 5K board
  /// at this time ([Leaderboards.eventShortMinM]).
  final int runElapsedMs;

  /// The start-to-finish time of an event run of about 5 km whose trace has a
  /// break in it (`EventClock.brokenMs`); 0 otherwise. Pauses and gaps are in
  /// it, so it is never faster than the runner was.
  final int eventClockMs;

  /// Run on a treadmill: a free treadmill run, or a session on the belt.
  final bool onBelt;

  /// A goal run the runner eased off on: an easy run, never a fitness
  /// reading (VO2, Age Norms, the 5K/10K standing).
  final bool goalEased;

  /// True Pace factors for a stretch of this run with its own hills factor.
  TruePaceFactors factorsFor([double? grade]) => TruePace.factors(
    gradeFactor: grade ?? gradeFactor,
    slowdown: heatFraction,
  );
}

/// One run's value on one board.
class BoardRun {
  const BoardRun({
    required this.runId,
    required this.date,
    required this.metric,
    this.adjMetric,
    this.official = false,
    this.isEvent = false,
    this.byClock = false,
    this.officialMetric,
  });

  final String runId;
  final DateTime date;

  /// Seconds (time boards), s/km (interval boards) or VO2 (Cooper).
  final double metric;

  /// The True Pace twin (hills and heat taken out; equal to [metric] on a
  /// flat, cool run): what a board ranks and trends on, with [metric] (the
  /// actual value) shown beside it. Null only on a run with nothing to adjust it by (a Cooper test with no
  /// usable weather).
  final double? adjMetric;

  /// The time came from the event's results page, not the GPS (K1). The
  /// boards overview tags the card, the board detail tags the row.
  final bool official;

  /// An event run (K1, the Saturday 5 km) sitting on the 5K board.
  final bool isEvent;

  /// An event run placed at its start-to-finish time because its trace has a
  /// break (pause, gap, GPS loss or jump, noise). The boards say so.
  final bool byClock;

  /// On the 5K board, an event run's watch (GPS / elapsed) time is the
  /// [metric] and the results page's official time rides here, in seconds:
  /// the official clock starts at the gun, the watch at the runner's own
  /// start, so the two differ. Null when there is no official time or it
  /// is itself the [metric] ([official]).
  final double? officialMetric;
}

/// How a board's metric reads.
enum BoardKind {
  /// Best-effort time in seconds; lower is better.
  bestEffort,

  /// Course time in seconds (official if entered, else GPS); lower better.
  course,

  /// I3 headline pace, s/km; lower is better.
  interval,

  /// Cooper VO2 estimate; higher is better.
  cooper,

  /// Most distance in 30 / 60 min (GOAL time boards, §G), metres; higher is
  /// better. Trend in metres per month. Custom time goals (`goal:t<s>`) too.
  distanceInTime,

  /// A custom distance goal (`goal:d<m>`, §G): goal time in seconds, lower
  /// is better.
  goalDistance,
}

/// A trend over a board's recent entries.
class BoardTrend {
  const BoardTrend(this.perMonth, this.entries);

  /// Theil–Sen slope per 30 days: s/km for time and interval boards (the
  /// pace the time implies), VO2 for Cooper. Negative pace = faster.
  final double perMonth;
  final int entries;
}

/// One personal leaderboard: a fold over the index (plan §3.1).
class Leaderboard {
  Leaderboard._(
    this.key,
    this.kind,
    this.metres,
    this.ranked, {
    this.trueRanked = true,
  });

  /// Rank [runs] on [key]. Ties: the earlier date ranks higher.
  ///
  /// A board ranks by [BoardRun.adjMetric], the True Pace twin (hills and
  /// heat taken out), with the actual value kept beside it. A run with no
  /// twin ranks on its actual value. Every board has a twin, a custom goal's
  /// from the whole run's factors.
  factory Leaderboard.of(
    String key,
    BoardKind kind,
    List<BoardRun> runs, {
    double? metres,
    bool trueRanked = true,
  }) {
    // The Cooper board always ranks by the prime figure (27-Sep call: the
    // heat-adjusted number is the number for tests).
    final adjusted = trueRanked || kind == BoardKind.cooper;
    final higher = kind == BoardKind.cooper || kind == BoardKind.distanceInTime;
    double v(BoardRun r) => adjusted ? (r.adjMetric ?? r.metric) : r.metric;
    final ranked = [...runs]
      ..sort((a, b) {
        final c = higher ? v(b).compareTo(v(a)) : v(a).compareTo(v(b));
        return c != 0 ? c : a.date.compareTo(b.date);
      });
    return Leaderboard._(
      key,
      kind,
      metres,
      List.unmodifiable(ranked),
      trueRanked: adjusted,
    );
  }

  /// Ranked by the True Pace twin. [BoardRun.metric] stays the actual
  /// value, to show alongside.
  final bool trueRanked;

  /// [r] has no twin on a True Pace board, and ranks on its actual value.
  bool onRawValue(BoardRun r) => trueRanked && r.adjMetric == null;

  /// The value this board ranks [r] by.
  double rankValue(BoardRun r) =>
      trueRanked ? (r.adjMetric ?? r.metric) : r.metric;

  final String key;
  final BoardKind kind;

  /// The board's distance for time boards (pace for the trend).
  final double? metres;

  /// Best first.
  final List<BoardRun> ranked;

  int get length => ranked.length;

  /// Switching between True Pace and actual changes some value here.
  /// The Cooper board has one figure: the heat-adjusted one.
  bool get hasTwins => hasTwinsIn(Units.km);

  /// [hasTwins] as printed in [units]: a difference that rounds away is none.
  bool hasTwinsIn(Units units) {
    // The same rounding the screens print with.
    Object shown(double v) => switch (kind) {
      BoardKind.bestEffort ||
      BoardKind.course ||
      BoardKind.goalDistance => (v * 1000).round() ~/ 1000,
      BoardKind.interval => PaceFormat.paceBare(v, units),
      BoardKind.distanceInTime =>
        (v / (units == Units.mi ? PaceFormat.metresPerMile : 1000))
            .toStringAsFixed(2),
      BoardKind.cooper => v.round(),
    };
    return kind != BoardKind.cooper &&
        ranked.any(
          (r) => r.adjMetric != null && shown(r.adjMetric!) != shown(r.metric),
        );
  }

  BoardRun? get pb => ranked.isEmpty ? null : ranked.first;

  /// 1-based rank of [runId], or null when it is not on the board.
  int? rankOf(String runId) {
    final i = ranked.indexWhere((r) => r.runId == runId);
    return i < 0 ? null : i + 1;
  }

  /// The five newest entries, newest first.
  List<BoardRun> get last5 {
    final byDate = [...ranked]..sort((a, b) => b.date.compareTo(a.date));
    return byDate.take(5).toList();
  }

  /// The ten newest entries, oldest first (LB3d's recent-runs chart).
  List<BoardRun> get last10 {
    final byDate = [...ranked]..sort((a, b) => a.date.compareTo(b.date));
    return byDate.length > 10 ? byDate.sublist(byDate.length - 10) : byDate;
  }

  /// Minimum entries in the last [trendWindow] for a trend line.
  static const int trendMinEntries = 4;
  static const Duration trendWindow = Duration(days: 90);

  /// How many of the newest entries the slope uses.
  static const int trendSpan = 8;

  /// Theil–Sen slope over the last [trendSpan] entries, or null (shown as
  /// "Not enough runs yet") with fewer than [trendMinEntries] in 90 days.
  BoardTrend? trend(DateTime now) {
    final since = now.subtract(trendWindow);
    final recent = ranked.where((r) => !r.date.isBefore(since)).length;
    if (recent < trendMinEntries) return null;
    final byDate = [...ranked]..sort((a, b) => a.date.compareTo(b.date));
    final pts = byDate.skip(math.max(0, byDate.length - trendSpan)).toList();
    final timeBoard =
        kind == BoardKind.bestEffort ||
        kind == BoardKind.course ||
        kind == BoardKind.goalDistance;
    if (timeBoard && metres == null) {
      throw StateError('time board $key has no distance for its pace trend');
    }
    double y(BoardRun r) =>
        timeBoard ? rankValue(r) / (metres! / 1000) : rankValue(r);
    final slopes = <double>[];
    for (var i = 0; i < pts.length; i++) {
      for (var j = i + 1; j < pts.length; j++) {
        final days =
            pts[j].date.difference(pts[i].date).inMilliseconds / 86400000;
        if (days <= 0) continue;
        slopes.add((y(pts[j]) - y(pts[i])) / days * 30);
      }
    }
    if (slopes.isEmpty) return null;
    slopes.sort();
    final m = slopes.length ~/ 2;
    final median = slopes.length.isOdd
        ? slopes[m]
        : (slopes[m - 1] + slopes[m]) / 2;
    return BoardTrend(median, pts.length);
  }
}

/// Board membership (plan §3.1, WARN-8) and the folds.
abstract final class Leaderboards {
  /// Board keys use this reserved prefix; no comparison key may.
  static const String reservedPrefix = BestEffortDistance.keyPrefix;

  /// Every board a run belongs to, with its value there:
  /// - `be:1000`, `be:1609`, `be:5000`, `be:10000`: its best efforts (a
  ///   parkrun counts here too);
  /// - `parkrun:<course>`: official time if entered, else its GPS 5K; runs
  ///   tagged parkrun with no course (before K1) sit on no course board;
  /// - an interval comparison key: I3's headline, verdict-grade sets only;
  /// - `cooper`: VO2 raw, higher is better.
  ///
  /// Throws [StateError] if a comparison key uses the reserved `be:` prefix
  /// (it would collide with a best-effort board).
  static Map<String, BoardRun> membership(BoardInput r) {
    final key = r.comparisonKey;
    if (key != null && key.startsWith(reservedPrefix)) {
      throw StateError(
        'comparison key "$key" uses the reserved "$reservedPrefix"',
      );
    }
    // The True Pace twin of a time over a stretch with hills factor [grade]
    // (null = the whole run's): hills and heat taken out, so equal to the
    // actual time on a flat, cool run.
    double adj(double seconds, [double? grade]) =>
        r.factorsFor(grade).apply(seconds);
    final out = <String, BoardRun>{
      for (final e in r.efforts.values)
        e.distance.key: BoardRun(
          runId: r.runId,
          date: r.date,
          metric: e.elapsedMs / 1000,
          adjMetric: adj(e.elapsedMs / 1000, e.gradeFactor),
        ),
      // Distance in time: hills and heat make it shorter, so the flat,
      // cool twin is longer.
      for (final d in r.distances.values)
        d.window.key: BoardRun(
          runId: r.runId,
          date: r.date,
          metric: d.metres,
          adjMetric: d.metres / r.factorsFor(d.gradeFactor).combined,
        ),
    };
    // A GOAL run (§G) rides the be:* boards; a custom goal also ranks its
    // result on its own goal-key board.
    if (key != null && ComparisonKey.isGoal(key)) {
      final g = r.goal;
      final bk = r.goalBoardKey;
      if (g != null && g.reached && bk != null && ComparisonKey.isGoal(bk)) {
        final metric = g.kind == GoalKind.distance
            ? g.goalMs! / 1000
            : g.goalDistanceM!;
        out[bk] = BoardRun(
          runId: r.runId,
          date: r.date,
          metric: metric,
          // Whole-run factors: a time shrinks, a distance in time grows.
          adjMetric: g.kind == GoalKind.distance
              ? adj(metric)
              : metric / r.factorsFor().combined,
        );
      }
      return out;
    }
    // A finished run the runner tagged as the event: its place on the 5K
    // board only (its verdict, laps and course boards stay as they were).
    if (r.eventTagged && (key == null || !ComparisonKey.isParkrun(key))) {
      _eventOn5k(r, out, adj);
    }
    if (key == null) return out;
    if (ComparisonKey.isParkrun(key)) {
      _eventOn5k(r, out, adj);
      if (key == ComparisonKey.parkrun) return out;
      final gps = r.efforts[BestEffortDistance.k5];
      final officialMs = _validOfficialMs(r, _watchS(r));
      final ms = officialMs ?? gps?.elapsedMs;
      if (ms != null) {
        out[key] = BoardRun(
          runId: r.runId,
          date: r.date,
          metric: ms / 1000,
          adjMetric: adj(ms / 1000, gps?.gradeFactor),
          official: officialMs != null,
        );
      }
      return out;
    }
    if (key == ComparisonKey.cooper) {
      if (r.cooperVo2 != null) {
        out[key] = BoardRun(
          runId: r.runId,
          date: r.date,
          metric: r.cooperVo2!,
          adjMetric: r.cooperVo2Adj,
        );
      }
      return out;
    }
    if (r.mode == RunMode.intervals &&
        r.verdictGrade &&
        r.headlineSecPerKm != null &&
        key != ComparisonKey.fartlek) {
      out[key] = BoardRun(
        runId: r.runId,
        date: r.date,
        metric: r.headlineSecPerKm!,
        adjMetric: adj(r.headlineSecPerKm!, r.headlineGradeFactor),
      );
    }
    return out;
  }

  /// An event run with no GPS 5K effort but at least this far on GPS counts
  /// on the 5K board at its elapsed time: the course is 5 km, the GPS
  /// under-reads.
  static const double eventShortMinM = 4900;

  /// ... and one with a break in its trace counts at its start-to-finish time
  /// up to this far: a jump or noise makes GPS over-read. Farther than this it
  /// is not plainly the 5 km event, and needs its official time.
  static const double eventClockMaxM = 5250;

  /// An event run's 5 km time as the 5K board has it, seconds; null when it
  /// has no place there. Every other reader (age band, coach PB, Counted
  /// runs) takes this one, so they never disagree with the board.
  static double? event5kS(BoardInput r) =>
      r.isEvent ? membership(r)[BestEffortDistance.k5.key]?.metric : null;

  /// The event run's place on `be:5000` (K1; Ricki 19-Dec): the watch time
  /// ranks, the official time is carried beside it.
  /// - a GPS 5K effort: that time (as for any run), official beside it;
  /// - no effort, but 4.90 km or more on a clean GPS run: its elapsed time;
  /// - otherwise an official time on its own, if there is one;
  /// - otherwise its start-to-finish time ([BoardInput.eventClockMs]), marked
  ///   [BoardRun.byClock]: about 5 km with a break in the trace.
  /// An event run's watch time: its GPS 5K effort, else the whole run's
  /// elapsed time when GPS read 4.90 to 5 km. The app sets
  /// [BoardInput.runElapsedMs] only for a clean whole-run event (no warm-up,
  /// pauses, gaps, jumps or noise).
  static double? eventWatchS(BoardInput r) => _watchS(r);

  static double? _watchS(BoardInput r) {
    final eff = r.efforts[BestEffortDistance.k5];
    if (eff != null) return eff.elapsedMs / 1000;
    return r.runDistanceM >= eventShortMinM &&
            r.runDistanceM < BestEffortDistance.k5.metres &&
            r.runElapsedMs > 0
        ? r.runElapsedMs / 1000
        : null;
  }

  /// [BoardInput.officialTimeMs] when it is a real 5 km time and near
  /// [watchS] (the sidecar's own rule), else null: a typo is ignored.
  static int? _validOfficialMs(BoardInput r, double? watchS) {
    final ms = r.officialTimeMs;
    if (ms == null) return null;
    return ParkrunInfo.officialTimeProblem(
              (ms / 1000).round(),
              gpsSeconds: watchS,
            ) ==
            null
        ? ms
        : null;
  }

  /// The start-to-finish time to fall back on, 0 for none. A clean run of
  /// 5 km or more that still has no window (the finder's jump caps are a hair
  /// stricter than the clean check) falls back too.
  static int _clockMs(BoardInput r) => r.eventClockMs > 0
      ? r.eventClockMs
      : r.runDistanceM >= BestEffortDistance.k5.metres &&
            r.runDistanceM <= eventClockMaxM
      ? r.runElapsedMs
      : 0;

  static void _eventOn5k(
    BoardInput r,
    Map<String, BoardRun> out,
    double Function(double, [double?]) adj,
  ) {
    final k = BestEffortDistance.k5.key;
    final eff = r.efforts[BestEffortDistance.k5];
    final watch = _watchS(r);
    final double? grade = eff?.gradeFactor;
    final official = _validOfficialMs(r, watch);
    final byOfficial = watch == null && official != null;
    final clock = _clockMs(r);
    final byClock = watch == null && official == null && clock > 0;
    final metric = byOfficial
        ? official / 1000
        : byClock
        ? clock / 1000
        : watch;
    if (metric == null) return;
    out[k] = BoardRun(
      runId: r.runId,
      date: r.date,
      metric: metric,
      adjMetric: adj(metric, grade),
      official: byOfficial,
      isEvent: true,
      byClock: byClock,
      officialMetric: byOfficial || official == null ? null : official / 1000,
    );
  }

  static BoardKind kindOf(String key) {
    if (BestTimeWindow.ofKey(key) != null) return BoardKind.distanceInTime;
    if (key.startsWith('${ComparisonKey.goalPrefix}t')) {
      return BoardKind.distanceInTime;
    }
    if (key.startsWith('${ComparisonKey.goalPrefix}d')) {
      return BoardKind.goalDistance;
    }
    if (key.startsWith(reservedPrefix)) return BoardKind.bestEffort;
    if (ComparisonKey.isParkrun(key)) return BoardKind.course;
    if (key == ComparisonKey.cooper) return BoardKind.cooper;
    return BoardKind.interval;
  }

  static double? metresOf(String key) {
    final be = BestEffortDistance.ofKey(key);
    if (be != null) return be.metres;
    if (ComparisonKey.isParkrun(key)) return 5000;
    if (key.startsWith('${ComparisonKey.goalPrefix}d')) {
      return double.tryParse(
        key.substring(ComparisonKey.goalPrefix.length + 1),
      );
    }
    return null;
  }

  /// Every board across [runs], keyed by board key; [trueRanked] ranks by
  /// the True Pace twin (see [Leaderboard.of]).
  static Map<String, Leaderboard> fold(
    Iterable<BoardInput> runs, {
    bool trueRanked = true,
  }) {
    final byKey = <String, List<BoardRun>>{};
    for (final r in runs) {
      for (final e in membership(r).entries) {
        (byKey[e.key] ??= []).add(e.value);
      }
    }
    return {
      for (final e in byKey.entries)
        e.key: Leaderboard.of(
          e.key,
          kindOf(e.key),
          e.value,
          metres: metresOf(e.key),
          trueRanked: trueRanked,
        ),
    };
  }
}
