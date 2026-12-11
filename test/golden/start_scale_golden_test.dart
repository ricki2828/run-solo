import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';
import '../screens/follow_route_test.dart' show openStart;

/// Start (set up) on a small phone at large text: nothing clipped, subtitles
/// wrap rather than end in an ellipsis, and "Follow a route" is still reached
/// by scrolling.
void main() {
  testWidgets('start at text 1.3, 360x640', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openStart(tester);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    await settleAnimations(tester);
    expect(
      File('test/golden/goldens/start_text13_360x640.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden missing: commit it from the CI goldens release',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/start_text13_360x640.png'),
    );
    // Nothing on a tile ends in an ellipsis.
    for (final e in find.byType(Text).evaluate()) {
      final w = e.widget as Text;
      expect(w.overflow, isNot(TextOverflow.ellipsis), reason: w.data);
    }
  });

  testWidgets('start at text 1.3: Follow a route is reached by scrolling', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openStart(tester);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    final row = find.byKey(const ValueKey('follow-route-row'));
    await tester.scrollUntilVisible(row, 200);
    await tester.tap(row);
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(find.text('FOLLOW A ROUTE'), findsOneWidget);
  });
}
