import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/run_detail_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// "Time in zone, in colour": on the real run detail screen (`detail`, the
/// app theme), and the splits under it. PNGs come from the CI goldens artifact like the others (see screens_golden_test.dart).
Future<void> golden(WidgetTester tester, String name) async {
  final file = File('test/golden/goldens/$name.png');
  expect(
    file.existsSync() || autoUpdateGoldenFiles,
    isTrue,
    reason: 'golden $name.png missing: commit it from the CI goldens artifact',
  );
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void main() {
  for (final h in [800, 640]) {
    testWidgets('run detail: time in zone, 360 x $h', (tester) async {
      tester.view.physicalSize = Size(360 * 3, h * 3.0);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      // Z1 to Z4 in turn, no reading for the last 18 %.
      final base = freeRunFile(
        n: 81,
        start: DateTime.utc(2026, 10, 2, 6),
        seconds: 2400,
      );
      final run = base.copyWith(
        samples: [
          for (final s in base.samples)
            s.copyWith(
              hr: switch (s.tMs ~/ 1000) {
                < 240 => 100,
                < 960 => 125,
                < 1700 => 145,
                < 1960 => 165,
                _ => null,
              },
            ),
        ],
      );
      await pumpApp(
        tester,
        fakeServices(files: [run]),
        home: RunDetailScreen(runId: run.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(tester, find.byKey(const ValueKey('time-in-zone')));
      await settleAnimations(tester);
      await golden(tester, 'time_in_zone_detail_360x$h');
    });

    testWidgets('run detail: time in zone, no heart rate, 360 x $h', (
      tester,
    ) async {
      tester.view.physicalSize = Size(360 * 3, h * 3.0);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final run = freeRunFile(
        n: 82,
        start: DateTime.utc(2026, 10, 2, 6),
        seconds: 2400,
        hr: false,
      );
      await pumpApp(
        tester,
        fakeServices(files: [run]),
        home: RunDetailScreen(runId: run.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(tester, find.byKey(const ValueKey('time-in-zone')));
      await settleAnimations(tester);
      await golden(tester, 'time_in_zone_no_hr_360x$h');
    });

    testWidgets('what counted, with stops and a gap, 360 x $h', (tester) async {
      tester.view.physicalSize = Size(360 * 3, h * 3.0);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final run = withStops(
        freeRunFile(n: 83, start: DateTime.utc(2026, 10, 2, 6), seconds: 2460),
        stops: const [
          engine.Span(800000, 870000, auto: true),
          engine.Span(1600000, 1620000),
        ],
        gaps: const [engine.Span(2100000, 2145000)],
      );
      await pumpApp(
        tester,
        fakeServices(files: [run]),
        home: RunDetailScreen(runId: run.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(tester, find.byKey(const ValueKey('time-in-zone')));
      await settleAnimations(tester);
      await golden(tester, 'what_counted_stops_360x$h');
    });
  }

  for (final (h, scale, tag) in [(800.0, 1.0, ''), (640.0, 1.3, '_13')]) {
    testWidgets('splits with stops, 360 x ${h.toInt()}$tag', (tester) async {
      tester.view.physicalSize = Size(360 * 3, h * 3);
      tester.view.devicePixelRatio = 3;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final run = withStops(
        freeRunFile(n: 84, start: DateTime.utc(2026, 10, 2, 6), seconds: 2460),
        stops: const [
          engine.Span(800000, 870000, auto: true),
          engine.Span(1600000, 1620000),
        ],
      );
      await pumpApp(
        tester,
        fakeServices(files: [run]),
        home: RunDetailScreen(runId: run.id),
      );
      await pumpTimes(tester, 6);
      final split = find.byKey(const ValueKey('split-3'));
      await scrollTo(tester, split);
      await settleAnimations(tester);
      expect(tester.takeException(), isNull);
      await golden(tester, 'splits_stops_360x${h.toInt()}$tag');
      await scrollTo(tester, find.byKey(const ValueKey('splits-elapsed')));
      await tester.tap(find.byKey(const ValueKey('splits-elapsed')));
      await settleAnimations(tester);
      await golden(tester, 'splits_elapsed_360x${h.toInt()}$tag');
      await scrollTo(tester, split);
      await tester.tap(split);
      await pumpTimes(tester, 6);
      await settleAnimations(tester);
      await golden(tester, 'splits_details_360x${h.toInt()}$tag');
    });
  }
  testWidgets('splits beside a recording gap, 360 x 800', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final run = withStops(
      freeRunFile(n: 85, start: DateTime.utc(2026, 10, 2, 6), seconds: 2460),
      gaps: const [engine.Span(900000, 1000000)],
      gapJumpM: 1200,
    );
    await pumpApp(
      tester,
      fakeServices(files: [run]),
      home: RunDetailScreen(runId: run.id),
    );
    await pumpTimes(tester, 6);
    await scrollTo(tester, find.byKey(const ValueKey('split-4')));
    await settleAnimations(tester);
    expect(tester.takeException(), isNull);
    await golden(tester, 'splits_gap_360x800');
  });
}
