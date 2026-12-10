import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/event_names.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/map/map_surface.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/session_codec.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_engine/testing.dart' as synth;
import 'package:run_solo/screens/board_detail_screen.dart';
import 'package:run_solo/screens/recording_screen.dart';
import 'package:run_solo/screens/course_board_screen.dart';
import 'package:run_solo/screens/custom_builder_screen.dart';
import 'package:run_solo/widgets/delight_art.dart';
import 'package:run_solo/screens/verdict_screen.dart';
import 'package:run_solo/widgets/recent_activity.dart';
import 'package:run_solo/widgets/rep_bars.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/permissions_screen.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/screens/send_sheet.dart';
import 'package:run_solo/screens/watch_sheet.dart';
import 'package:run_solo/screens/shell_screen.dart';
import 'package:run_solo/screens/trend_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/splash/intro_gate.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/sessions.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/lap_button.dart';
import 'package:run_solo/widgets/zone_ladder.dart';
import 'package:run_solo/widgets/weather_chip.dart';

import 'package:run_solo/state/voice_coach_plan.dart' show CoachTarget;

import '../helpers.dart';
import '../screens/load_warning_test.dart' show hotWeek;
import '../route_fixtures.dart';
import '../run_fixtures.dart';
import '../screens/settings_support.dart';

/// Brief-fidelity goldens (design brief §2.2 tokens, §4.4 record states).
/// PNGs are rendered on Linux CI (the "Render goldens" step in ci.yml,
/// `flutter test --update-goldens test/golden`) and committed; the aarch64
/// dev host cannot produce them. Until they exist the tests skip loudly.
/// A missing PNG fails: CI renders every golden into the `goldens` artifact
/// on the same run, so the fix is to commit that artifact, never to skip.
Future<void> golden(WidgetTester tester, String name) async {
  if (name.startsWith('record_')) expectLabelFloor(tester, name);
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

/// S1 (design review 11-Oct): every record screen golden also asserts the
/// label floor. No text under the record screen is smaller than 16 sp
/// (numbers are 36 sp or more, titles bigger), so a label can never step down
/// to a size that cannot be read at arm's length.
void expectLabelFloor(WidgetTester tester, String golden) {
  final scope = find.byType(RecordingScreen);
  if (scope.evaluate().isEmpty) return;
  final small = <String>{};
  for (final e
      in find.descendant(of: scope, matching: find.byType(Text)).evaluate()) {
    if (find
        .ancestor(
          of: find.byWidget(e.widget),
          matching: find.byType(ZoneLadder),
        )
        .evaluate()
        .isNotEmpty) {
      continue;
    }
    final w = e.widget as Text;
    final text = w.data ?? w.textSpan?.toPlainText() ?? '';
    if (text.trim().isEmpty) {
      continue;
    }
    final size = w.style?.fontSize ?? DefaultTextStyle.of(e).style.fontSize;
    if (size != null && size < 16) small.add('"$text" at $size sp');
  }
  expect(small, isEmpty, reason: '$golden: labels under the 16 sp floor');
}

void main() {
  testWidgets('record: rep countdown', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await services.recording.start(
      RecordMode.intervals,
      standardPreset(),
      Units.km,
    );
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    await fake.lap(LapSource.button);
    await pumpTimes(tester, 5);
    fake.advance(const Duration(seconds: 73));
    await pumpTimes(tester, 5);
    // Settled frame: no LAP ring or spring mid-flight over the controls.
    await settleAnimations(tester);
    await golden(tester, 'record_rep');
  });

  testWidgets('record: 4x4 warm-up with the big BEGIN REPS', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await services.recording.start(
      RecordMode.intervals,
      standardPreset(),
      Units.km,
    );
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 95));
    await pumpTimes(tester, 5);
    await settleAnimations(tester);
    expect(find.text('BEGIN REPS'), findsOneWidget);
    await golden(tester, 'record_warmup');
  });

  // Founder (tester 0.2): the segment average is the primary number; check
  // the balance on a standard (360 x 800) and a short (360 x 640) phone.
  Future<void> stepSeconds(
    WidgetTester tester,
    FakeRecorderGateway fake,
    int seconds,
  ) async {
    for (var i = 0; i < seconds; i++) {
      fake.advance(const Duration(seconds: 1));
      await tester.pump();
    }
    await pumpTimes(tester, 5);
  }

  for (final h in [800, 640]) {
    testWidgets('record: 4x4 phases at 360 x $h', (tester) async {
      final fake = FakeRecorderGateway(now: now);
      final services = fakeServices(recorder: fake);
      await services.recording.start(
        RecordMode.intervals,
        standardPreset(),
        Units.km,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 4);
      // 1 s steps: the zone tracker's dwell sees every tick, so the zone
      // label matches the HR on screen (reviewer P3).
      await stepSeconds(tester, fake, 95);
      await settleAnimations(tester);
      await golden(tester, 'record_warmup_360x$h');
      await fake.startReps();
      await pumpTimes(tester, 5);
      await stepSeconds(tester, fake, 73);
      await settleAnimations(tester);
      await golden(tester, 'record_rep_360x$h');
      await stepSeconds(tester, fake, 167 + 50);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      await golden(tester, 'record_recovery_360x$h');
    });
  }

  testWidgets('record: recovery ring', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await services.recording.start(
      RecordMode.intervals,
      standardPreset(),
      Units.km,
    );
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    await fake.lap(LapSource.button);
    await pumpTimes(tester, 5);
    fake.advance(const Duration(seconds: 240));
    await pumpTimes(tester, 5);
    fake.advance(const Duration(seconds: 50));
    await pumpTimes(tester, 5);
    // Let the M3 invert flash play out (forward + reverse need frames).
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump(const Duration(milliseconds: 400));
    await golden(tester, 'record_recovery');
  });

  testWidgets('record: GPS lost + strap dropped + paused', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.laps, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 5));
    await pumpTimes(tester, 5);
    fake.gpsLost = true;
    fake.strapDropped = true;
    fake.advance(const Duration(seconds: 1));
    await pumpTimes(tester, 5);
    // Let the flood finish its 400 ms crossfade (the foreground flips at once).
    await tester.pump(const Duration(milliseconds: 500));
    await golden(tester, 'record_faults');
    await fake.pause();
    await pumpTimes(tester, 5);
    await golden(tester, 'record_paused');
  });

  testWidgets('record: LAP ring mid-flight (M2)', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.laps, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    await tester.tap(find.byType(LapButton));
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 100));
    await golden(tester, 'record_lap_ring');
  });

  testWidgets('home: ESTIMATED TIMES, closed and with the band (PD2)', (
    tester,
  ) async {
    final e = engine.RunBestEfforts(
      efforts: {
        engine.BestEffortDistance.k5: engine.BestEffort(
          distance: engine.BestEffortDistance.k5,
          elapsedMs: 1470000,
          startMs: 0,
          startOffsetM: 0,
          splitsMs: const [],
          avgHr: 170,
        ),
      },
      fromStartSplitsMs: const [],
    );
    final services = fakeServices(
      live: LiveContextSource.prepared([
        engine.LiveCandidate(
          engine.BoardInput(
            runId: 'a',
            date: DateTime(2026, 9, 12, 12).toUtc(),
            mode: engine.RunMode.free,
            efforts: e.efforts,
            heatFraction: 0,
          ),
          engine.RunDerived(bestEfforts: e),
        ),
      ], now: now),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    await pumpTimes(tester, 4);
    await golden(tester, 'home_estimates');
    await tester.ensureVisible(find.text('ESTIMATED TIMES'));
    await tester.tap(find.text('ESTIMATED TIMES'));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    await golden(tester, 'home_estimates_band');
  });

  testWidgets('home: empty and with a last run', (tester) async {
    await pumpApp(tester, fakeServices(), home: HomeScreen(now: now));
    await pumpTimes(tester, 4);
    await golden(tester, 'home_empty');
    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(
          onboardingDone: true,
          strap: SavedStrap(address: 'X', name: 'WHOOP 12'),
        ),
        runs: [
          summary(
            id: 'a',
            start: testNow.subtract(const Duration(days: 3)),
            distanceM: 6400,
          ),
        ],
      ),
      home: HomeScreen(now: now),
    );
    await pumpTimes(tester, 4);
    await golden(tester, 'home_last_run');
  });

  testWidgets('start: preset editor', (tester) async {
    await pumpApp(tester, fakeServices(), pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await golden(tester, 'start_preset');
  });

  testWidgets('checklist: nothing granted', (tester) async {
    await pumpApp(
      tester,
      fakeServices(permissions: FakePermissionsGateway()),
      home: const PermissionsScreen(),
    );
    await pumpTimes(tester, 4);
    await golden(tester, 'checklist_denied');
  });

  // ---- Phase 2 (plan §18, addendum A1/A2/A4, brief §4.6–4.9) ----

  Future<void> recordWithHr(
    WidgetTester tester,
    RecordMode mode,
    int? hr,
    String name, {
    int? height,
    void Function(FakeRecorderGateway fake)? script,
  }) async {
    final fake = FakeRecorderGateway(now: now)..scriptedHr = hr;
    if (hr == null) fake.hrPaired = false;
    script?.call(fake);
    final services = fakeServices(recorder: fake);
    await services.recording.start(
      mode,
      mode == RecordMode.intervals ? standardPreset() : null,
      Units.km,
    );
    await pumpApp(tester, services, pushRoute: Routes.recording);
    if (height != null) {
      tester.view.physicalSize = Size(1080, height * 3.0);
    }
    await pumpTimes(tester, 4);
    if (mode == RecordMode.intervals) await fake.lap(LapSource.button);
    fake.advance(const Duration(seconds: 73));
    await pumpTimes(tester, 5);
    if (mode != RecordMode.free) {
      await fake.lap(LapSource.button);
      fake.advance(const Duration(seconds: 40));
      await pumpTimes(tester, 5);
    }
    await settleAnimations(tester);
    await tester.pump(const Duration(milliseconds: 700));
    await golden(tester, name);
  }

  testWidgets('record: zone 0 / 3 / 5 backgrounds (A1)', (tester) async {
    await recordWithHr(tester, RecordMode.intervals, null, 'record_zone0');
    await recordWithHr(tester, RecordMode.intervals, 140, 'record_zone3');
    await recordWithHr(tester, RecordMode.intervals, 178, 'record_zone5');
  });

  // D3 (11-Oct): no strap, the flood is the run type's colour, no ladder.
  testWidgets('record: no HR strap floods in the run type colour (D3)', (
    tester,
  ) async {
    await recordWithHr(
      tester,
      RecordMode.free,
      null,
      'record_nohr_free_360x800',
      height: 800,
    );
    await recordWithHr(
      tester,
      RecordMode.trail,
      null,
      'record_nohr_trail_360x800',
      height: 800,
    );
    await recordWithHr(
      tester,
      RecordMode.laps,
      null,
      'record_nohr_laps_360x640',
      height: 640,
    );
  });

  // D1 (11-Oct): the bright Z3 yellow and Z4 orange floods carry ink.
  testWidgets('record: Z3 yellow and Z4 orange floods with ink (D1)', (
    tester,
  ) async {
    await recordWithHr(
      tester,
      RecordMode.laps,
      140,
      'record_z3_laps_360x640',
      height: 640,
    );
    await recordWithHr(
      tester,
      RecordMode.laps,
      162,
      'record_z4_laps_360x640',
      height: 640,
    );
  });

  testWidgets('record: Z2 free run with the ladder (Full Instrument)', (
    tester,
  ) async {
    await recordWithHr(
      tester,
      RecordMode.free,
      124,
      'record_free_z2_360x800',
      height: 800,
    );
  });

  // 26-Oct: the ladder tick at the zone's edges and middle. Z2 is 113.4-132.3
  // bpm on the default 189 max, so 116 is ~0.14, 124 ~0.56, 129 ~0.82.
  for (final h in [800, 640]) {
    for (final (name, hr) in [('low', 116), ('mid', 124), ('high', 129)]) {
      if (name == 'mid' && h == 800) continue; // record_free_z2_360x800
      testWidgets('record: Z2 ladder tick $name at 360 x $h', (tester) async {
        await recordWithHr(
          tester,
          RecordMode.free,
          hr,
          name == 'mid'
              ? 'record_free_z2_360x$h'
              : 'record_free_z2_${name}_360x$h',
          height: h,
        );
      });
    }
  }

  for (final h in [800, 640]) {
    testWidgets(
      'record: Z4 rep with the target band and next step at 360 x $h',
      (tester) async {
        final fake = FakeRecorderGateway(now: now)..scriptedHr = 162;
        final services = fakeServices(recorder: fake);
        services.recording.coachTarget = const CoachTarget(paceSecPerKm: 290);
        await services.recording.start(
          RecordMode.intervals,
          standardPreset(),
          Units.km,
        );
        await pumpApp(tester, services, pushRoute: Routes.recording);
        tester.view.physicalSize = Size(1080, h * 3.0);
        await pumpTimes(tester, 4);
        await fake.lap(LapSource.button);
        await pumpTimes(tester, 5);
        for (var i = 0; i < 40; i++) {
          fake.advance(const Duration(seconds: 1));
          await tester.pump();
        }
        await pumpTimes(tester, 5);
        await settleAnimations(tester);
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.byKey(const ValueKey('next-step')), findsOneWidget);
        await golden(tester, 'record_rep_z4_target_360x$h');
      },
    );

    testWidgets('record: Z4 distance rep with the target band at 360 x $h', (
      tester,
    ) async {
      final fake = FakeRecorderGateway(now: now)..scriptedHr = 162;
      final services = fakeServices(recorder: fake);
      services.recording.coachTarget = const CoachTarget(paceSecPerKm: 290);
      await services.recording.start(
        RecordMode.intervals,
        presetSpec('400s'),
        Units.km,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 4);
      await stepSeconds(tester, fake, 60);
      await fake.startReps();
      await pumpTimes(tester, 5);
      await stepSeconds(tester, fake, 55);
      await settleAnimations(tester);
      expect(find.byKey(const ValueKey('next-step')), findsOneWidget);
      // The countdown keeps its label on short phones too.
      expect(find.text('to go'), findsOneWidget);
      expect(find.textContaining('left ·'), findsNothing);
      await golden(tester, 'record_rep_z4_target_dist_360x$h');
    });
  }

  testWidgets('record: laps run and free run layouts (A2)', (tester) async {
    await recordWithHr(tester, RecordMode.laps, 150, 'record_laps');
    await recordWithHr(tester, RecordMode.free, 138, 'record_free');
  });

  // Founder (tester 0.2): heart rate and total time readable on Laps and
  // Free too, on standard and short phones.
  for (final h in [800, 640]) {
    testWidgets('record: laps and free at 360 x $h', (tester) async {
      await recordWithHr(
        tester,
        RecordMode.laps,
        150,
        'record_laps_360x$h',
        height: h,
      );
      await recordWithHr(
        tester,
        RecordMode.free,
        138,
        'record_free_360x$h',
        height: h,
      );
    });
  }

  // Elevation (founder 2-Oct): climb and grade as secondary figures on a Free
  // run, the hero still the biggest; 36 sp floor on the short phone too.
  for (final h in [800, 640]) {
    testWidgets('record: free run with climb and grade at 360 x $h', (
      tester,
    ) async {
      await recordWithHr(
        tester,
        RecordMode.free,
        138,
        'record_free_elevation_360x$h',
        height: h,
        script: (fake) => fake
          ..elevGainM = 124
          ..elevLossM = 87
          ..gradePct = 3.2,
      );
    });
  }

  // Trail run (founder, 10-Oct trail run): height vs the start (up and down)
  // and BACK TO START while retracing. The zone flood stays; the plate is a
  // Bone outline, not a colour.
  for (final h in [800, 640]) {
    for (final c in [
      (
        'height_up',
        (FakeRecorderGateway s) => s
          ..heightVsStartM = 42
          ..retracing = false,
      ),
      (
        'height_down',
        (FakeRecorderGateway s) => s
          ..heightVsStartM = -18
          ..retracing = false,
      ),
      (
        'retracing',
        (FakeRecorderGateway s) => s
          ..heightVsStartM = -18
          ..retracing = true
          ..backToStartM = 2400
          ..climbAheadM = 38
          ..descentAheadM = 12,
      ),
    ]) {
      testWidgets('record: trail ${c.$1} at 360 x $h', (tester) async {
        await recordWithHr(
          tester,
          RecordMode.trail,
          138,
          'record_trail_${c.$1}_360x$h',
          height: h,
          script: (fake) {
            fake
              ..elevGainM = 124
              ..elevLossM = 87
              ..gradePct = 3.2;
            c.$2(fake);
          },
        );
      });
    }
  }

  final d1 = DateTime.utc(2026, 9, 10, 6);
  final d2 = DateTime.utc(2026, 9, 14, 6);

  // The elevation card: totals, profile on the faint grid, true pace as an
  // estimate, and the climb column in the splits.
  for (final h in [800, 640]) {
    testWidgets('run detail: elevation profile at 360 x $h', (tester) async {
      tester.view.physicalSize = Size(360 * 3, h * 3.0);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final run = withElevation(freeRunFile(n: 61, start: d1, seconds: 2400));
      await pumpApp(
        tester,
        fakeServices(files: [run]),
        home: RunDetailScreen(runId: run.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(tester, find.text('ELEVATION'));
      await settleAnimations(tester);
      await golden(tester, 'detail_elevation_360x$h');
    });
  }

  Future<void> verdictGolden(
    WidgetTester tester,
    List<dynamic> files,
    String id,
    String name,
  ) async {
    await pumpApp(
      tester,
      fakeServices(files: files.cast()),
      pushRoute: Routes.verdict,
      pushArguments: id,
    );
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(milliseconds: 16));
    await tester.pump(const Duration(milliseconds: 1800));
    await tester.pump(const Duration(milliseconds: 200));
    await golden(tester, name);
  }

  testWidgets('verdict: baseline, faster, slower, noise, flagged', (
    tester,
  ) async {
    final r1 = fourByFourFile(n: 1, start: d1, workSecPerKm: 284);
    await verdictGolden(tester, [r1], r1.id, 'verdict_baseline');
    final faster = fourByFourFile(n: 2, start: d2, workSecPerKm: 262);
    await verdictGolden(tester, [r1, faster], faster.id, 'verdict_faster');
    final slower = fourByFourFile(n: 3, start: d2, workSecPerKm: 305);
    await verdictGolden(tester, [r1, slower], slower.id, 'verdict_slower');
    final same = fourByFourFile(n: 4, start: d2, workSecPerKm: 281);
    await verdictGolden(tester, [r1, same], same.id, 'verdict_noise');
    final flagged = fourByFourFile(n: 5, start: d1, missedPress: true);
    await verdictGolden(tester, [flagged], flagged.id, 'verdict_flagged');
  });

  testWidgets('verdict: mid-reveal frame (delta counting up)', (tester) async {
    final r1 = fourByFourFile(n: 1, start: d1, workSecPerKm: 284);
    final faster = fourByFourFile(n: 2, start: d2, workSecPerKm: 262);
    await pumpApp(
      tester,
      fakeServices(files: [r1, faster]),
      pushRoute: Routes.verdict,
      pushArguments: faster.id,
    );
    await pumpTimes(tester, 6);
    // Halfway through the delta count-up, wherever the clock is.
    for (var i = 0; i < 70; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      if (tester.widget<RepBars>(find.byType(RepBars)).deltaProgress >= 0.5) {
        break;
      }
    }
    await golden(tester, 'verdict_reveal_mid');
  });

  // The state most runs are in: a result in the hero, not BASELINE SET.
  // Narrow, with large text: the display headline and its chevron must fit.
  testWidgets('run detail: a faster 4x4 verdict in the hero', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3.0;
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final r1 = fourByFourFile(n: 1, start: d1, workSecPerKm: 284);
    final faster = fourByFourFile(n: 2, start: d2, workSecPerKm: 262);
    await pumpApp(
      tester,
      fakeServices(files: [r1, faster]),
      home: RunDetailScreen(runId: faster.id),
    );
    await pumpTimes(tester, 6);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('detail-hero')),
        matching: find.textContaining('FASTER'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await golden(tester, 'detail_4x4_faster_360x640_13');
  });

  testWidgets('run detail: 4x4 with map, laps run, free run', (tester) async {
    final r1 = fourByFourFile(n: 1, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r1]),
      home: RunDetailScreen(runId: r1.id),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'detail_4x4');
    final laps = lapsRunFile(n: 2, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [laps]),
      home: RunDetailScreen(runId: laps.id),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'detail_laps');
    final free = freeRunFile(n: 3, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [free]),
      home: RunDetailScreen(runId: free.id),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'detail_free');
  });

  testWidgets('run detail: INT distance splits at 360x640', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final run = freeRunFile(
      n: 39,
      start: d1,
      seconds: 2884,
    ).copyWith(mode: engine.RunMode.intervals);
    await pumpApp(
      tester,
      fakeServices(files: [run]),
      home: RunDetailScreen(runId: run.id),
    );
    await pumpTimes(tester, 6);
    await scrollTo(tester, find.byKey(const ValueKey('splits-bars')));
    await settleAnimations(tester);
    await golden(tester, 'detail_int_splits_360x640');
    final toggle = find.byKey(const ValueKey('all-splits-toggle'));
    await scrollTo(tester, toggle);
    await tester.tap(toggle);
    await pumpTimes(tester, 2);
    await scrollTo(tester, find.text('KM SPLITS'));
    await settleAnimations(tester);
    await golden(tester, 'detail_int_splits_open_360x640');
  });

  // The splits chart leads run detail (O8); each mode at the small size.
  for (final mode in ['free', 'laps', '4x4']) {
    testWidgets('run detail: $mode chart at 360x640', (tester) async {
      tester.view.physicalSize = const Size(360 * 3, 640 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final r = switch (mode) {
        'free' => freeRunFile(n: 41, start: d1, seconds: 2884),
        'laps' => lapsRunFile(n: 42, start: d1),
        _ => fourByFourFile(n: 43, start: d1),
      };
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      await pumpTimes(tester, 6);
      await scrollTo(
        tester,
        find.byKey(ValueKey(mode == '4x4' ? 'rep-bars-chart' : 'splits-bars')),
      );
      await settleAnimations(tester);
      await golden(tester, 'detail_chart_${mode}_360x640');
      if (mode != 'laps') {
        final key = mode == '4x4' ? 'rep-chart-area' : 'splits-chart-area';
        final rect = tester.getRect(find.byKey(ValueKey(key)));
        await tester.tapAt(
          mode == '4x4'
              ? Offset(rect.left + 40, rect.top + 36 * 1.5)
              : Offset(rect.left + rect.width * 2.5 / 8, rect.center.dy),
        );
        await pumpTimes(tester, 2);
        await golden(tester, 'detail_chart_${mode}_tapped_360x640');
      }
      final toggle = find.byKey(const ValueKey('all-splits-toggle'));
      await scrollTo(tester, toggle);
      await tester.tap(toggle);
      await pumpTimes(tester, 2);
      await settleAnimations(tester);
      await golden(tester, 'detail_all_splits_${mode}_360x640');
    });
  }

  testWidgets('recent activity: long street ellipsizes at 360 wide', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360 * 3, 560 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    RunSummary run(String id, String street) => RunSummary(
      id: id,
      mode: RecordMode.free,
      start: DateTime(2026, 9, 24, 6).toUtc(),
      durationMs: 40 * 60 * 1000,
      distanceM: 6000,
      laps: 0,
      place: 'Albert Park',
      street: street,
      row: IndexRow(lapCount: 0, place: 'Albert Park', street: street),
    );
    final runs = [
      run('a', 'Lakeside Dr'),
      run('b', 'Avenida Presidente Juscelino Kubitschek de Oliveira'),
    ];
    await pumpApp(
      tester,
      fakeServices(runs: runs),
      home: Scaffold(
        body: SingleChildScrollView(
          child: RecentActivity(runs: runs, units: Units.km, now: now()),
        ),
      ),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'recent_activity_long_street_360');
  });

  testWidgets('verdict: indoor run', (tester) async {
    final indoor = fourByFourFile(n: 6, start: d1, indoor: true);
    await verdictGolden(tester, [indoor], indoor.id, 'verdict_indoor');
  });

  // A6 weather chip: every state on one page, and run detail with the
  // adjusted chip under the header, before the map.
  engine.WeatherRecord weatherOk(double temp, double dew) =>
      engine.WeatherRecord(
        status: engine.WeatherStatus.ok,
        fetchedAt: d1,
        latR: -33.9,
        lonR: 151.2,
        tempC: temp,
        rh: 62,
        dewPointC: dew,
        adj: engine.HeatModel.of(tempC: temp, dewPointC: dew).fraction,
      );

  testWidgets('weather chip: pending, unavailable, cool, too hot, adjusted', (
    tester,
  ) async {
    final run = fourByFourFile(n: 1, start: d1);
    WeatherChipView v(engine.WeatherRecord? w) => weatherChipView(
      analysis: const engine.RunEngine().analyze(
        run,
        sidecar: engine.RunSidecar(runId: run.id, weather: w?.toJson()),
        now: now(),
      ),
      units: Units.km,
      fetchEnabled: true,
    )!;
    final views = [
      v(null),
      v(const engine.WeatherRecord(status: engine.WeatherStatus.failed)),
      v(weatherOk(12, 5)),
      v(weatherOk(38, 28)),
      v(weatherOk(28, 21)),
    ];
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: ListView(
          padding: const EdgeInsets.all(Space.screenGutter),
          children: [
            for (final view in views) ...[
              WeatherChip(view: view),
              const SizedBox(height: Space.x12),
            ],
          ],
        ),
      ),
    );
    await pumpTimes(tester, 3);
    await golden(tester, 'weather_chip_states');
  });

  testWidgets('run detail: weather chip before the map', (tester) async {
    final r1 = fourByFourFile(n: 1, start: d1);
    await pumpApp(
      tester,
      fakeServices(
        files: [r1],
        sidecars: {
          r1.id: engine.RunSidecar(
            runId: r1.id,
            weather: weatherOk(28, 21).toJson(),
          ),
        },
      ),
      home: RunDetailScreen(runId: r1.id),
    );
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('weather-chip')), findsOneWidget);
    await golden(tester, 'detail_weather');
  });

  // C1 (A10.5): the 12-minute test result, a new best on a warm hour
  // after two tests; a paused test; the Test trend.
  testWidgets('cooper result: new best with heat, paused, trend', (
    tester,
  ) async {
    final a = cooperTestFile(
      n: 11,
      start: DateTime.utc(2026, 6, 10, 6),
      mps: 3.8,
    );
    final b = cooperTestFile(
      n: 12,
      start: DateTime.utc(2026, 7, 15, 6),
      mps: 3.9,
    );
    final c = cooperTestFile(n: 13, start: d1, mps: 4.1);
    await pumpApp(
      tester,
      fakeServices(
        files: [a, b, c],
        sidecars: {
          c.id: engine.RunSidecar(
            runId: c.id,
            weather: const engine.WeatherRecord(
              status: engine.WeatherStatus.ok,
              tempC: 24,
              rh: 60,
              dewPointC: 16,
            ).toJson(),
          ),
        },
      ),
      pushRoute: Routes.verdict,
      pushArguments: c.id,
    );
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(seconds: 1));
    await golden(tester, 'cooper_result_best_heat');

    final p = cooperTestFile(n: 14, start: d1, pausedAtS: 400);
    await pumpApp(
      tester,
      fakeServices(files: [p]),
      pushRoute: Routes.verdict,
      pushArguments: p.id,
    );
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(seconds: 1));
    await golden(tester, 'cooper_result_paused');

    await pumpApp(
      tester,
      fakeServices(files: [a, b, c]),
      home: underLedger(const TrendScreen(initial: RecordMode.intervals)),
    );
    await pumpTimes(tester, 6);
    await tester.tap(find.text('Test'));
    // Let the chips' selected outline finish moving (#61 review P3: the
    // golden caught Intervals mid-fade).
    await settleAnimations(tester);
    await golden(tester, 'trend_cooper');
  });

  // C1b (A5): the 12-minute test mid-test on a standard and a short phone,
  // its cool-down, and the pre-test sheet on Start.
  for (final h in [800, 640]) {
    testWidgets('cooper: 3:00 into the test at 360 x $h', (tester) async {
      final fake = FakeRecorderGateway(now: now)..scriptedHr = 172;
      final services = fakeServices(recorder: fake);
      await services.recording.start(
        RecordMode.cooper,
        engine.SessionSpec.cooper.toPigeon(),
        Units.km,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 4);
      fake.advance(const Duration(minutes: 5));
      await pumpTimes(tester, 3);
      await services.recording.startReps();
      await pumpTimes(tester, 3);
      for (var i = 0; i < 180; i++) {
        fake.advance(const Duration(seconds: 1));
        await tester.pump();
      }
      await settleAnimations(tester);
      await golden(tester, 'record_cooper_test_360x$h');
      if (h == 800) {
        fake.advance(const Duration(minutes: 9, seconds: 30));
        await pumpTimes(tester, 3);
        await settleAnimations(tester, const Duration(milliseconds: 900));
        await golden(tester, 'record_cooper_cooldown');
      }
    });
  }

  testWidgets('start: TESTS run type picked, bronco instructions inline', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await tapVisible(tester, find.byKey(const ValueKey('tests-chip')));
    await settleAnimations(tester);
    await tapVisible(tester, find.byKey(const ValueKey('pick-bronco')));
    await settleAnimations(tester);
    await golden(tester, 'start_tests_mode');
  });

  for (final picked in [false, true]) {
    testWidgets(
      'start: Today card ${picked ? 'selected' : 'idle'}, plan + load line, '
      '360x640',
      (tester) async {
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final plan = engine.BlockPlanner.build(
          lane: engine.IdentityLane.aerobic,
          perWeek: 3,
          start: testNow,
        );
        await pumpApp(
          tester,
          fakeServices(
            plan: plan,
            runs: [
              for (final r in hotWeek())
                if (r.start.isBefore(testNow)) r,
            ],
            settings: const AppSettings(
              onboardingDone: true,
              lastMode: RecordMode.laps,
            ),
          ),
          pushRoute: Routes.start,
        );
        // After pumpApp, which sets its own size.
        tester.view.physicalSize = const Size(360 * 3, 640 * 3);
        tester.view.devicePixelRatio = 3;
        await pumpTimes(tester, 8);
        expect(find.byKey(const ValueKey('start-today')), findsOneWidget);
        expect(find.byKey(const ValueKey('load-warning')), findsOneWidget);
        if (picked) {
          await tester.tap(find.byKey(const ValueKey('start-today')));
          await pumpTimes(tester, 4);
          await settleAnimations(tester);
        }
        await golden(
          tester,
          'start_today_${picked ? 'selected' : 'idle'}_360x640',
        );
      },
    );
  }

  testWidgets('start: TRAIL run type picked, first-run instructions', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(
          onboardingDone: true,
          lastMode: RecordMode.trail,
        ),
      ),
      pushRoute: Routes.start,
    );
    await pumpTimes(tester, 4);
    expect(find.text('Hills, dirt, climbs'), findsOneWidget);
    await golden(tester, 'start_trail_360x640');
  });

  testWidgets('recent activity: a Trail run card at 360 wide', (tester) async {
    tester.view.physicalSize = const Size(360 * 3, 400 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final runs = [
      RunSummary(
        id: 'trail',
        mode: RecordMode.trail,
        start: DateTime(2026, 9, 24, 6).toUtc(),
        durationMs: 72 * 60 * 1000,
        distanceM: 8400,
        laps: 0,
        place: 'Mount Macedon',
        street: 'Sanctuary Rd',
        row: const IndexRow(
          lapCount: 0,
          place: 'Mount Macedon',
          street: 'Sanctuary Rd',
        ),
      ),
    ];
    await pumpApp(
      tester,
      fakeServices(runs: runs),
      home: Scaffold(
        body: SingleChildScrollView(
          child: RecentActivity(runs: runs, units: Units.km, now: now()),
        ),
      ),
    );
    await pumpTimes(tester, 6);
    expect(
      find.textContaining('Trail run', findRichText: true),
      findsOneWidget,
    );
    await golden(tester, 'recent_activity_trail_360');
  });

  testWidgets('recent activity: trail run cards lead with the map', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360 * 3, 640 * 3);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final services = fakeServices(
      files: [
        trailLoopRun(n: 21, start: DateTime.utc(2026, 9, 24, 6), climbAmpM: 40),
        freeRunFile(n: 22, start: DateTime.utc(2026, 9, 22, 6)),
      ],
      maps: const FakeMapSurfaceFactory(available: true),
    );
    final runs = await services.history.list();
    await pumpApp(
      tester,
      services,
      home: Scaffold(
        body: SingleChildScrollView(
          child: RecentActivity(runs: runs, units: Units.km, now: now()),
        ),
      ),
    );
    await pumpTimes(tester, 8);
    expect(find.byKey(const ValueKey('fake-card-map')), findsWidgets);
    await golden(tester, 'recent_activity_trail_map_360');
  });

  testWidgets('run detail: map failed to load, no Play services', (
    tester,
  ) async {
    final free = freeRunFile(n: 3, start: d1);
    await pumpApp(
      tester,
      fakeServices(
        files: [free],
        maps: const FakeMapSurfaceFactory(available: true, failLoad: true),
      ),
      home: RunDetailScreen(runId: free.id),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'detail_map_failed');
    await pumpApp(
      tester,
      fakeServices(
        files: [free],
        maps: const FakeMapSurfaceFactory(available: true),
        permissions: FakePermissionsGateway(
          snapshot: const PermissionSnapshot(
            fineLocation: true,
            gmsAvailable: false,
          ),
        ),
      ),
      home: RunDetailScreen(runId: free.id),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'detail_no_gms');
  });

  testWidgets('fix laps: flagged run', (tester) async {
    final flagged = fourByFourFile(n: 5, start: d1, missedPress: true);
    await pumpApp(
      tester,
      fakeServices(files: [flagged]),
      pushRoute: Routes.fixLaps,
      pushArguments: flagged.id,
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'fix_laps');
  });

  testWidgets('trend: 4x4 with five sessions', (tester) async {
    final files = [
      for (var i = 0; i < 5; i++)
        fourByFourFile(
          n: i + 1,
          start: d1.add(Duration(days: 3 * i)),
          workSecPerKm: 292 - 5 * i,
        ),
    ];
    await pumpApp(
      tester,
      fakeServices(files: files),
      home: underLedger(const TrendScreen(initial: RecordMode.intervals)),
    );
    await pumpTimes(tester, 6);
    await golden(tester, 'trend_4x4');
  });

  // Eight sessions, two-digit day and month: the dates must not overlap.
  testWidgets('trend: 4x4 with eight two-digit dates at 360 x 640', (
    tester,
  ) async {
    final files = [
      for (var i = 0; i < 8; i++)
        fourByFourFile(
          n: i + 1,
          start: DateTime.utc(2026, 10, 10, 6).add(Duration(days: 9 * i)),
          workSecPerKm: 300 - 4 * i + (i.isOdd ? 3 : 0),
        ),
    ];
    await pumpApp(
      tester,
      fakeServices(files: files),
      home: underLedger(const TrendScreen(initial: RecordMode.intervals)),
    );
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    await golden(tester, 'trend_8_dates_360x640');
  });

  // Free chart: same-band runs only, dates spaced, caption shown.
  for (final h in [640, 800]) {
    testWidgets('trend: Free chart at 360 x $h', (tester) async {
      const paces = [372, 355, 366, 350, 362, 358, 346, 352];
      final files = [
        for (var i = 0; i < 8; i++)
          freeRunFile(
            n: i + 1,
            start: DateTime.utc(2026, 10, 10, 6).add(Duration(days: 9 * i)),
            secPerKm: paces[i],
            seconds: 5 * paces[i],
          ),
      ];
      await pumpApp(
        tester,
        fakeServices(files: files),
        home: underLedger(const TrendScreen(initial: RecordMode.intervals)),
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await tester.tap(find.text('Free'));
      await tester.pumpAndSettle();
      await golden(tester, 'trend_free_360x$h');
    });
  }

  // Laps chart: median lap of comparable runs, caption shown.
  for (final h in [640, 800]) {
    testWidgets('trend: Laps chart at 360 x $h', (tester) async {
      const laps = [92.0, 88.0, 95.0, 85.0, 90.0, 87.0, 83.0, 86.0];
      final runs = [
        for (var i = 0; i < 8; i++)
          RunSummary(
            id: 'lap$i',
            mode: RecordMode.laps,
            start: DateTime.utc(2026, 10, 10, 6).add(Duration(days: 9 * i)),
            durationMs: 900000,
            distanceM: 1600,
            laps: 4,
            row: IndexRow(lapCount: 4, movingMs: 700000, medianLapSec: laps[i]),
          ),
      ];
      await pumpApp(
        tester,
        fakeServices(runs: runs),
        home: underLedger(const TrendScreen(initial: RecordMode.intervals)),
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await tester.tap(find.text('Laps'));
      await tester.pumpAndSettle();
      await golden(tester, 'trend_laps_360x$h');
    });
  }

  testWidgets('history: verdict arrows and three types', (tester) async {
    final files = [
      fourByFourFile(n: 1, start: d1, workSecPerKm: 284),
      fourByFourFile(n: 2, start: d2, workSecPerKm: 262),
      lapsRunFile(n: 3, start: d2.add(const Duration(days: 1))),
      freeRunFile(n: 4, start: d2.add(const Duration(days: 2))),
    ];
    await pumpApp(
      tester,
      fakeServices(files: files),
      home: ShellScreen(now: now, checkRecoveryOnOpen: false),
    );
    await pumpTimes(tester, 6);
    await tester.tap(find.text('HISTORY'));
    await pumpTimes(tester, 6);
    await tester.tap(find.byKey(const ValueKey('history-view-1')));
    await pumpTimes(tester, 2);
    await golden(tester, 'history_verdicts');
  });

  testWidgets('settings: heart rate section with strap source', (tester) async {
    await pumpSettingsTab(
      tester,
      fakeServices(
        settings: AppSettings(
          onboardingDone: true,
          typedMaxHr: 185,
          observedMaxHr: 192,
          observedMaxHrAt: DateTime(2026, 9, 3),
          pendingObservedMaxHr: 205,
        ),
      ),
    );
    await golden(tester, 'settings');
  });

  testWidgets('settings: Send runs to section', (tester) async {
    await pumpSettingsTab(
      tester,
      fakeServices(settings: const AppSettings(onboardingDone: true)),
    );
    await scrollTo(tester, find.text('SEND RUNS TO'));
    await Scrollable.ensureVisible(
      tester.element(find.text('SEND RUNS TO')),
      alignment: 0.05,
    );
    await pumpTimes(tester, 2);
    await golden(tester, 'settings_send_runs');
  });

  // Ledger spec: nothing clips at 360 wide with large text.
  testWidgets('settings: large text (1.3)', (tester) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSettingsTab(
      tester,
      fakeServices(settings: const AppSettings(onboardingDone: true)),
    );
    await golden(tester, 'settings_text13');
  });

  testWidgets('run detail: Send sheet', (tester) async {
    final r = fourByFourFile(n: 1, start: d1);
    await pumpApp(
      tester,
      fakeServices(files: [r]),
      home: RunDetailScreen(runId: r.id),
    );
    await pumpTimes(tester, 6);
    await scrollTo(tester, find.text('Send'));
    await tester.tap(find.text('Send'));
    await settleAnimations(tester);
    expect(find.byType(SendSheet), findsOneWidget);
    await golden(tester, 'send_sheet');
  });

  testWidgets('start: Send to watch sheet (workout)', (tester) async {
    await pumpApp(tester, fakeServices(), pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    const key = ValueKey('session-send-watch');
    await tester.ensureVisible(find.byKey(key));
    await tester.pump();
    await tester.tap(find.byKey(key));
    await settleAnimations(tester);
    expect(find.byType(WatchSheet), findsOneWidget);
    await golden(tester, 'watch_sheet_workout');
    final how = find.byKey(const ValueKey('watch-how-toggle'));
    await tester.ensureVisible(how);
    await tester.tap(how);
    await pumpTimes(tester, 2);
    await tester.ensureVisible(find.byKey(const ValueKey('watch-garmin')));
    await settleAnimations(tester);
    await golden(tester, 'watch_sheet_workout_how');
  });

  testWidgets('Send to watch sheet (route)', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(body: WatchSheet.route(route: testRoute())),
    );
    await pumpTimes(tester, 3);
    await golden(tester, 'watch_sheet_route');
  });

  testWidgets('start: three run types', (tester) async {
    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(
          onboardingDone: true,
          lastMode: RecordMode.laps,
        ),
      ),
      pushRoute: Routes.start,
    );
    await pumpTimes(tester, 4);
    await golden(tester, 'start_laps');
  });

  testWidgets('start: laps run on Android 14 (volume-key toggle off)', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(
        permissions: FakePermissionsGateway(volumeKeyLaps: false),
        settings: const AppSettings(
          onboardingDone: true,
          lastMode: RecordMode.laps,
        ),
      ),
      pushRoute: Routes.start,
    );
    await pumpTimes(tester, 4);
    await golden(tester, 'start_laps_android14');
  });

  // Onboarding on a standard and a short phone: the body scrolls, CONTINUE
  // stays pinned (the emulator showed a 26 px overflow at 360 x 640).
  for (final h in [800, 640]) {
    testWidgets('onboarding: every page at 360 x $h', (tester) async {
      await pumpApp(
        tester,
        fakeServices(settings: const AppSettings()),
        onboarding: true,
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      await settleAnimations(tester);
      await golden(tester, 'onboarding_intro_360x$h');
      await tester.tap(find.text('CONTINUE'));
      await settleAnimations(tester);
      await golden(tester, 'onboarding_birth_year_360x$h');
      await tester.tap(find.text('Skip'));
      await settleAnimations(tester);
      await golden(tester, 'onboarding_setup_360x$h');
    });
  }

  // Lead P2 on #30: CONTINUE with the battery step undone scrolls to it and
  // marks it, and the footer says a step is left.
  testWidgets('set up: CONTINUE points at the undone battery step, 360 x 640', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(),
        permissions: FakePermissionsGateway(
          snapshot: const PermissionSnapshot(
            fineLocation: true,
            notifications: true,
            bluetooth: true,
          ),
        ),
      ),
      pushRoute: Routes.permissions,
      pushArguments: true,
    );
    tester.view.physicalSize = const Size(1080, 640 * 3.0);
    await settleAnimations(tester);
    await tester.tap(find.text('CONTINUE'));
    await settleAnimations(tester);
    await golden(tester, 'setup_needed_step_360x640');
  });

  // Track Bend intro over Home. The ticker starts on the
  // first frame after pumpApp, so frame times are from there.
  Future<void> introAt(
    WidgetTester tester,
    IntroKind kind,
    int ms,
    String name,
  ) async {
    await pumpApp(tester, fakeServices(), intro: kind);
    await tester.pump(Duration(milliseconds: ms));
    await golden(tester, name);
    await tester.pump(const Duration(seconds: 2));
  }

  testWidgets('intro full lanes drawing round the bend', (tester) async {
    await introAt(tester, IntroKind.full, 450, 'intro_full_draw');
  });

  testWidgets('intro full final composition', (tester) async {
    await introAt(tester, IntroKind.full, 1120, 'intro_full_final');
  });

  testWidgets('intro short final frame', (tester) async {
    await introAt(tester, IntroKind.short, 400, 'intro_short_final');
  });

  test('record-screen token pairs meet 7:1 (design brief §4)', () {
    double lum(Color c) {
      double ch(double v) => v <= 0.03928
          ? v / 12.92
          : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
      return 0.2126 * ch(c.r) + 0.7152 * ch(c.g) + 0.0722 * ch(c.b);
    }

    double ratio(Color a, Color b) {
      final la = lum(a), lb = lum(b);
      final hi = la > lb ? la : lb, lo = la > lb ? lb : la;
      return (hi + 0.05) / (lo + 0.05);
    }

    const t = RunSoloTokens.dark;
    expect(ratio(t.inkPrimary, t.bgBase), greaterThan(7));
    expect(ratio(t.inkSecondary, t.bgBase), greaterThan(7));
    expect(ratio(t.bgBase, t.inkPrimary), greaterThan(7), reason: 'LAP');
    expect(ratio(t.inkPrimary, t.bgRaised), greaterThan(7), reason: 'banner');
    expect(ratio(t.accentArc, t.bgBase), greaterThan(7));
  });

  // Phase 3 I4 (design brief A8): Intervals sheet, session card, builder
  // and the step layouts, on a standard and a short phone.
  for (final h in [800, 640]) {
    testWidgets('intervals: sheet, 400s card, builder at 360 x $h', (
      tester,
    ) async {
      final services = fakeServices(
        settings: const AppSettings(onboardingDone: true, sessionId: '400s'),
        customSessions: [
          CustomSession(
            id: 'g1',
            name: 'Hill sixes',
            reps: 6,
            workValue: 90,
            createdAt: DateTime.utc(2026, 9, 20),
          ),
        ],
      );
      await pumpApp(tester, services, pushRoute: Routes.start);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await settleAnimations(tester);
      await golden(tester, 'start_session_400s_360x$h');
      await tapVisible(tester, find.text('INTERVALS'));
      await pumpTimes(tester, 6);
      await tester.pump(const Duration(milliseconds: 600));
      await golden(tester, 'intervals_sheet_360x$h');
      await tester.pageBack();
      await pumpTimes(tester, 6);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.runAsync(DelightArt.load);
      await pumpApp(
        tester,
        services,
        home: const CustomBuilderScreen(
          initial: CustomSession(
            id: 'b1',
            name: '',
            reps: 6,
            workTarget: engine.TargetKind.distance,
            workValue: 800,
            recoveryValue: 120,
          ),
        ),
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await golden(tester, 'custom_builder_360x$h');
    });

    testWidgets(
      'record: distance rep, distance recovery, END REP at 360 x $h',
      (tester) async {
        final fake = FakeRecorderGateway(now: now);
        final services = fakeServices(recorder: fake);
        await services.recording.start(
          RecordMode.intervals,
          presetSpec('400s'),
          Units.km,
        );
        await pumpApp(tester, services, pushRoute: Routes.recording);
        tester.view.physicalSize = Size(1080, h * 3.0);
        await pumpTimes(tester, 4);
        await stepSeconds(tester, fake, 60);
        await fake.startReps();
        await pumpTimes(tester, 5);
        await stepSeconds(tester, fake, 55);
        await settleAnimations(tester);
        await golden(tester, 'record_distance_rep_360x$h');
        await stepSeconds(tester, fake, 59 + 20);
        await tester.pump(const Duration(milliseconds: 16));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
        await golden(tester, 'record_distance_recovery_360x$h');
        await stepSeconds(tester, fake, 40);
        fake.gpsLost = true;
        await stepSeconds(tester, fake, 12);
        await settleAnimations(tester);
        expect(find.text('NO GPS'), findsOneWidget);
        await golden(tester, 'record_end_rep_360x$h');
      },
    );

    testWidgets('record: 30/30s short rep at 360 x $h', (tester) async {
      final fake = FakeRecorderGateway(now: now);
      final services = fakeServices(recorder: fake);
      await services.recording.start(
        RecordMode.intervals,
        presetSpec('30-30s'),
        Units.km,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 4);
      await stepSeconds(tester, fake, 30);
      await fake.startReps();
      await pumpTimes(tester, 5);
      await stepSeconds(tester, fake, 3);
      await settleAnimations(tester);
      // 24-Oct review #11: no bare "--" before the average settles.
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('segment-avg'))).data,
        isNot('--'),
      );
      await golden(tester, 'record_short_rep_start_360x$h');
      await stepSeconds(tester, fake, 15);
      await settleAnimations(tester);
      await golden(tester, 'record_short_rep_360x$h');
    });
  }

  // K1 app half (design brief A10.2 board detail, A10.3 slot): the event
  // panel on the verdict, the official-time refusal and the course board.
  for (final h in [800, 640]) {
    testWidgets('event: verdict panel, official time refused, board at '
        '360 x $h', (tester) async {
      final day0 = DateTime.utc(2026, 8, 1, 22);
      final files = [
        for (var i = 1; i <= 5; i++)
          eventRunFile(
            n: i,
            start: day0.add(Duration(days: 7 * i)),
            eventName: kEventNames.parkrun,
            mps: 3.3 + 0.05 * i,
          ),
      ];
      final course = engine.ParkrunCourses.newCourseId(files.first);
      final services = fakeServices(
        files: files,
        courseNames: {course: 'Albert Park'},
      );
      await pumpApp(
        tester,
        services,
        pushRoute: Routes.verdict,
        pushArguments: files[4].id, // the course best: NEW BEST and #1 of 5
      );
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 1800));
      await tester.pump(const Duration(milliseconds: 200));
      // Unscrolled: the hero and the verdict word.
      await golden(tester, 'event_verdict_top_360x$h');
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('event-rank')),
        200,
        scrollable: find
            .descendant(
              of: find.byType(VerdictScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
      await tester.pump(const Duration(milliseconds: 100));
      await golden(tester, 'event_verdict_360x$h');
      await tester.tap(find.byKey(const ValueKey('event-official')));
      await pumpTimes(tester, 2);
      await tester.pump(const Duration(milliseconds: 600));
      await tester.enterText(
        find.byKey(const ValueKey('official-time')),
        '40:00',
      );
      await tester.tap(find.byKey(const ValueKey('official-save')));
      await pumpTimes(tester, 4);
      expect(
        find.textContaining('long way from your GPS time'),
        findsOneWidget,
      );
      await tester.pump(const Duration(milliseconds: 300)); // error fades in
      await golden(tester, 'event_official_refused_360x$h');
      await pumpApp(
        tester,
        services,
        home: CourseBoardScreen(courseId: course),
      );
      // pumpApp resets the surface (review P2): size it again.
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await golden(tester, 'course_board_360x$h');
    });
  }

  // GOAL (plan §G) with the event picked, and its record screen
  // (distance to go primary; the last 400 m swap).
  for (final h in [800, 640]) {
    testWidgets('event: Start and the timed 5 km at 360 x $h', (tester) async {
      final services = fakeServices(
        settings: const AppSettings(onboardingDone: true, goalRun: true),
      );
      await pumpApp(tester, services, pushRoute: Routes.start);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await settleAnimations(tester);
      await golden(tester, 'start_event_nofix_360x$h');
      (services.recorder as FakeRecorderGateway).emitGpsProbe(
        GpsProbeEvent(fix: true, accuracyM: 6),
      );
      await pumpTimes(tester, 4);
      await tester.pump(const Duration(milliseconds: 400)); // button enables
      await golden(tester, 'start_event_360x$h');

      final fake = FakeRecorderGateway(now: now)
        ..liveSecPerKm = 285
        ..scriptedHr = 171;
      final run = fakeServices(recorder: fake);
      await run.recording.start(
        RecordMode.intervals,
        engine.SessionSpec.parkrun(kEventNames.parkrun).toPigeon()
          ..warmupSeconds = 0,
        Units.km,
      );
      for (var i = 0; i < 700; i++) {
        fake.advance(const Duration(seconds: 1));
      }
      await pumpApp(tester, run, pushRoute: Routes.recording);
      // pumpApp resets the surface (#51/#53 review P2): size it again so
      // the 640 golden really is the short phone.
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await golden(tester, 'record_event_360x$h');
      for (var i = 0; i < 660; i++) {
        fake.advance(const Duration(seconds: 1));
      }
      await pumpTimes(tester, 6);
      await tester.pump(const Duration(milliseconds: 400));
      await golden(tester, 'record_event_last400_360x$h');
    });
  }

  // G3 (plan §G, A8): a standard goal on Start (GPS reason pinned above
  // START), Custom, and the goal record screens: time goal before the goal
  // and in the cool-down, the Half's long numbers.
  for (final h in [800, 640]) {
    testWidgets('goal: Start, custom, and the record screens at 360 x $h', (
      tester,
    ) async {
      final services = fakeServices(
        settings: const AppSettings(
          onboardingDone: true,
          goalRun: true,
          goalId: 'd10000',
        ),
      );
      await pumpApp(tester, services, pushRoute: Routes.start);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await settleAnimations(tester);
      await golden(tester, 'start_goal_nofix_360x$h');
      await services.settings.update(
        (x) => x.copyWith(goalId: 'dcustom', goalCustomMetres: 12300),
      );
      (services.recorder as FakeRecorderGateway).emitGpsProbe(
        GpsProbeEvent(fix: true, accuracyM: 6),
      );
      await pumpTimes(tester, 4);
      await tester.pump(const Duration(milliseconds: 400));
      await golden(tester, 'start_goal_custom_360x$h');

      Future<(FakeRecorderGateway, AppServices)> record(
        engine.SessionSpec spec,
      ) async {
        final fake = FakeRecorderGateway(now: now)
          ..liveSecPerKm = 285
          ..scriptedHr = 165;
        final run = fakeServices(recorder: fake);
        await run.recording.start(
          RecordMode.intervals,
          spec.toPigeon(),
          Units.km,
        );
        return (fake, run);
      }

      Future<void> show(
        (FakeRecorderGateway, AppServices) r,
        int seconds,
      ) async {
        final (fake, run) = r;
        for (var i = 0; i < seconds; i++) {
          fake.advance(const Duration(seconds: 1));
        }
        await pumpApp(tester, run, pushRoute: Routes.recording);
        tester.view.physicalSize = Size(1080, h * 3.0);
        await pumpTimes(tester, 6);
        await tester.pump(const Duration(milliseconds: 400));
      }

      final time = await record(engine.SessionSpec.goalTime(1800, '30 min'));
      await show(time, 600);
      await golden(tester, 'record_goal_time_360x$h');
      await show(time, 1260);
      await golden(tester, 'record_goal_cooldown_360x$h');
      final half = await record(engine.SessionSpec.goalDistance(21098, 'Half'));
      await show(half, 3000);
      await golden(tester, 'record_goal_half_360x$h');
    });
  }

  // 26-Oct: the last stretch once the moment banner has cleared (no scrim),
  // so the to-go figure, the finish line and the stats rows can be judged
  // against the pre-stretch screens: nothing moves.
  testWidgets('last stretch with the moment cleared: event, goal time, goal '
      'distance at 360 x 640', (tester) async {
    Future<void> lastStretch(
      engine.SessionSpec spec,
      int seconds,
      String name,
    ) async {
      final fake = FakeRecorderGateway(now: now)
        ..liveSecPerKm = 285
        ..scriptedHr = 165;
      final run = fakeServices(recorder: fake);
      await run.recording.start(
        RecordMode.intervals,
        spec.toPigeon(),
        Units.km,
      );
      for (var i = 0; i < seconds; i++) {
        fake.advance(const Duration(seconds: 1));
      }
      await pumpApp(tester, run, pushRoute: Routes.recording);
      tester.view.physicalSize = const Size(1080, 640 * 3.0);
      await pumpTimes(tester, 6);
      // Past the moment's hold, so no scrim over the figures.
      await tester.pump(const Duration(seconds: 8));
      await pumpTimes(tester, 4);
      await settleAnimations(tester);
      await golden(tester, name);
    }

    await lastStretch(
      engine.SessionSpec.parkrun(kEventNames.parkrun),
      1360,
      'record_event_last_clear_360x640',
    );
    await lastStretch(
      engine.SessionSpec.goalTime(1800, '30 min'),
      1750,
      'record_goal_time_last_clear_360x640',
    );
    await lastStretch(
      engine.SessionSpec.goalDistance(10000, '10K'),
      2740,
      'record_goal_dist_last_clear_360x640',
    );
  });

  // 26-Oct: a strap is paired but the first HR hasn't arrived. The figures
  // sit where they will sit with HR (compare the pair: nothing shifts).
  testWidgets('goal: before and after the first HR at 360 x 800', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now)
      ..liveSecPerKm = 285
      ..scriptedHr = 165;
    final run = fakeServices(recorder: fake);
    await run.recording.start(
      RecordMode.intervals,
      engine.SessionSpec.goalDistance(10000, '10K').toPigeon(),
      Units.km,
    );
    await pumpApp(tester, run, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 800 * 3.0);
    await pumpTimes(tester, 4);
    expect(run.recording.snapshot.hr, isNull);
    await golden(tester, 'record_goal_pre_hr_360x800');
    fake.advance(const Duration(seconds: 2));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(run.recording.snapshot.hr, 165);
    await golden(tester, 'record_goal_first_hr_360x800');
  });

  // PD2 on Start (A10.10, #84 review): the goal card's target line.
  testWidgets('goal: Start with a target line at 360 x 640', (tester) async {
    final efforts = engine.RunBestEfforts(
      efforts: {
        engine.BestEffortDistance.k5: engine.BestEffort(
          distance: engine.BestEffortDistance.k5,
          elapsedMs: 1470000,
          startMs: 0,
          startOffsetM: 0,
          splitsMs: const [],
          avgHr: 170,
        ),
      },
      fromStartSplitsMs: const [],
    );
    final services = fakeServices(
      live: LiveContextSource.prepared([
        engine.LiveCandidate(
          engine.BoardInput(
            runId: 'a',
            date: DateTime(2026, 9, 12, 12).toUtc(),
            mode: engine.RunMode.free,
            efforts: efforts.efforts,
          ),
          engine.RunDerived(bestEfforts: efforts),
        ),
      ], now: now),
      settings: const AppSettings(
        onboardingDone: true,
        goalRun: true,
        goalId: 'd10000',
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('start-target')),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await pumpTimes(tester, 2);
    await golden(tester, 'start_goal_target_360x640');
  });

  // Single-tap STOP (Ricki 26-Sep): the finish screen at both sizes.
  for (final h in [800, 640]) {
    testWidgets('finish screen after STOP at 360 x $h', (tester) async {
      final fake = FakeRecorderGateway(now: now)
        ..liveSecPerKm = 285
        ..scriptedHr = 165;
      final run = fakeServices(recorder: fake);
      await run.recording.start(RecordMode.free, null, Units.km);
      for (var i = 0; i < 1500; i++) {
        fake.advance(const Duration(seconds: 1));
      }
      await pumpApp(tester, run, pushRoute: Routes.recording);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 6);
      await tester.tap(find.byKey(const ValueKey('stop')));
      await pumpTimes(tester, 6);
      await golden(tester, 'record_finish_360x$h');
    });
  }
  // K1 course at Start (A10.10, #76 review): the known course from the
  // probe's position, pinned above START with the GPS line.
  testWidgets('event: Start with a known course at 360 x 640', (tester) async {
    final day0 = DateTime.utc(2026, 8, 1, 22);
    final files = [
      for (var i = 1; i <= 3; i++)
        eventRunFile(
          n: i,
          start: day0.add(Duration(days: 7 * i)),
          eventName: kEventNames.parkrun,
        ),
    ];
    final course = engine.ParkrunCourses.newCourseId(files.first);
    final services = fakeServices(
      files: files,
      courseNames: {course: 'Albert Park'},
      settings: const AppSettings(onboardingDone: true, goalRun: true),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    tester.view.physicalSize = const Size(1080, 1920);
    await pumpTimes(tester, 6);
    final start = engine.ParkrunCourses.startOf(files.first)!;
    (services.recorder as FakeRecorderGateway).emitGpsProbe(
      GpsProbeEvent(fix: true, accuracyM: 6, lat: start.lat, lon: start.lon),
    );
    await pumpTimes(tester, 4);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Course: Albert Park'), findsOneWidget);
    await golden(tester, 'start_event_course_360x640');
    // Scrolled to the end: the last line clears the READY UP bar.
    await tester.drag(find.byType(ListView).first, const Offset(0, -600));
    await pumpTimes(tester, 4);
    await golden(tester, 'start_event_course_end_360x640');
    // The course picker opens from the row; it takes Start's theme.
    await tester.tap(find.byKey(const ValueKey('start-course')));
    await pumpTimes(tester, 4);
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('WHICH COURSE?'), findsOneWidget);
    // The picked course carries a check and says "selected"; no other row.
    final row = find.byKey(ValueKey('start-course-$course'));
    expect(tester.widget<ListTile>(row).selected, isTrue);
    expect(
      find.descendant(of: row, matching: find.byIcon(Icons.check)),
      findsOneWidget,
    );
    final none = find.byKey(const ValueKey('start-course-none'));
    expect(tester.widget<ListTile>(none).selected, isFalse);
    await golden(tester, 'start_course_sheet_360x640');
  });

  // CR2 (A10.8): Home with TRY NEXT and ESTIMATED TIMES, the verdict's
  // coaching section, Settings → Profile and the sex sheet.
  group('coaching', () {
    final c0 = DateTime.utc(2026, 8, 1, 6);
    engine.RunFile tenK(int n, int first, int second) => generator
        .generate(
          synth.SyntheticSpec(
            name: 'cr2g_$n',
            id: runId(n),
            mode: engine.RunMode.free,
            lapStyle: synth.LapStyle.none,
            start: c0.add(Duration(days: 3 * n)),
            segments: [
              synth.Segment.free(first * 51 ~/ 10, speedFor(first)),
              synth.Segment.free(second * 51 ~/ 10, speedFor(second)),
            ],
          ),
        )
        .run;
    List<engine.RunFile> fading() => [
      tenK(1, 300, 330),
      tenK(2, 300, 330),
      tenK(3, 300, 332),
    ];

    testWidgets('Scores-first Home estimated times at 360 x 640', (
      tester,
    ) async {
      final efforts = engine.RunBestEfforts(
        efforts: {
          engine.BestEffortDistance.k5: engine.BestEffort(
            distance: engine.BestEffortDistance.k5,
            elapsedMs: 1470000,
            startMs: 0,
            startOffsetM: 0,
            splitsMs: const [],
            avgHr: 170,
          ),
        },
        fromStartSplitsMs: const [],
      );
      final services = fakeServices(
        files: fading(),
        live: LiveContextSource.prepared([
          engine.LiveCandidate(
            engine.BoardInput(
              runId: 'a',
              date: DateTime(2026, 9, 12, 12).toUtc(),
              mode: engine.RunMode.free,
              efforts: efforts.efforts,
            ),
            engine.RunDerived(bestEfforts: efforts),
          ),
        ], now: now),
      );
      await pumpApp(tester, services, home: HomeScreen(now: now));
      tester.view.physicalSize = const Size(1080, 1920);
      await pumpTimes(tester, 8);
      await Scrollable.ensureVisible(
        tester.element(find.text('ESTIMATED TIMES')),
      );
      await pumpTimes(tester, 2);
      expect(find.text('ESTIMATED TIMES').hitTestable(), findsOneWidget);
      await golden(tester, 'home_try_next_360x640');
    });

    for (final h in [800, 640]) {
      testWidgets('verdict with the coaching section at 360 x $h', (
        tester,
      ) async {
        final files = fading();
        await pumpApp(
          tester,
          fakeServices(files: files),
          pushRoute: Routes.verdict,
          pushArguments: files.last.id,
        );
        tester.view.physicalSize = Size(1080, h * 3.0);
        await pumpTimes(tester, 8);
        await tester.pump(const Duration(seconds: 2));
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('coaching')),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await pumpTimes(tester, 2);
        await golden(tester, 'verdict_coaching_360x$h');
      });
    }

    testWidgets('Settings Profile and the sex sheet', (tester) async {
      await pumpSettingsTab(tester, fakeServices());
      tester.view.physicalSize = const Size(1080, 2400);
      await pumpTimes(tester, 4);
      final row = find.byKey(const ValueKey('profile-sex'));
      await tester.scrollUntilVisible(
        row,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      // The PROFILE heading and the Heart rate rows above it in view.
      await Scrollable.ensureVisible(tester.element(row), alignment: 0.5);
      await pumpTimes(tester, 2);
      await golden(tester, 'settings_profile');
      await tester.tap(row);
      await pumpTimes(tester, 2);
      await tester.pump(const Duration(milliseconds: 600));
      await golden(tester, 'settings_sex_sheet');
    });
  });

  // LV2 (A10.1 / A10.8): the live compare card in each layout's secondary
  // slot, in zone 4 (plus one in zone 0), at 360 x 800 and 360 x 640.
  for (final h in [800, 640]) {
    CompareEvent distance(String label, {int rank = 2, int deltaMs = 6000}) =>
        CompareEvent(
          boardKey: 'be:5k',
          boardLabel: label,
          kind: 'distance',
          index: 3,
          rank: rank,
          of: 7,
          deltaMs: deltaMs,
          text: 'Number 2 of 7, 6 seconds off your best.',
          overlay: true,
        );

    Future<FakeRecorderGateway> run(
      WidgetTester tester,
      RecordMode mode,
      SessionSpec? spec, {
      int? hr = 162,
      LiveContext? context,
      int seconds = 0,
      Future<void> Function(FakeRecorderGateway fake)? then,
    }) async {
      final fake = FakeRecorderGateway(now: now)..scriptedHr = hr;
      if (hr == null) fake.hrPaired = false;
      final services = fakeServices(recorder: fake);
      await services.recording.start(
        mode,
        spec,
        Units.km,
        liveContext: context,
      );
      await pumpApp(tester, services, pushRoute: Routes.recording);
      tester.view.physicalSize = Size(1080, h * 3.0);
      await pumpTimes(tester, 4);
      for (var i = 0; i < seconds; i++) {
        fake.advance(const Duration(seconds: 1));
        await tester.pump();
      }
      await then?.call(fake);
      await settleAnimations(tester);
      return fake;
    }

    Future<void> card(
      WidgetTester tester,
      FakeRecorderGateway fake,
      CompareEvent e,
      String name,
    ) async {
      fake.emitCompare(e);
      await tester.pump();
      // The fade's ticker starts on the next frame, then runs 150 ms.
      await tester.pump(const Duration(milliseconds: 16));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('compare-card')), findsOneWidget);
      await golden(tester, '${name}_360x$h');
      await tester.pump(const Duration(seconds: 2));
    }

    testWidgets('live card: Free, Laps, zone 0, longest eyebrow at $h', (
      tester,
    ) async {
      var fake = await run(tester, RecordMode.free, null, seconds: 900);
      await card(tester, fake, distance('5K'), 'card_free');
      await card(
        tester,
        fake,
        distance('Albert Park parkrun'),
        'card_long_eyebrow',
      );
      fake = await run(
        tester,
        RecordMode.laps,
        null,
        seconds: 300,
        then: (f) async {
          await f.lap(LapSource.button);
          for (var i = 0; i < 60; i++) {
            f.advance(const Duration(seconds: 1));
            await tester.pump();
          }
        },
      );
      await card(
        tester,
        fake,
        distance('5K', rank: 1, deltaMs: -9000),
        'card_laps',
      );
      fake = await run(tester, RecordMode.free, null, hr: null, seconds: 900);
      await card(tester, fake, distance('5K'), 'card_free_zone0');
    });

    testWidgets('live card: rep to recovery, distance recovery at $h', (
      tester,
    ) async {
      final intervals = CompareEvent(
        boardKey: 't240x*',
        boardLabel: 'Norwegian 4x4',
        kind: 'intervals',
        index: 1,
        rank: 1,
        of: 5,
        deltaSecPerKm: -4,
        text: 'Best start to this session you have had.',
        overlay: true,
      );
      var fake = await run(
        tester,
        RecordMode.intervals,
        standardPreset(),
        seconds: 10,
        context: LiveContext(
          boards: [],
          cooperHistory: [48],
          coachingMuted: false,
          builtAtMs: 0,
          engineVersion: 1,
        ),
        then: (f) async {
          await f.startReps();
          for (var i = 0; i < 242; i++) {
            f.advance(const Duration(seconds: 1));
            await tester.pump();
          }
        },
      );
      // With a LiveContext the header carries the Mute tips button.
      expect(find.byKey(const ValueKey('mute-tips')), findsOneWidget);
      await card(tester, fake, intervals, 'card_recovery');
      fake = await run(
        tester,
        RecordMode.intervals,
        presetSpec('400s'),
        seconds: 10,
        then: (f) async {
          await f.startReps();
          for (var i = 0; i < 130; i++) {
            f.advance(const Duration(seconds: 1));
            await tester.pump();
          }
        },
      );
      await card(
        tester,
        fake,
        intervals
          ..boardLabel = '8 × 400 m'
          ..index = 1
          ..rank = 2
          ..deltaSecPerKm = 3,
        'card_distance_recovery',
      );
    });

    testWidgets('live card: 12-minute test minute 6 at $h', (tester) async {
      final fake = await run(
        tester,
        RecordMode.cooper,
        engine.SessionSpec.cooper.toPigeon(),
        seconds: 300,
        then: (f) async {
          // C1b: BEGIN TEST after the warm-up, then minute 6.
          await f.startReps();
          for (var i = 0; i < 360; i++) {
            f.advance(const Duration(seconds: 1));
            await tester.pump();
          }
        },
      );
      await card(
        tester,
        fake,
        CompareEvent(
          boardKey: 'cooper',
          boardLabel: 'Cooper',
          kind: 'cooper',
          index: 6,
          rank: 2,
          of: 4,
          deltaVo2: -1.2,
          value: 50.3,
          text: 'Second best so far.',
          overlay: true,
        ),
        'card_cooper',
      );
    });
  }

  // LB3d (A11.7): the board detail - 5K top (podium), the scrolled chart
  // and table with the heat layer on and a bar selected, and a course
  // board with an official time.
  testWidgets('board detail: 5K top, podium and trend', (tester) async {
    final files = [
      for (var i = 0; i < 5; i++)
        eventRunFile(
          n: 31 + i,
          start: DateTime.utc(2026, 7, 15, 6).add(Duration(days: 14 * i)),
          eventName: 'parkrun',
          mps: 3.0 + 0.1 * i,
        ),
    ];
    tester.view.physicalSize = const Size(1080, 800 * 3.0);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      fakeServices(
        files: files,
        settings: AppSettings(
          onboardingDone: true,
          pbSeen: {'be:5000': files.last.id},
        ),
      ),
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await pumpTimes(tester, 6);
    await settleAnimations(tester);
    await golden(tester, 'board_detail_5k');
  });

  testWidgets('board detail: scrolled, heat layer on, a bar selected', (
    tester,
  ) async {
    final files = [
      for (var i = 0; i < 5; i++)
        eventRunFile(
          n: 41 + i,
          start: DateTime.utc(2026, 7, 15, 6).add(Duration(days: 14 * i)),
          eventName: 'parkrun',
          mps: 3.0 + 0.1 * i,
        ),
    ];
    tester.view.physicalSize = const Size(1080, 800 * 3.0);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      fakeServices(
        files: files,
        settings: AppSettings(
          onboardingDone: true,
          pbSeen: {'be:5000': files.last.id},
        ),
        // Three runs with weather (heat ticks), two without (rings).
        sidecars: {
          for (final f in files.take(3))
            f.id: engine.RunSidecar(
              runId: f.id,
              weather: weatherOk(28, 21).toJson(),
            ),
        },
      ),
      home: const BoardDetailScreen(boardKey: 'be:5000'),
    );
    await pumpTimes(tester, 6);
    await settleAnimations(tester);
    await tester.drag(
      find.byKey(const ValueKey('board-detail')),
      const Offset(0, -560),
    );
    await tester.pump();
    final topLeft = tester.getTopLeft(
      find.byKey(const ValueKey('board-chart')),
    );
    // Bars start at the left edge (33 dp slots): the fourth is the 26 Aug run.
    await tester.tapAt(topLeft + const Offset(115, 100));
    await tester.pump();
    await golden(tester, 'board_detail_5k_scrolled_heat');
  });

  testWidgets('board detail: course board with an official time', (
    tester,
  ) async {
    final files = [
      for (var i = 0; i < 5; i++)
        eventRunFile(
          n: 51 + i,
          start: DateTime.utc(2026, 7, 15, 6).add(Duration(days: 14 * i)),
          eventName: 'parkrun',
          mps: 3.0 + 0.1 * i,
        ),
    ];
    final best = files.last;
    final services = fakeServices(
      files: files,
      sidecars: {
        best.id: engine.RunSidecar(runId: best.id)
            .withParkrun(const engine.ParkrunInfo(officialTimeSeconds: 1465)),
      },
    );
    final boards = await services.history.boards();
    final courseKey = boards.byKey.keys.firstWhere(
      (k) => k.startsWith('parkrun:'),
    );
    tester.view.physicalSize = const Size(1080, 800 * 3.0);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await pumpApp(
      tester,
      services,
      home: BoardDetailScreen(boardKey: courseKey),
    );
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(milliseconds: 700));
    await settleAnimations(tester);
    await golden(tester, 'board_detail_course_official');
  });
}
