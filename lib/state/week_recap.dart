/// What the weekly recap tells, worked out from the runs on the phone and
/// nothing else: the week's km and runs, a bar per day, the longest run, the
/// pace of each run, and the week set against the runner's usual week. Pure:
/// the same runs and week give the same recap. A figure the runs cannot back
/// is null (the slide that needs it is left out, never filled in).
library;

import 'package:run_engine/run_engine.dart' as engine;

import '../platform/gateway.dart';
import 'history_store.dart';

/// One run of the week, in the units the recap works in (km, s/km).
class RecapRun {
  const RecapRun({
    required this.id,
    required this.start,
    required this.km,
    required this.movingMs,
    required this.mode,
    required this.missing,
  });

  final String id;

  /// Local time the run started (where the runner was).
  final DateTime start;
  final double km;
  final int movingMs;
  final RecordMode mode;

  /// The file is gone: it counts, but there is no route to draw.
  final bool missing;

  double get paceSecPerKm => movingMs / 1000 / km;
}

class WeekRecap {
  const WeekRecap({
    required this.weekStart,
    required this.km,
    required this.runs,
    required this.dailyKm,
    required this.longest,
    required this.paces,
    required this.avgPace,
    required this.usualKm,
    required this.usualPace,
  });

  final DateTime weekStart;
  final double km;
  final int runs;

  /// Seven entries, Monday first.
  final List<double> dailyKm;

  /// The longest run of the week by distance; null when none had a distance.
  final RecapRun? longest;

  /// s/km of each run of 1 km or more, oldest first.
  final List<double> paces;

  /// Moving time over distance across those runs; null without one.
  final double? avgPace;

  /// The mean km of the usual week (the load page's definition: up to 4
  /// weeks before with runs); null while there is no usual week yet.
  final double? usualKm;

  /// Average pace over the 4 weeks before, from at least 3 runs; null
  /// otherwise.
  final double? usualPace;

  /// This week's km within 0.05 km of the usual week: both the week slide
  /// and the usual slide call it level, so they never disagree.
  bool get levelWithUsual {
    final u = usualKm;
    return u != null && (km - u).abs() < 0.05;
  }

  /// Whole percent this week's km is above (+) or below (-) the usual.
  int? get pctVsUsual {
    final u = usualKm;
    if (u == null || u <= 0) return null;
    return ((km / u - 1) * 100).round();
  }
}

/// The recap of the Monday-start week beginning [weekStart] (local midnight).
/// [compare] is the load page's comparison of that week
/// (`LoadCompare.of(weeks)`); only a state of `ok` gives a usual km. Null
/// when no run falls in the week.
WeekRecap? buildWeekRecap(
  List<RunSummary> runs, {
  required DateTime weekStart,
  engine.LoadCompare? compare,
}) {
  int day(DateTime d) =>
      DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/ 86400000;
  final from = day(weekStart);
  RecapRun of(RunSummary r) => RecapRun(
    id: r.id,
    start: r.localStart,
    km: r.distanceM / 1000,
    movingMs: r.row?.movingMs ?? r.durationMs,
    mode: r.mode,
    missing: r.missing,
  );
  final inWeek = <RecapRun>[];
  // Runs in the 4 weeks before, with a pace, for the usual pace.
  final before = <RecapRun>[];
  for (final r in runs) {
    final d = day(r.localStart) - from;
    if (d >= 0 && d < 7) {
      inWeek.add(of(r));
    } else if (d < 0 && d >= -28) {
      before.add(of(r));
    }
  }
  if (inWeek.isEmpty) return null;
  inWeek.sort((a, b) => a.start.compareTo(b.start));

  final dailyKm = List<double>.filled(7, 0);
  RecapRun? longest;
  for (final r in inWeek) {
    dailyKm[day(r.start) - from] += r.km;
    if (r.km > 0 && (longest == null || r.km > longest.km)) longest = r;
  }
  bool paced(RecapRun r) => r.km >= 1 && r.movingMs > 0;
  final timed = inWeek.where(paced).toList();
  final priorTimed = before.where(paced).toList();
  double? usualPace;
  if (priorTimed.length >= 3) {
    final km = priorTimed.fold(0.0, (a, r) => a + r.km);
    final ms = priorTimed.fold(0, (a, r) => a + r.movingMs);
    usualPace = ms / 1000 / km;
  }
  final kmSum = timed.fold(0.0, (a, r) => a + r.km);
  return WeekRecap(
    weekStart: weekStart,
    km: inWeek.fold(0.0, (a, r) => a + r.km),
    runs: inWeek.length,
    dailyKm: dailyKm,
    longest: longest,
    paces: [for (final r in timed) r.paceSecPerKm],
    avgPace: timed.isEmpty
        ? null
        : timed.fold(0, (a, r) => a + r.movingMs) / 1000 / kmSum,
    usualKm:
        compare != null &&
            compare.state == engine.LoadCompareState.ok &&
            compare.usualKm > 0
        ? compare.usualKm
        : null,
    usualPace: usualPace,
  );
}
