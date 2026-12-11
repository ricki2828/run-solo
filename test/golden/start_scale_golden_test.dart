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
    // The mode tiles' subtitles wrap; none ends in an ellipsis.
    for (final sub in ['Hills, dirt, climbs', 'Time and heart rate']) {
      final w = tester.widget<Text>(find.text(sub));
      expect(w.overflow, isNot(TextOverflow.ellipsis), reason: sub);
      expect(w.maxLines, 2, reason: sub);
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
    // The list that holds the row, not whichever Scrollable is first.
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find
          .ancestor(of: row, matching: find.byType(Scrollable))
          .first,
    );
    await tester.pump();
    final y = tester.getCenter(row).dy;
    expect(
      y,
      inInclusiveRange(0, 640 - 72),
      reason: 'row at $y, behind footer?',
    );
    await tester.tap(row);
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(find.text('FOLLOW A ROUTE'), findsOneWidget);
  });
}
