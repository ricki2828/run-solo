import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/widgets/chrome.dart' show BottomNav;

import '../helpers.dart';
import 'home_hero_support.dart';
import 'home_insights_support.dart';

/// Owner, 11-Dec: "currently our last run is hidden but that's among the most
/// important info to check out". The last run is on Home's first screen, no
/// swipe and no scroll, at 360x800; at 360x640 its figure clears the tabs
/// under this fixture's short hero ("8 x 400 m"). A tall hero ("Norwegian
/// 4x4") pushes it under the tabs at 640: see home_motion_first_360x640.
void main() {
  for (final height in [800, 640]) {
    testWidgets('the last run is on the first screen at 360x$height', (
      tester,
    ) async {
      await pumpHome(tester, heroServices());
      tester.view.physicalSize = Size(1080, height * 3.0);
      await pumpTimes(tester, 4);
      // Inside the hero's first turn (3 s): no page has turned yet.
      await tester.pump(const Duration(seconds: 2));
      // Its distance is on stage, not on a hero page waiting for a swipe...
      final figure = find.text('6.00 km');
      expect(figure, findsOneWidget);
      final tabs = tester.getRect(find.byType(BottomNav)).top;
      expect(tester.getRect(figure).bottom, lessThanOrEqualTo(tabs));
      if (height == 800) {
        // ...and on a 360x800 phone the whole card is above the tabs.
        final card = find.byKey(const ValueKey('home-last-run'));
        expect(tester.getRect(card).bottom, lessThanOrEqualTo(tabs));
      }
    });
  }

  // All five pages (every page takes the tallest one's height): at 360x640
  // the last run's figure still clears the tabs.
  testWidgets('five hero pages: the last run clears the tabs at 360x640', (
    tester,
  ) async {
    await pumpHome(tester, insightServices());
    tester.view.physicalSize = const Size(1080, 640 * 3.0);
    await pumpTimes(tester, 4);
    await tester.pump(const Duration(seconds: 2));
    final card = find.byKey(const ValueKey('home-last-run'));
    expect(card, findsOneWidget);
    final figure = find.descendant(of: card, matching: find.text('7.50 km'));
    expect(figure, findsOneWidget);
    final tabs = tester.getRect(find.byType(BottomNav)).top;
    expect(tester.getRect(figure).bottom, lessThanOrEqualTo(tabs));
  });
}
