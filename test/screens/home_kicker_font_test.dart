import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';

import '../helpers.dart';
import 'home_hero_support.dart';

void main() {
  testWidgets('Home kickers are set in the mono label face', (tester) async {
    await pumpApp(
      tester,
      heroServices(reducedMotion: true),
      home: HomeScreen(now: now),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);

    final hero = tester
        .widget<Text>(find.byKey(const ValueKey('hero-kicker')).first)
        .style!;
    // The figures cards are on Progress.
    await pumpApp(
      tester,
      heroServices(reducedMotion: true),
      home: underLedger(const ProgressScreen()),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    final card = tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('home-paces')),
            matching: find.byWidgetPredicate(
              (w) =>
                  w is Text &&
                  w.data != null &&
                  w.data == w.data!.toUpperCase() &&
                  w.data!.contains('PACE'),
            ),
          ),
        )
        .style!;
    for (final style in [hero, card]) {
      expect(style.fontFamily, 'JetBrains Mono');
      expect(style.fontWeight, FontWeight.w500);
      expect(style.fontSize, 12);
      expect(style.letterSpacing, closeTo(1.2, 0.001));
    }
  });
}
