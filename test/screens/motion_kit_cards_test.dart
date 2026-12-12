import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:supreme_visuals/supreme_visuals.dart';

import '../helpers.dart';
import 'home_hero_support.dart';

/// The motion kit ON (the test config turns it off) on a narrow phone at text
/// 1.3: the paces roll when first seen, nothing overflows, and the screen goes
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
    final ctx = tester.element(paces);
    for (final e
        in find
            .descendant(of: paces, matching: find.byType(Odometer))
            .evaluate()) {
      debugPrint(
        'DIAG3 ${((e as StatefulElement).state as dynamic).debugPhase}',
      );
    }
    {
      final sc = Scrollable.maybeOf(ctx)!;
      final v = sc.context.findRenderObject()! as RenderBox;
      final m = ctx.findRenderObject()! as RenderBox;
      debugPrint(
        'DIAG2 port=${v.localToGlobal(Offset.zero) & v.size} '
        'card=${m.localToGlobal(Offset.zero) & m.size} '
        'px=${sc.position.pixels} axis=${sc.position.axis}',
      );
    }
    debugPrint(
      'DIAG odometers=${find.descendant(of: paces, matching: find.byType(Odometer)).evaluate().length} '
      'still=${motionStill(ctx)} plays=$kMotionKitPlays '
      'ticker=${TickerMode.valuesOf(ctx).enabled} '
      'scrollable=${Scrollable.maybeOf(ctx) != null} '
      'fv=${find.descendant(of: paces, matching: find.byType(FirstVisible)).evaluate().length}',
    );
    expect(wheel, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(wheel, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('further down: rolls when scrolled to, not before', (
    tester,
  ) async {
    await pump(tester, heroServices(), 480);
    // The list builds the card only near the screen: nothing rolled yet.
    expect(wheel, findsNothing);
    await scrollProgressTo(tester, paces);
    await pumpTimes(tester, 3);
    await tester.pump(const Duration(milliseconds: 150));
    expect(wheel, findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(wheel, findsNothing);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });
}
