import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/session_codec.dart';
import 'package:run_solo/screens/permissions_screen.dart';
import 'package:run_solo/screens/recording_screen.dart';
import 'package:run_solo/state/recording_controller.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/widgets/value_stepper.dart';
import 'package:supreme_kit/supreme_kit.dart' show LaneIconData, LaneIcons;

import '../helpers.dart';

Finder stepperButton(String label, LaneIconData icon) => find.descendant(
  of: find.widgetWithText(ValueStepper, label.toUpperCase()),
  matching: findLane(icon),
);

void main() {
  testWidgets('session card: 4x4 reps 3–6, recovery 15 s steps, no work row', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);

    // D2: reps and recovery only; the work length is in the structure line.
    expect(find.text('NORWEGIAN 4X4'), findsOneWidget);
    expect(find.text('4 × 4:00 · 3:00 jog'), findsOneWidget);
    expect(find.widgetWithText(ValueStepper, 'REP'), findsNothing);
    expect(find.text('4'), findsOneWidget);

    await tapVisible(tester, stepperButton('Reps', LaneIcons.plus));
    await pumpTimes(tester);
    await tapVisible(tester, stepperButton('Reps', LaneIcons.plus));
    await pumpTimes(tester);
    expect(find.text('6'), findsOneWidget);
    await tapVisible(tester, stepperButton('Reps', LaneIcons.plus));
    await pumpTimes(tester);
    expect(find.text('6'), findsOneWidget, reason: 'clamped at 6');
    expect(services.settings.settings.reps, PresetRules.maxReps);

    await tapVisible(tester, stepperButton('Recovery', LaneIcons.minus));
    await pumpTimes(tester);
    expect(find.text('2:45'), findsOneWidget);
    for (var i = 0; i < 6; i++) {
      await tapVisible(tester, stepperButton('Recovery', LaneIcons.minus));
      await pumpTimes(tester);
    }
    expect(find.text('2:00'), findsOneWidget, reason: 'floor 2:00');
    expect(services.settings.settings.recoverySeconds, 120);
  });

  testWidgets('READY UP then START hands the 4x4 session to the recorder', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        reps: 5,
        recoverySeconds: 150,
        cues: false,
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);

    await readyAndGo(tester);
    await pumpTimes(tester, 6);

    final status = await fake.status();
    expect(status.state, RecorderState.recording);
    // CONTRACT.md I1: Start sends the catalogue-expanded session.
    final spec = status.spec!;
    expect(spec.templateId, 'norwegian-4x4');
    expect(spec.repCount, 5);
    expect(spec.steps, hasLength(9), reason: '5 reps, 4 recoveries');
    expect(spec.timedSeconds(StepKind.work, 1), 240);
    expect(spec.timedSeconds(StepKind.recovery, 1), 150);
    expect(fake.startCalls.single.mode, RecordMode.intervals);
    expect(fake.cuesEnabled, isFalse);
    expect(find.byType(RecordingScreen), findsOneWidget);
  });

  testWidgets('Start hands the recorder the voice coaching choice', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        coachingDetail: CoachingDetail.minimal,
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await readyAndGo(tester);
    await pumpTimes(tester, 6);
    final c = fake.voiceCoach!;
    expect(c.enabled, isTrue);
    expect(c.full, isFalse);
    expect(c.targetPaceSecPerKm, isNull, reason: 'no plan, no goal');
  });

  testWidgets('free run mode starts without a preset', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    expect(find.byType(ValueStepper), findsNothing);
    await readyAndGo(tester);
    await pumpTimes(tester, 6);
    expect((await fake.status()).spec, isNull);
    expect(fake.startCalls.single.spec, isNull);
    expect(find.text('FREE RUN'), findsOneWidget);
  });

  testWidgets('approximateOnly start error routes to the checklist', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(
      now: now,
      startError: StartError.approximateOnly,
    );
    final services = fakeServices(recorder: fake);
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await readyAndGo(tester);
    await pumpTimes(tester, 6);
    expect(find.byType(PermissionsScreen), findsOneWidget);
    expect(find.byType(RecordingScreen), findsNothing);
  });

  testWidgets('lowStorage start error is shown inline', (tester) async {
    final fake = FakeRecorderGateway(
      now: now,
      startError: StartError.lowStorage,
    );
    final services = fakeServices(recorder: fake);
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await readyAndGo(tester);
    await pumpTimes(tester, 6);
    expect(find.textContaining('Not enough storage'), findsOneWidget);
  });

  testWidgets('Laps on Android 14: volume-key toggle disabled with reason', (
    tester,
  ) async {
    final services = fakeServices(
      permissions: FakePermissionsGateway(volumeKeyLaps: false),
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.laps,
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    expect(find.text('Volume-key lap'), findsOneWidget);
    expect(find.text(kVolumeKeyToggleReason), findsOneWidget);
    final sw = tester.widget<Switch>(find.byType(Switch));
    expect(sw.onChanged, isNull);
    expect(sw.value, isFalse);
  });

  testWidgets('START sends the saved volume-key choice before starting', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.laps,
        volumeKeyLap: false,
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await readyAndGo(tester);
    await pumpTimes(tester, 4);
    expect(fake.volumeKeyLaps, isFalse);
    expect(services.recording.snapshot.recording, isTrue);
  });

  testWidgets('a 4x4 start leaves the Laps-only volume-key setting alone', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    expect(find.text('Volume-key lap'), findsNothing);
    await readyAndGo(tester);
    await pumpTimes(tester, 4);
    expect(fake.volumeKeyLaps, isNull);
  });

  testWidgets('READY UP is pinned on screen, even at 360 x 640', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, pushRoute: Routes.start);
    // Smaller than the 360 x 800 target: only a pinned button passes.
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    await pumpTimes(tester, 4);
    final button = find.widgetWithText(FilledButton, 'READY UP ›');
    final rect = tester.getRect(button);
    expect(rect.top, greaterThanOrEqualTo(0));
    expect(rect.bottom, lessThanOrEqualTo(640));
    // Not covered by anything: a tap lands on the button itself.
    expect(button.hitTestable(), findsOneWidget);
  });

  testWidgets('all six tiles and START are visible at 360 x 640', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), pushRoute: Routes.start);
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    await pumpTimes(tester, 4);
    final startTop = tester
        .getRect(find.widgetWithText(FilledButton, 'READY UP ›'))
        .top;
    for (final k in ['goal-chip', 'tests-chip']) {
      final r = tester.getRect(find.byKey(ValueKey(k)));
      expect(r.bottom, lessThanOrEqualTo(startTop), reason: k);
      expect(r.height, greaterThanOrEqualTo(48));
    }
    for (final t in ['FREE', 'TRAIL', 'LAPS', 'INTERVALS']) {
      final r = tester.getRect(find.text(t));
      expect(r.bottom, lessThanOrEqualTo(startTop), reason: t);
    }
    expect(find.textContaining('Pick a format'), findsNothing);
  });

  testWidgets('no plan, no Today card', (tester) async {
    await pumpApp(tester, fakeServices(), pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    expect(find.byKey(const ValueKey('start-today')), findsNothing);
  });

  testWidgets('Today card picks the planned session, one tap', (tester) async {
    final plan = engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: 3,
      start: testNow,
    );
    final services = fakeServices(
      plan: plan,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.laps,
      ),
    );
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 6);
    final card = find.byKey(const ValueKey('start-today'));
    expect(card, findsOneWidget);
    expect(tester.getSize(card).height, greaterThanOrEqualTo(48));
    expect(find.textContaining('Today: '), findsOneWidget);
    await tester.tap(card);
    await pumpTimes(tester, 4);
    expect(services.settings.settings.lastMode, isNot(RecordMode.laps));
    // READY UP opens the Ready screen, which names the session.
    final up = find.byKey(const ValueKey('start-ready-up'));
    await tester.ensureVisible(up);
    await tester.tap(up);
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    expect(find.byKey(const ValueKey('ready-run-type')), findsOneWidget);
    expect(find.text('FREE RUN'), findsNothing);
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ready-plan'))).data,
      startsWith('Norwegian 4x4'),
    );
    await tester.tap(find.byKey(const ValueKey('ready-back')));
    await pumpTimes(tester, 3);
    await settleAnimations(tester);
    // Its own selection: ticked after the tap whatever the plan's reps are.
    expect(
      find.descendant(of: card, matching: findLane(LaneIcons.check)),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('goal-chip')));
    await pumpTimes(tester, 4);
    expect(
      find.descendant(of: card, matching: findLane(LaneIcons.check)),
      findsNothing,
    );
  });

  testWidgets('a first-run card shows on one visit only (spec R2)', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.trail,
      ),
    );
    final card = find.byKey(const ValueKey('first-run-intro'));
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    expect(card, findsOneWidget);
    // Still up for the rest of this visit.
    await pumpTimes(tester, 4);
    expect(card, findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    expect(services.settings.settings.introsShown, {'trail'});
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    expect(card, findsNothing);
  });
}
