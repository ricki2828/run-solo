import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';

import '../helpers.dart';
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
}
