import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/recording_screen.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/tokens.dart';
import 'package:run_solo/theme/zones.dart';
import 'package:run_solo/widgets/delta_glyph.dart';
import 'package:run_solo/widgets/lap_button.dart';
import 'package:run_solo/widgets/pace_dial.dart';
import 'package:run_solo/widgets/zone_gauge.dart';
// The painter is the kit's own business; only its clock and colours are read.
// ignore: implementation_imports
import 'package:supreme_kit/src/zone_wipe.dart' show ZoneWipePainter;
import 'package:supreme_kit/supreme_kit.dart';

import '../helpers.dart';

/// Plan §18.2 three record layouts and §18.1 zone background, against the
/// fake gateway. Default max HR 190: Z3 = 133–151, Z5 ≥ 171.
Future<(FakeRecorderGateway, AppServices)> open(
  WidgetTester tester, {
  required RecordMode mode,
  AppSettings settings = const AppSettings(onboardingDone: true),
  int? hr,
}) async {
  final fake = FakeRecorderGateway(now: now)..scriptedHr = hr;
  final services = fakeServices(recorder: fake, settings: settings);
  await services.recording.start(
    mode,
    mode == RecordMode.intervals ? standardPreset() : null,
    Units.km,
  );
  await pumpApp(tester, services, pushRoute: Routes.recording);
  await pumpTimes(tester, 4);
  expect(find.byType(RecordingScreen), findsOneWidget);
  // The start tick fires before the screen subscribes; one tick carries HR.
  fake.advance(const Duration(milliseconds: 500));
  await pumpTimes(tester, 3);
  return (fake, services);
}

ZoneWipe wipe(WidgetTester tester) =>
    tester.widget<ZoneWipe>(find.byKey(const ValueKey('zone-background')));

Color background(WidgetTester tester) => wipe(tester).color;

ZoneWipePainter painter(WidgetTester tester) => tester
    .widgetList<CustomPaint>(
      find.descendant(
        of: find.byKey(const ValueKey('zone-background')),
        matching: find.byType(CustomPaint),
      ),
    )
    .map((p) => p.painter)
    .whereType<ZoneWipePainter>()
    .single;

/// Holds HR at [bpm] until the tracker's dwell lets the zone change, and
/// stops on that frame.
Future<void> toZone(
  WidgetTester tester,
  FakeRecorderGateway fake,
  int bpm,
  Color to,
) async {
  fake.scriptedHr = bpm;
  for (var i = 0; i < 40 && background(tester) != to; i++) {
    fake.advance(const Duration(milliseconds: 500));
    await tester.pump();
  }
  expect(background(tester), to);
}

void main() {
  testWidgets('Free run: no LAP button, four numbers, lap presses ignored', (
    tester,
  ) async {
    final (fake, services) = await open(tester, mode: RecordMode.free, hr: 138);
    expect(find.byType(LapButton), findsNothing);
    expect(find.text('FREE RUN'), findsOneWidget);
    expect(find.byKey(const ValueKey('free-run-block')), findsOneWidget);
    expect(find.textContaining('last lap'), findsNothing);
    expect(find.textContaining('LAP '), findsNothing);
    // Founder 25-Sep: current-pace dial against the run's average so far.
    expect(find.byType(PaceDial), findsOneWidget);
    expect(find.textContaining('AVG PACE'), findsOneWidget);
    // Pause and hold-to-stop remain.
    expect(find.text('PAUSE'), findsOneWidget);
    expect(find.text('STOP'), findsOneWidget);
    await services.recording.lap();
    await fake.lap(LapSource.volumeKey);
    await pumpTimes(tester, 3);
    expect(
      fake.lapsIgnored,
      1,
      reason: 'controller short-circuits, fake ignores',
    );
    expect(services.recording.snapshot.lapIndex, 0);
  });

  testWidgets('Laps run: count-up, LAP button, lap counter and ghost line', (
    tester,
  ) async {
    final (fake, _) = await open(tester, mode: RecordMode.laps);
    expect(find.byType(LapButton), findsOneWidget);
    expect(find.text('LAP 1'), findsOneWidget);
    expect(find.text('first lap'), findsOneWidget);
    fake.advance(const Duration(seconds: 90));
    await pumpTimes(tester, 5);
    await tester.tap(find.byType(LapButton));
    await pumpTimes(tester, 5);
    expect(find.text('LAP 2'), findsOneWidget);
    expect(find.textContaining('last lap'), findsOneWidget);
    // Total time lives in the large vitals row, not the caption.
    expect(find.text('this lap'), findsOneWidget);
    expect(find.byKey(const ValueKey('vitals-total')), findsOneWidget);
    // Holding: "±0 s" and no glyph (a flat dash before 0 read as "−0 s").
    expect(find.text('±0 s', findRichText: true), findsOneWidget);
    expect(find.byType(DeltaGlyph), findsNothing);
    // Faster than the last lap: the arrow, centred on the digits (it floated
    // above them in a baseline Row).
    fake.liveSecPerKm = 270;
    fake.advance(const Duration(seconds: 1));
    await pumpTimes(tester, 5);
    expect(find.byType(DeltaGlyph), findsOneWidget);
    expect(find.textContaining('±', findRichText: true), findsNothing);
    final glyph = tester.getCenter(find.byType(DeltaGlyph));
    final delta = tester.getRect(find.byKey(const ValueKey('ghost-delta')));
    expect((glyph.dy - delta.center.dy).abs(), lessThan(4));
  });

  testWidgets('4x4 keeps the countdown and LAP', (tester) async {
    await open(tester, mode: RecordMode.intervals);
    expect(find.text('WARM-UP'), findsOneWidget);
    expect(find.byType(LapButton), findsOneWidget);
  });

  testWidgets(
    'zone background: first HR sets the zone at once, label present',
    (tester) async {
      final (fake, _) = await open(tester, mode: RecordMode.intervals, hr: 140);
      await pumpTimes(tester, 3);
      await tester.pump(const Duration(milliseconds: 700));
      expect(background(tester), HrZones.background(3));
      // Header + the vitals copy (founder field test 28-Sep).
      expect(find.text('ZONE 3 · TEMPO'), findsOneWidget);
      // Jump to Z5: needs 2 bpm past 171 and a 5 s dwell.
      fake.scriptedHr = 178;
      for (var i = 0; i < 12; i++) {
        fake.advance(const Duration(milliseconds: 500));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 700));
      expect(background(tester), HrZones.background(5));
      expect(find.text('ZONE 5 · MAX'), findsOneWidget);
    },
  );

  testWidgets('no strap: run-type flood, no zone label, no ladder', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now)..hrPaired = false;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.laps, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 5);
    await tester.pump(const Duration(milliseconds: 700));
    // D3 (11-Oct): the Laps run's own colour, never black; the ladder is gone.
    expect(background(tester), AuroraRunType.laps);
    expect(find.byKey(const ValueKey('zone-label')), findsNothing);
    expect(find.byKey(const ValueKey('ladder-rung-3')), findsNothing);
  });

  testWidgets('(d) reduced motion: zone changes are immediate', (tester) async {
    final (fake, _) = await open(
      tester,
      mode: RecordMode.free,
      hr: 140,
      settings: const AppSettings(onboardingDone: true, reducedMotion: true),
    );
    await tester.pump(const Duration(seconds: 1));
    await toZone(tester, fake, 162, HrZones.background(4));
    expect(painter(tester).ms, 400, reason: 'settled on the first frame');
  });

  testWidgets('every zone change wipes across in 400 ms, ink to white too', (
    tester,
  ) async {
    final (fake, _) = await open(tester, mode: RecordMode.free, hr: 140);
    await tester.pump(const Duration(seconds: 1));
    // Z3 to Z4 stay under ink; Z4 to Z5 and Z5 to Z2 swap ink and white.
    for (final (bpm, from, to) in [(162, 3, 4), (178, 4, 5), (124, 5, 2)]) {
      await toZone(tester, fake, bpm, HrZones.background(to));
      expect(painter(tester).ms, 0, reason: 'Z$from to Z$to starts');
      expect(
        painter(tester).from,
        RunFlood.of(to, AuroraRunType.free).leaving(HrZones.background(from)),
      );
      await tester.pump(const Duration(milliseconds: 200));
      expect(painter(tester).ms, closeTo(200, 1), reason: 'Z$from to Z$to');
      await tester.pump(const Duration(milliseconds: 240));
      expect(painter(tester).ms, 400, reason: 'Z$from to Z$to settles');
    }
  });

  testWidgets(
    'HR loss shows reconnecting during five-second dwell, then neutral',
    (tester) async {
      final (fake, services) = await open(
        tester,
        mode: RecordMode.free,
        hr: 140,
      );
      await tester.pump(const Duration(milliseconds: 400));
      expect(background(tester), HrZones.background(3));
      // Null scriptedHr resumes generated HR; the dropout switch sends
      // null readings while the strap remains paired.
      fake.strapDropped = true;
      fake.advance(const Duration(milliseconds: 500));
      await pumpTimes(tester, 3);
      expect(services.recording.snapshot.zone, 3);
      expect(find.text('RECONNECTING'), findsNothing);
      expect(find.text('lost'), findsOneWidget);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('vitals-hr'))).data,
        '--',
      );
      expect(tester.widget<ZoneGauge>(find.byType(ZoneGauge)).zone, 3);
      expect(background(tester), HrZones.background(3));
      for (var i = 0; i < 12; i++) {
        fake.advance(const Duration(milliseconds: 500));
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 400));
      expect(services.recording.snapshot.zone, 0);
      expect(tester.widget<ZoneGauge>(find.byType(ZoneGauge)).zone, 0);
      expect(background(tester), AuroraRunType.free);
      expect(find.text('lost'), findsOneWidget);
    },
  );

  testWidgets('(f) recreated screen paints the last zone on its first frame', (
    tester,
  ) async {
    final (fake, services) = await open(tester, mode: RecordMode.laps, hr: 160);
    await pumpTimes(tester, 3);
    expect(services.recording.snapshot.zone, 4);
    // Recreate: pop and push the record screen again with no new ticks.
    fake.scriptedHr = null;
    final nav = tester.state<NavigatorState>(find.byType(Navigator).first);
    nav.pop();
    await settleAnimations(tester);
    nav.pushNamed(Routes.recording);
    await tester.pump();
    await tester.pump();
    expect(background(tester), HrZones.background(4));
    expect(find.text('ZONE 4 · HARD'), findsOneWidget);
  });

  testWidgets('every frame of a zone change keeps the foreground >= 4.5:1', (
    tester,
  ) async {
    final (fake, services) = await open(tester, mode: RecordMode.free, hr: 124);
    var frames = 0;
    void sample(String when) {
      final t = Theme.of(
        tester.element(find.byKey(const ValueKey('vitals-hr'))),
      ).extension<RunSoloTokens>()!;
      final p = painter(tester);
      for (final flood in [p.to, if (p.ms < 400) p.from]) {
        final ratio = HrZones.contrast(t.inkPrimary, flood);
        expect(ratio, greaterThanOrEqualTo(4.5), reason: when);
      }
      frames++;
    }

    // Z2 -> Z3 (Bone to ink), Z3 -> Z4, Z4 -> Z5 (ink to Bone), and back.
    for (final hr in [140, 162, 178, 162, 140, 124]) {
      fake.scriptedHr = hr;
      for (var i = 0; i < 16; i++) {
        fake.advance(const Duration(milliseconds: 500));
        await tester.pump();
        for (var k = 0; k < 30; k++) {
          await tester.pump(const Duration(milliseconds: 16));
          sample('HR $hr frame $k');
        }
      }
    }
    expect(services.recording.snapshot.zone, 2);
    expect(frames, greaterThan(1000));
  });
}
