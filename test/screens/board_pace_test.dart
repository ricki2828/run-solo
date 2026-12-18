import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/screens/trail_board_screen.dart';
import 'package:run_solo/state/courses.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The boards' "True pace | Actual" switch. Three parkruns where the best on
/// True Pace (run 2, slower, on a hot day) is not the best on the clock
/// (run 3).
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

  AppServices parkruns(List<engine.RunFile> f) => fakeServices(
    files: f,
    sidecars: {f[1].id: engine.RunSidecar(runId: f[1].id, weather: hot)},
  );

  Future<void> tall(WidgetTester tester) async {
    await pumpTimes(tester, 6);
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpTimes(tester, 8);
  }

  Future<void> choose(WidgetTester tester, String which) async {
    await tester.tap(find.byKey(ValueKey('board-pace-$which')));
    await pumpTimes(tester, 8);
  }

  testWidgets('the course board re-ranks on the clock', (tester) async {
    final f = files();
    final runs = await parkruns(f).history.list();
    final course = courseIdOf(runs.first)!;
    final truth = CourseBoard.fold(runs, course, now: now());
    final actual = CourseBoard.fold(runs, course, now: now(), actual: true);
    expect(
      [for (final e in truth.ranked) e.run.id],
      [f[1].id, f[2].id, f[0].id],
    );
    expect(
      [for (final e in actual.ranked) e.run.id],
      [f[2].id, f[1].id, f[0].id],
    );
    for (final e in truth.ranked) {
      expect(e.rankSeconds, e.trueSeconds);
    }
    for (final e in actual.ranked) {
      expect(e.rankSeconds, e.finishSeconds);
    }
  });

  testWidgets('a distance board shows its avg pace, on the figure ranking it', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpApp(
      tester,
      parkruns(files()),
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await tall(tester);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();

    String text(String key) =>
        tester.widget<Text>(find.byKey(ValueKey(key))).data!;
    // "m:ss" over 5 km -> "m:ss/km".
    String paceOf(String clock) {
      final p = clock.split(':');
      final per = ((int.parse(p[0]) * 60 + int.parse(p[1])) / 5).round();
      return '${per ~/ 60}:${(per % 60).toString().padLeft(2, '0')}/km';
    }

    expect(
      text('board-hero-pace'),
      '${paceOf(text('board-hero'))} avg true pace',
    );
    await choose(tester, 'actual');
    expect(text('board-hero-pace'), '${paceOf(text('board-hero'))} avg pace');
    // Every row carries its own pace under its time, and none overflows.
    expect(find.textContaining('/km'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('each switch marks its own best as seen', (tester) async {
    final f = files();
    final services = parkruns(f);
    await pumpApp(
      tester,
      services,
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await tall(tester);
    await tester.pump(const Duration(milliseconds: 800));
    await tester.pump();
    Map<String, String> seen() => services.settings.settings.pbSeen;
    expect(seen()['be:5000'], f[1].id);
    expect(seen().containsKey('be:5000|actual'), isFalse);

    await choose(tester, 'actual');
    expect(seen()['be:5000'], f[1].id);
    expect(seen()['be:5000|actual'], f[2].id);

    await choose(tester, 'true');
    expect(seen()['be:5000'], f[1].id);
    expect(seen()['be:5000|actual'], f[2].id);
  });

  testWidgets('the trail board rows follow the switch', (tester) async {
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
      final a = const engine.RunEngine().analyze(
        f,
        sidecar: sidecar,
        now: now(),
      );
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

    final runs = [
      trailRun(1, 420, onHotDay: true),
      trailRun(2, 400),
      trailRun(3, 435),
    ];
    await pumpApp(
      tester,
      fakeServices(runs: runs),
      home: TrailBoardScreen(trailKey: 'trail:${runs.first.id}'),
    );
    await tall(tester);

    // The days of the rows, top to bottom.
    List<String> order() {
      final y = {
        for (final day in const ['12 Sep', '20 Sep', '28 Sep'])
          day: tester.getTopLeft(find.textContaining('$day · ').last).dy,
      };
      return y.keys.toList()..sort((a, b) => y[a]!.compareTo(y[b]!));
    }

    expect(order(), ['12 Sep', '20 Sep', '28 Sep']);
    await choose(tester, 'actual');
    expect(order(), ['20 Sep', '12 Sep', '28 Sep']);
    expect(find.textContaining('heat left in.'), findsOneWidget);
    expect(find.textContaining('actual time'), findsNothing);
  });

  testWidgets(
    'Progress Boards: 5K card follows switch, NEW BEST stays True pace',
    (tester) async {
      await pumpApp(
        tester,
        parkruns(files()),
        home: underLedger(const ProgressScreen(initialTab: ProgressTab.boards)),
      );
      await tall(tester);
      final card = find.byKey(const ValueKey('board-card-be:5000'));
      Finder inCard(String text) =>
          find.descendant(of: card, matching: find.textContaining(text));
      final strip = find.byKey(const ValueKey('boards-latest-best'));
      final stripOnTrue = strip.evaluate().length;
      expect(inCard('24:31'), findsNothing);

      await choose(tester, 'actual');
      expect(inCard('24:31'), findsOneWidget);
      // NEW BEST stays True Pace: switching to Actual does not mint a strip.
      expect(strip.evaluate().length, stripOnTrue);
    },
  );
}
