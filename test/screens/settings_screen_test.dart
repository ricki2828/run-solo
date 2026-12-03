import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/perf_diagnostics.dart';
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/transfer_gateway.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/state/recording_controller.dart';
import 'package:run_solo/state/hr_zone_choice.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
import '../topo/scripted_pack_manager.dart';
import 'settings_support.dart';

import 'package:run_solo/topo/pack_models.dart';

/// Settings (brief §4.11, plan D3, §18.6 copy, Phase 2 battery row).
void main() {
  /// The Max HR row's value text, e.g. "192 · seen on your strap".
  String rowValue(WidgetTester tester) => tester
      .widget<Text>(
        find
            .descendant(
              of: find.byKey(const ValueKey('max-hr-row')),
              matching: find.byType(Text),
            )
            .last,
      )
      .data!;

  testWidgets('max HR source line per D3: default, entered, age, strap', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    expect(rowValue(tester), '190 · default');

    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(onboardingDone: true, typedMaxHr: 185),
      ),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 3);
    expect(rowValue(tester), '185 · you entered');

    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(onboardingDone: true, birthYear: 1986),
      ),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 3);
    expect(rowValue(tester), '180 · from your age');

    await pumpApp(
      tester,
      fakeServices(
        settings: AppSettings(
          onboardingDone: true,
          typedMaxHr: 185,
          observedMaxHr: 192,
          observedMaxHrAt: DateTime(2026, 9, 3),
        ),
      ),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 3);
    expect(rowValue(tester), '192 · seen on your strap');
  });

  testWidgets('reset observed max clears it and the line falls back', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        typedMaxHr: 185,
        observedMaxHr: 192,
      ),
    );
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await tester.tap(find.byKey(const ValueKey('max-hr-row')));
    await settleAnimations(tester);
    await tester.tap(find.text('Reset observed max'));
    await settleAnimations(tester);
    expect(services.settings.settings.observedMaxHr, isNull);
    expect(rowValue(tester), '185 · you entered');
  });

  testWidgets('pending max: confirm sheet applies or ignores', (tester) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        typedMaxHr: 185,
        pendingObservedMaxHr: 205,
      ),
    );
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await tester.tap(find.byKey(const ValueKey('max-hr-row')));
    await settleAnimations(tester);
    await tester.tap(find.text('Strap saw 205 bpm'));
    await settleAnimations(tester);
    expect(find.byKey(const ValueKey('pending-max-sheet')), findsOneWidget);
    await tester.tap(find.text('IGNORE'));
    await settleAnimations(tester);
    expect(services.settings.settings.pendingObservedMaxHr, isNull);
    expect(services.settings.settings.observedMaxHr, isNull);

    await services.settings.update(
      (s) => s.copyWith(pendingObservedMaxHr: 205),
    );
    await settleAnimations(tester);
    await tester.tap(find.text('Strap saw 205 bpm'));
    await settleAnimations(tester);
    await tester.tap(find.text('USE 205'));
    await settleAnimations(tester);
    expect(services.settings.settings.observedMaxHr, 205);
    expect(services.settings.settings.pendingObservedMaxHr, isNull);
    expect(rowValue(tester), startsWith('205 · seen on your strap'));
  });

  testWidgets('typed max HR sheet validates the range', (tester) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await tester.tap(find.byKey(const ValueKey('max-hr-row')));
    await settleAnimations(tester);
    await tester.tap(find.byKey(const ValueKey('max-hr-entered')));
    await settleAnimations(tester);
    await tester.enterText(find.byType(TextField), '300');
    await tester.tap(find.text('SAVE'));
    await pumpTimes(tester, 3);
    expect(find.text('Outside the allowed range.'), findsOneWidget);
    await tester.enterText(find.byType(TextField), '186');
    await tester.tap(find.text('SAVE'));
    await settleAnimations(tester);
    expect(services.settings.settings.typedMaxHr, 186);
  });

  testWidgets('Max HR row shows the value the zones use', (tester) async {
    for (final settings in [
      const AppSettings(onboardingDone: true),
      const AppSettings(onboardingDone: true, typedMaxHr: 185),
      const AppSettings(onboardingDone: true, birthYear: 1986),
      const AppSettings(
        onboardingDone: true,
        typedMaxHr: 185,
        observedMaxHr: 192,
      ),
    ]) {
      final services = fakeServices(settings: settings);
      await pumpApp(tester, services, home: SettingsScreen(now: now));
      await pumpTimes(tester, 3);
      final shown = int.parse(rowValue(tester).split(' · ').first);
      expect(
        HrZoneChoice.resolve(settings, now()),
        engine.HrZones.percentMax(shown),
      );
    }
  });

  testWidgets('battery row asks for the exemption through the gateway', (
    tester,
  ) async {
    final perms = FakePermissionsGateway(
      snapshot: const PermissionSnapshot(
        fineLocation: true,
        batteryUnrestricted: false,
      ),
    );
    await pumpApp(
      tester,
      fakeServices(permissions: perms),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Battery optimisation'));
    expect(row(tester, 'Battery optimisation').value, 'Needed');
    // The warning is on screen without a tap while it matters.
    expect(find.textContaining('stop recording mid-run'), findsOneWidget);
    await tester.tap(find.text('Battery optimisation'));
    await pumpTimes(tester, 4);
    expect(perms.batteryExemptionRequests, 1);
    expect(
      row(tester, 'Battery optimisation').value,
      'Needed',
      reason: 'page only opened',
    );
    // The user grants it on the system page and comes back: refresh on resume.
    perms.snapshot = perms.snapshot.copyWith(batteryUnrestricted: true);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await pumpTimes(tester, 4);
    expect(row(tester, 'Battery optimisation').value, 'OK');
    expect(find.textContaining('stop recording mid-run'), findsNothing);
  });

  testWidgets('Android 14: volume-key toggle disabled with its reason', (
    tester,
  ) async {
    final services = fakeServices(
      permissions: FakePermissionsGateway(volumeKeyLaps: false),
    );
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Volume-key lap (Laps run)'));
    // No dead switch: a row that says so, with the why one tap away.
    expect(switchOf('Volume-key lap (Laps run)'), findsNothing);
    expect(row(tester, 'Volume-key lap (Laps run)').value, 'Not available');
    expect(find.text(kVolumeKeyToggleReason), findsNothing);
    await openFrom(tester, rowOf('Volume-key lap (Laps run)'));
    expect(find.text(kVolumeKeyToggleReason), findsOneWidget);
  });

  testWidgets('other Android versions: volume-key toggle works, no reason', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Volume-key lap (Laps run)'));
    expect(find.text(kVolumeKeyToggleReason), findsNothing);
    final sw = tester.widget<Switch>(switchOf('Volume-key lap (Laps run)'));
    expect(sw.onChanged, isNotNull);
    expect(sw.value, isTrue);
  });

  testWidgets('Auto-pause: on by default, says where it applies, switches off '
      'and tells the recorder', (tester) async {
    final fake = FakeRecorderGateway(now: now);
    final services = fakeServices(recorder: fake);
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Auto-pause'));
    expect(find.text(kAutoPauseLine), findsNothing);
    await openAbout(tester, 'Auto-pause');
    expect(find.text(kAutoPauseLine), findsOneWidget);
    await closeSheet(tester);
    final toggle = switchOf('Auto-pause');
    expect(tester.widget<Switch>(toggle).value, isTrue);
    expect(services.settings.settings.autoPause, isTrue);
    await tester.tap(toggle);
    await pumpTimes(tester, 3);
    expect(services.settings.settings.autoPause, isFalse);
    expect(fake.autoPause, isFalse);
  });

  testWidgets('"Weather for each run" defaults on and switches off (§18.6)', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Weather for each run'));
    final toggle = switchOf('Weather for each run');
    expect(tester.widget<Switch>(toggle).value, isTrue);
    await tester.tap(toggle);
    await pumpTimes(tester, 3);
    expect(services.settings.settings.weatherPerRun, isFalse);
  });

  testWidgets('True pace has one plain paragraph and no toggle', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    expect(find.textContaining('True pace is your pace'), findsNothing);
    await openFrom(tester, find.byKey(const ValueKey('true-pace-row')));
    expect(find.textContaining('hills and the heat taken out'), findsOneWidget);
    expect(find.text('Compare heat-adjusted paces'), findsNothing);
    // The paragraph is plain: no em dash, and "estimate" stays in details.
    final text = tester
        .widget<Text>(find.textContaining('True pace is your pace'))
        .data!;
    expect(text.contains('\u2014'), isFalse);
    expect(text.toLowerCase().contains('estimate'), isFalse);
  });

  testWidgets('Diagnostics shows the phone timings (not in play)', (
    tester,
  ) async {
    PerfDiagnostics.instance
      ..reset()
      ..recordPrepare(const Duration(milliseconds: 38), 212)
      ..recordHistoryOpen(const Duration(milliseconds: 640))
      ..recordHistoryOpen(const Duration(milliseconds: 90));
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    // Behind a debug entry, not on the screen.
    expect(find.textContaining('Live compare'), findsNothing);
    await openFrom(tester, find.byKey(const ValueKey('perf-row')));
    expect(find.byKey(const ValueKey('perf-diagnostics')), findsOneWidget);
    expect(find.text('Live compare prepare: 38 ms (212 runs)'), findsOneWidget);
    expect(find.text('Live compare at Start: not yet'), findsOneWidget);
    expect(find.text('Slowest Start this session: not yet'), findsOneWidget);
    expect(
      find.text('History first open: 640 ms'),
      findsOneWidget,
      reason: 'the first open of the session, not a later one',
    );
    PerfDiagnostics.instance.recordBuild(const Duration(milliseconds: 3));
    await pumpTimes(tester, 2);
    expect(find.text('Live compare at Start: 3 ms'), findsOneWidget);
    PerfDiagnostics.instance.recordBuild(
      const Duration(milliseconds: 212),
      outcome: BuildOutcome.timedOut,
    );
    await pumpTimes(tester, 2);
    expect(
      find.text('Live compare at Start: 212 ms (timed out)'),
      findsOneWidget,
    );
    expect(
      find.text('Slowest Start this session: 212 ms (timed out)'),
      findsOneWidget,
    );
    PerfDiagnostics.instance.reset();
  });

  testWidgets('About carries the §18.6 paragraph and attribution', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await openFrom(tester, find.byKey(const ValueKey('about-row')));
    expect(find.text(kPrivacyParagraph), findsOneWidget);
    expect(find.text(kNoAnalyticsLine), findsOneWidget);
    expect(find.text(kOpenMeteoAttribution), findsOneWidget);
    expect(find.textContaining('never leave your phone'), findsNothing);
  });

  testWidgets('About credits the offline map data only when maps are in', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await openFrom(tester, find.byKey(const ValueKey('about-row')));
    expect(find.byKey(const ValueKey('privacy-paragraph')), findsOneWidget);
    expect(find.byKey(const ValueKey('topo-credits')), findsNothing);
    await closeSheet(tester);

    final packs = ScriptedPackManager(
      scriptedRegions: [fixtureRegion('milos', 'Milos, Greece', 100)],
      statuses: const {'milos': PackStatus(PackStatusKind.installed)},
    );
    await pumpApp(
      tester,
      fakeServices(topo: packs),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 3);
    await openFrom(tester, find.byKey(const ValueKey('about-row')));
    expect(find.byKey(const ValueKey('topo-credits')), findsOneWidget);
    expect(find.text(kTopoAttributionLine), findsOneWidget);
    expect(
      find.text('© OpenStreetMap contributors (ODbL 1.0 (Produced Work))'),
      findsOneWidget,
    );
    expect(find.text('© Mapterhorn'), findsOneWidget);
  });

  testWidgets('Move all runs shares ONE gzipped file', (tester) async {
    final r1 = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 10, 6));
    final r2 = freeRunFile(n: 2, start: DateTime.utc(2026, 9, 12, 6));
    final transfer = FakeTransferGateway();
    await pumpApp(
      tester,
      fakeServices(files: [r1, r2], transfer: transfer),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Move all runs (one file)'));
    // Real file I/O (temp dir) needs real async time. Wait for the share
    // itself, not a fixed delay: 300 ms flaked once on CI (#30, 2ca64d0).
    await tester.runAsync(() async {
      final shared = transfer.nextShare();
      await tester.tap(find.text('Move all runs (one file)'));
      await shared.timeout(const Duration(seconds: 20));
    });
    await pumpTimes(tester, 3);
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 300)),
    );
    await pumpTimes(tester, 3);
    expect(transfer.shared, hasLength(1));
    expect(find.textContaining('Shared 2 runs in one file'), findsOneWidget);
    expect(transfer.sharedSubjects.single, endsWith('-2runs.runsupreme'));
    expect(transfer.shared.single, hasLength(1));
    final path = transfer.shared.single.single;
    expect(File(path).existsSync(), isFalse, reason: 'temp copy removed');
    expect(path, endsWith('-2runs.runsupreme'));
    expect(path.split('/').last, startsWith('run-supreme-runs-'));
    final text = utf8.decode(gzip.decode(transfer.sharedBytes.single));
    final ids = {for (final b in engine.RunExportCodec.decode(text)) b.run.id};
    expect(ids, {r1.id, r2.id});
  });

  testWidgets('Import runs: dedupes, reports, rejects junk', (tester) async {
    final r1 = fourByFourFile(n: 1, start: DateTime.utc(2026, 9, 10, 6));
    final r2 = freeRunFile(n: 2, start: DateTime.utc(2026, 9, 12, 6));
    final transfer = FakeTransferGateway(
      toPick: [
        PickedFile(
          name: 'a.json',
          text: engine.RunBundleCodec.encode(engine.RunBundle(run: r1)),
        ),
        PickedFile(
          name: 'b.json',
          text: engine.RunBundleCodec.encode(engine.RunBundle(run: r2)),
        ),
        const PickedFile(name: 'junk.json', text: '{"hello": 1}'),
      ],
    );
    final storage = FakeStorageGateway(archiveNext: ['old-1', 'old-2']);
    final services = fakeServices(
      files: [r1],
      transfer: transfer,
      storage: storage,
    );
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    await scrollTo(tester, find.text('Import runs'));
    await tester.tap(find.text('Import runs'));
    await pumpTimes(tester, 6);
    expect(storage.enforceCalls, 1, reason: 'budget enforced after import');
    expect(
      find.text(
        'Imported 1 · 1 already here (edits not merged) · 1 not Run Supreme files. '
        '2 older runs are past the backup budget: move runs to another Run '
        'Supreme to keep them safe.',
      ),
      findsOneWidget,
    );
    final listed = await services.history.list();
    expect(listed.map((r) => r.id).toSet(), {r1.id, r2.id});
  });

  test('withdrawn privacy lines appear nowhere in the copy (A7 grep)', () {
    for (final line in [
      kPrivacyParagraph,
      kNoAnalyticsLine,
      kOnboardingInternetLine,
    ]) {
      expect(line.contains('never leave your phone'), isFalse);
      expect(line.contains('neither gets your route'), isFalse);
    }
  });

  testWidgets('Voice (A10.7): above Recording; coaching tips need voice cues', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    // A tall surface so every row is built at once.
    tester.view.physicalSize = const Size(1080, 9000);
    await pumpTimes(tester, 3);
    // VOICE, its rows, then RECORDING (headers render in capitals).
    final y = [
      for (final f in [
        find.text('VOICE'),
        find.text('Voice cues'),
        find.text('Coaching tips'),
        find.text('Show while running'),
        find.text('RECORDING'),
      ])
        tester.getTopLeft(f).dy,
    ];
    expect(y, orderedEquals([...y]..sort()));
    await openAbout(tester, 'Coaching tips');
    expect(find.text(kCoachingTipsLine), findsOneWidget);
    await closeSheet(tester);
    await openAbout(tester, 'Show while running');
    expect(find.text(kShowWhileRunningLine), findsOneWidget);
    await closeSheet(tester);

    Switch toggle(String label) => tester.widget<Switch>(switchOf(label));
    expect(toggle('Coaching tips').value, isTrue);
    await tester.tap(switchOf('Coaching tips'));
    await pumpTimes(tester, 3);
    expect(services.settings.settings.coachingTips, isFalse);
    expect(services.settings.settings.tipsSpoken, isFalse);

    await tester.tap(switchOf('Show while running'));
    await pumpTimes(tester, 3);
    expect(services.settings.settings.showWhileRunning, isFalse);

    await tester.tap(switchOf('Voice cues'));
    await pumpTimes(tester, 3);
    expect(switchOf('Coaching tips'), findsNothing);
    expect(row(tester, 'Coaching tips').value, kNeedsVoiceCues);
  });

  test('Voice settings persist', () {
    const s = AppSettings(coachingTips: false, showWhileRunning: false);
    final back = AppSettings.fromJson(s.toJson());
    expect(back.coachingTips, isFalse);
    expect(back.showWhileRunning, isFalse);
    expect(AppSettings.fromJson(const {}).coachingTips, isTrue);
  });

  testWidgets('Spoken summary: a Voice switch, default on, needs voice cues', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: SettingsScreen(now: now));
    await pumpTimes(tester, 3);
    tester.view.physicalSize = const Size(1080, 9000);
    await pumpTimes(tester, 3);
    expect(
      tester.getTopLeft(find.text('Spoken summary')).dy,
      allOf(
        greaterThan(tester.getTopLeft(find.text('Voice cues')).dy),
        lessThan(tester.getTopLeft(find.text('RECORDING')).dy),
      ),
    );
    Switch toggle(String label) => tester.widget<Switch>(switchOf(label));
    await openAbout(tester, 'Spoken summary');
    expect(
      find.text(
        'Says what the run is at the start and how it went at the end.',
      ),
      findsOneWidget,
    );
    await closeSheet(tester);
    expect(services.settings.settings.spokenSummary, isTrue);
    expect(toggle('Spoken summary').value, isTrue);

    await tester.tap(switchOf('Spoken summary'));
    await pumpTimes(tester, 3);
    expect(services.settings.settings.spokenSummary, isFalse);
    expect(toggle('Spoken summary').value, isFalse);

    // Voice cues off: no switch, a row saying what it needs.
    await tester.tap(switchOf('Voice cues'));
    await pumpTimes(tester, 3);
    expect(switchOf('Spoken summary'), findsNothing);
    expect(row(tester, 'Spoken summary').value, kNeedsVoiceCues);
  });

  test('Spoken summary persists, and an old file has it on', () {
    final back = AppSettings.fromJson(
      const AppSettings(spokenSummary: false).toJson(),
    );
    expect(back.spokenSummary, isFalse);
    expect(AppSettings.fromJson(const {}).spokenSummary, isTrue);
  });

  testWidgets(
    'Voice coaching: a Voice switch under the spoken summary, with a detail choice',
    (tester) async {
      final services = fakeServices();
      await pumpApp(tester, services, home: SettingsScreen(now: now));
      await pumpTimes(tester, 3);
      tester.view.physicalSize = const Size(1080, 9000);
      await pumpTimes(tester, 3);
      await openAbout(tester, 'Voice coaching');
      expect(
        find.text('Says what is next, and whether you are on pace.'),
        findsOneWidget,
      );
      await closeSheet(tester);
      expect(services.settings.settings.voiceCoaching, isTrue);
      expect(
        tester.getTopLeft(find.text('Voice coaching')).dy,
        greaterThan(tester.getTopLeft(find.text('Spoken summary')).dy),
      );
      expect(find.text('Full'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('coaching-detail')));
      await pumpTimes(tester, 3);
      expect(
        find.byKey(const ValueKey('coaching-detail-minimal')),
        findsOneWidget,
      );
      // The test fonts make the sheet taller than the view: pick through the group.
      tester
          .widget<RadioGroup<CoachingDetail>>(
            find.byType(RadioGroup<CoachingDetail>),
          )
          .onChanged(CoachingDetail.minimal);
      await pumpTimes(tester, 3);
      expect(services.settings.settings.coachingDetail, CoachingDetail.minimal);
      expect(find.text('Minimal'), findsOneWidget);

      tester.view.physicalSize = const Size(1080, 9000);
      await pumpTimes(tester, 3);

      await tester.tap(switchOf('Voice coaching'));
      await pumpTimes(tester, 3);
      expect(services.settings.settings.voiceCoaching, isFalse);
      expect(find.byKey(const ValueKey('coaching-detail')), findsNothing);
    },
  );
}
