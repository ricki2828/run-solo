import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';

import '../helpers.dart';

/// Direction B "Your pack" Progress tab at day 1, week 2 and month 3.
void main() {
  for (final stage in ['day1', 'week2', 'month3']) {
    testWidgets('progress B $stage 360x800', (tester) async {
      await pumpApp(
        tester,
        fakeServices(),
        home: underLedger(
          ProgressScreen(snapshot: ProgressSnapshot.sample(stage)),
        ),
      );
      tester.view.physicalSize = const Size(1080, 800 * 3);
      await pumpTimes(tester, 8);
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('pack-panel')), findsOneWidget);
      if (stage == 'day1') {
        expect(find.byKey(const ValueKey('pack-empty')), findsOneWidget);
      } else {
        expect(find.byKey(const ValueKey('pack-histogram')), findsOneWidget);
        expect(
          find.byKey(const ValueKey('progress-streak-tile')),
          findsOneWidget,
        );
        expect(
          find.byKey(const ValueKey('progress-distance-tile')),
          findsOneWidget,
        );
      }
      final name = 'progress_b_${stage}_360x800';
      expect(
        File('test/golden/goldens/$name.png').existsSync() ||
            autoUpdateGoldenFiles,
        isTrue,
      );
      await precacheArt(tester);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }

  // The Cobalt Streak and Teal Distance tap-to-sheet charts, at text 1.0 and 1.3.
  for (final stage in ['week2', 'month3']) {
    for (final (tileKey, label) in [
      (const ValueKey('progress-streak-tile'), 'consistency'),
      (const ValueKey('progress-distance-tile'), 'distance'),
    ]) {
      for (final scale in [1.0, 1.3]) {
        final suffix = scale == 1.0 ? '' : '_text13';
        testWidgets('progress B $stage $label chart 360x800 x$scale', (
          tester,
        ) async {
          if (scale != 1.0) {
            tester.platformDispatcher.textScaleFactorTestValue = scale;
            addTearDown(
              tester.platformDispatcher.clearTextScaleFactorTestValue,
            );
          }
          await pumpApp(
            tester,
            fakeServices(),
            home: underLedger(
              ProgressScreen(snapshot: ProgressSnapshot.sample(stage)),
            ),
          );
          tester.view.physicalSize = const Size(1080, 800 * 3);
          await pumpTimes(tester, 8);
          await tester.ensureVisible(find.byKey(tileKey));
          await tester.pump();
          await tester.tap(find.byKey(tileKey));
          await settleAnimations(tester);
          expect(tester.takeException(), isNull);
          expect(find.byKey(const ValueKey('pack-statement')), findsWidgets);
          if (label == 'consistency') {
            expect(
              find.byKey(const ValueKey('pack-week-labels')),
              findsOneWidget,
            );
          }
          final name = 'progress_b_${stage}_${label}_360x800$suffix';
          expect(
            File('test/golden/goldens/$name.png').existsSync() ||
                autoUpdateGoldenFiles,
            isTrue,
          );
          await precacheArt(tester);
          await expectLater(
            find.byType(MaterialApp),
            matchesGoldenFile('goldens/$name.png'),
          );
        });
      }
    }
  }
}
