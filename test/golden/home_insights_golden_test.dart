import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../screens/home_hero_support.dart';
import '../screens/home_insights_support.dart';

/// The hero's insight pages. PNGs come from CI like every golden.
void main() {
  Future<void> golden(WidgetTester tester, String name) async {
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

  Future<void> swipes(WidgetTester tester, int n) async {
    for (var i = 0; i < n; i++) {
      await swipeHero(tester);
    }
  }

  testWidgets('home insights: each page', (tester) async {
    await pumpHome(tester, insightServices());
    await swipes(tester, 1);
    for (final name in ['week', 'lanes', 'race', 'zone2']) {
      await golden(tester, 'home_insight_$name');
      await swipes(tester, 1);
    }
  });

  testWidgets('home insights: a thin day filled in', (tester) async {
    await pumpHome(tester, insightServices(trend: false, zones: false));
    await swipes(tester, 2);
    await golden(tester, 'home_insight_thin_day');
  });

  testWidgets('home insights: load warning on', (tester) async {
    await pumpHome(tester, insightServices(hot: true));
    await swipes(tester, 1);
    await golden(tester, 'home_insight_warned');
  });

  testWidgets('home insights: large text', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpHome(tester, insightServices());
    await swipes(tester, 1);
    await golden(tester, 'home_insight_week_text13');
    await swipes(tester, 2);
    await golden(tester, 'home_insight_race_text13');
  });

  // A Then to compare: the duel's two bars and the chip beside the kicker,
  // at 1.0 and 1.3 (the chip must not squeeze "RACE ESTIMATE").
  for (final scale in [1.0, 1.3]) {
    testWidgets('home insights: race against 6 weeks ago at $scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpHome(
        tester,
        insightServices(trend: false, priorEffortDaysAgo: 45),
      );
      // Next, last 7 days, lanes, then the race page.
      await swipes(tester, 3);
      final kicker = find.text('RACE ESTIMATE').first;
      // One line of the small kicker text, not two.
      expect(
        tester.getSize(kicker).height,
        lessThan(24 * scale),
        reason: 'the kicker wrapped beside the chip',
      );
      await golden(
        tester,
        scale == 1.0
            ? 'home_insight_race_then'
            : 'home_insight_race_then_text13',
      );
    });
  }

  // As opened: page 1, the next session, and still there later.
  testWidgets('home insights: reduced motion stays put', (tester) async {
    await pumpHome(tester, insightServices());
    await tester.pump(const Duration(seconds: 12));
    await golden(tester, 'home_insight_reduced_motion');
  });
}
