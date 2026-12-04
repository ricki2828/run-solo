import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The longest verdict word on the smallest phone with large text: nothing
/// in the hero may sit under the close button's tap target.
void main() {
  testWidgets('verdict baseline 360x640 at 1.3 text', (tester) async {
    final run = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 10, 6));
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(
      tester,
      fakeServices(files: [run]),
      pushRoute: Routes.verdict,
      pushArguments: run.id,
    );
    tester.view.physicalSize = const Size(1080, 640 * 3);
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pump(const Duration(milliseconds: 200));
    expect(tester.takeException(), isNull);
    final word = tester.getRect(find.byKey(const ValueKey('verdict-word')));
    final close = tester.getRect(find.byTooltip('Close'));
    expect(word.overlaps(close), isFalse, reason: 'word $word, close $close');
    const golden = 'verdict_baseline_360x640_13.png';
    expect(
      File('test/golden/goldens/$golden').existsSync() || autoUpdateGoldenFiles,
      isTrue,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$golden'),
    );
  });
}
