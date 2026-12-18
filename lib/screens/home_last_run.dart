/// What Home's "Last run" card shows, from data already on the phone: the
/// run's index row, its file (read in a background isolate, see [shapeOf])
/// and the boards. Pure: the same inputs give the same story. Colours are
/// left to the card (zones as numbers), so nothing here needs the theme.
library;

import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/format.dart';
import '../platform/gateway.dart';
import '../state/boards.dart';
import '../state/history_store.dart';
import '../widgets/home_motion/last_run_card.dart';
import '../state/zone_histogram.dart';
import 'run_detail_screen.dart' show splitBarsOf;

/// The companion's milestone touches (touches.py MILESTONE_RUNS / _KM) and
/// their lines (convo/engine.py MILESTONE_LINE), word for word.
const List<int> milestoneRuns = [
  10, 25, 50, 100, 150, 200, 250, 300, 400, 500, 750, 1000, //
];
const List<int> milestoneKm = [
  100, 250, 500, 1000, 1500, 2000, 2500, 3000, 4000, 5000, //
];
const Map<String, String> milestoneLines = {
  'runs:10': 'Double digits.',
  'runs:25': 'A habit forming.',
  'runs:50': 'Fifty on the board.',
  'runs:100': 'Triple digits.',
  'runs:150': 'Still showing up.',
  'runs:200': 'Two hundred and counting.',
  'runs:250': 'A quarter of a thousand.',
  'runs:300': 'Three hundred strong.',
  'runs:400': 'Four hundred runs.',
  'runs:500': 'Five hundred runs.',
  'runs:750': 'Seven hundred and fifty.',
  'runs:1000': 'One thousand runs.',
  'km:100': 'The first hundred.',
  'km:250': 'A quarter way to a thousand.',
  'km:500': 'Halfway to a thousand.',
  'km:1000': 'A thousand kilometres.',
  'km:1500': 'Fifteen hundred.',
  'km:2000': 'Two thousand kilometres.',
  'km:2500': 'Twenty-five hundred.',
  'km:3000': 'Three thousand kilometres.',
  'km:4000': 'Four thousand kilometres.',
  'km:5000': 'Five thousand kilometres.',
};

/// The newest run that is still on the phone, or null.
RunSummary? lastRunOf(Iterable<RunSummary> runs) {
  RunSummary? last;
  for (final r in runs) {
    if (r.missing) continue;
    if (last == null || r.start.isAfter(last.start)) last = r;
  }
  return last;
}

/// Distance per calendar day, today and the six before (the load check's
/// window), oldest first, with each day's initial: the LAST 7 DAYS page.
(List<double>, List<String>) lastSevenDays(
  List<RunSummary> runs,
  DateTime now,
) {
  final today = DateTime.utc(now.year, now.month, now.day);
  final km = List<double>.filled(7, 0);
  for (final r in runs) {
    if (r.missing) continue;
    final l = r.localStart;
    final back = today.difference(DateTime.utc(l.year, l.month, l.day)).inDays;
    if (back >= 0 && back < 7) km[6 - back] += r.distanceM / 1000;
  }
  return (
    km,
    [
      for (var i = 6; i >= 0; i--)
        'MTWTFSS'[today.subtract(Duration(days: i)).weekday - 1],
    ],
  );
}

/// The lifetime count [last] took past a milestone: a kilometre mark it
/// crossed (km units only: the marks are kilometres), else its run number
/// when that is a milestone. Null otherwise. Missing runs count: they were
/// run.
LastRunMilestone? milestoneOf(
  List<RunSummary> runs,
  RunSummary last, {
  required Units units,
}) {
  final before = [
    for (final r in runs)
      if (r.id != last.id && r.start.isBefore(last.start)) r,
  ];
  if (units == Units.km) {
    final km0 = before.fold(0.0, (a, r) => a + r.distanceM) / 1000;
    final km1 = km0 + last.distanceM / 1000;
    final crossed = [
      for (final k in milestoneKm)
        if (km0 < k && k <= km1) k,
    ];
    if (crossed.isNotEmpty) {
      final k = crossed.last;
      return LastRunMilestone(
        value: k,
        from: km0.floor(),
        unit: 'KM',
        line: milestoneLines['km:$k'] ?? '',
      );
    }
  }
  final n = before.length + 1;
  if (!milestoneRuns.contains(n)) return null;
  return LastRunMilestone(
    value: n,
    from: n - 1,
    unit: 'RUNS',
    line: milestoneLines['runs:$n'] ?? '',
  );
}

/// The best [runId] set, as its result screen's PB chip says it, with the
/// result it beat. Null without one, and while the boards are still being
/// built (a half-built board never claims a best).
LastRunBest? bestOf(
  Boards boards,
  String runId, {
  required Units units,
  bool actual = false,
}) {
  final chip = boards
      .chipsFor(runId, units: units, names: kEventNames)
      .where((c) => c.pb && !c.pending)
      .firstOrNull;
  if (chip == null) return null;
  final board = boards.byKey[chip.boardKey];
  if (board == null || board.length < 2 || board.pb?.runId != runId) {
    return null;
  }
  final now = board.rankValue(board.pb!);
  final was = board.rankValue(board.ranked[1]);
  if (now <= 0 || was <= 0) return null;
  final big = math.max(now, was);
  // A best is a True Pace one: say so where the boards are on the clock.
  final onTrue = actual && boards.offers(chip.boardKey, units);
  return LastRunBest(
    label:
        ('New best · ${boards.titleOf(chip.boardKey, kEventNames, units: units)}'
                '${onTrue ? ' · True pace' : ''}')
            .toUpperCase(),
    oldText: 'Old best ${Boards.value(board, was, units)}',
    // The card stays up until the next run: "today" would go stale.
    newText: 'This run ${Boards.value(board, now, units)}',
    // Bars to scale: a quicker time is the shorter bar, a further distance
    // or a higher score the longer one.
    oldFraction: was / big,
    newFraction: now / big,
  );
}

/// The most points a route keeps: enough for its shape, few enough to draw
/// each frame for nothing.
const int maxRoutePoints = 240;

/// The route from the file's accepted fixes (as the run detail map takes
/// them), each segment given the zone of its heart rate (0 without one);
/// null when there is no line to draw. [zones] null: no zones.
RouteVisual? routeOf(engine.RunFile run, {required engine.HrZones? zones}) {
  final fixes = [
    for (final s in run.samples)
      if (s.hasFix && (s.accM == null || s.accM! <= 25)) s,
  ];
  if (fixes.length < 2) return null;
  final first = fixes.first;
  if (!fixes.any(
    (s) =>
        (s.lat! - first.lat!).abs() > 1e-5 ||
        (s.lon! - first.lon!).abs() > 1e-5,
  )) {
    return null;
  }
  final step = math.max(1, (fixes.length / maxRoutePoints).ceil());
  final kept = [
    for (var i = 0; i < fixes.length; i += step) fixes[i],
    if ((fixes.length - 1) % step != 0) fixes.last,
  ];
  final k = math.cos(first.lat! * math.pi / 180);
  final points = [for (final s in kept) Offset(s.lon! * k, -s.lat!)];
  // A segment takes the zone of the heart rate at its end; a gap in the
  // strap keeps the last zone.
  final z = kept.any((s) => s.hr != null) ? zones : null;
  var zone = 0;
  final segZones = <int>[];
  for (var i = 1; i < kept.length; i++) {
    final hr = kept[i].hr ?? kept[i - 1].hr;
    if (z != null && hr != null) zone = z.zoneOf(hr);
    segZones.add(zone);
  }
  return RouteVisual(points: points, zones: segZones, byZone: z != null);
}

/// Whether the card keeps a place for a picture while its file is read,
/// from the index row alone, so the card does not change shape when the
/// file lands: a run with a distance outdoors (a route, or reps), or two
/// full splits on a belt.
bool pictureSlotOf(RunSummary run) =>
    run.distanceM > 0 &&
    (run.mode != RecordMode.treadmill || run.distanceM >= 2000);

/// The card's picture from the run file, in the background isolate
/// ([RunStore.readRun]): an interval session's reps, else the route (not
/// indoors), else the splits. Null when none has two bars or a line.
LastRunVisual? shapeOf(
  engine.RunFile run,
  engine.RunAnalysis a, {
  required bool intervals,
  required engine.HrZones? zones,
}) {
  final m = a.intervals;
  if (intervals && m != null) {
    final reps = m.reps;
    final paces = [for (final r in reps) r.paceSecPerKm];
    final known = paces.nonNulls;
    if (known.length >= 2) {
      return PaceBarsVisual(
        reps: true,
        paces: paces,
        zones: [
          for (final r in reps)
            zones == null
                ? 0
                : dominantZoneOf(
                        run,
                        zones,
                        (s) => s.tMs >= r.trimmedT0Ms && s.tMs < r.trimmedT1Ms,
                      ) ??
                      0,
        ],
        avg: known.reduce((x, y) => x + y) / known.length,
      );
    }
  }
  if (!a.indoor) {
    final route = routeOf(run, zones: zones);
    if (route != null) return route;
  }
  final splits = splitBarsOf(
    a.freeRun,
    run.units == engine.Units.mi ? Units.mi : Units.km,
    Units.km,
    run: run,
    zones: zones,
  );
  if (splits.where((s) => s.paceSecPerKm != null).length < 2) return null;
  return PaceBarsVisual(
    reps: false,
    paces: [for (final s in splits) s.paceSecPerKm],
    zones: [for (final s in splits) s.zone ?? 0],
    avg: a.freeRun.avgPaceSecPerKm,
  );
}

/// Home's file reader for the last run: a top-level closure over plain
/// values only, so Isolate.run can send it (a closure made inside the State
/// shares its context and is refused).
LastRunVisual? Function(engine.RunFile run, engine.RunAnalysis a) lastRunWorker(
  bool intervals,
  engine.HrZones? zones,
) =>
    (run, a) => shapeOf(run, a, intervals: intervals, zones: zones);

/// The card's story for [run]. [visual] is its picture once the file has
/// been read (null while [loading], or when there is none); [boards] null
/// skips the best. [zones] null when the max heart rate is made up: no zone
/// colours then.
LastRunStory buildLastRunStory({
  required RunSummary run,
  required List<RunSummary> runs,
  required LastRunVisual? visual,
  required bool loading,
  required Boards? boards,
  required engine.HrZones? zones,
  required Units units,
  bool actual = false,
}) {
  final title = runTitle(run);
  final time = Fmt.clock(run.durationMs);
  final hasDistance = run.distanceM > 0;
  final movingMs = run.row?.movingMs ?? run.durationMs;
  final pace = hasDistance && movingMs > 0
      ? Fmt.paceUnit(movingMs / 1000 / (run.distanceM / 1000), units)
      : null;
  final figure = hasDistance ? Fmt.distance(run.distanceM, units) : time;
  final stats = [title, if (hasDistance) time, ?pace];

  List<double>? zoneSeconds;
  if (zones != null) {
    final z = run.hrHist?.zoneSeconds(zones);
    if (z != null && z.skip(1).any((s) => s > 0)) zoneSeconds = z.sublist(1);
  }
  final best = boards == null
      ? null
      : bestOf(boards, run.id, units: units, actual: actual);
  final milestone = milestoneOf(runs, run, units: units);
  final date = Fmt.dayDate(run.localStart);
  // The place is kept while the file is read, so the card does not grow
  // when it lands; a file that gives nothing closes it (only then can the
  // card change shape).
  final slot = pictureSlotOf(run) && (loading || visual != null);
  return LastRunStory(
    runId: run.id,
    kicker: 'LAST RUN · ${date.toUpperCase()}',
    // Large text on a narrow phone: the date without its day name.
    kickerShort: 'LAST RUN · ${Fmt.dayMonth(run.localStart).toUpperCase()}',
    figure: figure,
    stats: stats,
    run: run,
    slot: slot,
    visual: slot ? visual : null,
    loading: slot && loading,
    zoneSeconds: zoneSeconds,
    best: best,
    milestone: milestone,
    semantics: [
      'Last run, $date',
      '$title, ${hasDistance ? '$figure in $time' : time}'
          '${pace == null ? '' : ', $pace'}',
      if (best != null) best.label.toLowerCase(),
      if (milestone != null)
        '${milestone.value} ${milestone.unit.toLowerCase()}',
      'Opens the run',
    ].join('. '),
  );
}
