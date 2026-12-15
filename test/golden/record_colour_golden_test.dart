import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';

import '../helpers.dart';
import 'screens_golden_test.dart' show expectLabelFloor, golden;

/// Record header in colour (design A): the white heart-rate capsule on every
/// zone fill, at 1.0 and 1.3 text on 360 x 640, plus a run with TOTAL beside
/// it (two-line capsule) and the teal finish screen at 1.3. Max HR is the
/// default 189, so 100 / 124 / 140 / 160 / 178 are Z1..Z5.
void main() {
  for (final scale in [1.0, 1.3]) {
    final tag = scale == 1.0 ? 'text10' : 'text13';
    for (final (zone, hr) in [
      (1, 100),
      (2, 124),
      (3, 140),
      (4, 160),
      (5, 178),
    ]) {
      for (final (kind, mode) in [
        ('free', RecordMode.free),
        if (zone == 3 || zone == 5) ('laps', RecordMode.laps),
      ]) {
        testWidgets('record header: $kind Z$zone at $tag', (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = scale;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final fake = FakeRecorderGateway(now: now)..scriptedHr = hr;
          final services = fakeServices(recorder: fake);
          await services.recording.start(mode, null, Units.km);
          await pumpApp(tester, services, pushRoute: Routes.recording);
          tester.view.physicalSize = const Size(1080, 640 * 3.0);
          await pumpTimes(tester, 4);
          fake.advance(const Duration(seconds: 73));
          await pumpTimes(tester, 5);
          await settleAnimations(tester);
          await tester.pump(const Duration(milliseconds: 700));
          expect(
            find.byKey(const ValueKey('vitals-hr-capsule')),
            findsOneWidget,
          );
          expect(find.byKey(const ValueKey('vitals-zone')), findsOneWidget);
          expect(tester.takeException(), isNull);
          expectLabelFloor(tester, 'record_colour_${kind}_z${zone}_$tag');
          await golden(tester, 'record_colour_${kind}_z${zone}_${tag}_360x640');
        });
      }
    }
  }

  testWidgets('finish screen in teal at text13', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fake = FakeRecorderGateway(now: now)
      ..liveSecPerKm = 285
      ..scriptedHr = 165;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.free, null, Units.km);
    for (var i = 0; i < 1500; i++) {
      fake.advance(const Duration(seconds: 1));
    }
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 640 * 3.0);
    await pumpTimes(tester, 6);
    await tester.tap(find.byKey(const ValueKey('stop')));
    await pumpTimes(tester, 6);
    expect(tester.takeException(), isNull);
    for (final key in ['finish-save', 'finish-resume', 'finish-discard']) {
      expect(find.byKey(ValueKey(key)), findsOneWidget);
      // Tap targets kept: at least 48 dp tall.
      expect(
        tester.getSize(find.byKey(ValueKey(key))).height,
        greaterThanOrEqualTo(48),
        reason: key,
      );
    }
    await golden(tester, 'record_colour_finish_text13_360x640');
  });
}
