import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/theme/hero_colour.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The goal result head: teal and a lime chip for a goal reached, cobalt and
/// no chip for one not reached.
void main() {
  final cases = {
    'reached': (
      engine.SessionSpec.goalDistance(3000, '3K'),
      HeroColour.teal,
      true,
    ),
    'not reached': (
      engine.SessionSpec.goalDistance(42195, 'Marathon'),
      HeroColour.cobalt,
      false,
    ),
  };
  for (final MapEntry(key: name, value: (spec, field, chip)) in cases.entries) {
    testWidgets('goal $name: ${chip ? 'teal + chip' : 'cobalt, no chip'}', (
      tester,
    ) async {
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
      final head = tester.widget<Material>(
        find.byKey(const ValueKey('result-hero')),
      );
      expect(head.color, field);
      expect(
        find.byKey(const ValueKey('goal-reached-chip')),
        chip ? findsOneWidget : findsNothing,
      );
      expect(
        tester
            .widget<Text>(find.byKey(const ValueKey('goal-result-figure')))
            .style
            ?.color,
        HeroColour.onField,
      );
    });
  }

  for (final (w, h, scale) in [
    (360.0, 640.0, 1.0),
    (360.0, 640.0, 1.3),
    (360.0, 640.0, 2.0),
    // A narrower phone (large display size) and beyond the usual maximum.
    (320.0, 568.0, 2.0),
    (360.0, 640.0, 3.0),
  ]) {
    testWidgets(
      'goal reached at ${w.round()}x${h.round()}, text $scale: chip fits',
      (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final run =
            freeRunFile(
              n: 1,
              start: DateTime.utc(2026, 9, 20, 6),
              seconds: 2000,
            ).copyWith(
              mode: engine.RunMode.intervals,
              session: engine.SessionSpec.goalDistance(3000, '3K'),
            );
        await pumpApp(
          tester,
          fakeServices(files: [run]),
          pushRoute: Routes.verdict,
          pushArguments: run.id,
        );
        tester.view.physicalSize = Size(w * 3, h * 3);
        tester.view.devicePixelRatio = 3;
        await pumpTimes(tester, 8);
        expect(tester.takeException(), isNull);
        expect(find.byKey(const ValueKey('goal-reached-chip')), findsOneWidget);
        expect(find.text('GOAL REACHED'), findsOneWidget);
        // The chip sits fully inside the card.
        final hero = tester.getRect(find.byKey(const ValueKey('result-hero')));
        final chip = tester.getRect(
          find.byKey(const ValueKey('goal-reached-chip')),
        );
        expect(hero.expandToInclude(chip), hero, reason: 'chip $chip in $hero');
        // One line (13 sp type, about 1.3 line height) up to 1.3; it may wrap
        // only at the biggest size.
        final lineH = 13 * scale * 1.6;
        final textH = tester.getSize(find.text('GOAL REACHED')).height;
        if (scale <= 1.3) {
          expect(textH, lessThanOrEqualTo(lineH), reason: 'one line');
        }
      },
    );
  }
}
