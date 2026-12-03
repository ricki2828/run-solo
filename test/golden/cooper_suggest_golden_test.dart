import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// "Was this a 12-minute test?" on run detail: asked, after Yes, after No
/// (synthetic figures). PNGs come from the CI goldens artifact.
Future<void> golden(WidgetTester tester, String name) async {
  final file = File('test/golden/goldens/$name.png');
  expect(
    file.existsSync() || autoUpdateGoldenFiles,
    isTrue,
    reason: 'golden $name.png missing: commit it from the CI goldens artifact',
  );
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

void main() {
  final run = freeRunFile(
    n: 1,
    start: DateTime.utc(2026, 9, 24, 6),
    seconds: 768,
  );
  for (final (name, tap) in [
    ('asked', null),
    ('yes', 'cooper-yes'),
    ('no', 'cooper-no'),
  ]) {
    testWidgets('Cooper prompt, $name, at 360 x 800', (tester) async {
      await pumpApp(
        tester,
        fakeServices(
          files: [run],
          settings: const AppSettings(onboardingDone: true, typedMaxHr: 188),
        ),
        home: RunDetailScreen(runId: run.id),
      );
      tester.view.physicalSize = const Size(1080, 2400);
      await pumpTimes(tester, 8);
      if (tap != null) {
        await tester.tap(find.byKey(ValueKey(tap)));
        await pumpTimes(tester, 8);
      }
      await settleAnimations(tester);
      await golden(tester, 'cooper_prompt_${name}_360x800');
    });
  }
}
