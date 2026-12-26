import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/theme/zones.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// Run detail "Time in zone, in colour".
void main() {
  final start = DateTime.utc(2026, 10, 2, 6);

  engine.RunFile runWith(int n, int? Function(int sec) hrAt) {
    final base = freeRunFile(n: n, start: start, seconds: 1200);
    return base.copyWith(
      samples: [
        for (final s in base.samples) s.copyWith(hr: hrAt(s.tMs ~/ 1000)),
      ],
    );
  }

  Future<void> open(WidgetTester tester, engine.RunFile run) async {
    await pumpApp(
      tester,
      fakeServices(files: [run]),
      home: RunDetailScreen(runId: run.id),
    );
    await pumpTimes(tester, 6);
  }

  double luminance(Color c) => c.computeLuminance();
  double contrast(Color a, Color b) {
    final hi = luminance(a) > luminance(b) ? a : b;
    final lo = identical(hi, a) ? b : a;
    return (luminance(hi) + 0.05) / (luminance(lo) + 0.05);
  }

  testWidgets('the zones it touched, in order, with the sum', (tester) async {
    // Z2 for a quarter of the run, Z3 for the rest.
    await open(tester, runWith(71, (s) => s < 300 ? 120 : 140));
    await scrollTo(tester, find.byKey(const ValueKey('time-in-zone-sum')));
    expect(find.byKey(const ValueKey('time-in-zone-max-hr')), findsOneWidget);
    expect(find.textContaining('Max HR 190'), findsOneWidget);
    double top(int z) =>
        tester.getTopLeft(find.byKey(ValueKey('time-in-zone-row-$z'))).dy;
    expect(top(2), lessThan(top(3)));
    for (final z in [1, 4, 5]) {
      expect(find.byKey(ValueKey('time-in-zone-row-$z')), findsNothing);
      expect(find.byKey(ValueKey('time-in-zone-segment-$z')), findsNothing);
    }
    expect(find.text('Z2 Steady'), findsOneWidget);
    expect(find.text('114-132 bpm'), findsOneWidget);
    expect(find.text('25%'), findsOneWidget);
    expect(find.text('75%'), findsOneWidget);
    expect(
      tester
          .widget<Wrap>(find.byKey(const ValueKey('time-in-zone-headline')))
          .children
          .map((w) => (w as Text).textSpan!.toPlainText()),
      ['15:00 in Z3', '75% of moving'],
    );
    expect(find.text('20:00 moving, no stops'), findsOneWidget);
    expect(find.text('= 20:00 elapsed'), findsOneWidget);
  });

  testWidgets('partial HR says how much of the run has it', (tester) async {
    await open(tester, runWith(72, (s) => s < 216 ? null : 140));
    await scrollTo(tester, find.byKey(const ValueKey('time-in-zone-row-none')));
    expect(find.text('No heart rate'), findsOneWidget);
    expect(find.text('3:36'), findsOneWidget);
    expect(find.text('18%'), findsOneWidget);
  });

  testWidgets('no HR: plain empty state that opens the strap setting', (
    tester,
  ) async {
    final run = freeRunFile(n: 73, start: start, hr: false);
    await open(tester, run);
    await scrollTo(tester, find.text('WHAT COUNTED'));
    expect(find.text('WHAT COUNTED'), findsOneWidget);
    expect(find.textContaining('No heart rate for this run'), findsOneWidget);
    expect(find.byKey(const ValueKey('time-in-zone-bar')), findsNothing);
    expect(find.byKey(const ValueKey('time-in-zone-headline')), findsNothing);
    await scrollTo(tester, find.byKey(const ValueKey('time-in-zone-empty')));
    await tester.tap(find.byKey(const ValueKey('time-in-zone-empty')));
    await pumpTimes(tester, 6);
    expect(find.text('HEART RATE STRAP'), findsOneWidget);
  });

  test('zone hues are 3:1 against the surfaces in both themes', () {
    final dark = RunSoloTokens.dark;
    final light = RunSoloTokens.light;
    for (var z = 1; z <= 5; z++) {
      for (final bg in [dark.bgBase, dark.bgRaised, dark.bgSunken]) {
        expect(
          contrast(HrZones.distribution(z, Brightness.dark), bg),
          greaterThanOrEqualTo(3),
          reason: 'dark Z$z on $bg',
        );
      }
      for (final bg in [light.bgBase, light.bgRaised, light.bgSunken]) {
        expect(
          contrast(HrZones.text(z, Brightness.light), bg),
          greaterThanOrEqualTo(4.5),
          reason: 'light Z$z text on $bg',
        );
      }
    }
  });
}
