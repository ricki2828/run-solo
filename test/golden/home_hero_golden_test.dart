import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';
import '../screens/home_hero_support.dart';

/// The Home hero: each page, reduced motion, and a long session name at
/// large text. PNGs come from CI like every golden.
void main() {
  Future<void> golden(WidgetTester tester, String name) async {
    expect(tester.takeException(), isNull);
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from CI',
    );
    await precacheArt(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('home hero: every page', (tester) async {
    await pumpHome(tester, heroServices());
    await settleAnimations(tester);
    await tester.pump(const Duration(seconds: 1));
    // The last run is its own card under the hero (home_motion goldens).
    for (final page in ['next', 'lanes', 'race']) {
      await golden(tester, 'home_hero_$page');
      await swipeHero(tester);
      // The page's figure counts up for 900 ms once it shows.
      await settleAnimations(tester);
    }
  });

  testWidgets('home hero: reduced motion', (tester) async {
    await pumpHome(tester, heroServices(reducedMotion: true));
    await tester.pump(const Duration(seconds: 12));
    await golden(tester, 'home_hero_reduced_motion');
  });

  testWidgets('home hero: long session name at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    // A new runner: the default session, "Norwegian 4x4" (spec R6).
    await pumpHome(tester, fakeServices());
    expect(find.text('NORWEGIAN 4x4'), findsOneWidget);
    // Motion is on here: past the calm arrival (220 ms) so the skyline has
    // faded in, well inside the hero's first turn (3 s).
    await tester.pump(const Duration(milliseconds: 400));
    await golden(tester, 'home_hero_text13');
  });

  // The tile is as tall as its tallest page: show that one at large text.
  testWidgets('home hero: all pages at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpHome(tester, heroServices(reducedMotion: true));
    await swipeHero(tester);
    await golden(tester, 'home_hero_lanes_text13');
  });

  testWidgets('home hero: a lane still to unlock', (tester) async {
    await pumpHome(tester, heroServices(reducedMotion: true, lockedLane: true));
    await swipeHero(tester);
    await golden(tester, 'home_hero_lanes_locked');
  });
}
