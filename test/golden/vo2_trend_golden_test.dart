import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/widgets/race_estimates_card.dart';
import 'package:run_solo/widgets/recent_activity.dart';

import '../helpers.dart';

/// The VO2 trend line, on the race card and on Home, with and without it.
void main() {
  const line = 'Your steady runs suggest up about 2 in the last 6 weeks.';

  final efforts = engine.RunBestEfforts(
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
  );
  final runs = [
    engine.LiveCandidate(
      engine.BoardInput(
        runId: 'r',
        date: testNow.subtract(const Duration(days: 3)),
        mode: engine.RunMode.free,
        efforts: efforts.efforts,
        runDistanceM: 5015,
      ),
      engine.RunDerived(bestEfforts: efforts),
    ),
  ];
  const hr = engine.EffortHr(190);
  const names = engine.EventNames(parkrun: 'parkrun');

  Future<void> shot(
    WidgetTester tester,
    Widget child,
    String name,
    double height,
  ) async {
    tester.view.physicalSize = Size(360 * 3, height * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: child,
        ),
      ),
    );
    await pumpTimes(tester, 6);
    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  for (final trend in [line, null]) {
    final suffix = trend == null ? 'none' : 'line';

    testWidgets('race card: $suffix', (tester) async {
      final estimates = engine.RaceEstimates.of(
        runs,
        now: testNow,
        names: names,
        hr: hr,
      );
      await shot(
        tester,
        RaceEstimatesCard(estimates: estimates, trend: trend),
        'vo2_trend_card_${suffix}_360',
        640,
      );
      expect(find.text(line), trend == null ? findsNothing : findsOneWidget);
    });

    testWidgets('Home estimates: $suffix', (tester) async {
      await shot(
        tester,
        RecentActivity(
          runs: [
            RunSummary(
              id: 'r',
              mode: RecordMode.free,
              start: testNow.subtract(const Duration(days: 3)),
              durationMs: 1500000,
              distanceM: 5015,
              laps: 0,
            ),
          ],
          units: Units.km,
          now: testNow,
          estimates: engine.HomeEstimates.of(
            runs,
            now: testNow,
            names: names,
            hr: hr,
          ),
          // The same figure the card shows, from the same runs.
          moreLine: engine.RaceEstimates.of(
            runs,
            now: testNow,
            names: names,
            hr: hr,
          ).homeLine,
          trendLine: trend,
          onMore: () {},
        ),
        'vo2_trend_home_${suffix}_360',
        640,
      );
      expect(find.text(line), trend == null ? findsNothing : findsOneWidget);
    });
  }
}
