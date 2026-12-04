import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/widgets/home_hero.dart';

import '../helpers.dart';
import 'home_hero_support.dart';

void main() {
  final start = find.byKey(const ValueKey('home-start'));

  testWidgets('a new runner has one page: the next session, no dots', (
    tester,
  ) async {
    await pumpHome(tester, fakeServices());
    expect(find.text('NEXT SESSION'), findsOneWidget);
    expect(find.text('NORWEGIAN 4x4'), findsOneWidget);
    expect(start, findsOneWidget);
    expect(find.bySemanticsLabel(RegExp('^Card ')), findsNothing);
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('NEXT SESSION'), findsOneWidget);
  });

  testWidgets('the next page says the voice, the shape and the length', (
    tester,
  ) async {
    await pumpHome(tester, fakeServices());
    expect(find.text('VOICE: COACH'), findsOneWidget);
    expect(find.textContaining(' jog'), findsOneWidget);
    expect(
      find.textContaining(RegExp(r'^About \d+ min in total$')),
      findsOneWidget,
    );
    // The name is the title; Start does not repeat it.
    expect(find.text('Start ›'), findsOneWidget);
  });

  testWidgets('off the next page, Start names what it will begin', (
    tester,
  ) async {
    await pumpHome(tester, heroServices(reducedMotion: true));
    final session = heroTitle(tester)!;
    expect(find.text('Start ›'), findsOneWidget);
    await swipeHero(tester);
    expect(find.text('Start ›'), findsNothing);
    final label = tester
        .widgetList<Text>(
          find.descendant(of: start, matching: find.byType(Text)),
        )
        .map((w) => w.data)
        .join();
    expect(heroCase(label.replaceAll(' ›', '')), session);
  });

  testWidgets('voice off says so', (tester) async {
    await pumpHome(
      tester,
      fakeServices(
        settings: const AppSettings(onboardingDone: true, cues: false),
      ),
    );
    expect(find.text('VOICE: OFF'), findsOneWidget);
  });

  testWidgets('swiping visits every page and Start stays', (tester) async {
    await pumpHome(tester, heroServices());
    for (final kicker in [
      'NEXT SESSION',
      'LAST RUN',
      'YOUR STRONGEST LANE',
      'RACE ESTIMATE',
    ]) {
      expect(find.textContaining(kicker), findsOneWidget, reason: kicker);
      expect(start, findsOneWidget);
      await swipeHero(tester);
    }
    // Round again to the first.
    expect(find.text('NEXT SESSION'), findsOneWidget);
  });

  testWidgets('rotates every 3 s; a touch holds it for 5 s', (tester) async {
    await pumpHome(tester, heroServices());
    await tester.pump(const Duration(milliseconds: 3100));
    expect(find.textContaining('LAST RUN'), findsOneWidget);

    // A corner of the tile, clear of the page and the buttons.
    await tester.tapAt(
      tester.getBottomRight(find.byKey(const ValueKey('home-hero'))) -
          const Offset(8, 8),
    );
    await tester.pump(const Duration(seconds: 4));
    expect(find.textContaining('LAST RUN'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1100));
    expect(find.text('YOUR STRONGEST LANE'), findsOneWidget);
  });

  testWidgets('no rotation while another tab is showing', (tester) async {
    await pumpHome(tester, heroServices());
    await tester.tap(find.text('SETTINGS'));
    await pumpTimes(tester, 4);
    await tester.pump(const Duration(seconds: 10));
    await tester.tap(find.text('HOME'));
    await pumpTimes(tester, 4);
    expect(find.text('NEXT SESSION'), findsOneWidget);
    // And it resumes.
    await tester.pump(const Duration(milliseconds: 3100));
    expect(find.textContaining('LAST RUN'), findsOneWidget);
  });

  testWidgets('no rotation under a screen on top', (tester) async {
    await pumpHome(tester, heroServices());
    await tester.tap(find.text('Change'));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    await tester.pump(const Duration(seconds: 10));
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(find.text('NEXT SESSION'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 3100));
    expect(find.textContaining('LAST RUN'), findsOneWidget);
  });

  testWidgets('no rotation while the app is in the background', (tester) async {
    await pumpHome(tester, heroServices());
    for (final state in [
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump(const Duration(seconds: 10));
    for (final state in [
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await pumpTimes(tester, 4);
    expect(find.text('NEXT SESSION'), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 3100));
    expect(find.textContaining('LAST RUN'), findsOneWidget);
  });

  testWidgets('the lanes page says what unlocks next', (tester) async {
    await pumpHome(tester, heroServices(reducedMotion: true, lockedLane: true));
    await swipeHero(tester);
    await swipeHero(tester);
    expect(find.text('YOUR STRONGEST LANE'), findsOneWidget);
    expect(find.textContaining('Unlock LONG: 15K+'), findsOneWidget);
  });

  testWidgets('reduced motion: no rotation, swiping still works', (
    tester,
  ) async {
    await pumpHome(tester, heroServices(reducedMotion: true));
    await tester.pump(const Duration(seconds: 12));
    expect(find.text('NEXT SESSION'), findsOneWidget);
    await swipeHero(tester);
    expect(find.textContaining('LAST RUN'), findsOneWidget);
  });

  testWidgets('a long session name fits at large text on 360', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpHome(
      tester,
      fakeServices(
        settings: const AppSettings(onboardingDone: true, units: Units.km),
      ),
    );
    expect(tester.takeException(), isNull);
    final title = find.byKey(const ValueKey('hero-title'));
    final box = tester.renderObject<RenderBox>(title);
    final text = tester.widget<Text>(title);
    // Its longest word is no wider than the space it has.
    final painter = TextPainter(
      text: TextSpan(text: 'NORWEGIAN', style: text.style),
      textDirection: TextDirection.ltr,
      textScaler: const TextScaler.linear(1.3),
    )..layout();
    expect(painter.width, lessThanOrEqualTo(box.constraints.maxWidth));
    painter.dispose();
  });

  test('hero inks read on the tile and on the button', () {
    for (final (ink, ground) in [
      (Ledger.heroInk, Ledger.hero),
      (Ledger.heroInkMuted, Ledger.hero),
      (Ledger.hero, Ledger.heroInk),
    ]) {
      expect(contrastRatio(ink, ground), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('no auto-rotate with a screen reader; swiping works', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(accessibleNavigation: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await pumpHome(tester, heroServices());
    await tester.pump(const Duration(seconds: 10));
    expect(find.text('NEXT SESSION'), findsOneWidget);
    await swipeHero(tester);
    expect(find.textContaining('LAST RUN'), findsOneWidget);
  });

  testWidgets('a tiny flick does not turn the page', (tester) async {
    await pumpHome(tester, heroServices(reducedMotion: true));
    await tester.fling(
      find.byKey(const ValueKey('hero-title')),
      const Offset(-60, 0),
      120,
    );
    await settleAnimations(tester);
    expect(find.text('NEXT SESSION'), findsOneWidget);
  });

  test('hero capitals keep units and 4x4 lower case', () {
    expect(heroCase('Norwegian 4x4'), 'NORWEGIAN 4x4');
    expect(heroCase('8 × 400 m'), '8 × 400 m');
    expect(heroCase('6.00 km'), '6.00 km');
    expect(heroCase('Mid 85'), 'MID 85');
    expect(heroCase('38 min'), '38 min');
  });

  testWidgets('every hero page passes the contrast rule', (tester) async {
    await pumpHome(tester, heroServices(reducedMotion: true));
    for (var page = 0; page < 4; page++) {
      final handle = tester.ensureSemantics();
      await tester.pump();
      await expectLater(tester, meetsGuideline(textContrastGuideline));
      handle.dispose();
      await swipeHero(tester);
    }
  });
}
