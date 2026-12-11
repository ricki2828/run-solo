import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import '../helpers.dart';
import '../screens/follow_route_test.dart' show openStart;

/// Start (set up) on a small phone at large text: nothing clipped.
void main() {
  testWidgets('start at text 1.3, 360x640', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await openStart(tester);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    await settleAnimations(tester);
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/start_text13_360x640.png'),
    );
  });
}
