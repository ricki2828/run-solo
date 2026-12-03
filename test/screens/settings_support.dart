import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/settings_screen.dart';

import '../helpers.dart';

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
