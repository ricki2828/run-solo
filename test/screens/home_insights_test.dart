import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'home_hero_support.dart';
import 'home_insights_support.dart';

/// The kicker of every page, in order, by swiping through them.
Future<List<String>> kickers(WidgetTester tester) async {
  final label = tester
      .widgetList<Semantics>(find.byType(Semantics))
      .map((s) => s.properties.label ?? '')
      .firstWhere((l) => l.startsWith('Card '));
  final count = int.parse(label.split(' ').last);
  final out = <String>[];
  for (var i = 0; i < count; i++) {
    final shown = find.descendant(
      of: find.byKey(const ValueKey('home-hero')),
      matching: find.byKey(const ValueKey('hero-kicker')),
    );
    out.add(tester.widget<Text>(shown).data!.split(' · ').first);
    await swipeHero(tester);
  }
  return out;
}

void main() {
  /// Swipes until the page with [kicker] shows; fails after a full round.
  Future<void> swipeTo(WidgetTester tester, String kicker) async {
    for (var i = 0; i < 6; i++) {
      final shown = find.descendant(
        of: find.byKey(const ValueKey('home-hero')),
        matching: find.byKey(const ValueKey('hero-kicker')),
      );
      if (tester.widget<Text>(shown).data!.startsWith(kicker)) return;
      await swipeHero(tester);
    }
    fail('no $kicker page');
  }

  // The last run is its own card under the hero, not a page of it. The VO2
  // trend line is on Progress (score analysis), no longer a page here.
  testWidgets('every page, in order: next, week, lanes, race, zone 2', (
    tester,
  ) async {
    await pumpHome(tester, insightServices());
    expect(await kickers(tester), [
      'NEXT SESSION',
      'LAST 7 DAYS',
      'LANE PERCENTILES',
      'RACE ESTIMATE',
      'THIS WEEK',
    ]);
  });

  testWidgets('each insight says its figure', (tester) async {
    await pumpHome(tester, insightServices());
    await swipeTo(tester, 'LAST 7 DAYS');
    expect(find.text('22.5 km'), findsOneWidget);
    // Against the runner's own usual: the chip and the usual itself.
    expect(find.text('+11% vs usual'), findsOneWidget);
    expect(find.textContaining('Your usual week: '), findsOneWidget);
    // Read aloud with its values, not the key and seven day letters.
    final handle = tester.ensureSemantics();
    await tester.pump();
    expect(
      find.bySemanticsLabel(
        RegExp('Daily distance, last 7 days: Friday 7.5 km'),
      ),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp(r'DAILY USUAL, F, S')), findsNothing);
    handle.dispose();
    await swipeTo(tester, 'THIS WEEK');
    expect(find.text('38 min'), findsOneWidget);
    expect(find.text('In heart-rate zone 2.'), findsOneWidget);
    // The streak is said once, in the week card.
    expect(find.textContaining('week streak.'), findsNothing);
    expect(find.textContaining('WEEK STREAK'), findsOneWidget);
  });

  Finder inHero(String text) => find.descendant(
    of: find.byKey(const ValueKey('home-hero')),
    matching: find.textContaining(text),
  );

  testWidgets('reduced motion opens on the next session and stays', (
    tester,
  ) async {
    await pumpHome(tester, insightServices());
    expect(inHero('NEXT SESSION'), findsOneWidget);
    await tester.pump(const Duration(seconds: 12));
    expect(inHero('NEXT SESSION'), findsOneWidget);
  });

  testWidgets('an old race estimate says its age', (tester) async {
    await pumpHome(tester, insightServices(effortDaysAgo: 100));
    await swipeTo(tester, 'RACE ESTIMATE');
    expect(inHero('From your '), findsOneWidget);
    expect(inHero('weeks ago'), findsOneWidget);
  });

  group('race page Then', () {
    testWidgets('a hard 5K before the window: the chip says the change', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      await pumpHome(
        tester,
        insightServices(trend: false, priorEffortDaysAgo: 45),
      );
      await swipeTo(tester, 'RACE ESTIMATE');
      expect(inHero('5K 25:00'), findsOneWidget);
      // 25:00 now against 26:00 then: a minute faster, a true minus.
      expect(inHero('\u22121:00'), findsOneWidget);
      expect(inHero('26:00'), findsOneWidget);
      // The page is one tappable node, so its labels are read together.
      expect(
        find.bySemanticsLabel(RegExp('1 minute faster than 6 weeks ago')),
        findsWidgets,
      );
      expect(
        find.bySemanticsLabel(RegExp('5K now 25:00, 6 weeks ago 26:00')),
        findsWidgets,
      );
      expect(inHero('NO ESTIMATE'), findsNothing);
      handle.dispose();
    });

    testWidgets('one hard 5K before the window, nothing since: no change', (
      tester,
    ) async {
      // Nothing in the window now, so Now is the reading carried from that
      // run; Then is the same run, predicted as a hard effort. A carried
      // reading is never a change in fitness: no chip and no Then.
      await pumpHome(tester, insightServices(trend: false, effortDaysAgo: 50));
      await swipeTo(tester, 'RACE ESTIMATE');
      expect(inHero('WK AGO'), findsNothing);
      expect(inHero('\u2212'), findsNothing);
      expect(inHero('Same as'), findsNothing);
    });
  });

  testWidgets('no zone 2 this week: no zone 2 page, the rest in order', (
    tester,
  ) async {
    await pumpHome(tester, insightServices(trend: false, zones: false));
    final shown = await kickers(tester);
    expect(shown.take(2), ['NEXT SESSION', 'LAST 7 DAYS']);
    expect(shown.skip(2), ['LANE PERCENTILES', 'RACE ESTIMATE']);
  });

  testWidgets('a short history has no 7-day page', (tester) async {
    await pumpHome(tester, insightServices(weeks: false));
    expect(await kickers(tester), isNot(contains('LAST 7 DAYS')));
  });

  testWidgets('while the load warning shows, no 7-day page', (tester) async {
    await pumpHome(tester, insightServices(hot: true));
    expect(find.byKey(const ValueKey('load-warning')), findsOneWidget);
    final shown = await kickers(tester);
    expect(shown, isNot(contains('LAST 7 DAYS')));
    expect(shown, contains('RACE ESTIMATE'));
  });

  testWidgets('no zone 2 time this week: no zone page', (tester) async {
    await pumpHome(tester, insightServices(zoneBpm: 175));
    expect(await kickers(tester), isNot(contains('THIS WEEK')));
  });

  testWidgets('no known max HR: no zone page', (tester) async {
    await pumpHome(tester, insightServices(knownMaxHr: false));
    expect(await kickers(tester), isNot(contains('THIS WEEK')));
  });
}
