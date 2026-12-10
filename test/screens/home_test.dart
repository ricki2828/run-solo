import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/fake_gateway.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/permissions_screen.dart';
import 'package:run_solo/screens/ready_screen.dart';
import 'package:run_solo/screens/start_screen.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

void main() {
  testWidgets('new install has one remembered Start and no locked tiles', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), home: HomeScreen(now: now));
    expect(find.text('SET YOUR SCORES'), findsNothing);
    expect(find.text('HOW TO GET BETTER'), findsNothing);
    expect(find.text('BEAT 4:22'), findsNothing);
    expect(find.text('LOCKED'), findsNothing);
    expect(find.text('NEW RUN'), findsNothing);
    expect(heroTitle(tester), 'NORWEGIAN 4x4');
    expect(find.text('Start ›'), findsOneWidget);
    expect(find.byType(FilledButton), findsOneWidget);
  });

  for (final mode in [
    RecordMode.free,
    RecordMode.cooper,
    RecordMode.intervals,
  ]) {
    testWidgets('Start presets the recommendation from $mode, no recording', (
      tester,
    ) async {
      final fake = FakeRecorderGateway(now: now);
      final services = fakeServices(
        recorder: fake,
        settings: AppSettings(onboardingDone: true, lastMode: mode),
      );
      await pumpApp(tester, services, home: HomeScreen(now: now));
      await tester.tap(find.byType(FilledButton));
      await pumpTimes(tester, 4);
      expect(find.byType(ReadyScreen), findsOneWidget);
      // No scores yet: the first 4x4 is what sets AEROBIC.
      expect(services.settings.settings.lastMode, RecordMode.intervals);
      expect(
        services.settings.settings.sessionId,
        engine.SessionSpec.norwegian4x4Id,
      );
      expect(fake.startCalls, isEmpty);
    });
  }

  testWidgets('backing out of setup restores the saved run type', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    expect(services.settings.settings.lastMode, RecordMode.intervals);
    Navigator.of(tester.element(find.byType(ReadyScreen))).pop();
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    await pumpTimes(tester, 4);
    expect(find.byType(StartScreen), findsNothing, reason: 'back to Home');
    expect(services.settings.settings.lastMode, RecordMode.free);
  });

  testWidgets('starting a run keeps the recommendation as the run type', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    await goFromReady(tester);
    await pumpTimes(tester, 6);
    expect(services.settings.settings.lastMode, RecordMode.intervals);
  });

  testWidgets('scores loading: calm hero, Start keeps the last run type', (
    tester,
  ) async {
    final live = _SlowLive();
    final services = fakeServices(
      live: live,
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    expect(find.text('Your scores are loading.'), findsOneWidget);
    expect(heroTitle(tester), 'FREE RUN');
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    expect(find.byType(ReadyScreen), findsOneWidget);
    expect(services.settings.settings.lastMode, RecordMode.free);
  });

  testWidgets('scores failed: says so, Start still works', (tester) async {
    final services = fakeServices(
      live: _FailingLive(),
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.laps,
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    expect(find.text("Couldn't load your scores."), findsOneWidget);
    expect(heroTitle(tester), 'LAPS RUN');
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    expect(find.byType(ReadyScreen), findsOneWidget);
  });

  testWidgets('Start from a goal run presets the recommendation', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(onboardingDone: true, goalRun: true),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    expect(services.settings.settings.goalRun, isFalse);
    expect(find.byType(ReadyScreen), findsOneWidget);
  });

  testWidgets('a running plan sets the line and Start', (tester) async {
    final plan = engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: 3,
      start: testNow,
    );
    final services = fakeServices(plan: plan);
    await pumpApp(tester, services, home: HomeScreen(now: now));
    expect(
      find.text('This week: 0 of 2 done · Next: Norwegian 4x4 today'),
      findsOneWidget,
    );
    expect(heroTitle(tester), 'NORWEGIAN 4x4');
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    expect(find.byType(ReadyScreen), findsOneWidget);
    expect(services.settings.settings.reps, 3);
  });

  testWidgets('no plan offers to build one; the link opens Plan', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices(), home: HomeScreen(now: now));
    final link = find.byKey(const ValueKey('home-plan-link'));
    expect(link, findsOneWidget);
    expect(find.text('Build a plan ›'), findsOneWidget);
    expect(find.byKey(const ValueKey('home-plan-line')), findsNothing);
  });

  testWidgets('saved strap stays off Home and Change retains last type', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
        strap: SavedStrap(address: 'X', name: 'WHOOP 12'),
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    expect(find.text('Strap: Whoop'), findsNothing);
    await tester.tap(find.text('Change'));
    await pumpTimes(tester, 4);
    expect(services.settings.settings.lastMode, RecordMode.free);
    expect(find.byType(StartScreen), findsOneWidget);
    expect(find.byType(ReadyScreen), findsNothing);
  });

  testWidgets('location not granted: choice opens the checklist first', (
    tester,
  ) async {
    final services = fakeServices(
      permissions: FakePermissionsGateway(
        snapshot: const PermissionSnapshot(fineLocation: false),
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    expect(
      find.text('Location permission needed before you can record.'),
      findsOneWidget,
    );
    await tester.tap(find.byType(FilledButton));
    await pumpTimes(tester, 4);
    expect(find.byType(PermissionsScreen), findsOneWidget);
    expect(find.byType(StartScreen), findsNothing);
  });

  testWidgets('approximate-only location is called out', (tester) async {
    final services = fakeServices(
      permissions: FakePermissionsGateway(
        snapshot: const PermissionSnapshot(
          fineLocation: false,
          coarseOnly: true,
        ),
      ),
    );
    await pumpApp(tester, services, home: HomeScreen(now: now));
    expect(find.textContaining('Location is approximate'), findsOneWidget);
  });
}

class _SlowLive extends LiveContextSource {
  _SlowLive() : super.prepared(const []);
  final _never = Completer<void>();
  @override
  Future<void> prepare() => _never.future;
}

class _FailingLive extends LiveContextSource {
  _FailingLive() : super.prepared(const []);
  @override
  Map<engine.IdentityLane, engine.IdentityScore> identityScores() =>
      throw StateError('no scores');
}
