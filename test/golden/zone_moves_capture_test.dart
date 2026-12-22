import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/permissions_screen.dart';
import 'package:run_solo/theme/zones.dart';
import 'package:run_solo/widgets/route_to_go.dart';
import 'package:supreme_kit/supreme_kit.dart' show ZoneWipe;

import '../helpers.dart';
import 'screens_golden_test.dart' show golden;

/// TEMPORARY, never merged: frames of the run screen for the before / after
/// films on the review card.
void main() {
  Color flood(WidgetTester t) =>
      t.widget<ZoneWipe>(find.byKey(const ValueKey('zone-background'))).color;

  testWidgets('zone changes, 33 ms a frame', (tester) async {
    final fake = FakeRecorderGateway(now: now)..scriptedHr = 140;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.free, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 2400);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 73));
    await pumpTimes(tester, 5);
    await settleAnimations(tester);
    await tester.pump(const Duration(milliseconds: 900));
    var move = 0;
    for (final (bpm, to) in [(162, 4), (178, 5), (124, 2)]) {
      await golden(tester, 'zm/sweep${move}_rest');
      fake.scriptedHr = bpm;
      for (var i = 0; i < 40; i++) {
        if (flood(tester) == HrZones.background(to)) break;
        fake.advance(const Duration(milliseconds: 500));
        await tester.pump();
      }
      expect(flood(tester), HrZones.background(to));
      for (var f = 0; f < 25; f++) {
        await golden(tester, 'zm/sweep${move}_${f.toString().padLeft(2, '0')}');
        await tester.pump(const Duration(milliseconds: 33));
      }
      await tester.pump(const Duration(milliseconds: 600));
      move++;
    }
  });

  testWidgets('the marker through a zone', (tester) async {
    final fake = FakeRecorderGateway(now: now)..scriptedHr = 134;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.free, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 2400);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 73));
    await pumpTimes(tester, 5);
    await settleAnimations(tester);
    await tester.pump(const Duration(milliseconds: 900));
    var f = 0;
    for (var bpm = 134; bpm <= 150; bpm += 2) {
      fake.scriptedHr = bpm;
      fake.advance(const Duration(milliseconds: 500));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 600));
      await golden(tester, 'zm/marker_${(f++).toString().padLeft(2, '0')}');
    }
  });

  testWidgets('off route card and nearby devices', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: const Scaffold(
        body: Center(
          child: RouteEndCard.off(
            fill: Color(0xFF0A0B0D),
            ink: Color(0xFFFFBE2E),
          ),
        ),
      ),
    );
    tester.view.physicalSize = const Size(1080, 480);
    await pumpTimes(tester, 4);
    await golden(tester, 'zm/offroute');
  });

  testWidgets('nearby devices', (tester) async {
    await pumpApp(tester, fakeServices(), home: const PermissionsScreen());
    tester.view.physicalSize = const Size(1080, 2400);
    await pumpTimes(tester, 6);
    await golden(tester, 'zm/permissions');
  });
}
