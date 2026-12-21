import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/state/zone_histogram.dart';

import '../helpers.dart';

/// A runner with data for the insight pages. Each flag takes one away:
/// [weeks] the four weeks of history, [trend] the steady runs the VO2 line
/// needs, [zones] this week's heart rate. [hot] is a week that warns.
/// [priorEffortDaysAgo] adds a second hard 5K, 26:00, that long ago.
AppServices insightServices({
  bool weeks = true,
  bool trend = true,
  bool zones = true,
  int zoneBpm = 125,
  int effortDaysAgo = 1,
  int? priorEffortDaysAgo,
  bool hot = false,
  bool knownMaxHr = true,
  bool reducedMotion = true,
}) {
  RunSummary run(int daysAgo, {double km = 6.5, int min = 40}) => RunSummary(
    id: 'r$daysAgo',
    mode: RecordMode.free,
    start: DateTime(testNow.year, testNow.month, testNow.day - daysAgo, 7),
    durationMs: min * 60000,
    distanceM: km * 1000,
    laps: 0,
    row: IndexRow(lapCount: 0, movingMs: min * 60000),
    // 38 minutes at 125 bpm: zone 2 of a 190 max.
    hrHist: zones && daysAgo == 2 ? HrHist(zoneBpm, const [2280]) : null,
  );
  final runs = [
    if (!weeks)
      run(2)
    else if (hot) ...[
      for (final d in [27, 25, 23, 20, 18, 16, 13, 11, 9]) run(d),
      for (final d in [6, 5, 4, 3, 2, 1, 0]) run(d, km: 10, min: 60),
    ] else ...[
      for (final d in [27, 25, 23, 20, 18, 16, 13, 11, 9]) run(d),
      for (final d in [6, 4, 2]) run(d, km: 7.5),
    ],
  ];
  return fakeServices(
    runs: runs,
    live: LiveContextSource.prepared([
      _effort('best', daysAgo: effortDaysAgo, ms: 1500000, hr: 170),
      // A slower hard 5K before the race page's Then: a minute slower.
      if (priorEffortDaysAgo != null)
        _effort('prior', daysAgo: priorEffortDaysAgo, ms: 1560000, hr: 170),
      if (trend) ..._steadyRuns(),
    ], now: now),
    settings: AppSettings(
      onboardingDone: true,
      units: Units.km,
      profileSex: ProfileSex.male,
      birthYear: knownMaxHr ? 1982 : null,
      typedMaxHr: knownMaxHr ? 190 : null,
      reducedMotion: reducedMotion,
    ),
  );
}

engine.RunBestEfforts _k5(int ms, double hr) => engine.RunBestEfforts(
  efforts: {
    engine.BestEffortDistance.k5: engine.BestEffort(
      distance: engine.BestEffortDistance.k5,
      elapsedMs: ms,
      startMs: 0,
      startOffsetM: 0,
      splitsMs: const [],
      avgHr: hr,
    ),
  },
  fromStartSplitsMs: const [],
);

engine.LiveCandidate _effort(
  String id, {
  required int daysAgo,
  required int ms,
  required double hr,
}) {
  final best = _k5(ms, hr);
  return engine.LiveCandidate(
    engine.BoardInput(
      runId: id,
      date: testNow.subtract(Duration(days: daysAgo)),
      mode: engine.RunMode.free,
      efforts: best.efforts,
    ),
    engine.RunDerived(bestEfforts: best),
  );
}

/// Four steady road runs in each 42-day period, a little quicker lately (as
/// the engine's own trend test).
List<engine.LiveCandidate> _steadyRuns() {
  engine.LiveCandidate steady(int daysAgo, double mps, int hr) {
    final start = testNow.toUtc().subtract(Duration(days: daysAgo));
    final file = engine.RunFile(
      id: '00000000-0000-4000-9000-${daysAgo.toString().padLeft(12, '0')}',
      device: 'test',
      app: 'test',
      start: start,
      end: start.add(const Duration(minutes: 30)),
      tz: 'UTC',
      mode: engine.RunMode.free,
      units: engine.Units.km,
      laps: const [],
      pauses: const [],
      samples: [
        for (var t = 0; t <= 1800; t++)
          engine.Sample(
            tMs: t * 1000,
            lat: -33.86 + t * mps / 111195,
            lon: 151.21,
            accM: 5,
            distM: t * mps,
            hr: hr,
          ),
      ],
    );
    return engine.LiveCandidate(
      engine.BoardInput(runId: file.id, date: start, mode: engine.RunMode.free),
      engine.RunDerived(
        bestEfforts: const engine.RunBestEfforts(
          efforts: {},
          fromStartSplitsMs: [],
        ),
        live: engine.LiveFigures(trendSplits: engine.Vo2Trend.keptSplits(file)),
      ),
    );
  }

  return [
    for (var i = 0; i < 4; i++) steady(50 + i * 8, 2.8 + i * 0.04, 138 + i * 4),
    for (var i = 0; i < 4; i++) steady(2 + i * 8, 3.0 + i * 0.04, 138 + i * 4),
  ];
}
