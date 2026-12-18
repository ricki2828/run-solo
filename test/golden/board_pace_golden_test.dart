import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/course_board_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/screens/trail_board_screen.dart';
import 'package:run_solo/state/courses.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The boards' "True pace | Actual" switch: three parkruns where the best on
/// True Pace (a slower run on a hot day) is not the best on the clock.
void main() {
  final hot = engine.WeatherRecord(
    status: engine.WeatherStatus.ok,
    fetchedAt: DateTime.utc(2026, 9, 1),
    latR: -33.9,
    lonR: 151.2,
    tempC: 30,
    rh: 65,
    dewPointC: 22,
    adj: engine.HeatModel.of(tempC: 30, dewPointC: 22).fraction,
  ).toJson();

  List<engine.RunFile> files() => [
    for (final (i, mps) in const [3.2, 3.35, 3.4].indexed)
      eventRunFile(
        n: i + 1,
        start: DateTime.utc(2026, 8, 29, 6).add(Duration(days: 7 * i)),
        eventName: 'parkrun',
        mps: mps,
      ),
  ];

  Map<String, engine.RunSidecar> sidecars(List<engine.RunFile> f) => {
    f[1].id: engine.RunSidecar(runId: f[1].id, weather: hot),
  };

  Future<void> shot(
    WidgetTester tester,
    Widget home,
    String name,
    double scale, {
    required bool actual,
    AppServices? given,
  }) async {
    final f = files();
    final services = given ?? fakeServices(files: f, sidecars: sidecars(f));
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, services, home: home);
    await pumpTimes(tester, 6);
    tester.view.physicalSize = const Size(1080, 2000 * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpTimes(tester, 6);
    if (actual) {
      await tester.tap(find.byKey(const ValueKey('board-pace-actual')));
      await pumpTimes(tester, 6);
      expect(services.settings.settings.boardsActual, isTrue);
    }
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile(
        'goldens/pace_${name}_${actual ? 'actual' : 'true'}_'
        '${scale == 1 ? '10' : '13'}.png',
      ),
    );
  }

  RunSummary trailRun(int n, int secPerKm, {bool onHotDay = false}) {
    final f = trailLoopRun(
      n: n,
      start: DateTime.utc(2026, 9, 4 + 8 * n, 6),
      secPerKm: secPerKm,
    );
    final sidecar = engine.RunSidecar(
      runId: f.id,
      street: 'Kastro',
      weather: onHotDay ? hot : null,
    );
    final a = const engine.RunEngine().analyze(f, sidecar: sidecar, now: now());
    return RunSummary(
      id: f.id,
      mode: RecordMode.trail,
      start: f.start,
      durationMs: f.end.difference(f.start).inMilliseconds,
      distanceM: f.distanceM,
      laps: 0,
      street: 'Kastro',
      row: IndexRow.of(f, a, null, sidecar: sidecar),
    );
  }

  for (final actual in [false, true]) {
    for (final scale in [1.0, 1.3]) {
      final tag = '${actual ? 'actual' : 'true pace'} x$scale';
      testWidgets('overview, $tag', (tester) async {
        await shot(
          tester,
          underLedger(const ProgressScreen(initialTab: ProgressTab.boards)),
          'overview',
          scale,
          actual: actual,
        );
      });
      testWidgets('5K board, $tag', (tester) async {
        await shot(
          tester,
          const BoardDetailScreen(boardKey: 'be:5000'),
          'detail',
          scale,
          actual: actual,
        );
      });
      testWidgets('trail board, $tag', (tester) async {
        final runs = [
          trailRun(1, 420, onHotDay: true),
          trailRun(2, 400),
          trailRun(3, 435),
        ];
        await shot(
          tester,
          TrailBoardScreen(trailKey: 'trail:${runs.first.id}'),
          'trail',
          scale,
          actual: actual,
          given: fakeServices(runs: runs),
        );
      });
      testWidgets('course board, $tag', (tester) async {
        final f = files();
        final services = fakeServices(files: f, sidecars: sidecars(f));
        final course = courseIdOf((await services.history.list()).first)!;
        await shot(
          tester,
          CourseBoardScreen(courseId: course),
          'course',
          scale,
          actual: actual,
        );
      });
    }
  }

  test('the choice survives a restart; older settings read True pace', () {
    final on = const AppSettings().copyWith(boardsActual: true);
    expect(AppSettings.fromJson(on.toJson()).boardsActual, isTrue);
    expect(AppSettings.fromJson(const {}).boardsActual, isFalse);
  });

  testWidgets('a flat, cool board has no switch', (tester) async {
    await pumpApp(
      tester,
      fakeServices(files: files()),
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('board-hero')), findsOneWidget);
    expect(find.byKey(const ValueKey('board-pace-switch')), findsNothing);
  });
}
