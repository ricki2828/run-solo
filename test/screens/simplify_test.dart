import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_engine/run_engine.dart' as engine;

import '../helpers.dart';
import '../overlay/overlay_support.dart';
import 'home_hero_support.dart';

/// Home answers one thing: what to run next. The figures live on Progress.
void main() {
  testWidgets('Home keeps the hero, the pack and the week only', (
    tester,
  ) async {
    await pumpApp(
      tester,
      heroServices(reducedMotion: true),
      home: HomeScreen(now: now),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(find.byKey(const ValueKey('home-hero')), findsOneWidget);
    expect(find.byKey(const ValueKey('pack-hero')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-week')), findsOneWidget);
    for (final gone in [
      'HOW TO GET BETTER',
      'YOUR FOUR SCORES',
      'SET YOUR SCORES',
      'RECENT ACTIVITY',
      'TRAINING PACES',
      'ESTIMATED TIMES',
      'VOICE: COACH',
    ]) {
      expect(find.text(gone), findsNothing, reason: gone);
    }
    expect(find.byKey(const ValueKey('home-week-chip')), findsNothing);
  });

  testWidgets('Progress holds what Home shed', (tester) async {
    await pumpApp(
      tester,
      heroServices(reducedMotion: true),
      home: underLedger(const ProgressScreen()),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(find.byKey(const ValueKey('home-paces')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-score-aerobic')), findsOneWidget);
    // Sources sit behind one tap.
    expect(find.textContaining('doi.org'), findsNothing);
  });

  group('overlay on Home', () {
    late OverlayRig rig;
    tearDown(() async => rig.dispose());

    Future<void> open(
      WidgetTester tester, {
      required bool on,
      bool fetch = true,
    }) async {
      await tester.runAsync(() async {
        rig = await overlayRig(switchedOn: on, fetch: fetch, memoryStore: true);
      });
      await pumpApp(
        tester,
        fakeServices(companion: rig.companion, overlay: rig.host),
        home: HomeScreen(now: now),
      );
      await useTallPhoneView(tester);
      await pumpTimes(tester, 10);
    }

    final ownWeek = find.byWidgetPredicate(
      (w) =>
          w.key == const ValueKey('week-strip') ||
          w.key == const ValueKey('week-empty'),
    );
    final theirs = find.byKey(const ValueKey('overlay-week-strip'));

    testWidgets('on: one week card, the overlay one', (tester) async {
      await open(tester, on: true);
      expect(theirs, findsOneWidget);
      expect(ownWeek, findsNothing);
      // The streak, and its pause, stay.
      expect(find.byKey(const ValueKey('home-week')), findsOneWidget);
    });

    testWidgets('off: Run keeps its week', (tester) async {
      await open(tester, on: false);
      expect(theirs, findsNothing);
      expect(ownWeek, findsOneWidget);
    });

    testWidgets('on but nothing held yet: Run keeps its week', (tester) async {
      await open(tester, on: true, fetch: false);
      expect(theirs, findsNothing);
      expect(ownWeek, findsOneWidget);
    });
  });

  testWidgets('Progress shows the VO2 figure once', (tester) async {
    await pumpApp(
      tester,
      heroServices(reducedMotion: true),
      home: underLedger(const ProgressScreen()),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(find.byKey(const ValueKey('race-estimates')), findsOneWidget);
    expect(find.byKey(const ValueKey('home-vo2-tile')), findsOneWidget);
    expect(find.byKey(const ValueKey('race-vo2')), findsNothing);
  });

  testWidgets('Progress day one: a soft-tint hero with the mascot', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: underLedger(const ProgressScreen()),
    );
    await pumpTimes(tester, 8);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('pack-panel')),
        matching: find.byWidgetPredicate(
          (w) =>
              w is Container &&
              w.decoration is BoxDecoration &&
              (w.decoration! as BoxDecoration).color == const Color(0xFFE6EEFE),
        ),
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('pack-panel-mascot')), findsOneWidget);
    // The pack lists the unlocks; the score blocks do not repeat them.
    expect(find.text('SET YOUR SCORES'), findsNothing);
  });
}
