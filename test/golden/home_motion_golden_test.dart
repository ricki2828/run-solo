import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../helpers.dart';
import '../run_fixtures.dart';
import '../screens/home_hero_support.dart';
import '../screens/home_insights_support.dart';
import '../screens/home_motion_support.dart';

/// Home's motion: the first screen at rest (360x800 and 360x640, text 1.0
/// and 1.3), the last run card frame by frame for each kind of run, and the
/// hero pages' moves mid-way and at rest. PNGs come from CI like every
/// golden; the frame strips and the clip are built from them.
void main() {
  Future<void> golden(WidgetTester tester, String name, [Finder? of]) async {
    expect(tester.takeException(), isNull);
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from CI',
    );
    await expectLater(
      of ?? find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  final card = find.byKey(const ValueKey('last-run-frame'));

  Future<void> pumpAt(
    WidgetTester tester,
    List<engine.RunFile> files, {
    int height = 800,
  }) async {
    await pumpHome(tester, motionServices(files));
    tester.view.physicalSize = Size(1080, height * 3.0);
    await pumpTimes(tester, 4);
  }

  for (final height in [800, 640]) {
    for (final scale in [1.0, 1.3]) {
      final suffix = scale == 1.0 ? '' : '_text13';
      testWidgets('home motion: first screen 360x$height$suffix', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        await pumpAt(tester, [zonedLoop()], height: height);
        // At rest, inside the hero's first turn.
        await tester.pump(const Duration(milliseconds: 2400));
        await golden(tester, 'home_motion_first_360x$height$suffix');
      });
    }
  }

  // The frames a strip and a clip are made from (ms from Home opening).
  const strip = [0, 200, 450, 700, 1000, 1400, 2200];

  Future<void> frames(
    WidgetTester tester,
    String name,
    List<engine.RunFile> files,
  ) async {
    await pumpAt(tester, files);
    var at = 0;
    for (final ms in strip) {
      await tester.pump(Duration(milliseconds: ms - at));
      at = ms;
      await golden(tester, 'home_motion_card_${name}_t$ms', card);
    }
  }

  testWidgets('home motion: card, a GPS run by zone', (tester) async {
    await frames(tester, 'route', [zonedLoop()]);
  });

  testWidgets('home motion: card, a session\'s reps', (tester) async {
    await frames(tester, 'reps', [fourByFourFile(n: 930, start: motionDay)]);
  });

  testWidgets('home motion: card, splits without a map', (tester) async {
    await frames(tester, 'splits', [noMapSplits()]);
  });

  testWidgets('home motion: card, a treadmill run with no distance', (
    tester,
  ) async {
    await frames(tester, 'belt', [beltNoDistance()]);
  });

  testWidgets('home motion: card, a best on the tenth run', (tester) async {
    await frames(tester, 'best', tenthRunWithBest());
  });

  testWidgets('home motion: card mid-play at large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpAt(tester, [zonedLoop()]);
    await tester.pump(const Duration(milliseconds: 450));
    await golden(tester, 'home_motion_card_route_text13_t450', card);
    await tester.pump(const Duration(milliseconds: 1750));
    await golden(tester, 'home_motion_card_route_text13', card);
  });

  testWidgets('home motion: card at large text, a best', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpAt(tester, tenthRunWithBest());
    await tester.pump(const Duration(milliseconds: 2200));
    await golden(tester, 'home_motion_card_best_text13', card);
  });

  // A hero page's move: the page just turned to, mid-move, then at rest.
  Future<void> heroMove(WidgetTester tester, String name, int swipes) async {
    for (var i = 0; i < swipes - 1; i++) {
      await swipeHero(tester);
    }
    await tester.fling(
      find.byKey(const ValueKey('hero-title')),
      const Offset(-200, 0),
      1000,
    );
    await pumpTimes(tester, 2);
    await tester.pump(const Duration(milliseconds: 120));
    await golden(tester, 'home_motion_hero_${name}_mid');
    await tester.pump(const Duration(milliseconds: 700));
    await golden(tester, 'home_motion_hero_$name');
  }

  testWidgets('home motion: hero, last 7 days', (tester) async {
    await pumpHome(tester, insightServices(reducedMotion: false));
    await heroMove(tester, 'week', 1);
  });

  testWidgets('home motion: hero, zone 2 this week', (tester) async {
    await pumpHome(tester, insightServices(reducedMotion: false));
    await heroMove(tester, 'zone2', 3);
  });

  testWidgets('home motion: hero, lanes', (tester) async {
    await pumpHome(tester, heroServices());
    await heroMove(tester, 'lanes', 1);
  });

  testWidgets('home motion: hero, race estimate', (tester) async {
    await pumpHome(tester, heroServices());
    await heroMove(tester, 'race', 2);
  });
}
