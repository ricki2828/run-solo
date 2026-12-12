import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import '../helpers.dart';
import 'home_hero_support.dart';

/// Progress's Training Paces with the motion kit ON (the test config turns it
/// off) on a narrow phone at text 1.3: the paces roll when first seen, nothing overflows, and the screen goes
/// quiet afterwards.
void main() {
  final paces = find.byKey(const ValueKey('home-paces'));
  final wheel = find.descendant(
    of: paces,
    matching: find.byKey(const ValueKey('odometer-wheel-0')),
  );

  setUp(() => kMotionKitPlays = true);
  tearDown(() => kMotionKitPlays = false);

  Future<void> pump(WidgetTester tester, AppServices services, double h) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearAllTestValues);
    await pumpApp(tester, services, home: underLedger(const ProgressScreen()));
    tester.view.physicalSize = Size(320 * 3, h * 3);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpTimes(tester, 8);
  }

  testWidgets('in view: paces roll, no overflow, then quiet', (tester) async {
    await pump(tester, heroServices(), 3000);
    expect(paces, findsOneWidget);
    // A few frames for the card to see it is in view and start.
    await pumpTimes(tester, 3);
    await tester.pump(const Duration(milliseconds: 150));
    expect(wheel, findsWidgets);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(wheel, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('further down: scrolled to, it settles quietly', (tester) async {
    await pump(tester, heroServices(), 480);
    // The list builds the card only near the screen: nothing rolled yet.
    expect(wheel, findsNothing);
    // (The roll itself may finish during the scrolling; the kit's own
    // FirstVisible tests cover waiting until seen.)
    await scrollProgressTo(tester, paces);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(wheel, findsNothing);
    expect(
      find.descendant(of: paces, matching: find.textContaining('/km')),
      findsWidgets,
    );
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('scrolled well past and back: it does not roll again', (
    tester,
  ) async {
    await pump(tester, heroServices(), 480);
    await scrollProgressTo(tester, paces);
    await tester.pumpAndSettle();
    expect(wheel, findsNothing);
    final scrollable = tester.state<ScrollableState>(
      find
          .descendant(
            of: find.byKey(const ValueKey('score-analysis')),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    final here = scrollable.position.pixels;
    // Far enough that a list would drop the card, then back.
    scrollable.position.jumpTo(0);
    await tester.pumpAndSettle();
    debugPrint(
      'DIAG here=$here max=${scrollable.position.maxScrollExtent} '
      'afterJump=${scrollable.position.pixels} '
      'cardBuilt=${find.byKey(const ValueKey('home-paces'), skipOffstage: false).evaluate().length}',
    );
    scrollable.position.jumpTo(here);
    // A card made again would read its figures again, then roll: watch long
    // enough to see either (a kept card shows at once and never rolls).
    for (var i = 0; i < 80; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      expect(wheel, findsNothing, reason: 'rolled again at frame $i');
    }
    expect(
      find.descendant(of: paces, matching: find.textContaining('/km')),
      findsWidgets,
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
