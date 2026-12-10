import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

void main() {
  testWidgets('first frame (loading) and a null-run snapshot do not throw', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: HomeScreen(now: now, snapshot: ProgressSnapshot.empty),
    );
    expect(tester.takeException(), isNull);
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('pack-hero')), findsOneWidget);
    expect(find.text('FIND\nYOUR PACK'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-story')), findsNothing);
    expect(find.byKey(const ValueKey('home-ghost')), findsNothing);
    expect(find.text('WEEK 1'), findsNothing);
    expect(find.byKey(const ValueKey('pack-mascot')), findsOneWidget);
  });

  testWidgets('Progress holds the story and the ghost', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: underLedger(
        ProgressScreen(snapshot: ProgressSnapshot.sample('month3')),
      ),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(find.byKey(const ValueKey('home-story')), findsOneWidget);
    expect(find.textContaining(kGhostThenLabel), findsWidgets);
  });

  testWidgets('story button shows miles when units are miles', (tester) async {
    await pumpApp(
      tester,
      fakeServices(settings: const AppSettings(units: Units.mi)),
      home: underLedger(
        ProgressScreen(snapshot: ProgressSnapshot.sample('month3')),
      ),
    );
    await useTallPhoneView(tester);
    await pumpTimes(tester, 8);
    expect(find.textContaining(' MI, '), findsOneWidget);
    expect(find.textContaining(' KM, '), findsNothing);
  });

  final shortRun = RunSummary(
    id: 'short',
    mode: RecordMode.free,
    start: testNow.subtract(const Duration(days: 1)),
    durationMs: 300000,
    distanceM: 400,
    laps: 0,
  );

  testWidgets('profile set, run too short for a pack: almost in the pack', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(
        runs: [shortRun],
        settings: const AppSettings(
          onboardingDone: true,
          profileSex: ProfileSex.male,
          birthYear: 1982,
        ),
      ),
      home: HomeScreen(now: now),
    );
    await pumpTimes(tester, 8);
    expect(find.text('ALMOST\nIN THE PACK'), findsOneWidget);
    expect(find.text('ADD YOUR\nAGE BAND'), findsNothing);
    expect(find.text('FIND\nYOUR PACK'), findsNothing);
  });

  testWidgets('prefer-not sex with a birth year: no pack, no nag', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(
        runs: [shortRun],
        settings: const AppSettings(
          onboardingDone: true,
          profileSex: ProfileSex.preferNot,
          birthYear: 1982,
        ),
      ),
      home: HomeScreen(now: now),
    );
    await pumpTimes(tester, 8);
    expect(find.text('NO PACK FOR\nTHIS PROFILE'), findsOneWidget);
    expect(find.byKey(const ValueKey('pack-hero-add-profile')), findsNothing);
  });

  testWidgets('prefer-not sex without a birth year offers the birth year', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(
        runs: [shortRun],
        settings: const AppSettings(
          onboardingDone: true,
          profileSex: ProfileSex.preferNot,
        ),
      ),
      home: HomeScreen(now: now),
    );
    await pumpTimes(tester, 8);
    expect(find.text('NO PACK FOR\nTHIS PROFILE'), findsOneWidget);
    expect(find.text('Add your birth year'), findsOneWidget);
  });

  testWidgets('the reason sits on the hero, with Change', (tester) async {
    await pumpApp(
      tester,
      fakeServices(runs: [shortRun]),
      home: HomeScreen(now: now),
    );
    await pumpTimes(tester, 8);
    expect(find.text('HOW TO GET BETTER'), findsNothing);
    expect(find.text('Change'), findsOneWidget);
  });
}
