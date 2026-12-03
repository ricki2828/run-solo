import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/diagnostics_log.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/send_sheet.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/topo/pack_models.dart';

import '../helpers.dart';
import '../topo/scripted_pack_manager.dart';
import 'settings_support.dart';

/// Ledger Settings: every setting and every explanation is on the screen
/// itself or one sheet away (at most two taps).
void main() {
  Future<void> open(WidgetTester tester) async {
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 4);
    // A tall surface so every row is built; zero taps spent scrolling.
    tester.view.physicalSize = const Size(1080, 12000);
    await pumpTimes(tester, 3);
  }

  testWidgets('every control is on the screen with no tap', (tester) async {
    await open(tester);
    for (final label in [
      'Voice cues',
      'Pause music for spoken coaching',
      'Km check-in (Free and Trail)',
      'Spoken summary',
      'Voice coaching',
      'Coaching tips',
      'Show while running',
      'Auto-pause',
      'Keep screen on',
      'Volume-key lap (Laps run)',
      'Haptics',
      'Weather for each run',
      'Health Connect',
      'Reduced motion',
    ]) {
      expect(switchOf(label), findsOneWidget, reason: label);
    }
    for (final label in [
      'Max HR',
      'Heart rate zones',
      'Sex (for comparisons)',
      'Birth year',
      'Countdown',
      'Battery optimisation',
      'Setup checklist',
      'Move all runs (one file)',
      'Import runs',
      'About Run Supreme',
    ]) {
      expect(rowOf(label), findsOneWidget, reason: label);
    }
    expect(find.byKey(const ValueKey('units-km')), findsOneWidget);
    expect(find.byKey(const ValueKey('units-mi')), findsOneWidget);
  });

  testWidgets('the rows that depend on the build are on the screen too', (
    tester,
  ) async {
    final dir = Directory.systemTemp.createTempSync('reach');
    final before = DiagnosticsLog.instance;
    DiagnosticsLog.instance = DiagnosticsLog(dir);
    addTearDown(() {
      DiagnosticsLog.instance = before;
      dir.deleteSync(recursive: true);
    });
    final packs = ScriptedPackManager(
      scriptedRegions: [fixtureRegion('milos', 'Milos, Greece', 100)],
      statuses: const {'milos': PackStatus(PackStatusKind.installed)},
    );
    await pumpApp(
      tester,
      fakeServices(topo: packs),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 4);
    tester.view.physicalSize = const Size(1080, 12000);
    await pumpTimes(tester, 3);
    for (final label in [
      'Strap',
      'Offline maps',
      'Share diagnostics',
      'Share file',
      'Intervals.icu',
    ]) {
      expect(rowOf(label), findsOneWidget, reason: label);
    }
  });

  testWidgets('every explanation is one tap away', (tester) async {
    await open(tester);
    Future<void> check(Finder from, Finder shows) async {
      expect(shows, findsNothing);
      await tester.tap(from);
      await settleAnimations(tester);
      expect(shows, findsOneWidget);
      await closeSheet(tester);
    }

    Finder about(String label) => find.byKey(ValueKey('about-$label'));
    await check(about('Auto-pause'), find.text(kAutoPauseLine));
    await check(about('Coaching tips'), find.text(kCoachingTipsLine));
    await check(about('Show while running'), find.text(kShowWhileRunningLine));
    await check(
      find.byKey(const ValueKey('true-pace-row')),
      find.text(kTruePaceExplainer),
    );
    await check(
      find.byKey(const ValueKey('move-runs-help')),
      find.text(kMoveRunsLine),
    );
    await check(
      find.byKey(const ValueKey('send-what-row')),
      find.text(kSendPrivacyLine),
    );
    await check(
      find.byKey(const ValueKey('hr-zones-row')),
      find.byKey(const ValueKey('hr-zones-section')),
    );
    await check(
      find.byKey(const ValueKey('about-row')),
      find.text(kPrivacyParagraph),
    );
  });

  testWidgets('units change in one tap', (tester) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('units-mi')));
    await pumpTimes(tester, 2);
    expect(services.settings.settings.units, Units.mi);
  });
}
