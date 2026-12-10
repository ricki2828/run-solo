import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/live_context.dart';

import '../helpers.dart';

/// Why the newer run did not count shows on Progress.
void main() {
  engine.LiveCandidate run(
    String id, {
    required int daysAgo,
    engine.RunMode mode = engine.RunMode.free,
    String? key,
    engine.EffortMiss? miss,
  }) {
    final efforts = engine.RunBestEfforts(
      efforts: {
        if (miss == null)
          engine.BestEffortDistance.k5: engine.BestEffort(
            distance: engine.BestEffortDistance.k5,
            elapsedMs: 1618000,
            startMs: 0,
            startOffsetM: 0,
            splitsMs: const [],
            avgHr: 170,
          ),
      },
      fromStartSplitsMs: const [],
      miss: miss,
    );
    return engine.LiveCandidate(
      engine.BoardInput(
        runId: id,
        date: testNow.subtract(Duration(days: daysAgo, hours: 1)),
        mode: mode,
        comparisonKey: key,
        efforts: efforts.efforts,
        runDistanceM: 5015,
      ),
      engine.RunDerived(bestEfforts: efforts),
    );
  }

  testWidgets('Progress says why the last run did not count', (tester) async {
    await pumpApp(
      tester,
      fakeServices(
        live: LiveContextSource.prepared([
          run('old', daysAgo: 60),
          run(
            'bad',
            daysAgo: 0,
            mode: engine.RunMode.intervals,
            key: 'goal:d5000',
            miss: const engine.EffortMiss(
              engine.EffortMissKind.pause,
              atM: 3200,
              goalM: 5000,
            ),
          ),
        ], now: () => testNow),
      ),
      home: underLedger(const ProgressScreen()),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(
      find.textContaining("didn't count: paused at 3.2 km"),
      findsOneWidget,
    );
  });
}
