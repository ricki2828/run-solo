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
  return null;
}
