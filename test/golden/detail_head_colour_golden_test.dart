import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/run_detail_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The run detail head's two states the other goldens never reach: a best of
/// the year (lime NEW BEST chip, a long custom title) and a treadmill test
/// (the tag line under the figures), at text 1.0 and 1.3.
void main() {
  final d1 = DateTime.utc(2026, 9, 10, 6);

  for (final scale in [1.0, 1.3]) {
    final suffix = scale == 1.0 ? '' : '_13';

    Future<void> golden(WidgetTester tester, String name) async {
      final file = File('test/golden/goldens/$name.png');
      expect(file.existsSync() || autoUpdateGoldenFiles, isTrue);
      await precacheArt(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    }

    testWidgets('detail head: best of the year, long title x$scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final r1 = fourByFourFile(n: 1, start: d1, workSecPerKm: 284);
      final r2 = fourByFourFile(
        n: 2,
        start: DateTime.utc(2026, 9, 14, 6),
        workSecPerKm: 282,
      );
      final r3 = fourByFourFile(
        n: 3,
        start: DateTime.utc(2026, 9, 18, 6),
        workSecPerKm: 255,
      );
      await pumpApp(
        tester,
        fakeServices(
          files: [r1, r2, r3],
          sidecars: {
            r3.id: engine.RunSidecar(
              runId: r3.id,
              title: 'Tuesday hill repeats before the long weekend',
            ),
          },
        ),
        home: RunDetailScreen(runId: r3.id),
      );
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      await pumpTimes(tester, 6);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('detail-record-chip')), findsOneWidget);
      await golden(tester, 'detail_head_best_360x640$suffix');
    });

    testWidgets('detail head: treadmill test x$scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final r = cooperBeltFile(n: 1, start: d1);
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      await pumpTimes(tester, 6);
      expect(tester.takeException(), isNull);
      expect(
        find.byKey(const ValueKey('detail-treadmill-tag')),
        findsOneWidget,
      );
      await golden(tester, 'detail_head_treadmill_360x640$suffix');
    });
  }
}
