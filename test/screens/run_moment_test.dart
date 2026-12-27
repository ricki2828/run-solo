import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/screens/moment_screen.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/screens/run_moment_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/state/progress/seen_moments_store.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// After a run with no best to show: the one good thing it proves, or nothing.
void main() {
  final fresh = testNow.subtract(const Duration(minutes: 45));
  const settings = AppSettings(onboardingDone: true, typedMaxHr: 188);
  const steady = [340, 332, 325, 330, 329, 330];
  const calm = [118, 123, 126, 127, 127, 127];

  Future<SeenMomentsStore> allSeen(
    WidgetTester tester,
    List<engine.RunFile> files,
  ) async {
    final runs = await tester.runAsync(
      () => fakeServices(files: files, settings: settings).history.list(),
    );
    final store = MemorySeenMomentsStore();
    await store.markSeen([
      for (final m in buildProgressSnapshot(
        runs!,
        now: testNow,
        sex: ProfileSex.notSet,
        birthYear: null,
      ).pending)
        m.id,
    ]);
    return store;
  }

  Future<void> finish(
    WidgetTester tester,
    engine.RunFile run, {
    SeenMomentsStore? seen,
    engine.BlockPlan? plan,
    AppSettings settings = settings,
    List<engine.RunFile> others = const [],
    MemoryRunStore? history,
    bool settle = true,
  }) async {
    await pumpApp(
      tester,
      fakeServices(
        files: [run, ...others],
        history: history,
        settings: settings,
        plan: plan,
        seenMoments: seen ?? await allSeen(tester, [run, ...others]),
      ),
      pushRoute: Routes.verdictJustFinished,
      pushArguments: run.id,
    );
    await pumpTimes(tester, 6);
    if (!settle) return;
    // Past the reveal, its beat and the page's own way in.
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 6);
  }

  final shown = find.byKey(const ValueKey('run-moment'));

  testWidgets('a second half that held: the claim, its proof and the splits', (
    tester,
  ) async {
    final run = paceRunFile(
      n: 1,
      start: fresh,
      paces: steady,
      hr: calm,
      stopS: {2: 70, 4: 30},
    );
    await finish(tester, run);
    expect(shown, findsOneWidget);
    expect(find.text('Second half held'), findsOneWidget);
    expect(find.text('5:30/km · 127 bpm'), findsOneWidget);
    expect(
      find.text('Km 4 to 6 within 1 s/km · heart rate level in Z2'),
      findsOneWidget,
    );
    expect(find.text('Paused: 1:10 in km 3, 0:30 in km 5'), findsOneWidget);
    expect(find.text('1:40 paused, left out'), findsOneWidget);
    // The week's only run: no week line. No plan: no plan line.
    expect(find.byKey(const ValueKey('run-moment-week')), findsNothing);
    expect(find.byKey(const ValueKey('run-moment-plan')), findsNothing);

    final link = find.byKey(const ValueKey('run-moment-splits'));
    await tester.ensureVisible(link);
    await pumpTimes(tester, 2);
    await tester.tap(link);
    await settleAnimations(tester);
    await pumpTimes(tester, 8);
    expect(find.byType(RunDetailScreen), findsOneWidget);
  });

  testWidgets('Nice goes back to the result', (tester) async {
    await finish(
      tester,
      paceRunFile(n: 1, start: fresh, paces: steady, hr: calm),
    );
    await tester.tap(find.byKey(const ValueKey('moment-nice')));
    await settleAnimations(tester);
    expect(shown, findsNothing);
    expect(find.text('DONE'), findsOneWidget);
  });

  testWidgets('no strap and a default max: the pace alone, no zone', (
    tester,
  ) async {
    await finish(
      tester,
      paceRunFile(n: 1, start: fresh, paces: steady),
      settings: const AppSettings(onboardingDone: true),
    );
    expect(find.text('5:30/km'), findsOneWidget);
    expect(find.text('Km 4 to 6 within 1 s/km'), findsOneWidget);
    expect(find.textContaining('bpm'), findsNothing);
  });

  testWidgets('an uneven or a short run says nothing', (tester) async {
    await finish(
      tester,
      paceRunFile(n: 1, start: fresh, paces: [330, 300, 360, 310, 350, 330]),
    );
    expect(shown, findsNothing);
    await tester.pumpWidget(const SizedBox());
    await finish(
      tester,
      paceRunFile(n: 2, start: fresh, paces: [330, 330, 330]),
    );
    expect(shown, findsNothing);
  });

  testWidgets('a best keeps its place: this one waits behind nothing', (
    tester,
  ) async {
    await finish(
      tester,
      paceRunFile(n: 1, start: fresh, paces: steady, hr: calm),
      seen: MemorySeenMomentsStore(),
    );
    expect(find.byType(MomentScreen), findsOneWidget);
    expect(shown, findsNothing);
  });

  testWidgets('load: this run, and the week once it has two', (tester) async {
    final run = paceRunFile(n: 1, start: fresh, paces: steady, hr: calm);
    final services = fakeServices(files: [run], settings: settings);
    final d = (await tester.runAsync(() => services.history.load(run.id)))!;
    RunSummary row(String id, int daysAgo) => RunSummary(
      id: id,
      mode: d.summary.mode,
      start: fresh.subtract(Duration(days: daysAgo)),
      durationMs: d.summary.durationMs,
      distanceM: d.summary.distanceM,
      laps: 0,
      row: IndexRow(
        lapCount: 0,
        movingMs: d.summary.durationMs,
        avgHr: 125,
        hrCoverage: 1,
      ),
    );
    RunMomentFacts facts(List<RunSummary> all) => RunMomentFacts.of(
      services,
      RunDetail(
        run: d.run,
        sidecar: d.sidecar,
        analysis: d.analysis,
        summary: all.first,
      ),
      all,
    )!;
    final mine = row(run.id, 0);
    final alone = facts([mine]);
    expect(alone.load, greaterThan(0));
    expect(alone.weekLoad, isNull);
    // Tuesday of the same week: the two add up.
    expect(facts([mine, row('b', 2)]).weekLoad, closeTo(alone.load! * 2, 1));
    // Last week's run is not in it.
    expect(facts([mine, row('b', 7)]).weekLoad, isNull);
  });

  testWidgets('a run that set a best: its chip says so, not this', (
    tester,
  ) async {
    final prior = paceRunFile(
      n: 2,
      start: fresh.subtract(const Duration(days: 3)),
      paces: [350, 350, 350, 350, 350, 350],
    );
    final run = paceRunFile(n: 1, start: fresh, paces: steady, hr: calm);
    await finish(tester, run, others: [prior]);
    expect(find.textContaining('New best'), findsWidgets);
    expect(shown, findsNothing);
    // The same run behind a faster one is not a best, so it can speak.
    await tester.pumpWidget(const SizedBox());
    await finish(
      tester,
      run,
      others: [
        paceRunFile(
          n: 3,
          start: fresh.subtract(const Duration(days: 3)),
          paces: [300, 300, 300, 300, 300, 300],
        ),
      ],
    );
    expect(shown, findsOneWidget);
  });

  testWidgets('waits for the best efforts, and not for ever', (tester) async {
    final run = paceRunFile(n: 1, start: fresh, paces: steady, hr: calm);
    Future<MemoryRunStore> start() async {
      final store = MemoryRunStore(files: [run])..underived.add(run.id);
      await finish(tester, run, history: store, settle: false);
      return store;
    }

    final soon = await start();
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    expect(shown, findsNothing);
    soon.landDerived();
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 4);
    expect(shown, findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    final slow = await start();
    await tester.pump(const Duration(seconds: 7));
    await pumpTimes(tester, 4);
    slow.landDerived();
    await pumpTimes(tester, 6);
    await tester.pump(const Duration(seconds: 5));
    await tester.pump(const Duration(seconds: 1));
    await pumpTimes(tester, 4);
    expect(shown, findsNothing);
  });

  testWidgets('the session it ticked, with the block count', (tester) async {
    await finish(
      tester,
      paceRunFile(n: 1, start: fresh, paces: steady, hr: calm),
      plan: engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 3,
        start: DateTime(2026, 9, 21),
      ),
    );
    expect(find.text('Week 1: Easy run done'), findsOneWidget);
    expect(find.text('1 of 12 counted in your aerobic block'), findsOneWidget);
  });

  testWidgets('a session the plan calls eased is not called done here', (
    tester,
  ) async {
    await finish(
      tester,
      // 21:56 of the planned 30.
      paceRunFile(n: 1, start: fresh, paces: [340, 332, 322, 322], hr: calm),
      plan: engine.BlockPlanner.build(
        lane: engine.IdentityLane.aerobic,
        perWeek: 3,
        start: DateTime(2026, 9, 21),
      ),
    );
    expect(find.text('Week 1: Easy run eased'), findsOneWidget);
    expect(find.text('1 of 12 counted in your aerobic block'), findsOneWidget);
  });
}
