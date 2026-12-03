import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/health_gateway.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/widgets/how_hard_card.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The "how hard" panel on a test's run detail (synthetic figures). PNGs come
/// from the CI goldens artifact like the others.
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
  final run = cooperTestFile(n: 1, start: DateTime.utc(2026, 9, 24, 6));
  // Five days of store readings, so the panel shows a value with its dates.
  FakeHealthGateway store() => FakeHealthGateway()
    ..restingGranted = true
    ..resting = [
      for (final back in [2, 4, 6, 8, 9])
        HealthRestingSample(
          epochMs: run.end
              .subtract(Duration(days: back))
              .millisecondsSinceEpoch,
          bpm: 52,
        ),
    ];
  for (final (name, rest, health) in [
    ('max', null, null),
    ('reserve', 50, null),
    ('health', 50, store()),
  ]) {
    testWidgets('how hard, $name, at 360 x 800', (tester) async {
      await pumpApp(
        tester,
        fakeServices(
          files: [run],
          health: health,
          settings: AppSettings(
            onboardingDone: true,
            typedMaxHr: 188,
            restingHr: rest,
            restingFromStore: health != null,
          ),
        ),
        home: RunDetailScreen(runId: run.id),
      );
      tester.view.physicalSize = const Size(1080, 2400);
      await pumpTimes(tester, 8);
      await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
      await settleAnimations(tester);
      await golden(tester, 'how_hard_${name}_360x800');
    });
  }
}
