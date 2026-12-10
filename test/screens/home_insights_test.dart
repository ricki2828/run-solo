import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/widgets/home_hero.dart';

import 'home_hero_support.dart';
import 'home_insights_support.dart';

HeroPage page(String id) => HeroPage(id: id, kicker: id, title: id);

List<String> ids(List<HeroPage> pages) => [for (final p in pages) p.id];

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
  group('slots', () {
    final lead = [page('next'), page('last')];
    final fill = [page('lanes'), page('race')];
    List<String> slots(List<HeroPage?> insights, {int held = 0}) =>
        ids(heroSlots(lead: lead, insights: insights, fill: fill, held: held));

    test('three insights push lanes and race out', () {
      expect(slots([page('week'), page('vo2'), page('zone2')]), [
        'next',
        'last',
        'week',
        'vo2',
        'zone2',
      ]);
    });

    test('spare slots take lanes, then race', () {
      expect(slots([page('week'), null, page('zone2')]), [
        'next',
        'last',
        'week',
        'zone2',
        'lanes',
      ]);
      expect(slots([null, page('vo2'), null]), [
        'next',
        'last',
        'vo2',
        'lanes',
        'race',
      ]);
      expect(slots([null, null, null]), ['next', 'last', 'lanes', 'race']);
    });

    test('a held slot is not filled', () {
      expect(slots([page('week'), null, page('zone2')], held: 1), [
        'next',
        'last',
        'week',
        'zone2',
      ]);
    });
  });

  testWidgets('three insights: next, last and the three', (tester) async {
    await pumpHome(tester, insightServices());
    expect(await kickers(tester), [
      'NEXT SESSION',
      'LAST RUN',
      'LAST 7 DAYS',
      'VO2 TREND',
      'THIS WEEK',
    ]);
  });

  testWidgets('each insight says its figure', (tester) async {
    await pumpHome(tester, insightServices());
    await swipeHero(tester);
    await swipeHero(tester);
    expect(find.text('22.5 km'), findsOneWidget);
    expect(find.text('11% more than your usual week.'), findsOneWidget);
    await swipeHero(tester);
    expect(find.textContaining('VO2 '), findsWidgets);
    expect(find.textContaining('Your steady runs suggest'), findsWidgets);
    await swipeHero(tester);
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

  testWidgets('an old VO2 reading says its age', (tester) async {
    await pumpHome(tester, insightServices(effortDaysAgo: 100));
    await swipeHero(tester);
    await swipeHero(tester);
    await swipeHero(tester);
    expect(inHero('From your '), findsOneWidget);
    expect(inHero('weeks ago.'), findsOneWidget);
  });

  testWidgets('a thin day: lanes and race fill the spare slots', (
    tester,
  ) async {
    await pumpHome(tester, insightServices(trend: false, zones: false));
    final shown = await kickers(tester);
    expect(shown.take(3), ['NEXT SESSION', 'LAST RUN', 'LAST 7 DAYS']);
    expect(shown.skip(3), ['YOUR STRONGEST LANE', 'RACE ESTIMATE']);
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
    expect(shown, contains('VO2 TREND'));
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
