import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/run_detail_screen.dart';

import '../helpers.dart';
import '../screens/tagged_5k_fixtures.dart';

/// A tagged run with a break in its trace: its place on the 5K board, and the
/// line on its own page.
void main() {
  for (final scale in [1.0, 1.3]) {
    final tail = scale == 1 ? '10' : '13';
    testWidgets('board, text $tail', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(
        tester,
        taggedServices(),
        home: const BoardDetailScreen(boardKey: 'be:5000'),
      );
      await pumpTimes(tester, 6);
      tester.view.physicalSize = const Size(1080, 3600);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await pumpTimes(tester, 8);
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/tagged_5k_board_$tail.png'),
      );
    });

    testWidgets('run page, text $tail', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(
        tester,
        taggedServices(),
        home: RunDetailScreen(runId: pausedFiveK().id),
      );
      await pumpTimes(tester, 6);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('event-untag')),
        300,
      );
      await pumpTimes(tester, 6);
      await tester.pump(const Duration(milliseconds: 800));
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/tagged_5k_run_page_$tail.png'),
      );
    });
  }
}
