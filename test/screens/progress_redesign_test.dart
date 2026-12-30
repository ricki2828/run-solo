import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/boards_overview.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/courses.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/hero_colour.dart';
import 'package:run_solo/theme/lanes.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

void main() {
  final base = testNow.toUtc().subtract(const Duration(hours: 2));

  engine.RunFile goalDistanceRun(
    int n,
    DateTime start, {
    required int metres,
    required String name,
    int secPerKm = 300,
  }) {
    final seconds = (metres / 1000 * secPerKm).round() + 60;
    return freeRunFile(
      n: n,
      start: start,
      seconds: seconds,
      secPerKm: secPerKm,
    ).copyWith(
      mode: engine.RunMode.intervals,
      session: engine.SessionSpec.goalDistance(metres, name),
    );
  }

  engine.RunFile goalTimeRun(
    int n,
    DateTime start, {
    required int targetSec,
    required String name,
    int secPerKm = 300,
  }) =>
      freeRunFile(
        n: n,
        start: start,
        seconds: targetSec + 60,
        secPerKm: secPerKm,
      ).copyWith(
        mode: engine.RunMode.intervals,
        session: engine.SessionSpec.goalTime(targetSec, name),
      );

  RunSummary trailSummary(int n, DateTime start, {int secPerKm = 400}) {
    final f = trailLoopRun(n: n, start: start, secPerKm: secPerKm);
    final sidecar = engine.RunSidecar(runId: f.id, street: 'Mt Coot-tha');
    final a = const engine.RunEngine().analyze(f, sidecar: sidecar, now: base);
    return RunSummary(
      id: f.id,
      mode: RecordMode.trail,
      start: f.start,
      durationMs: f.end.difference(f.start).inMilliseconds,
      distanceM: f.distanceM,
      laps: 0,
      street: 'Mt Coot-tha',
      row: IndexRow.of(f, a, null, sidecar: sidecar),
    );
  }

  group('P1 + P4: OVERVIEW | BOARDS toggle, no 5K PACE at top, tap-to-sheet', () {
    testWidgets(
      '5K PACE is removed from top; OVERVIEW and BOARDS toggle cleanly',
      (tester) async {
        await pumpApp(
          tester,
          fakeServices(
            files: [
              goalDistanceRun(
                1,
                base.subtract(const Duration(days: 5)),
                metres: 8000,
                name: '8 km',
                secPerKm: 310,
              ),
              goalDistanceRun(
                2,
                base,
                metres: 8000,
                name: '8 km',
                secPerKm: 295,
              ),
            ],
          ),
          home: underLedger(
            ProgressScreen(snapshot: ProgressSnapshot.sample('month3')),
          ),
        );
        await pumpTimes(tester, 8);

        // No 5K PACE top option anywhere.
        expect(find.text('5K PACE'), findsNothing);
        expect(find.byKey(const ValueKey('pack-chip-0')), findsNothing);

        // Top OVERVIEW | BOARDS segmented pill exists.
        expect(
          find.byKey(const ValueKey('progress-tab-overview')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('progress-tab-boards')),
          findsOneWidget,
        );

        // Overview starts active: Pack hero + Cobalt Streak + Teal Last Week visible.
        expect(find.byKey(const ValueKey('pack-panel')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('progress-streak-tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('progress-distance-tile')),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('boards-overview')), findsNothing);

        // Switch to BOARDS tab.
        await tester.tap(find.byKey(const ValueKey('progress-tab-boards')));
        await pumpTimes(tester, 8);
        expect(find.byKey(const ValueKey('boards-overview')), findsOneWidget);
        expect(find.byKey(const ValueKey('pack-panel')), findsNothing);

        // Switch back to OVERVIEW tab.
        await tester.tap(find.byKey(const ValueKey('progress-tab-overview')));
        await pumpTimes(tester, 8);
        expect(find.byKey(const ValueKey('pack-panel')), findsOneWidget);
        expect(find.byKey(const ValueKey('boards-overview')), findsNothing);
      },
    );

    testWidgets(
      'Streak and Last Week compact tiles open full Cobalt/Teal sheets on tap',
      (tester) async {
        await pumpApp(
          tester,
          fakeServices(),
          home: underLedger(
            ProgressScreen(snapshot: ProgressSnapshot.sample('month3')),
          ),
        );
        await pumpTimes(tester, 8);

        // Tap Streak tile -> opens 8-week Cobalt sheet.
        await tester.tap(find.byKey(const ValueKey('progress-streak-tile')));
        await pumpTimes(tester, 8);
        final streakSheet = find.byKey(const ValueKey('progress-streak-sheet'));
        expect(streakSheet, findsOneWidget);
        final cobaltCard = tester.widget<Container>(
          find.descendant(
            of: streakSheet,
            matching: find.byKey(const ValueKey('streak-sheet-card')),
          ),
        );
        expect(
          (cobaltCard.decoration! as BoxDecoration).color,
          HeroColour.cobalt,
        );
        expect(find.byKey(const ValueKey('pack-week-labels')), findsOneWidget);

        // Contrast check inside Cobalt sheet.
        for (final t in tester.widgetList<Text>(
          find.descendant(of: streakSheet, matching: find.byType(Text)),
        )) {
          final c = t.style?.color;
          if (c != null) {
            expect(
              contrastRatio(c, HeroColour.cobalt),
              greaterThanOrEqualTo(4.5),
              reason: 'Text "${t.data}" colour $c on cobalt',
            );
          }
        }

        // Close sheet and tap Last Week Distance tile -> opens 7-day Teal sheet.
        Navigator.of(tester.element(streakSheet)).pop();
        await pumpTimes(tester, 8);
        expect(streakSheet, findsNothing);

        await tester.tap(find.byKey(const ValueKey('progress-distance-tile')));
        await pumpTimes(tester, 8);
        final distSheet = find.byKey(const ValueKey('progress-distance-sheet'));
        expect(distSheet, findsOneWidget);
        final tealCard = tester.widget<Container>(
          find.descendant(
            of: distSheet,
            matching: find.byKey(const ValueKey('distance-sheet-card')),
          ),
        );
        expect((tealCard.decoration! as BoxDecoration).color, HeroColour.teal);
        expect(find.byKey(const ValueKey('pack-longest-day')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets('Overview Recent Boards peek jumps straight to BOARDS tab', (
      tester,
    ) async {
      await pumpApp(
        tester,
        fakeServices(
          files: [goalDistanceRun(1, base, metres: 8000, name: '8 km')],
        ),
        home: underLedger(
          ProgressScreen(snapshot: ProgressSnapshot.sample('month3')),
        ),
      );
      await useTallPhoneView(tester);
      await pumpTimes(tester, 8);
      expect(
        find.byKey(const ValueKey('progress-recent-boards')),
        findsOneWidget,
      );
      expect(find.text('8km board'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('progress-see-all-boards')));
      await pumpTimes(tester, 8);
      expect(find.byKey(const ValueKey('boards-overview')), findsOneWidget);
    });
  });

  group('P2 + P3: Last-done-first sorting, Trails unified, primary tie-breaker', () {
    testWidgets(
      'orders boards by last done incl. Trails and places 8km board ahead of its 5K/1km slices',
      (tester) async {
        // Dates (newest -> oldest):
        // - Today (base): 8km goal run -> goal:d8000 + incidental be:5000, be:1609, be:1000
        // - 2d ago: Norwegian 4x4 -> t240x*
        // - 5d ago: Mt Coot-tha trail (2 runs: 12d ago & 5d ago) -> trail:<id>
        // - 8d ago: 45 min goal run -> goal:t2700
        // - 21d ago: 12-minute test -> cooper
        final r8kOld = goalDistanceRun(
          10,
          base.subtract(const Duration(days: 14)),
          metres: 8000,
          name: '8 km',
          secPerKm: 315,
        );
        final r8kNew = goalDistanceRun(
          11,
          base,
          metres: 8000,
          name: '8 km',
          secPerKm: 295,
        );
        final r4x4 = fourByFourFile(
          n: 12,
          start: base.subtract(const Duration(days: 2)),
          workSecPerKm: 275,
        );
        final r45m = goalTimeRun(
          13,
          base.subtract(const Duration(days: 8)),
          targetSec: 2700,
          name: '45 min',
          secPerKm: 305,
        );
        final rCooper = cooperTestFile(
          n: 14,
          start: base.subtract(const Duration(days: 21)),
          mps: 4.0,
        );

        final trail1 = trailSummary(
          15,
          base.subtract(const Duration(days: 12)),
          secPerKm: 410,
        );
        final trail2 = trailSummary(
          16,
          base.subtract(const Duration(days: 5)),
          secPerKm: 395,
        );
        final trailKey = 'trail:${trail1.id}';

        // Build summaries for files + trails via MemoryRunStore + extra trail summaries.
        final fileStore = MemoryRunStore(
          files: [r8kOld, r8kNew, r4x4, r45m, rCooper],
          now: () => base,
        );
        final boards = await fileStore.boards();
        final fileRuns = await fileStore.list();
        final allRuns = [...fileRuns, trail1, trail2];

        // Pure sort verification first.
        final sorted = buildSortedBoards(
          boards: boards,
          shown: boards.byKey,
          runs: allRuns,
          units: Units.km,
          courseNames: CourseNamesController(MemoryCourseNamesStore()),
        );
        final keys = [for (final item in sorted) item.key];

        // 8km board MUST be #1, followed immediately by its same-day slices longest-first!
        expect(keys.indexOf('goal:d8000'), 0, reason: 'keys: $keys');
        expect(keys.indexOf('be:5000'), 1, reason: 'keys: $keys');
        expect(keys.indexOf('be:1609'), 2, reason: 'keys: $keys');
        expect(keys.indexOf('be:1000'), 3, reason: 'keys: $keys');

        // Then Norwegian 4x4 (2d ago), Trail (5d ago), 45 min board (8d ago), Cooper (21d ago).
        expect(
          keys.indexOf(engine.ComparisonKey.norwegian4x4),
          lessThan(keys.indexOf(trailKey)),
          reason: '4x4 (2d ago) before trail (5d ago): $keys',
        );
        expect(
          keys.indexOf(trailKey),
          lessThan(keys.indexOf('goal:t2700')),
          reason: 'trail (5d ago) before 45 min goal (8d ago): $keys',
        );
        expect(
          keys.indexOf('goal:t2700'),
          lessThan(keys.indexOf(engine.ComparisonKey.cooper)),
          reason: '45 min goal (8d ago) before 12-min test (21d ago): $keys',
        );

        // Dynamic goal titles (never loose "goal").
        final goal8k = sorted.firstWhere((i) => i.key == 'goal:d8000');
        final goal45m = sorted.firstWhere((i) => i.key == 'goal:t2700');
        expect(goal8k.title, '8km board');
        expect(goal45m.title, '45 min board');

        // Widget verification on BOARDS tab.
        await pumpApp(
          tester,
          fakeServices(files: [r8kOld, r8kNew, r4x4, r45m, rCooper]),
          home: underLedger(
            const ProgressScreen(initialTab: ProgressTab.boards),
          ),
        );
        tester.view.physicalSize = const Size(1080, 4200);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);
        await pumpTimes(tester, 8);

        expect(find.text('45 min board'), findsOneWidget);
        expect(find.text('goal'), findsNothing);
        expect(find.textContaining('NEW BEST · 8KM BOARD'), findsOneWidget);

        // Visual vertical order matches last-done-first with primary tie-breaker.
        // The newest best leads as the strip; its row is not repeated.
        expect(
          find.byKey(const ValueKey('board-card-goal:d8000')),
          findsNothing,
        );
        final y8k = tester
            .getTopLeft(find.byKey(const ValueKey('boards-latest-best')))
            .dy;
        final y5k = tester
            .getTopLeft(find.byKey(const ValueKey('board-card-be:5000')))
            .dy;
        final y4x4 = tester
            .getTopLeft(
              find.byKey(
                const ValueKey(
                  'board-card-${engine.ComparisonKey.norwegian4x4}',
                ),
              ),
            )
            .dy;
        final y45m = tester
            .getTopLeft(find.byKey(const ValueKey('board-card-goal:t2700')))
            .dy;
        final yCooper = tester
            .getTopLeft(find.byKey(const ValueKey('board-card-cooper')))
            .dy;
        expect(y8k, lessThan(y5k));
        expect(y5k, lessThan(y4x4));
        expect(y4x4, lessThan(y45m));
        expect(y45m, lessThan(yCooper));

        // No separate Goals category: goal boards sit under Distance.
        expect(find.byKey(const ValueKey('boards-filter-goal')), findsNothing);
        expect(find.text('Goals'), findsNothing);
        expect(find.text('GOAL'), findsNothing);
        for (final k in ['goal:d8000', 'goal:t2700', 'be:5000']) {
          expect(
            sorted.firstWhere((i) => i.key == k).category,
            BoardCategory.distance,
            reason: k,
          );
        }
        expect(
          sorted.firstWhere((i) => i.key == 'cooper').category,
          BoardCategory.test,
        );
        expect(
          sorted
              .firstWhere((i) => i.key == engine.ComparisonKey.norwegian4x4)
              .category,
          BoardCategory.interval,
        );

        // Distance filter: goal + best-effort boards together, in last-done
        // order; intervals, trails and the test drop out.
        await tester.tap(find.byKey(const ValueKey('boards-filter-distance')));
        await pumpTimes(tester, 4);
        for (final k in ['goal:d8000', 'be:5000', 'goal:t2700']) {
          expect(
            find.byKey(ValueKey('board-card-$k')),
            findsOneWidget,
            reason: k,
          );
        }
        expect(find.byKey(const ValueKey('board-card-cooper')), findsNothing);
        expect(
          find.byKey(
            ValueKey('board-card-${engine.ComparisonKey.norwegian4x4}'),
          ),
          findsNothing,
        );
        expect(
          tester
              .getTopLeft(find.byKey(const ValueKey('board-card-goal:d8000')))
              .dy,
          lessThan(
            tester
                .getTopLeft(find.byKey(const ValueKey('board-card-goal:t2700')))
                .dy,
          ),
        );
      },
    );

    testWidgets(
      'BoardDetailScreen renders dynamic "8KM BOARD" header for goal:d8000',
      (tester) async {
        final r = goalDistanceRun(20, base, metres: 8000, name: '8 km');
        await pumpApp(
          tester,
          fakeServices(
            files: [r],
            settings: const AppSettings(units: Units.km),
          ),
          home: const BoardDetailScreen(boardKey: 'goal:d8000'),
        );
        await pumpTimes(tester, 8);
        expect(find.text('8KM BOARD · 1 RUN'), findsOneWidget);
        expect(find.text('GOAL · 1 RUN'), findsNothing);
      },
    );

    test('boardRecencyLabel counts calendar days cleanly across month/DST edges', () {
      // Calendar-day comparison using UTC midnights prevents 23h DST gaps from
      // collapsing Yesterday into Today.
      expect(
        boardRecencyLabel(DateTime(2026, 9, 27, 8), DateTime(2026, 9, 27, 22)),
        'Today',
      );
      expect(
        boardRecencyLabel(DateTime(2026, 9, 26, 23), DateTime(2026, 9, 27, 7)),
        'Yesterday',
      );
      expect(
        boardRecencyLabel(DateTime(2026, 9, 24, 6), DateTime(2026, 9, 27, 6)),
        '3 days ago',
      );
      expect(
        boardRecencyLabel(DateTime(2026, 9, 20, 6), DateTime(2026, 9, 27, 6)),
        contains('20 Sep'),
      );
    });

    testWidgets(
      'Boards tab marathon-length value does not overflow at 1.3x or 2.0x text',
      (tester) async {
        final half = goalDistanceRun(
          30,
          base,
          metres: 21097,
          name: 'Half',
          secPerKm: 330,
        );
        for (final scale in [1.3, 2.0]) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          await pumpApp(
            tester,
            fakeServices(files: [half]),
            home: underLedger(
              const ProgressScreen(initialTab: ProgressTab.boards),
            ),
          );
          tester.view.physicalSize = const Size(1080, 2400);
          tester.view.devicePixelRatio = 3.0;
          addTearDown(tester.view.reset);
          await pumpTimes(tester, 8);
          expect(tester.takeException(), isNull, reason: 'overflow at x$scale');
        }
      },
    );
  });
}
