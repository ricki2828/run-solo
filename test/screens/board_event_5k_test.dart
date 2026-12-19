import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/event_names.dart';
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/state/boards.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/recent_bars_chart.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// Event runs on the 5K board (K1): highlighted bars and rows, the official
/// time in brackets beside the watch time, and the coach's pb agreeing with
/// the board.
void main() {
  List<engine.RunFile> files() => [
    for (final (i, mps) in const [3.2, 3.35, 3.4].indexed)
      eventRunFile(
        n: i + 1,
        start: DateTime.utc(2026, 8, 29, 6).add(Duration(days: 7 * i)),
        eventName: kEventNames.parkrun,
        mps: mps,
      ),
    // A plain 6 km Free run: its 5K is no event run, so no tag or accent.
    freeRunFile(n: 20, start: DateTime.utc(2026, 8, 20, 6), seconds: 2100),
  ];

  Future<void> pumpBoard(WidgetTester tester, double scale) async {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    final f = files();
    // The GPS 5K of the last run is ~24:30; its official time is later (the
    // official clock starts at the gun, the watch at your own start).
    final sidecar = engine.RunSidecar(runId: f[2].id)
        .withParkrun(const engine.ParkrunInfo(officialTimeSeconds: 1485));
    await pumpApp(
      tester,
      fakeServices(files: f, sidecars: {f[2].id: sidecar}),
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await pumpTimes(tester, 6);
    tester.view.physicalSize = const Size(1080, 6000);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpTimes(tester, 8);
    await tester.pump(const Duration(milliseconds: 800));
  }

  for (final scale in [1.0, 1.3]) {
    testWidgets(
      'event runs are tagged and accented on the 5K board ($scale x)',
      (tester) async {
        await pumpBoard(tester, scale);
        final f = files();
        for (final r in f.take(3)) {
          expect(
            find.byKey(ValueKey('board-row-event-${r.id}')),
            findsOneWidget,
          );
        }
        // The Free run is on the board, with no event tag.
        expect(find.byKey(ValueKey('board-row-${f.last.id}')), findsOneWidget);
        expect(
          find.byKey(ValueKey('board-row-event-${f.last.id}')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('board-event-key')), findsOneWidget);
        final chart = tester.widget<RecentBarsChart>(
          find.byType(RecentBarsChart),
        );
        expect(chart.points, isNotEmpty);
        expect(chart.points.where((p) => p.accent).length, 3);
        expect(chart.points.where((p) => !p.accent).length, 1);
        final t = Theme.of(tester.element(find.byType(RecentBarsChart)))
            .extension<RunSoloTokens>()!;
        expect(chart.accentColor, t.typeGoal);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('the official time rides in brackets beside the watch time', (
    tester,
  ) async {
    await pumpBoard(tester, 1.3);
    // 1485 s = 24:45: under the Actual figure of that one row (True pace).
    final id = files()[2].id;
    expect(find.byKey(ValueKey('board-row-official-$id')), findsOneWidget);
    expect(find.text('(24:45)'), findsOneWidget);
    // The hero (this run is the best) carries the tag and the official time.
    expect(find.byKey(const ValueKey('board-hero-event')), findsOneWidget);
    expect(find.textContaining('Official time 24:45'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  group('the coach pb follows the board', () {
    DateTime d(int n) => DateTime.utc(2026, 8, 1).add(Duration(days: n));
    engine.BoardInput plain(String id, int n, int sec) => engine.BoardInput(
      runId: id,
      date: d(n),
      mode: engine.RunMode.free,
      efforts: {
        engine.BestEffortDistance.k5: engine.BestEffort(
          distance: engine.BestEffortDistance.k5,
          elapsedMs: sec * 1000,
          startMs: 0,
          startOffsetM: 0,
          splitsMs: const [],
        ),
      },
    );
    engine.BoardInput event(
      String id,
      int n, {
      required double distM,
      required int elapsedMs,
      int? officialMs,
    }) => engine.BoardInput(
      runId: id,
      date: d(n),
      mode: engine.RunMode.intervals,
      comparisonKey: 'parkrun:albert',
      runDistanceM: distM,
      runElapsedMs: elapsedMs,
      officialTimeMs: officialMs,
    );

    test('a GPS-short event run that wins the board is a coach pb', () {
      final old = plain('a', 0, 1500);
      final mine = event('b', 7, distM: 4930, elapsedMs: 1450000);
      final pb = Boards.pbOf(mine, [old, mine], waiting: false);
      expect(pb?.wire, '5k');
      expect(pb?.seconds, 1450);
      final board = engine.Leaderboards.fold([old, mine])['be:5000']!;
      expect(board.rankOf('b'), 1);
    });

    test('an official-time-only event run counts the same way', () {
      final old = plain('a', 0, 1500);
      final mine = event(
        'b',
        7,
        distM: 4500,
        elapsedMs: 1400000,
        officialMs: 1460000,
      );
      expect(Boards.pbOf(mine, [old, mine], waiting: false)?.seconds, 1460);
    });

    test('slower than the board is no pb, for the chip and the coach', () {
      final old = plain('a', 0, 1400);
      final mine = event('b', 7, distM: 4930, elapsedMs: 1450000);
      expect(Boards.pbOf(mine, [old, mine], waiting: false), isNull);
      final board = engine.Leaderboards.fold([old, mine])['be:5000']!;
      expect(board.rankOf('b'), 2);
    });
  });

  testWidgets('a GPS-short event run counts; official time alone counts', (
    tester,
  ) async {
    final start = DateTime.utc(2026, 8, 29, 6);
    // 4.93 km on GPS, no warm-up, nothing entered: counts at elapsed time.
    final near = eventRunFile(
      n: 1,
      start: start,
      eventName: kEventNames.parkrun,
      mps: 3.3,
      workM: 4930,
      warmup: false,
    );
    // 4.60 km: too short to count on GPS, so only its official time does.
    final far = eventRunFile(
      n: 2,
      start: start.add(const Duration(days: 7)),
      eventName: kEventNames.parkrun,
      mps: 3.3,
      workM: 4600,
      warmup: false,
    );
    final off = engine.RunSidecar(runId: far.id)
        .withParkrun(const engine.ParkrunInfo(officialTimeSeconds: 1500));
    final services = fakeServices(files: [near, far], sidecars: {far.id: off});
    final board = (await services.history.boards()).byKey['be:5000']!;
    expect(board.length, 2);
    final byId = {for (final r in board.ranked) r.runId: r};
    expect(byId[near.id]!.isEvent, isTrue);
    expect(byId[near.id]!.official, isFalse);
    expect(byId[near.id]!.metric, closeTo(4930 / 3.3, 5));
    expect(byId[far.id]!.official, isTrue);
    expect(byId[far.id]!.metric, 1500);
  });

  test('K1: the event name only comes from the flavour config', () async {
    final r = await Process.run('python3', ['tools/check_event_names.py']);
    expect(r.exitCode, 0, reason: '${r.stdout}${r.stderr}');
  });
}
