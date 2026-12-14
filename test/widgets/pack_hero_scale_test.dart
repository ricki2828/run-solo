import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/widgets/home_b/home_b.dart';

import '../helpers.dart';

/// The pack tile at large text sizes on a 360 wide phone: nothing overflows
/// and the statement never runs under the ring.
void main() {
  for (final scale in [1.3, 2.0]) {
    for (final compact in [false, true]) {
      testWidgets('PackHero at $scale text, compact $compact', (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final snap = ProgressSnapshot.empty;
        await pumpApp(
          tester,
          fakeServices(),
          home: Builder(
            builder: (context) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: Scaffold(
                body: SingleChildScrollView(
                  child: PackHero(
                    compact: compact,
                    level: snap.level,
                    runCount: 5,
                    pack: PackStanding(
                      band: 'M40-49',
                      lane: engine.IdentityLane.aerobic,
                      percentile: 63,
                      histogram: [for (var i = 0; i < 20; i++) 0.2 + i / 40],
                      youBin: 12,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await pumpTimes(tester, 4);
        expect(tester.takeException(), isNull);
        final ring = tester.getRect(find.byKey(const ValueKey('pack-ring')));
        final big = tester.getRect(
          find.ancestor(
            of: find.byKey(const ValueKey('pack-hero-big')),
            matching: find.byType(FittedBox),
          ),
        );
        expect(big.right, lessThanOrEqualTo(ring.left));
        // The ring and its figure stay the same size whatever the setting.
        expect(ring.width, compact ? 72 : 88);
      });
    }
  }
}
