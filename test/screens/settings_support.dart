import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/screens/settings_screen.dart';

import '../helpers.dart';

/// Settings as the runner sees it: the shell's tab, with the Ledger theme and
/// the tab bar (what the goldens must show).
Future<void> pumpSettingsTab(WidgetTester tester, AppServices services) async {
  await pumpApp(tester, services);
  await pumpTimes(tester, 4);
  await tester.tap(find.text('Settings'));
  // The nav pill starts on the next frame and takes 220 ms to land.
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  await pumpTimes(tester, 4);
  // The tab page fades up over 160 ms (Stage 4): settle it for pixel checks.
  await tester.pump(const Duration(milliseconds: 200));
}

/// Finders for the Ledger Settings: switches by label, rows by label, and
/// the sheets that hold what used to sit under a row.
Finder switchOf(String label) => find.byKey(ValueKey('switch-$label'));

Finder rowOf(String label) => find.byWidgetPredicate(
  (w) => w is SettingsRow && w.label == label,
  description: 'SettingsRow "$label"',
);

SettingsRow row(WidgetTester tester, String label) =>
    tester.widget<SettingsRow>(rowOf(label));

/// One tap on [target], then wait for the sheet.
Future<void> openFrom(WidgetTester tester, Finder target) async {
  await scrollTo(tester, target);
  await tester.tap(target);
  await settleAnimations(tester);
}

/// A switch's words: tap its label.
Future<void> openAbout(WidgetTester tester, String label) =>
    openFrom(tester, find.byKey(ValueKey('about-$label')));

Future<void> closeSheet(WidgetTester tester) async {
  Navigator.of(tester.element(find.byType(BottomSheet))).pop();
  await settleAnimations(tester);
}
