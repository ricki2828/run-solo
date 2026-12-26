import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/plan_screen.dart';
import 'package:run_solo/state/coach_week.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/run_index.dart';

import '../helpers.dart';

/// A pace estimate for the targets: one 5K in 25:00.
engine.LiveCandidate _fiveK(String id, int daysAgo, int ms) {
  final best = engine.RunBestEfforts(
    efforts: {
      engine.BestEffortDistance.k5: engine.BestEffort(
        distance: engine.BestEffortDistance.k5,
        elapsedMs: ms,
        startMs: 0,
        startOffsetM: 0,
        splitsMs: const [],
        avgHr: 170,
      ),
    },
    fromStartSplitsMs: const [],
  );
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

void main() {
  for (final height in [640, 800]) {
    for (final state in ['create', 'plan']) {
      testWidgets('plan screen $state 360x$height', (tester) async {
        final start = DateTime(2026, 9, 14);
        await pumpApp(
          tester,
          fakeServices(
            plan: state == 'plan'
                ? engine.BlockPlanner.build(
                    lane: engine.IdentityLane.aerobic,
                    perWeek: 3,
                    start: start,
                  )
                : null,
            runs: state == 'plan'
                ? [
                    RunSummary(
                      id: 'a',
                      mode: RecordMode.intervals,
                      start: start.add(const Duration(hours: 7)),
                      durationMs: 2400000,
                      distanceM: 6000,
                      laps: 4,
                      row: const IndexRow(lapCount: 4, movingMs: 2400000),
                    ),
                  ]
                : const [],
          ),
          home: PlanScreen(now: now),
        );
        tester.view.physicalSize = Size(1080, height * 3);
        await pumpTimes(tester, 8);
        expect(tester.takeException(), isNull);
        final name = 'plan_${state}_360x$height';
        expect(
          File('test/golden/goldens/$name.png').existsSync() ||
              autoUpdateGoldenFiles,
          isTrue,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$name.png'),
        );
      });
    }
  }

  RunSummary run(String id, DateTime start, RecordMode mode, int min) =>
      RunSummary(
        id: id,
        mode: mode,
        start: start,
        durationMs: min * 60000,
        distanceM: min * 160.0,
        laps: 0,
        row: IndexRow(lapCount: 0, movingMs: min * 60000),
      );

  for (final (h, scale, tag) in [
    (1500, 1.0, 'whole'),
    (800, 1.3, '13'),
    (800, 1.0, 'details'),
    (800, 1.0, 'week4'),
  ]) {
    testWidgets('plan in week 2, $tag', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final start = DateTime(2026, 9, 14);
      await pumpApp(
        tester,
        fakeServices(
          live: tag == '13'
              ? null
              : LiveContextSource.prepared([
                  _fiveK('best', 20, 1500000),
                ], now: now),
          plan: engine.BlockPlanner.build(
            lane: tag == 'week4'
                ? engine.IdentityLane.mid
                : engine.IdentityLane.aerobic,
            perWeek: 3,
            start: start,
          ),
          runs: [
            run('a', DateTime(2026, 9, 14, 7), RecordMode.intervals, 38),
            run('b', DateTime(2026, 9, 16, 7), RecordMode.free, 20),
            run('c', DateTime(2026, 9, 22, 7), RecordMode.free, 31),
          ],
        ),
        home: PlanScreen(
          now: now,
          coachChanges: [
            CoachDay(
              date: DateTime(2026, 9, 26),
              monday: DateTime(2026, 9, 21),
              title: 'Long run',
              type: 'long',
              planned: true,
              from: DateTime(2026, 9, 25),
              why: 'Hockey on Thursday.',
            ),
          ],
        ),
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 8);
      if (tag == 'details') {
        final row = find.byKey(const ValueKey('plan-row-w1s2'));
        await tester.ensureVisible(row);
        await pumpTimes(tester, 2);
        await tester.tap(row);
        await settleAnimations(tester);
        expect(find.byKey(const ValueKey('plan-details')), findsOneWidget);
      }
      if (tag == 'week4') {
        final four = find.byKey(const ValueKey('plan-other-week-4'));
        await tester.ensureVisible(four);
        await pumpTimes(tester, 2);
        await tester.tap(four);
        await pumpTimes(tester, 4);
        await tester.ensureVisible(find.byKey(const ValueKey('plan-week-4')));
        await pumpTimes(tester, 4);
      }
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/plan_week2_$tag.png'),
      );
    });
  }
}
