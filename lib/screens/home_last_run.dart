/// What Home's "Last run" card shows, from data already on the phone: the
/// run's index row, its file (read once) and the boards. Pure: the same inputs
/// give the same story.
library;

import 'dart:math' as math;
import 'dart:ui' show Brightness, Color, Offset;

import 'package:run_engine/run_engine.dart' as engine;

import '../app/event_names.dart';
import '../app/format.dart';
import '../platform/gateway.dart';
import '../state/boards.dart';
import '../state/history_store.dart';
import '../theme/theme.dart';
import '../theme/zones.dart';
import '../widgets/home_motion/last_run_card.dart';
import '../widgets/home_motion/motion_kit.dart';
import '../widgets/run_type_color.dart';
import 'run_detail_screen.dart' show splitBarsOf, splitUnitsOf;
import 'verdict_screen.dart' show repBarData;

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
        unit: 'KM',
        line: milestoneLines['km:$k'] ?? '',
      );
    }
  }
  final n = before.length + 1;
  if (!milestoneRuns.contains(n)) return null;
  return LastRunMilestone(
    value: n,
    unit: 'RUNS',
    line: milestoneLines['runs:$n'] ?? '',
  );
}

/// The best [runId] set, as its result screen's PB chip says it, with the
/// result it beat. Null without one, and while the boards are still being
/// built (a half-built board never claims a best).
LastRunBest? bestOf(Boards boards, String runId, {required Units units}) {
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
  return LastRunBest(
    label: 'New best · ${boards.titleOf(chip.boardKey, kEventNames)}'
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
/// them), each segment coloured by the zone of its heart rate; null when there
/// is no line to draw. [zones] null: one colour, [plain].
RouteVisual? routeOf(
  engine.RunFile run, {
  required engine.HrZones? zones,
  required Color Function(int zone) zoneColor,
  required Color plain,
}) {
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
  int? zone;
  final colors = <Color>[];
  for (var i = 1; i < kept.length; i++) {
    final hr = kept[i].hr ?? kept[i - 1].hr;
    if (z != null && hr != null) zone = z.zoneOf(hr);
    colors.add(zone == null ? plain : zoneColor(zone));
  }
  return RouteVisual(RouteReplay(points, colors), byZone: z != null);
}

/// The card's story for [run]. [detail] is its file once read (null while
/// [loading], or when it cannot be read); [boards] null skips the best.
/// [zones] null when the max heart rate is made up: no zone colours then.
LastRunStory buildLastRunStory({
  required RunSummary run,
  required List<RunSummary> runs,
  required RunDetail? detail,
  required bool loading,
  required Boards? boards,
  required engine.HrZones? zones,
  required Units units,
  required RunSoloTokens t,
  Brightness brightness = Brightness.light,
}) {
  final plain = runTypeColor(run, t);
  Color zoneColor(int z) => HrZones.distribution(z, brightness);
  final title = runTitle(run);
  final time = Fmt.clock(run.durationMs);
  final hasDistance = run.distanceM > 0;
  final movingMs = run.row?.movingMs ?? run.durationMs;
  final pace = hasDistance && movingMs > 0
      ? Fmt.paceUnit(movingMs / 1000 / (run.distanceM / 1000), units)
      : null;
  final figure = hasDistance ? Fmt.distance(run.distanceM, units) : time;
  final stats = [title, if (hasDistance) time, ?pace];

  LastRunVisual? visual;
  final d = detail;
  if (d != null) {
    if (run.mode == RecordMode.intervals) {
      final reps = repBarData(d, null, zones: zones);
      if (reps.where((r) => r.paceSecPerKm != null).length >= 2) {
        final paces = [for (final r in reps) r.paceSecPerKm];
        final known = paces.nonNulls;
        visual = PaceBarsVisual(
          reps: true,
          paces: paces,
          colors: [
            for (final r in reps) r.zone == null ? plain : zoneColor(r.zone!),
          ],
          avg: known.reduce((a, b) => a + b) / known.length,
        );
      }
    }
    if (visual == null && !d.analysis.indoor) {
      visual = routeOf(d.run, zones: zones, zoneColor: zoneColor, plain: plain);
    }
    if (visual == null) {
      final splits = splitBarsOf(
        d.analysis.freeRun,
        splitUnitsOf(d),
        units,
        run: d.run,
        zones: zones,
      );
      if (splits.where((s) => s.paceSecPerKm != null).length >= 2) {
        final paces = [for (final s in splits) s.paceSecPerKm];
        visual = PaceBarsVisual(
          reps: false,
          paces: paces,
          colors: [
            for (final s in splits) s.zone == null ? plain : zoneColor(s.zone!),
          ],
          avg: d.analysis.freeRun.avgPaceSecPerKm,
        );
      }
    }
  }

  List<double>? zoneSeconds;
  if (zones != null) {
    final z = run.hrHist?.zoneSeconds(zones);
    if (z != null && z.skip(1).any((s) => s > 0)) zoneSeconds = z.sublist(1);
  }
  final best = boards == null ? null : bestOf(boards, run.id, units: units);
  final milestone = milestoneOf(runs, run, units: units);
  final date = Fmt.dayDate(run.localStart);
  return LastRunStory(
    runId: run.id,
    kicker: 'LAST RUN · ${date.toUpperCase()}',
    figure: figure,
    stats: stats,
    visual: visual,
    loading: loading && visual == null,
    zoneSeconds: zoneSeconds,
    zoneColors: [for (var z = 1; z <= 5; z++) zoneColor(z)],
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
