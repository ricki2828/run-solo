import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The goal result had no golden: a goal that was reached and one that
/// was not.
void main() {
  final cases = {
    'reached': engine.SessionSpec.goalDistance(3000, '3K'),
    'not_reached': engine.SessionSpec.goalDistance(42195, 'Marathon'),
  };
  for (final MapEntry(key: name, value: spec) in cases.entries) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1.0 ? '' : '_text13';
      testWidgets('goal result $name 360x800 x$scale', (tester) async {
        if (scale != 1.0) {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        }
        final run = freeRunFile(
          n: 1,
          start: DateTime.utc(2026, 9, 20, 6),
          seconds: 2000,
        ).copyWith(mode: engine.RunMode.intervals, session: spec);
        await pumpApp(
          tester,
          fakeServices(files: [run]),
          pushRoute: Routes.verdict,
          pushArguments: run.id,
        );
        tester.view.physicalSize = const Size(1080, 800 * 3);
        await pumpTimes(tester, 8);
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('goal-result-figure')),
          findsOneWidget,
        );
        final golden = 'goal_result_${name}_360x800$suffix.png';
        expect(
          File('test/golden/goldens/$golden').existsSync() ||
              autoUpdateGoldenFiles,
          isTrue,
        );
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/$golden'),
        );
      });
    }
  }
}
