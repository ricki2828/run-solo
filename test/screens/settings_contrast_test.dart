import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/health_gateway.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import 'settings_support.dart';

/// The pixel contrast guideline on every sheet, picker and dialog Settings
/// opens, one test each so a failure names the sheet.
void main() {
  Future<void> open(WidgetTester tester) async {
    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(
          onboardingDone: true,
          typedMaxHr: 185,
          pendingObservedMaxHr: 205,
        ),
      ),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 4);
  }

  Future<void> check(WidgetTester tester) async {
    final handle = tester.ensureSemantics();
    await tester.pump();
    await expectLater(tester, meetsGuideline(textContrastGuideline));
    handle.dispose();
  }

  Finder key(String k) => find.byKey(ValueKey(k));

  final sheets = <String, Finder Function()>{
    'sex picker': () => key('profile-sex'),
    'birth year entry': () => rowOf('Birth year'),
    'max HR': () => key('max-hr-row'),
    'heart rate zones': () => key('hr-zones-row'),
    'voice detail picker': () => key('voice-detail'),
    'check-in picker': () => key('check-in-metrics'),
    'coaching detail picker': () => key('coaching-detail'),
    'countdown picker': () => key('countdown-row'),
    'auto-pause words': () => key('about-Auto-pause'),
    'true pace words': () => key('true-pace-row'),
    'what gets sent': () => key('send-what-row'),
    'about': () => key('about-row'),
    'phone timings': () => key('perf-row'),
  };

  for (final MapEntry(key: name, value: target) in sheets.entries) {
    testWidgets('contrast: $name', (tester) async {
      await open(tester);
      // A tall view: the sheet is capped at 9/16 of the height and clips its
      // last row on the phone view, and a clipped glyph edge reads as mid-grey
      // (3.96:1 on white, passes on the old dark ground).
      await useTallPhoneView(tester);
      await openFrom(tester, target());
      expect(find.byType(BottomSheet), findsOneWidget);
      await check(tester);
    });
  }

  testWidgets('contrast: pending max sheet', (tester) async {
    await open(tester);
    await openFrom(tester, key('max-hr-row'));
    await tester.tap(key('max-hr-pending'));
    await settleAnimations(tester);
    expect(key('pending-max-sheet'), findsOneWidget);
    await check(tester);
  });

  testWidgets('contrast: send all past runs dialog', (tester) async {
    await pumpApp(
      tester,
      fakeServices(
        health: FakeHealthGateway(),
        files: [freeRunFile(n: 90, start: DateTime.utc(2026, 9, 1, 6))],
      ),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 4);
    await scrollTo(tester, switchOf('Health Connect'));
    await tester.tap(switchOf('Health Connect'));
    await pumpTimes(tester, 4);
    await scrollTo(tester, find.text('Send all past runs'));
    await tester.tap(find.text('Send all past runs'));
    await pumpTimes(tester, 4);
    expect(find.byType(AlertDialog), findsOneWidget);
    await check(tester);
  });
}
