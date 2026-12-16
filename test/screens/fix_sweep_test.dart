import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/permissions_screen.dart';
import 'package:run_solo/screens/ready_screen.dart';
import 'package:run_solo/screens/settings_screen.dart';
import 'package:run_solo/screens/start_screen.dart';
import 'package:run_solo/screens/weekly_story_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/intervals_icu.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/widgets/home_b/home_b.dart';

import '../helpers.dart';

class _BrokenHistory extends MemoryRunStore {
  @override
  Future<RunDetail?> load(String id) async => throw StateError('bad file');
}

class _OkHttp implements IntervalsHttp {
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName}');
}

void main() {
  testWidgets('TESTS after GOAL starts a test, not a goal run', (tester) async {
    final services = fakeServices();
    await pumpApp(tester, services, pushRoute: Routes.start);
    await pumpTimes(tester, 4);
    await tapVisible(tester, find.byKey(const ValueKey('goal-chip')));
    await tester.pumpAndSettle();
    await tapVisible(tester, find.byKey(const ValueKey('tests-chip')));
    await tester.pumpAndSettle();
    expect(services.settings.settings.goalRun, isFalse);
    expect(services.settings.settings.lastMode, RecordMode.cooper);
    expect(find.byType(StartScreen), findsOneWidget);
  });

  testWidgets('system back during the GO hold does not close Ready', (
    tester,
  ) async {
    final services = fakeServices(
      settings: const AppSettings(
        onboardingDone: true,
        lastMode: RecordMode.free,
      ),
    );
    await pumpApp(
      tester,
      services,
      pushRoute: Routes.start,
      pushArguments: const StartArgs(readyFirst: true),
    );
    await pumpTimes(tester, 4);
    await settleAnimations(tester);
    await tester.tap(find.byKey(const ValueKey('ready-start')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(seconds: 3));
    await tester.binding.handlePopRoute();
    await tester.pump(const Duration(milliseconds: 1));
    // Still the current route, not merely still animating out.
    expect(
      ModalRoute.of(tester.element(find.byType(ReadyScreen)))!.isCurrent,
      isTrue,
    );
    await tester.pump(const Duration(seconds: 2));
  });

  testWidgets('system back on the birth year step stays on the intro', (
    tester,
  ) async {
    final services = fakeServices(settings: const AppSettings());
    await pumpApp(tester, services, onboarding: true);
    await tester.tap(find.text('CONTINUE'));
    await settleAnimations(tester);
    expect(find.text('YOUR BIRTH YEAR'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await settleAnimations(tester);
    expect(find.text('TRACK PROGRESS.\nGET BETTER.'), findsOneWidget);
    expect(find.byType(PermissionsScreen), findsNothing);
  });

  testWidgets('a run that fails to load says so, with a way back', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(history: _BrokenHistory()),
      pushRoute: Routes.verdict,
      pushArguments: 'x',
    );
    await pumpTimes(tester, 6);
    expect(
      find.text('This run could not be read. Its file may be missing.'),
      findsOneWidget,
    );
    expect(find.byType(AppBar), findsOneWidget);
  });

  testWidgets('the shorter ghost time draws the shorter bar', (tester) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: const Scaffold(
        body: SingleChildScrollView(
          child: GhostCard(
            ghost: GhostCompare(
              label: '5K',
              now: Duration(minutes: 20),
              then: Duration(minutes: 30),
              thenLabel: kGhostThenLabel,
            ),
          ),
        ),
      ),
    );
    double width(String label) =>
        tester.getSize(find.byKey(ValueKey('ghost-bar-$label'))).width;
    expect(width(kGhostNowLabel), lessThan(width(kGhostThenLabel) * 0.8));
  });

  testWidgets('a blank key keeps the saved one and takes the new athlete', (
    tester,
  ) async {
    final store = MemorySecretStore();
    store.values[IntervalsIcuTarget.keyName] = 'k3y';
    store.values[IntervalsIcuTarget.athleteName] = 'i99';
    final target = IntervalsIcuTarget(store: store, http: _OkHttp());
    await target.load(); // as the app does at start-up
    await pumpApp(
      tester,
      fakeServices(exportTargets: [target]),
      home: SettingsScreen(now: now),
    );
    await pumpTimes(tester, 4);
    final row = find.text('Intervals.icu');
    await tester.scrollUntilVisible(
      row,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tapVisible(tester, row);
    await settleAnimations(tester);
    await tester.enterText(
      find.byKey(const ValueKey('intervals-athlete')),
      'i100',
    );
    await tapVisible(tester, find.byKey(const ValueKey('intervals-save')));
    await settleAnimations(tester);
    expect(store.values[IntervalsIcuTarget.keyName], 'k3y');
    expect(store.values[IntervalsIcuTarget.athleteName], 'i100');
  });

  testWidgets('the weekly story speaks miles to a miles runner', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(
        settings: const AppSettings(onboardingDone: true, units: Units.mi),
      ),
      home: WeeklyStoryScreen(story: ProgressSnapshot.sample('month3').story),
    );
    await tester.pump(const Duration(seconds: 3));
    expect(find.text('MILES'), findsOneWidget);
    expect(find.text('KILOMETRES'), findsNothing);
  });
}
