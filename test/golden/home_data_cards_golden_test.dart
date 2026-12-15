import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import '../screens/home_hero_support.dart';

/// Progress's figures cards, in the shell so they wear the Ledger theme. PNGs
/// come from CI like every golden.
void main() {
  Future<void> golden(
    WidgetTester tester,
    AppServices services,
    String card,
    String name,
  ) async {
    await pumpHome(tester, services);
    await tester.tap(find.text('PROGRESS'));
    // The nav pill starts on the next frame and takes 220 ms to land.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await pumpTimes(tester, 8);
    await scrollProgressTo(tester, find.byKey(ValueKey(card)));
    expect(tester.takeException(), isNull);
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from CI',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  AppServices freeRuns() => fakeServices(
    // A birth year, so the bars wear heart-rate zones. Every km of this
    // fixture sits in zone 4, hence all orange (a free run's own colour is
    // ice, not orange).
    settings: const AppSettings(onboardingDone: true, birthYear: 1982),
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
  );

  testWidgets('home data: last run by km and the 5K tile', (tester) async {
    await golden(tester, freeRuns(), 'home-last-splits', 'home_data_splits');
  });

  // Both tiles side by side: VO2 from the live context, the 5K from files.
  AppServices bothTiles() => heroServices(
    reducedMotion: true,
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
  );

  testWidgets('home data: VO2 and 5K tiles', (tester) async {
    await golden(tester, bothTiles(), 'home-vo2-tile', 'home_data_tiles');
    expect(find.byKey(const ValueKey('home-5k-tile')), findsOneWidget);
  });

  testWidgets('home data: tiles at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await golden(
      tester,
      bothTiles(),
      'home-vo2-tile',
      'home_data_tiles_text13',
    );
  });

  testWidgets('home data: training paces', (tester) async {
    await golden(
      tester,
      heroServices(reducedMotion: true),
      'home-paces',
      'home_data_paces',
    );
  });

  testWidgets('home data: paces at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await golden(
      tester,
      heroServices(reducedMotion: true),
      'home-paces',
      'home_data_paces_text13',
    );
  });
}
