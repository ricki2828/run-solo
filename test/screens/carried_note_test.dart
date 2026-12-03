import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/widgets/recent_activity.dart';

import '../helpers.dart';

/// Old estimates and "why the newer run didn't count" show together.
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

  testWidgets('the note renders under carried estimates', (tester) async {
    final h = engine.HomeEstimates.of(
      [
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
      ],
      now: testNow,
      names: const engine.EventNames(parkrun: 'parkrun'),
      hr: const engine.EffortHr(190),
    );
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: RecentActivity(
            runs: [
              RunSummary(
                id: 'old',
                mode: RecordMode.free,
                start: testNow.subtract(const Duration(days: 60)),
                durationMs: 1618000,
                distanceM: 5015,
                laps: 0,
              ),
            ],
            units: Units.km,
            now: testNow,
            estimates: h,
          ),
        ),
      ),
    );
    await pumpTimes(tester, 6);
    final note = find.textContaining("didn't count: paused at 3.2 km.");
    expect(note, findsOneWidget);
    expect(find.text('5K'), findsOneWidget);
    expect(
      tester.getTopLeft(note).dy,
      greaterThan(tester.getTopLeft(find.text('5K')).dy),
    );
  });
}
