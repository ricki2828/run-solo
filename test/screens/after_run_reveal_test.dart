import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/screens/verdict_screen.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/widgets/chrome.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The after-run reveal on the just-finished summary: route draws, figures
/// count, zone bars fill. A tap or reduced motion gives the final state.
void main() {
  // Old enough that no full-screen moment is shown over the result.
  final run = freeRunFile(n: 1, start: DateTime.utc(2026, 9, 10, 6));
  final route = find.byKey(const ValueKey('after-run-route'));

  Future<void> open(
    WidgetTester tester, {
    bool justFinished = true,
    AppSettings settings = const AppSettings(onboardingDone: true),
  }) async {
    await pumpApp(
      tester,
      fakeServices(files: [run], settings: settings),
      pushRoute: justFinished ? Routes.verdictJustFinished : Routes.verdict,
      pushArguments: run.id,
    );
    await pumpTimes(tester, 6);
    expect(find.byType(VerdictScreen), findsOneWidget);
  }

  Finder tile(String label) =>
      find.byWidgetPredicate((w) => w is StatTile && w.label == label);

  /// The tile shows its final figure (not a number still counting).
  Finder settled(WidgetTester tester, String label) => find.descendant(
    of: tile(label),
    matching: find.text(tester.widget<StatTile>(tile(label)).value),
  );

  double zoneFill(WidgetTester tester) => tester
      .widgetList<FractionallySizedBox>(
        find.descendant(
          of: find.byKey(const ValueKey('time-in-zone')),
          matching: find.byType(FractionallySizedBox),
        ),
      )
      .fold(0.0, (sum, b) => sum + (b.widthFactor ?? 0));

  testWidgets('just finished: route draws and figures count, then settle', (
    tester,
  ) async {
    await open(tester);
    expect(route, findsOneWidget);
    expect(settled(tester, 'distance'), findsNothing);
    expect(settled(tester, 'avg hr'), findsNothing);
    await tester.pump(const Duration(seconds: 2));
    await tester.pump();
    expect(route, findsNothing);
    expect(settled(tester, 'distance'), findsOneWidget);
    expect(settled(tester, 'avg hr'), findsOneWidget);
  });

  testWidgets('a tap skips to the final state', (tester) async {
    await open(tester);
    expect(route, findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('detail-title')));
    await tester.pump();
    expect(route, findsNothing);
    expect(settled(tester, 'distance'), findsOneWidget);
  });

  testWidgets('zone bars fill once they are on screen', (tester) async {
    await open(tester);
    await useTallPhoneView(tester);
    await tester.pump(const Duration(milliseconds: 60));
    final mid = zoneFill(tester);
    await tester.pump(const Duration(seconds: 2));
    expect(mid, lessThan(zoneFill(tester)));
    expect(zoneFill(tester), greaterThan(0));
  });

  testWidgets('reduced motion setting: final state at once', (tester) async {
    await open(
      tester,
      settings: const AppSettings(onboardingDone: true, reducedMotion: true),
    );
    expect(route, findsNothing);
    expect(settled(tester, 'distance'), findsOneWidget);
  });

  testWidgets('platform reduce motion: final state at once', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    expect(route, findsNothing);
    expect(settled(tester, 'distance'), findsOneWidget);
  });

  testWidgets('opened from history: no reveal', (tester) async {
    await open(tester, justFinished: false);
    expect(route, findsNothing);
    expect(settled(tester, 'distance'), findsOneWidget);
  });
}
