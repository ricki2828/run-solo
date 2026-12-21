import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart' show RecordMode;
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/trend_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// Empty states carry the bundled spot art (no new assets): trends, the
/// 12-minute test trend and a board with one run.
Future<void> golden(WidgetTester tester, String name) async {
  expect(
    File('test/golden/goldens/$name.png').existsSync() || autoUpdateGoldenFiles,
    isTrue,
    reason: 'golden $name.png missing: commit it from the CI goldens release',
  );
  await precacheArt(tester);
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void main() {
  Future<void> phone(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
  }

  testWidgets('trends: no 4x4 yet', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: const TrendScreen(initial: RecordMode.intervals),
    );
    await phone(tester);
    expect(find.byKey(const ValueKey('trend-empty')), findsOneWidget);
    await golden(tester, 'trend_empty_art_360x640');
  });

  testWidgets('trends: no 12-minute test yet', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: const TrendScreen(initial: RecordMode.intervals),
    );
    await phone(tester);
    await tester.tap(find.text('Test'));
    await pumpTimes(tester, 4);
    // The chips' selection fade must finish before the capture.
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('cooper-trend-empty')), findsOneWidget);
    await golden(tester, 'trend_cooper_empty_art_360x640');
  });

  testWidgets('board: one run, no chart yet', (tester) async {
    await pumpApp(
      tester,
      fakeServices(
        files: [
          freeRunFile(
            n: 1,
            start: DateTime.utc(2026, 7, 15, 6),
            seconds: 40 * 60,
          ),
        ],
      ),
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await phone(tester);
    await tester.pump(const Duration(milliseconds: 700));
    expect(find.byKey(const ValueKey('board-chart-empty')), findsOneWidget);
    await golden(tester, 'board_chart_empty_art_360x640');
  });
}
