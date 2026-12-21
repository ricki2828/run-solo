import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';

import '../helpers.dart';
import 'screens_golden_test.dart' show golden;

/// The record screen past one hour, at the default and 1.3 text sizes: the
/// widest figures it draws, so a restyle can be compared figure for figure.
/// The figure under [key] is drawn inside its own box: not run into its
/// neighbour, not faded off.
void expectUncut(WidgetTester tester, String key) {
  final text = tester.renderObject<RenderParagraph>(
    find.descendant(
      of: find.byKey(ValueKey(key)),
      matching: find.byType(RichText),
      matchRoot: true,
    ),
  );
  expect(
    text.getMaxIntrinsicWidth(double.infinity),
    lessThanOrEqualTo(text.size.width + 0.5),
    reason: key,
  );
}

void main() {
  for (final scale in [1.0, 1.3]) {
    final tag = scale == 1.0 ? 'text10' : 'text13';
    for (final (name, mode, hr) in [
      ('free', RecordMode.free, 162),
      ('laps', RecordMode.laps, 124),
    ]) {
      testWidgets('record: $name past 1 h at $tag', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final fake = FakeRecorderGateway(now: now)..scriptedHr = hr;
        final services = fakeServices(recorder: fake);
        await services.recording.start(mode, null, Units.km);
        await pumpApp(tester, services, pushRoute: Routes.recording);
        tester.view.physicalSize = const Size(1080, 1920);
        await pumpTimes(tester, 4);
        fake.advance(const Duration(minutes: 65, seconds: 20));
        await pumpTimes(tester, 5);
        if (mode == RecordMode.laps) {
          await fake.lap(LapSource.button);
          fake.advance(const Duration(seconds: 40));
          await pumpTimes(tester, 5);
        }
        await settleAnimations(tester);
        await tester.pump(const Duration(milliseconds: 700));
        if (mode == RecordMode.laps) expectUncut(tester, 'vitals-hr-pct');
        await golden(tester, 'record_hour_${name}_${tag}_360x640');

        await services.recording.pause();
        await pumpTimes(tester, 5);
        await settleAnimations(tester);
        expectUncut(tester, 'paused-time');
        expectUncut(tester, 'paused-pace');
        await golden(tester, 'record_hour_${name}_paused_${tag}_360x640');

        await tester.tap(find.byKey(const ValueKey('stop')));
        await pumpTimes(tester, 5);
        await settleAnimations(tester);
        await golden(tester, 'record_hour_${name}_finish_${tag}_360x640');
      });
    }
  }

  testWidgets('record: a lost strap past 1 h at text13 stays readable', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fake = FakeRecorderGateway(now: now)..scriptedHr = 124;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.laps, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(minutes: 65, seconds: 20));
    await pumpTimes(tester, 5);
    fake.strapDropped = true;
    fake.advance(const Duration(seconds: 1));
    await pumpTimes(tester, 5);
    await settleAnimations(tester);

    final word = find.byKey(const ValueKey('vitals-hr-pct'));
    final fit =
        tester.getRect(word).width /
        tester.renderObject<RenderBox>(word).size.width;
    final size = tester.widget<Text>(word).style!.fontSize!;
    expect(size * 1.3 * fit, greaterThanOrEqualTo(14));
  });

  testWidgets('record: Z1 flood', (tester) async {
    final fake = FakeRecorderGateway(now: now)..scriptedHr = 100;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.free, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 73));
    await pumpTimes(tester, 5);
    await settleAnimations(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await golden(tester, 'record_free_z1_360x780');
  });
}
