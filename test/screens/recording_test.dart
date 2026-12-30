import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/recording_screen.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/state/voice_coach_plan.dart' show CoachTarget;
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/theme/zones.dart';
import 'package:run_solo/widgets/lap_button.dart';
import 'package:run_solo/widgets/pace_dial.dart';
import 'package:run_solo/widgets/target_band.dart';

import '../helpers.dart';

/// Start a run on the fake and open the record screen.
Future<(FakeRecorderGateway, AppServices)> openRecording(
  WidgetTester tester, {
  RecordMode mode = RecordMode.intervals,
  AppSettings settings = const AppSettings(onboardingDone: true),
  void Function(FakeRecorderGateway fake)? before,
}) async {
  final fake = FakeRecorderGateway(now: now);
  before?.call(fake);
  final services = fakeServices(recorder: fake, settings: settings);
  await services.recording.start(
    mode,
    mode == RecordMode.intervals ? standardPreset() : null,
    Units.km,
  );
  await pumpApp(tester, services, pushRoute: Routes.recording);
  await pumpTimes(tester, 4);
  expect(find.byType(RecordingScreen), findsOneWidget);
  return (fake, services);
}

/// Let stream events and the follow-up status() land.
Future<void> settle(WidgetTester tester) => pumpTimes(tester, 5);

Finder ringPainter() => find.byWidgetPredicate(
  (w) => w is CustomPaint && w.painter.runtimeType.toString() == '_RingPainter',
);

Finder timerText() => find.byKey(const ValueKey('timer'));

String timer(WidgetTester tester) => tester.widget<Text>(timerText()).data!;

/// STOP (one tap) then SAVE on the finish screen (Ricki 26-Sep).
Future<void> tapStopThenSave(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('stop')));
  await pumpTimes(tester, 4);
  await tester.tap(find.byKey(const ValueKey('finish-save')));
  await pumpTimes(tester, 5);
}

void main() {
  testWidgets('4x4: warm-up counts up, BEGIN REPS begins rep 1, no big LAP', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester);
    expect(find.text('WARM-UP'), findsOneWidget);
    expect(find.text('warm up, then tap BEGIN REPS'), findsOneWidget);
    expect(find.text('warm-up pace'), findsOneWidget);
    expect(find.byKey(const ValueKey('start-reps')), findsOneWidget);
    expect(find.text('BEGIN REPS'), findsOneWidget);

    fake.advance(const Duration(seconds: 65));
    await settle(tester);
    expect(timer(tester), '1:05');

    await tester.tap(find.byKey(const ValueKey('start-reps')));
    await settle(tester);
    expect(fake.startRepsCalls, 1);
    expect(find.text('REP 1 OF 4 · 4:00'), findsOneWidget);
    expect(find.text('left in rep'), findsOneWidget);
    expect(timer(tester), '4:00');
    // Founder field test: the phases run on their own, no big LAP button.
    expect(find.byType(LapButton), findsNothing);

    fake.advance(const Duration(seconds: 73));
    await settle(tester);
    expect(timer(tester), '2:47');
    expect(find.byKey(const ValueKey('segment-avg')), findsOneWidget);
    expect(find.byKey(const ValueKey('dial-pace')), findsOneWidget);
    // Founder (tester 0.2): the rep average is the primary number, at least
    // as tall as the countdown; the dial's pace is secondary.
    final avgH = tester
        .getSize(find.byKey(const ValueKey('segment-avg')))
        .height;
    expect(avgH, greaterThan(tester.getSize(timerText()).height));
    expect(
      avgH,
      greaterThan(
        tester.getSize(find.byKey(const ValueKey('dial-pace'))).height,
      ),
    );
    expect(find.textContaining('4:4'), findsWidgets, reason: 'live pace');
    expect(find.text('0.26 km'), findsOneWidget);
  });

  testWidgets('rep end: M3 invert, recovery view, ghost line vs last rep', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester);
    await tester.tap(find.byKey(const ValueKey('start-reps')));
    await settle(tester);
    fake.advance(const Duration(seconds: 240));
    await settle(tester);

    expect(find.text('RECOVERY 1 OF 3 · JOG'), findsOneWidget);
    expect(find.text('to rep 2'), findsOneWidget);
    expect(timer(tester), '3:00');
    // Founder 25-Sep: in a recovery the countdown to the next rep is the
    // biggest number, above the recovery average.
    expect(
      tester.getSize(timerText()).height,
      greaterThan(
        tester.getSize(find.byKey(const ValueKey('segment-avg'))).height,
      ),
    );
    final t = Theme.of(tester.element(timerText())).extension<RunSoloTokens>()!;
    // A8: the countdown stays Bone in a recovery; the grey (M3) moves to
    // the secondary number, the recovery average.
    expect(
      tester.widget<Text>(timerText()).style!.color,
      t.inkPrimary,
      reason: 'recovery countdown is Bone',
    );
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('segment-avg')))
          .style!
          .color,
      // Fake carries HR, so a zone background is active: Bone 70 % (A1).
      anyOf(t.inkSecondary, HrZones.secondaryOnZone),
      reason: 'recovery average is the grey secondary number',
    );

    // M3: the Bone flash is mid-fade right after the transition (one frame
    // to start the ticker, then 60 ms in).
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 60));
    final fade = tester.widget<FadeTransition>(
      find.byWidgetPredicate(
        (w) => w is FadeTransition && w.child is ColoredBox,
      ),
    );
    expect(fade.opacity.value, greaterThan(0));

    // Rep 2: the last rep's pace is the dial's reference; a faster current
    // pace swings the needle right (position > 0).
    fake.advance(const Duration(seconds: 180));
    await settle(tester);
    expect(find.text('REP 2 OF 4 · 4:00'), findsOneWidget);
    expect(find.text('LAST REP'), findsOneWidget);
    expect(find.text('4:45'), findsWidgets);
    fake.liveSecPerKm = 275;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    final dial = tester.widget<PaceDial>(find.byType(PaceDial));
    expect(dial.referenceSecPerKm, closeTo(285, 3));
    expect(dial.position!, greaterThan(0.1), reason: 'faster than last rep');
  });

  testWidgets('reduced motion: no invert flash and no LAP ring', (
    tester,
  ) async {
    final (fake, _) = await openRecording(
      tester,
      settings: const AppSettings(onboardingDone: true, reducedMotion: true),
    );
    await tester.tap(find.byType(LapButton));
    await tester.pump(const Duration(milliseconds: 100));
    expect(ringPainter(), findsNothing);
    await settle(tester);
    fake.advance(const Duration(seconds: 240));
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 60));
    final fade = tester.widget<FadeTransition>(
      find.byWidgetPredicate(
        (w) => w is FadeTransition && w.child is ColoredBox,
      ),
    );
    expect(fade.opacity.value, 0);
    expect(find.text('RECOVERY 1 OF 3 · JOG'), findsOneWidget);
  });

  testWidgets('M2: LAP ring plays for a tap and for a notification lap', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    await tester.tap(find.byType(LapButton));
    await tester.pump(const Duration(milliseconds: 100));
    expect(ringPainter(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    expect(ringPainter(), findsNothing);

    await fake.lap(LapSource.notification);
    await settle(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(ringPainter(), findsOneWidget);
    expect(find.text('LAP 3'), findsOneWidget);
  });

  testWidgets('GPS lost: banner, pace "--", one dropped message, the banner', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 5));
    await settle(tester);
    expect(find.text('GPS'), findsOneWidget);
    expect(find.bySemanticsLabel('GPS 8 m'), findsOneWidget);

    fake.gpsLost = true;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    // Free run, outside a rep: neutral copy, in the banner only (S7).
    expect(find.text('GPS dropped'), findsOneWidget);
    expect(find.text('GPS dropped, this rep is flagged'), findsNothing);
    expect(find.text('--', findRichText: true), findsOneWidget);

    fake.gpsLost = false;
    fake.gpsAccuracyM = 24;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('GPS dropped'), findsNothing);
    // 24 m is weak (> 20 m): a status word, not a small number (A8).
    expect(find.text('GPS weak'), findsOneWidget);
  });

  testWidgets('GPS lost inside a rep flags the rep; before first fix waits', (
    tester,
  ) async {
    final (fake, _) = await openRecording(
      tester,
      before: (f) => f.gpsLost = true,
    );
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('Waiting for GPS'), findsOneWidget);
    fake.gpsLost = false;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    await tester.tap(find.byType(LapButton));
    await settle(tester);
    fake.gpsLost = true;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('GPS dropped, this rep is flagged'), findsOneWidget);
  });

  testWidgets('strap dropped shows "--" and reconnecting, never 0', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 2));
    await settle(tester);
    expect(find.text('lost'), findsNothing);
    expect(find.textContaining('%'), findsWidgets);

    fake.strapDropped = true;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('lost'), findsOneWidget);
    expect(find.text('0'), findsNothing);
  });

  testWidgets('heart rate and total time are large figures (tester 0.2)', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 65));
    await settle(tester);
    for (final key in ['vitals-hr', 'vitals-hr-pct', 'vitals-total']) {
      final text = tester.widget<Text>(find.byKey(ValueKey(key)));
      expect(text.style!.fontSize, greaterThanOrEqualTo(36), reason: key);
    }
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('vitals-total'))).data,
      '1:05',
    );
  });

  testWidgets('pause dims and offers RESUME; resume continues', (tester) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    await tester.tap(find.text('PAUSE'));
    await settle(tester);
    expect(find.text('PAUSED'), findsOneWidget);
    expect(fake.state, RecorderState.paused);
    // The phase timer hides under the PAUSED card (no digits peeking out);
    // the large TOTAL stays readable.
    expect(timerText().hitTestable(), findsNothing);
    expect(find.byKey(const ValueKey('vitals-total')), findsOneWidget);
    // O7: no LAP while paused; the run so far shows big instead.
    expect(find.byType(LapButton), findsNothing);
    for (final k in ['paused-distance', 'paused-time', 'paused-pace']) {
      expect(
        tester.widget<Text>(find.byKey(ValueKey(k))).style!.fontSize,
        greaterThanOrEqualTo(36),
        reason: k,
      );
    }

    await tester.tap(find.widgetWithText(FilledButton, 'RESUME'));
    await settle(tester);
    expect(find.text('PAUSED'), findsNothing);
    expect(find.byType(LapButton), findsOneWidget);
    expect(fake.state, RecorderState.recording);
  });

  testWidgets('auto-pause: AUTO-PAUSED in the paused styling, RESUME carries '
      'on, moving again clears it', (tester) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.free);
    expect(find.text('AUTO-PAUSED'), findsNothing);
    fake.simulateAutoPause();
    await settle(tester);
    expect(find.text('AUTO-PAUSED'), findsOneWidget);
    expect(find.text('PAUSED'), findsNothing);
    expect(find.text(kAutoPausedNote), findsOneWidget);
    // The same card: dimmed numbers, one big RESUME, Pause / STOP stay live.
    expect(timerText().hitTestable(), findsNothing);
    expect(find.byKey(const ValueKey('stop')), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'RESUME'));
    await settle(tester);
    expect(find.text('AUTO-PAUSED'), findsNothing);
    expect(fake.state, RecorderState.recording);

    fake.simulateAutoPause();
    await settle(tester);
    expect(find.text('AUTO-PAUSED'), findsOneWidget);
    fake.simulateAutoResume();
    await settle(tester);
    expect(find.text('AUTO-PAUSED'), findsNothing);
    expect(fake.state, RecorderState.recording);
  });

  testWidgets('PAUSE on top of an auto-pause is the runner\'s: plain PAUSED, '
      'no auto-resume from native', (tester) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.free);
    fake.simulateAutoPause();
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('stop')));
    await settle(tester);
    // STOP pauses first (the finish screen); it is now the runner's pause.
    fake.simulateAutoResume();
    await settle(tester);
    expect(fake.state, RecorderState.paused);
    expect(find.text('AUTO-PAUSED'), findsNothing);
  });

  testWidgets('Android 14 volume-key note: one amber line, run keeps going', (
    tester,
  ) async {
    final (fake, services) = await openRecording(tester, mode: RecordMode.laps);
    fake.emitFault(FaultKind.volumeKeyUnavailable, 'volume keys taken');
    await settle(tester);
    expect(
      find.text(
        "On Android 14, volume-key laps aren't available. "
        'Use the lock-screen LAP.',
      ),
      findsOneWidget,
    );
    expect(services.recording.snapshot.recording, isTrue);
    expect(find.byType(LapButton), findsOneWidget);
    // A GPS drop outranks the note; the note returns once GPS is back.
    fake.gpsLost = true;
    fake.advance(const Duration(seconds: 1));
    await settle(tester);
    expect(find.text('GPS dropped'), findsWidgets);
    expect(find.textContaining('Android 14'), findsNothing);
  });

  testWidgets('finalise enforces the backup budget (plan §4)', (tester) async {
    final storage = FakeStorageGateway();
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake, storage: storage);
    await services.recording.start(RecordMode.laps, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    await pumpTimes(tester, 4);
    await tapStopThenSave(tester);
    expect(fake.finalised, hasLength(1));
    expect(storage.enforceCalls, 1);
  });

  testWidgets('STOP is one tap: the clock stops there, the finish screen '
      'offers SAVE, RESUME and a confirmed DISCARD', (tester) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 90));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('stop')));
    await pumpTimes(tester, 4);
    expect(find.byKey(const ValueKey('finish-screen')), findsOneWidget);
    expect(fake.state, RecorderState.paused, reason: 'clock stopped at tap');
    expect(fake.finalised, isEmpty);
    // A8: the finish time reads at ≥ 36 sp.
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('finish-time')))
          .style!
          .fontSize!,
      greaterThanOrEqualTo(36),
    );
    final frozen = tester
        .widget<Text>(find.byKey(const ValueKey('finish-time')))
        .data;
    fake.advance(const Duration(seconds: 30));
    await settle(tester);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('finish-time'))).data,
      frozen,
      reason: 'nothing accrues on the finish screen',
    );

    // RESUME (a pocket tap): recording carries on.
    await tester.tap(find.byKey(const ValueKey('finish-resume')));
    await pumpTimes(tester, 4);
    expect(find.byKey(const ValueKey('finish-screen')), findsNothing);
    expect(fake.state, RecorderState.recording);

    // DISCARD asks first; KEEP changes nothing.
    await tester.tap(find.byKey(const ValueKey('stop')));
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('finish-discard')));
    await settleAnimations(tester);
    await tester.tap(find.byKey(const ValueKey('discard-keep')));
    await settleAnimations(tester);
    expect(fake.liveDiscarded, isEmpty);
    expect(find.byKey(const ValueKey('finish-screen')), findsOneWidget);

    // SAVE finalises and goes to the result.
    await tester.tap(find.byKey(const ValueKey('finish-save')));
    await pumpTimes(tester, 5);
    expect(fake.finalised, hasLength(1));
    expect(fake.state, RecorderState.idle);
    await settleAnimations(tester);
    expect(find.byType(RecordingScreen), findsNothing);
  });

  testWidgets('STOP tapped while paused shows the time the pause began '
      '(the run ends there, #88; #89 review P1)', (tester) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 90));
    await settle(tester);
    await tester.tap(find.text('PAUSE'));
    await pumpTimes(tester, 4);
    expect(fake.state, RecorderState.paused);
    fake.advance(const Duration(seconds: 45));
    await settle(tester);
    // The PAUSED card leaves the Pause / STOP row live.
    await tester.tap(find.byKey(const ValueKey('stop')));
    await pumpTimes(tester, 4);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('finish-time'))).data,
      '1:30',
      reason: 'not 2:15: the 45 s paused before STOP never counts',
    );
  });

  testWidgets('the paused notification\'s "tap to finish" opens the '
      'finish screen at the pause start (#90)', (tester) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 60));
    await settle(tester);
    await tester.tap(find.text('PAUSE'));
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 30));
    await settle(tester);
    expect(find.byKey(const ValueKey('finish-screen')), findsNothing);
    await fake.emitFinishRequested();
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('finish-screen')), findsOneWidget);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('finish-time'))).data,
      '1:00',
    );
    // RESUME, then a later status read of the same count opens nothing.
    await tester.tap(find.byKey(const ValueKey('finish-resume')));
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 5));
    await settle(tester);
    expect(find.byKey(const ValueKey('finish-screen')), findsNothing);
  });

  testWidgets('cold start from "tap to finish": the record screen opens on '
      'the finish screen (#90)', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final first = fakeServices(recorder: fake);
    await first.recording.start(RecordMode.free, null, Units.km);
    fake.advance(const Duration(seconds: 40));
    await fake.emitFinishRequested(); // pauses, as the notification's tap
    fake.advance(const Duration(seconds: 25)); // unlocking, opening the app
    // A new isolate: fresh services on the same recorder.
    final again = fakeServices(recorder: fake);
    await pumpApp(tester, again, pushRoute: Routes.recording);
    await pumpTimes(tester, 8);
    expect(find.byKey(const ValueKey('finish-screen')), findsOneWidget);
    // The pause start from native (#91), not the time since.
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('finish-time'))).data,
      '0:40',
    );
  });

  testWidgets('DISCARD, confirmed, drops the live run: no run file', (
    tester,
  ) async {
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    fake.advance(const Duration(seconds: 60));
    await settle(tester);
    await tester.tap(find.byKey(const ValueKey('stop')));
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('finish-discard')));
    await settleAnimations(tester);
    await tester.tap(find.byKey(const ValueKey('discard-confirm')));
    await pumpTimes(tester, 5);
    await settleAnimations(tester);
    expect(fake.liveDiscarded, hasLength(1));
    expect(fake.finalised, isEmpty);
    expect(fake.state, RecorderState.idle);
    expect(find.byType(RecordingScreen), findsNothing);
  });

  testWidgets('keeps the screen on while recording, releases on stop', (
    tester,
  ) async {
    final (fake, services) = await openRecording(tester, mode: RecordMode.laps);
    final perms = services.permissions as FakePermissionsGateway;
    expect(perms.keepScreenOn, isTrue);
    await tapStopThenSave(tester);
    await settleAnimations(tester);
    expect(fake.state, RecorderState.idle);
    expect(perms.keepScreenOn, isFalse);
  });

  testWidgets('back button cannot leave a live run', (tester) async {
    await openRecording(tester, mode: RecordMode.laps);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    // maybePop reports true when PopScope vetoes; the screen must stay.
    await navigator.maybePop();
    await settleAnimations(tester);
    expect(find.byType(RecordingScreen), findsOneWidget);
  });

  // Distance leads (29-Dec review P2-3; before that all three were one size,
  // founder 3-Oct and 24-Oct). Time and average pace stay equal, side by side.
  group(
    'free and trail: distance leads, time and pace equal, then the dial',
    () {
      for (final mode in [RecordMode.free, RecordMode.trail]) {
        for (final h in [800, 640]) {
          testWidgets('${mode.name} at 360 x $h', (tester) async {
            final (fake, _) = await openRecording(tester, mode: mode);
            tester.view.physicalSize = Size(1080, h * 3.0);
            fake.advance(const Duration(seconds: 120));
            await settle(tester);
            Text fig(String k) => tester.widget<Text>(find.byKey(ValueKey(k)));
            final distance = fig('free-distance');
            final time = fig('timer');
            final pace = fig('run-average');
            final size = time.style!.fontSize!;
            expect(size, greaterThanOrEqualTo(h == 800 ? 48 : 36));
            expect(distance.style!.fontSize, greaterThan(size * 1.3));
            expect(pace.style!.fontSize, size);
            // Same ink on all three, on the ink flood.
            expect(distance.style!.color, HrZones.floodInk);
            expect(time.style!.color, distance.style!.color);
            expect(pace.style!.color, distance.style!.color);
            // Distance first (above), then time and pace side by side.
            Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
            expect(at('free-distance').top, lessThan(at('timer').top));
            expect(at('timer').top, at('run-average').top);
            expect(at('timer').left, lessThan(at('run-average').left));
            // The PACE cluster: the speedo is always there, at the trio's size.
            expect(find.byType(PaceDial), findsOneWidget);
            final dial = tester.widget<Text>(
              find.byKey(const ValueKey('dial-pace')),
            );
            expect(dial.style!.fontSize, size);
            expect(
              at('dial-pace').top,
              greaterThan(at('run-average').bottom),
              reason: 'PACE cluster sits under the RUN trio',
            );
            expect(tester.takeException(), isNull);
          });
        }
      }
    },
  );

  // 24-Oct review #10: the zone label under the bpm never runs into TOTAL,
  // at 360 x 640, and at font scale 1.3 (360 x 800: the whole screen at
  // 1.3 on 640 is the font-scale pass, #26).
  for (final (scale, h) in [(1.0, 640), (1.3, 800)]) {
    testWidgets('laps header: zone label clear of TOTAL at text x$scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
      tester.view.physicalSize = Size(1080, h * 3.0);
      fake.advance(const Duration(seconds: 95));
      await settle(tester);
      final zone = tester.getRect(find.byKey(const ValueKey('vitals-zone')));
      final total = tester.getRect(find.byKey(const ValueKey('vitals-total')));
      expect(zone.right, lessThanOrEqualTo(total.left));
      expect(tester.takeException(), isNull);
    });
  }

  // Past one hour the time gains two digits: the trio stays large as drawn
  // (a FittedBox can shrink it while the style's size says otherwise).
  for (final (scale, h) in [(1.0, 800), (1.0, 640), (1.3, 800), (1.3, 640)]) {
    for (final (pace, keep) in [(270.0, 0.92), (660.0, 0.85)]) {
      testWidgets('trio stays large past 1 h: $h, text x$scale, '
          '${pace.round()} s/km', (tester) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final (fake, _) = await openRecording(
          tester,
          mode: RecordMode.free,
          before: (f) => f.liveSecPerKm = pace,
        );
        tester.view.physicalSize = Size(1080, h * 3.0);
        const keys = ['free-distance', 'timer', 'run-average'];
        Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
        fake.advance(const Duration(seconds: 600));
        await settle(tester);
        final before = {for (final k in keys) k: at(k).height};
        fake.advance(const Duration(seconds: 3125));
        await settle(tester);
        expect(timer(tester), '1:02:05');
        for (final k in keys) {
          expect(
            at(k).height,
            greaterThanOrEqualTo(before[k]! / scale * keep),
            reason: '$k drawn smaller past 1 h',
          );
        }
        // An absolute floor too: dividing by the text scale is lenient.
        for (final k in keys) {
          expect(
            at(k).height,
            greaterThanOrEqualTo(pace < 600 ? 55 : 51),
            reason: '$k below the floor past 1 h',
          );
        }
        expect(at('timer').right, lessThanOrEqualTo(at('run-average').left));
        expect(at('run-average').right, lessThanOrEqualTo(360));
        expect(tester.takeException(), isNull);
      });
    }
  }

  // The live laps screen fits 360 wide, short and tall, at large text.
  for (final (scale, h) in [(1.0, 640), (1.0, 800), (1.3, 640), (1.3, 800)]) {
    testWidgets('laps screen fits 360 x $h at text x$scale', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
      tester.view.physicalSize = Size(1080, h * 3.0);
      fake.advance(const Duration(seconds: 95));
      await settle(tester);
      expect(tester.takeException(), isNull);
    });
  }

  // Scaled to fit is not enough: on the short large-text phone the numbers
  // still draw at 36 sp or more, with a last lap showing and paused.
  testWidgets('laps 360 x 640 at text x1.3: numbers stay at 36 sp or more', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final (fake, _) = await openRecording(tester, mode: RecordMode.laps);
    tester.view.physicalSize = const Size(1080, 640 * 3.0);
    fake.advance(const Duration(seconds: 95));
    await settle(tester);
    double drawn(String k) {
      final f = find.byKey(ValueKey(k));
      final shrink = tester.getRect(f).height / tester.getSize(f).height;
      return tester.widget<Text>(f).style!.fontSize! * 1.3 * shrink;
    }

    expect(drawn('timer'), greaterThanOrEqualTo(36));
    await tester.tap(find.byType(LapButton));
    await tester.pump(const Duration(milliseconds: 400));
    fake.advance(const Duration(seconds: 70));
    await settle(tester);
    expect(drawn('timer'), greaterThanOrEqualTo(36));
    expect(drawn('ghost-pace'), greaterThanOrEqualTo(36));
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('PAUSE'));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  // The trial that first showed a 60 px overflow (font swap, PR 509):
  // intervals with no spec, 360 x 800, text 1.3, zone 3.
  testWidgets('intervals with no spec fits 360 x 800 at text x1.3', (
    tester,
  ) async {
    tester.platformDispatcher.textScaleFactorTestValue = 1.3;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final fake = FakeRecorderGateway(now: now)..scriptedHr = 140;
    final services = fakeServices(recorder: fake);
    await services.recording.start(RecordMode.intervals, null, Units.km);
    await pumpApp(tester, services, pushRoute: Routes.recording);
    tester.view.physicalSize = const Size(1080, 800 * 3.0);
    await pumpTimes(tester, 4);
    fake.advance(const Duration(seconds: 95));
    await settle(tester);
    expect(tester.takeException(), isNull);
  });

  // A fartlek on a plan day: laps with a target band.
  for (final scale in [1.0, 1.3]) {
    testWidgets('laps with a coach target, 360 x 640 at text x$scale', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final (fake, services) = await openRecording(
        tester,
        mode: RecordMode.laps,
      );
      services.recording.coachTarget = const CoachTarget(paceSecPerKm: 290);
      tester.view.physicalSize = const Size(1080, 640 * 3.0);
      fake.advance(const Duration(seconds: 95));
      await settle(tester);
      expect(find.byType(TargetBand), findsOneWidget);
      final f = find.byKey(const ValueKey('timer'));
      final shrink = tester.getRect(f).height / tester.getSize(f).height;
      expect(
        tester.widget<Text>(f).style!.fontSize! * scale * shrink,
        greaterThanOrEqualTo(48),
      );
      expect(tester.takeException(), isNull);
    });
  }

  group('elevation (secondary figures)', () {
    testWidgets(
      'a free run shows climb and grade at 36 sp or more, under the hero',
      (tester) async {
        final (fake, _) = await openRecording(tester, mode: RecordMode.free);
        expect(find.byKey(const ValueKey('elevation-row')), findsNothing);
        fake
          ..elevGainM = 124.4
          ..elevLossM = 80
          ..gradePct = 3.2;
        fake.advance(const Duration(seconds: 2));
        await settle(tester);
        // Climb and grade are map-page readouts (11-Oct), not on page 1.
        expect(find.byKey(const ValueKey('elevation-row')), findsNothing);
        await tester.tap(find.byKey(const ValueKey('page-dots')));
        await settleAnimations(tester);
        expect(find.byKey(const ValueKey('elevation-row')), findsOneWidget);
        expect(find.text('124 m'), findsOneWidget);
        // The grade is a word on a colour chip; the percent stays small.
        expect(find.text('Gentle'), findsOneWidget);
        expect(
          find.byKey(const ValueKey('live-grade-chip-gentle')),
          findsOneWidget,
        );
        expect(find.text('+3%'), findsOneWidget);
        for (final k in ['live-climb', 'live-grade']) {
          final text = tester.widget<Text>(find.byKey(ValueKey(k)));
          expect(text.style!.fontSize, greaterThanOrEqualTo(36), reason: k);
        }
      },
    );

    testWidgets('trail and free runs: climb on the map page, no TRUE pace in '
        'the run', (tester) async {
      for (final mode in [RecordMode.trail, RecordMode.free]) {
        final (fake, _) = await openRecording(tester, mode: mode);
        fake
          ..elevGainM = 124.4
          ..elevLossM = 80
          ..gradePct = 8;
        fake.advance(const Duration(seconds: 6));
        await settle(tester);
        expect(find.byKey(const ValueKey('live-true-pace')), findsNothing);
        expect(find.textContaining('TRUE', findRichText: true), findsNothing);
        await tester.tap(find.byKey(const ValueKey('page-dots')));
        await settleAnimations(tester);
        expect(find.byKey(const ValueKey('elevation-row')), findsOneWidget);
        expect(find.byKey(const ValueKey('live-true-pace')), findsNothing);
        expect(find.textContaining('TRUE', findRichText: true), findsNothing);
      }
    });

    testWidgets('no elevation yet (no barometer or altitude): nothing shown', (
      tester,
    ) async {
      final (fake, _) = await openRecording(tester, mode: RecordMode.free);
      fake.advance(const Duration(seconds: 2));
      await settle(tester);
      expect(find.byKey(const ValueKey('elevation-row')), findsNothing);
    });

    testWidgets('a mode that does not show elevation ignores the figures', (
      tester,
    ) async {
      final (fake, _) = await openRecording(tester, mode: RecordMode.intervals);
      fake
        ..elevGainM = 50
        ..gradePct = 2;
      fake.advance(const Duration(seconds: 2));
      await settle(tester);
      expect(find.byKey(const ValueKey('elevation-row')), findsNothing);
    });
  });
}
