import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

/// A runner with something for every hero page: a last run, scored lanes and
/// race estimates. [lockedLane]: no long run, so a lane is still to unlock.
AppServices heroServices({
  bool reducedMotion = false,
  bool lockedLane = false,
  List<engine.RunFile> files = const [],
  Duration age = const Duration(days: 1),
  bool intervalSummary = true,
  RunStore? history,
}) {
  final derived = engine.RunBestEfforts(
    efforts: {
      engine.BestEffortDistance.k5: engine.BestEffort(
        distance: engine.BestEffortDistance.k5,
        elapsedMs: 1500000,
        startMs: 0,
        startOffsetM: 0,
        splitsMs: const [],
        avgHr: 170,
      ),
    },
    fromStartSplitsMs: const [],
    wholeRunM: lockedLane ? 5000 : 16000,
    wholeRunMs: lockedLane ? 1500000 : 4800000,
  );
  engine.LiveCandidate candidate(String id, engine.RunMode mode) =>
      engine.LiveCandidate(
        engine.BoardInput(
          runId: id,
          date: testNow.subtract(age),
          mode: mode,
          verdictGrade: mode == engine.RunMode.intervals,
          comparisonKey: mode == engine.RunMode.intervals
              ? engine.ComparisonKey.norwegian4x4
              : null,
          headlineSecPerKm: mode == engine.RunMode.intervals ? 262 : null,
        ),
        engine.RunDerived(
          bestEfforts: derived,
          live: const engine.LiveFigures(kmHr: [172, 172, 172]),
        ),
      );
  return fakeServices(
    files: files,
    history: history,
    runs: [
      if (intervalSummary)
        RunSummary(
          id: 'interval',
          mode: RecordMode.intervals,
          start: testNow,
          durationMs: 2400000,
          distanceM: 6000,
          laps: 4,
          row: const IndexRow(
            lapCount: 4,
            eligibleAsPrior: true,
            workPaceSecPerKm: 262,
          ),
        ),
    ],
    live: LiveContextSource.prepared([
      candidate('interval', engine.RunMode.intervals),
      if (!lockedLane) candidate('long', engine.RunMode.free),
    ], now: now),
    settings: AppSettings(
      onboardingDone: true,
      profileSex: ProfileSex.male,
      birthYear: 1982,
      reducedMotion: reducedMotion,
    ),
  );
}

/// Home as the runner sees it: the shell's first tab.
Future<void> pumpHome(WidgetTester tester, AppServices services) async {
  await pumpApp(tester, services);
  await pumpTimes(tester, 8);
}

Future<void> swipeHero(WidgetTester tester) async {
  await tester.fling(
    find.byKey(const ValueKey('hero-title')),
    const Offset(-200, 0),
    1000,
  );
  await pumpTimes(tester, 2);
  await settleAnimations(tester);
}
