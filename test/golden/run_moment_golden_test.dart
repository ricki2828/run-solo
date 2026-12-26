import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/run_moment_screen.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The moment of a run without a best. PNGs come from CI like every golden.
void main() {
  final start = testNow.subtract(const Duration(minutes: 45));
  const steady = [340, 332, 325, 330, 329, 330];
  const calm = [118, 123, 126, 127, 127, 127];

  for (final (name, run, h, scale) in [
    (
      'held',
      paceRunFile(
        n: 1,
        start: start,
        paces: steady,
        hr: calm,
        stopS: {2: 70, 4: 30},
      ),
      1000,
      1.0,
    ),
    (
      'held_13',
      paceRunFile(
        n: 1,
        start: start,
        paces: steady,
        hr: calm,
        stopS: {2: 70, 4: 30},
      ),
      800,
      1.3,
    ),
    (
      'faster',
      withElevation(
        paceRunFile(
          n: 1,
          start: start,
          paces: [340, 338, 339, 325, 312, 305],
          hr: [130, 135, 138, 145, 149, 152],
        ),
      ),
      800,
      1.0,
    ),
    ('no_hr', paceRunFile(n: 1, start: start, paces: steady), 800, 1.0),
    (
      'easy_long',
      paceRunFile(
        n: 1,
        start: start,
        paces: [for (var i = 0; i < 18; i++) i.isEven ? 338 : 352],
        hr: [for (var i = 0; i < 18; i++) 120 + i % 5],
      ),
      800,
      1.0,
    ),
  ]) {
    testWidgets('run moment: $name', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final services = fakeServices(
        files: [
          run,
          paceRunFile(
            n: 2,
            start: start.subtract(const Duration(days: 2)),
            paces: [330, 330, 330],
            hr: [120, 124, 125],
          ),
        ],
        plan: engine.BlockPlanner.build(
          lane: engine.IdentityLane.aerobic,
          perWeek: 3,
          start: DateTime(2026, 9, 21),
        ),
        settings: const AppSettings(onboardingDone: true, typedMaxHr: 188),
        sidecars: {
          if (name == 'faster')
            run.id: engine.RunSidecar(
              runId: run.id,
              title: 'Long way round by the river and home',
            ),
        },
      );
      final (detail, all) = (await tester.runAsync(
        () async => (
          (await services.history.load(run.id))!,
          await services.history.list(),
        ),
      ))!;
      final facts = RunMomentFacts.of(services, detail, all);
      expect(facts, isNotNull);
      await pumpApp(
        tester,
        services,
        home: RunMomentScreen(
          detail: detail,
          // The fake history has no index rows, so no load of its own.
          facts: RunMomentFacts(
            moment: facts!.moment,
            clock: facts.clock,
            splits: facts.splits,
            splitUnits: facts.splitUnits,
            zoneSeconds: facts.zoneSeconds,
            zones: facts.zones,
            plan: facts.plan,
            load: name == 'no_hr' ? null : 66,
            weekLoad: name == 'no_hr' ? null : 122,
          ),
        ),
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      tester.view.devicePixelRatio = 3;
      await pumpTimes(tester, 6);
      expect(tester.takeException(), isNull);
      final file = File('test/golden/goldens/run_moment_$name.png');
      expect(
        file.existsSync() || autoUpdateGoldenFiles,
        isTrue,
        reason: 'golden missing: commit it from the CI goldens artifact',
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/run_moment_$name.png'),
      );
    });
  }
}
