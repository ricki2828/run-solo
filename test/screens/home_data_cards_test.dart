import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/screens/home_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import 'home_hero_support.dart';

void main() {
  final splits = find.byKey(const ValueKey('home-last-splits'));
  final vo2 = find.byKey(const ValueKey('home-vo2-tile'));
  final best = find.byKey(const ValueKey('home-5k-tile'));
  final paces = find.byKey(const ValueKey('home-paces'));

  Future<void> pump(WidgetTester tester, AppServices services) async {
    await pumpApp(tester, services, home: HomeScreen(now: now));
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
  }

  testWidgets('a new runner has none of the cards', (tester) async {
    await pump(tester, fakeServices());
    for (final card in [splits, vo2, best, paces]) {
      expect(card, findsNothing);
    }
  });

  testWidgets('free runs: pace by km and the 5K best with its gain', (
    tester,
  ) async {
    await pump(
      tester,
      fakeServices(
        files: [
          freeRunFile(
            n: 1,
            start: testNow.subtract(const Duration(days: 8)),
            seconds: 2100,
            secPerKm: 360,
          ),
          freeRunFile(
            n: 2,
            start: testNow.subtract(const Duration(days: 1)),
            seconds: 2100,
            secPerKm: 330,
          ),
        ],
      ),
    );
    expect(splits, findsOneWidget);
    expect(find.text('LAST RUN · PACE PER KM'), findsOneWidget);
    expect(best, findsOneWidget);
    expect(find.textContaining('quicker than before'), findsOneWidget);
    // No prepared live context in this fixture: no VO2 figure, no paces.
    expect(vo2, findsNothing);
    expect(paces, findsNothing);
  });

  testWidgets('a session last: no km chart; VO2 and paces from live', (
    tester,
  ) async {
    await pump(tester, heroServices(reducedMotion: true));
    expect(splits, findsNothing);
    expect(vo2, findsOneWidget);
    expect(paces, findsOneWidget);
    for (final label in ['Easy', 'Tempo', 'Threshold', 'VO2 max']) {
      expect(
        find.descendant(of: paces, matching: find.text(label)),
        findsOneWidget,
      );
    }
  });

  testWidgets('large text on 360: the cards do not overflow', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pump(tester, heroServices(reducedMotion: true));
    expect(tester.takeException(), isNull);
  });
}
