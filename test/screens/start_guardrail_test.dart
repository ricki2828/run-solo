import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/hs_brief.dart';
import 'package:run_solo/screens/start_screen.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

/// Wave 2A slice 3: what Start hands the voice coach from Health Supreme's
/// readiness brief. Synthetic numbers only.
void main() {
  HsBrief brief({int? recovery, int ageS = 3600, bool? illness}) {
    final nowS = now().millisecondsSinceEpoch ~/ 1000;
    return HsBrief(
      asOf: nowS - ageS,
      deriveVersion: 1,
      recoveryPct: recovery,
      illnessWatch: illness,
    );
  }

  Future<VoiceCoachConfig> startFree(
    WidgetTester tester,
    Future<HsBrief?> Function()? read, {
    AppSettings settings = const AppSettings(
      onboardingDone: true,
      lastMode: RecordMode.free,
    ),
    bool gpsFix = false,
  }) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake, settings: settings);
    await pumpApp(tester, services, home: StartScreen(hsBrief: read));
    await pumpTimes(tester, 4);
    // A goal run waits for a pre-start fix before Ready.
    if (gpsFix) {
      fake.emitGpsProbe(GpsProbeEvent(fix: true, accuracyM: 8));
      await pumpTimes(tester, 2);
    }
    await readyAndGo(tester);
    await pumpTimes(tester, 6);
    return fake.voiceCoach!;
  }

  testWidgets('a fresh low-recovery brief arms the guardrail', (tester) async {
    final c = await startFree(tester, () async => brief(recovery: 20));
    expect(c.recoveryGuardrail, isTrue);
  });

  testWidgets('no brief: no guardrail, as before', (tester) async {
    final c = await startFree(tester, () async => null);
    expect(c.recoveryGuardrail, isNull);
    expect(c.strainTargetHi, isNull);
  });

  testWidgets('a stale brief arms nothing', (tester) async {
    final c = await startFree(
      tester,
      () async => brief(recovery: 5, ageS: 64800 + 60),
    );
    expect(c.recoveryGuardrail, isNull);
  });

  testWidgets('good recovery arms nothing', (tester) async {
    final c = await startFree(tester, () async => brief(recovery: 80));
    expect(c.recoveryGuardrail, isNull);
  });

  testWidgets('voice coaching off carries nothing even with a low brief', (
    tester,
  ) async {
    final c = await startFree(
      tester,
      () async => brief(recovery: 5, illness: true),
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        voiceCoaching: false,
      ),
    );
    expect(c.recoveryGuardrail, isNull);
    expect(c.enabled, isFalse);
  });

  // Every way a run starts reads the brief: the Ready-first flow never builds the picker, so the read cannot hang off
  // the picker's FutureBuilder.
  testWidgets('Ready first (Home quick start): the guardrail is armed', (
    tester,
  ) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(
      tester,
      services,
      home: StartScreen(
        readyFirst: true,
        hsBrief: () async => brief(recovery: 20),
      ),
    );
    await pumpTimes(tester, 6);
    await settleAnimations(tester);
    await goFromReady(tester);
    await pumpTimes(tester, 6);
    expect(fake.voiceCoach!.recoveryGuardrail, isTrue);
  });

  testWidgets('a goal run is guarded too', (tester) async {
    final c = await startFree(
      tester,
      () async => brief(recovery: 20),
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        goalRun: true,
      ),
      gpsFix: true,
    );
    expect(c.recoveryGuardrail, isTrue);
  });

  testWidgets('back from the background: the new read is what Start uses', (
    tester,
  ) async {
    var recovery = 80;
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(
      recorder: fake,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(
      tester,
      services,
      home: StartScreen(hsBrief: () async => brief(recovery: recovery)),
    );
    await pumpTimes(tester, 4);
    recovery = 10;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpTimes(tester, 4);
    await readyAndGo(tester);
    await pumpTimes(tester, 6);
    expect(fake.voiceCoach!.recoveryGuardrail, isTrue);
  });
}
