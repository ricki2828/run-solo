import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/session_codec.dart';
import 'package:run_solo/state/recording_controller.dart';

import '../helpers.dart';

/// 30-Dec: the goal screen leads with the live place and pace. Made-up runs.
CompareEvent place(
  int rank,
  int of, {
  int? behind,
  int? clear,
  String lone = '',
}) => CompareEvent(
  boardKey: 'be:8000',
  boardLabel: '8K',
  kind: 'place',
  index: 5,
  rank: rank,
  of: of,
  deltaMs: behind,
  deltaSecPerKm: 320,
  value: clear?.toDouble(),
  text: lone,
  overlay: false,
);

void main() {
  Future<(FakeRecorderGateway, RecordingController)> open(
    WidgetTester tester,
    Size size,
  ) async {
    final fake = FakeRecorderGateway(now: now)
      ..liveSecPerKm = 320
      ..scriptedHr = 165;
    final services = fakeServices(recorder: fake);
    await services.recording.start(
      RecordMode.intervals,
      engine.SessionSpec.goalDistance(8000, '8.0 km').toPigeon(),
      Units.km,
      liveContext: LiveContext(
        boards: const [],
        coachingMuted: false,
        builtAtMs: 0,
        engineVersion: 1,
        target: LiveTarget(
          distanceM: 8000,
          targetMs: 3000000,
          predicted: false,
          source: '',
        ),
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = size;
    for (var i = 0; i < 1000; i++) {
      fake.advance(const Duration(seconds: 1));
    }
    await tester.pump(const Duration(seconds: 8));
    await pumpTimes(tester, 4);
    return (fake, services.recording);
  }

  final panel = find.byKey(const ValueKey('live-place'));

  testWidgets('place, gap and pace lead once a place is known, and stay', (
    tester,
  ) async {
    final (fake, ctl) = await open(tester, const Size(1080, 2400));
    expect(panel, findsNothing);
    fake.emitCompare(place(3, 4, behind: 20000, clear: 150000));
    await pumpTimes(tester, 4);
    expect(panel, findsOneWidget);
    expect(find.text('3RD'), findsOneWidget);
    expect(find.text('20 s'), findsOneWidget);
    expect(find.text('behind 2nd'), findsOneWidget);
    expect(find.text('CURRENT PACE'), findsOneWidget);
    expect(find.text('5:20'), findsWidgets, reason: 'the average native sent');
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 10));
    expect(panel, findsOneWidget, reason: 'held all run, not a 2 s card');
    expect(ctl.lastCompare.value, isNull, reason: 'never the card');

    fake.emitCompare(place(1, 4, clear: 80000));
    await pumpTimes(tester, 4);
    expect(find.text('1:20'), findsOneWidget);
    expect(find.text('clear of 2nd'), findsOneWidget);

    fake.emitCompare(place(2, 2, behind: 4000, lone: 'a past run'));
    await pumpTimes(tester, 4);
    expect(find.text('behind a past run'), findsOneWidget);

    fake.emitCompare(place(0, 0));
    await pumpTimes(tester, 4);
    expect(panel, findsNothing, reason: 'no stale place');
  });

  testWidgets('fits smaller phones', (tester) async {
    for (final size in [const Size(1080, 1920), const Size(720, 1280)]) {
      final (fake, _) = await open(tester, size);
      fake.emitCompare(place(12, 14, behind: 754000, clear: 3000));
      await pumpTimes(tester, 4);
      expect(tester.takeException(), isNull, reason: '$size');
    }
  });

  test('ordinals', () {
    expect([1, 2, 3, 4, 11, 12, 13, 21, 22].map(LivePlace.ordinal), [
      '1ST',
      '2ND',
      '3RD',
      '4TH',
      '11TH',
      '12TH',
      '13TH',
      '21ST',
      '22ND',
    ]);
  });
}
