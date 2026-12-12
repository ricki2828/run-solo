import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/milestone_screen.dart';
import 'package:run_solo/screens/weekly_recap_screen.dart';
import 'package:run_solo/widgets/home_motion/last_run_card.dart'
    show LastRunMilestone;

import '../helpers.dart';
import '../screens/weekly_recap_test.dart' show fixtureRecap, fixtureRoute;

/// The weekly recap's five slides and the milestone, at the resting frame
/// (motion is off in tests), at 1.0 and 1.3 text, 360 x 640. Fixture figures
/// only; the app shows the runner's own. PNGs come from CI like every golden.
void main() {
  Future<void> shot(
    WidgetTester tester,
    Widget home,
    String name,
    double scale, {
    Future<void> Function()? before,
  }) async {
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, fakeServices(), home: home);
    tester.view.physicalSize = const Size(1080, 640 * 3.0);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pump();
    if (before != null) await before();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    final file = File('test/golden/goldens/$name.png');
    expect(
      file.existsSync() || autoUpdateGoldenFiles,
      isTrue,
      reason: 'golden $name.png missing: commit it from the CI goldens',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  const slides = ['week', 'longest', 'usual', 'pace', 'done'];
  for (final scale in [1.0, 1.3]) {
    for (var i = 0; i < slides.length; i++) {
      testWidgets('recap ${slides[i]} x$scale', (tester) async {
        await shot(
          tester,
          WeeklyRecapScreen(
            recap: fixtureRecap(),
            route: fixtureRoute(),
            loadWeeks: null,
            units: Units.km,
          ),
          'recap_${slides[i]}_360x640_x$scale',
          scale,
          before: () async {
            for (var k = 0; k < i; k++) {
              await tester.tap(find.byKey(ValueKey('recap-next-$k')));
              await tester.pump();
            }
          },
        );
      });
    }

    testWidgets('milestone 1,000 km x$scale', (tester) async {
      await shot(
        tester,
        MilestoneScreen(
          milestone: const LastRunMilestone(
            value: 1000,
            from: 994,
            unit: 'KM',
            line: 'A thousand kilometres.',
          ),
          ranOn: DateTime(2026, 12, 5, 7),
        ),
        'milestone_1000km_360x640_x$scale',
        scale,
      );
    });
  }
}
