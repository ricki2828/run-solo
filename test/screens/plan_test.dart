import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/plan_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/run_index.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/section_card.dart';

import '../helpers.dart';

RunSummary fourRun(String id, DateTime start) => RunSummary(
  id: id,
  mode: RecordMode.intervals,
  start: start,
  durationMs: 2400000,
  distanceM: 6000,
  laps: 4,
  row: const IndexRow(lapCount: 4, movingMs: 2400000),
);

engine.BlockPlan planAt(DateTime start, {int n = 3}) =>
    engine.BlockPlanner.build(
      lane: engine.IdentityLane.aerobic,
      perWeek: n,
      start: start,
    );

void main() {
  testWidgets('no plan: choose a lane and runs a week, then build', (
    tester,
  ) async {
    final services = fakeServices();
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.text('BUILD YOUR 4 WEEKS'), findsOneWidget);
    // No scores yet: the lane Home would recommend (AEROBIC) is preselected.
    Color? fillOf(String lane) {
      final box = tester.widget<Container>(
        find
            .descendant(
              of: find.byKey(ValueKey('plan-lane-$lane')),
              matching: find.byType(Container),
            )
            .first,
      );
      return (box.decoration! as BoxDecoration).color;
    }

    // The chip's own context: the screen wraps itself in the Ledger theme.
    final t = Theme.of(
      tester.element(find.byKey(const ValueKey('plan-lane-long'))),
    ).extension<RunSoloTokens>()!;
    // Selected = filled in the lane's own colour; the others stay raised.
    expect(fillOf('aerobic'), t.laneFill(engine.IdentityLane.aerobic));
    expect(fillOf('long'), t.bgRaised);
    // Hit boxes for RUNS A WEEK -/+ are at least 48 dp.
    for (final k in ['plan-fewer', 'plan-more']) {
      final size = tester.getSize(find.byKey(ValueKey(k)));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.byKey(const ValueKey('plan-lane-long')));
    await tester.pump();
    expect(fillOf('long'), t.laneFill(engine.IdentityLane.long));
    expect(fillOf('aerobic'), t.bgRaised);
    await tester.tap(find.byKey(const ValueKey('plan-more')));
    await tester.tap(find.byKey(const ValueKey('plan-more')));
    await tester.pump();
    expect(find.text('5'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-build')));
    await pumpTimes(tester, 4);
    final plan = services.plans.plan!;
    expect(plan.lane, engine.IdentityLane.long);
    expect(plan.perWeek, 5);
    expect(find.text('LONG BLOCK'), findsOneWidget);
    expect(find.text('WEEK 3'), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-other-week-4')), findsOneWidget);
  });

  testWidgets('runs a week stays between 2 and 6', (tester) async {
    await pumpApp(tester, fakeServices(), home: PlanScreen(now: now));
    for (var i = 0; i < 6; i++) {
      await tester.tap(find.byKey(const ValueKey('plan-fewer')));
      await tester.pump();
    }
    expect(find.text('2'), findsOneWidget);
    for (var i = 0; i < 8; i++) {
      await tester.tap(find.byKey(const ValueKey('plan-more')));
      await tester.pump();
    }
    expect(find.text('6'), findsOneWidget);
  });

  testWidgets('three weeks at once, the fourth as a line that opens', (
    tester,
  ) async {
    // Monday of this week: weeks run Monday to Sunday.
    final start = DateTime(2026, 9, 21);
    final services = fakeServices(
      plan: planAt(start),
      runs: [fourRun('a', DateTime(2026, 9, 23, 7))],
    );
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.text('21 Sep to 27 Sep'), findsOneWidget);
    expect(find.text('AEROBIC BLOCK'), findsOneWidget);
    expect(find.text('Week 1 of 4 · 3 runs a week'), findsOneWidget);
    expect(find.text('1/12'), findsOneWidget);
    expect(find.text('1 done'), findsOneWidget);
    expect(find.text('11 left, 1 test'), findsOneWidget);
    expect(find.text('DONE'), findsOneWidget);
    expect(find.text('NEXT'), findsOneWidget);
    // The reasons wait behind a tap.
    expect(find.textContaining('4x4 is the session that moves'), findsNothing);
    expect(find.text('WEEK 4'), findsNothing);
    final four = find.byKey(const ValueKey('plan-other-week-4'));
    await tester.ensureVisible(four);
    await tester.tap(four);
    await pumpTimes(tester, 2);
    expect(find.text('WEEK 4'), findsOneWidget);
    expect(find.text('TEST WEEK'), findsOneWidget);
    expect(find.text('TEST'), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-other-week-1')), findsOneWidget);
  });

  testWidgets('a tap on a session says why it is there', (tester) async {
    await pumpApp(
      tester,
      fakeServices(plan: planAt(testNow)),
      home: PlanScreen(now: now),
    );
    await tester.tap(find.byKey(const ValueKey('plan-row-w1s1')));
    await pumpTimes(tester, 6);
    expect(find.textContaining('4x4 is the session that moves'), findsOne);
    expect(find.byKey(const ValueKey('plan-details-swap')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-details-swap')));
    await pumpTimes(tester, 8);
    expect(find.textContaining('SWAP'), findsOneWidget);
  });

  RunSummary easyRun(
    String id,
    DateTime start,
    int min, {
    RecordMode mode = RecordMode.free,
    engine.SessionSpec? spec,
  }) => RunSummary(
    id: id,
    mode: mode,
    start: start,
    durationMs: min * 60000,
    distanceM: min * 160.0,
    laps: 0,
    spec: spec,
    row: IndexRow(lapCount: 0, movingMs: min * 60000),
  );

  testWidgets('a short easy run counts, as eased, and says how short', (
    tester,
  ) async {
    final services = fakeServices(
      plan: planAt(DateTime(2026, 9, 21)),
      runs: [easyRun('a', DateTime(2026, 9, 23, 7), 20)],
    );
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.text('EASED'), findsOneWidget);
    expect(find.text('1 eased'), findsOneWidget);
    expect(
      find.text('20 of 30 min · 3.20 km · counts for the week'),
      findsOneWidget,
    );
  });

  testWidgets('laps on it: not an eased easy run', (tester) async {
    final services = fakeServices(
      plan: planAt(DateTime(2026, 9, 21)),
      runs: [easyRun('a', DateTime(2026, 9, 23, 7), 20, mode: RecordMode.laps)],
    );
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.text('EASED'), findsNothing);
    expect(find.text('Nothing done yet'), findsOneWidget);
  });

  testWidgets('laps run at old threshold still counts, as eased', (
    tester,
  ) async {
    // 21 min (old 0.7 threshold for Easy 30) still counts, but as EASED.
    final services = fakeServices(
      plan: planAt(DateTime(2026, 9, 21)),
      runs: [easyRun('a', DateTime(2026, 9, 23, 7), 21, mode: RecordMode.laps)],
    );
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.text('EASED'), findsOneWidget);
    expect(find.text('DONE'), findsNothing);
  });

  testWidgets('week headings keep earlier weeks real dates after a shift', (
    tester,
  ) async {
    final services = fakeServices(
      plan: planAt(DateTime(2026, 10, 5)),
      runs: [fourRun('a', DateTime(2026, 10, 6, 7))],
    );
    await pumpApp(
      tester,
      services,
      home: PlanScreen(now: () => DateTime(2026, 10, 20, 10)),
    );
    expect(find.text('5 Oct to 11 Oct'), findsOneWidget);
    expect(find.text('19 Oct to 25 Oct'), findsOneWidget);
  });

  testWidgets('eased rule matches the week on a 2-run plan', (tester) async {
    // 2 runs/week: no easy run, so an eased Long run's details omit easy-run copy.
    final two = planAt(DateTime(2026, 9, 21), n: 2);
    await pumpApp(
      tester,
      fakeServices(
        plan: two,
        runs: [easyRun('a', DateTime(2026, 9, 23, 7), 25)],
      ),
      home: PlanScreen(now: now),
    );
    await tester.tap(find.byKey(const ValueKey('plan-row-w1s2')));
    await pumpTimes(tester, 6);
    expect(find.textContaining('plain run'), findsOneWidget);
    expect(find.textContaining('Under 35 min'), findsOneWidget);
    expect(
      find.textContaining('longer than the week\'s easy run'),
      findsNothing,
    );
  });

  testWidgets('legacy plan (easedCounts false) never eases or shows rule', (
    tester,
  ) async {
    final legacy = engine.BlockPlan.tryParse(
      planAt(DateTime(2026, 9, 21)).toJson()..remove('easedCounts'),
    )!;
    await pumpApp(
      tester,
      fakeServices(
        plan: legacy,
        runs: [easyRun('a', DateTime(2026, 9, 23, 7), 22)],
      ),
      home: PlanScreen(now: now),
    );
    expect(find.text('DONE'), findsOneWidget);
    expect(find.text('EASED'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('plan-row-w1s2')));
    await pumpTimes(tester, 6);
    expect(find.textContaining('plain run'), findsNothing);
    expect(find.textContaining('marked eased'), findsNothing);
  });

  testWidgets('a session whose day went by is next this week, not on it', (
    tester,
  ) async {
    // Thursday, with Monday's 4x4 still to do.
    await pumpApp(
      tester,
      fakeServices(plan: planAt(DateTime(2026, 9, 21))),
      home: PlanScreen(now: now),
    );
    final row = find.byKey(const ValueKey('plan-row-w1s1'));
    Finder inRow(String text) => find.descendant(
      of: row,
      matching: find.textContaining(text, findRichText: true),
    );
    expect(inRow('NEXT'), findsOneWidget);
    expect(inRow('This week'), findsOneWidget);
    expect(inRow('Mon 21'), findsNothing);
    await tester.tap(row);
    await pumpTimes(tester, 6);
    expect(
      find.textContaining('Still open this week, planned for Mon 21 Sep'),
      findsOneWidget,
    );
  });

  testWidgets('the test says so when it is next', (tester) async {
    // Week 4 begins today, with a 4x4 done in each week before it.
    await pumpApp(
      tester,
      fakeServices(
        plan: planAt(DateTime(2026, 8, 31)),
        runs: [
          for (final d in [31, 38, 45]) fourRun('r$d', DateTime(2026, 8, d, 7)),
        ],
      ),
      home: PlanScreen(now: () => DateTime(2026, 9, 21, 9)),
    );
    expect(find.text('NEXT · TEST'), findsOneWidget);
    expect(find.text('NEXT'), findsNothing);
  });

  testWidgets('a missed session is skipped, and says no more until asked', (
    tester,
  ) async {
    final start = DateTime(2026, 9, 14);
    final services = fakeServices(
      plan: planAt(start),
      runs: [fourRun('a', DateTime(2026, 9, 14, 7))],
    );
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.text('MISSED'), findsNothing);
    expect(find.text('SKIPPED'), findsNWidgets(2));
    expect(find.textContaining('not added on top'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('plan-row-w1s2')));
    await pumpTimes(tester, 6);
    expect(find.textContaining('not added on top'), findsOneWidget);
  });

  testWidgets('swap a session for another and the plan keeps it', (
    tester,
  ) async {
    final services = fakeServices(plan: planAt(testNow));
    await pumpApp(tester, services, home: PlanScreen(now: now));
    await tester.tap(find.byKey(const ValueKey('plan-swap-w1s1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(find.textContaining('SWAP'), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.textContaining('Tempo intervals'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 600));
    expect(services.plans.plan!.sessions.first.presetId, 'tempo');
    expect(services.plans.plan!.sessions.first.swapped, isTrue);
    await tester.tap(find.byKey(const ValueKey('plan-row-w1s1')));
    await pumpTimes(tester, 6);
    expect(find.textContaining('You swapped this in.'), findsOneWidget);
  });

  testWidgets('a plan row\'s press shows on its week card, not under it', (
    tester,
  ) async {
    final services = fakeServices(plan: planAt(testNow));
    await pumpApp(tester, services, home: PlanScreen(now: now));
    // The nearest Material above the row is where its press highlight paints:
    // it must sit inside the card, or the card's fill hides it.
    expect(
      find.descendant(
        of: find.byType(SectionCard),
        matching: find.ancestor(
          of: find.byKey(const ValueKey('plan-row-w1s1')),
          matching: find.byType(Material),
        ),
      ),
      findsWidgets,
    );
  });

  testWidgets('the test session has no swap', (tester) async {
    final services = fakeServices(plan: planAt(testNow));
    await pumpApp(tester, services, home: PlanScreen(now: now));
    final test = services.plans.plan!.sessions.firstWhere((s) => s.isTest);
    final four = find.byKey(const ValueKey('plan-other-week-4'));
    await tester.ensureVisible(four);
    await tester.tap(four);
    await pumpTimes(tester, 2);
    expect(find.byKey(ValueKey('plan-swap-${test.id}')), findsNothing);
    final row = find.byKey(ValueKey('plan-row-${test.id}'));
    await tester.ensureVisible(row);
    await tester.tap(row);
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('plan-details')), findsOneWidget);
    expect(find.byKey(const ValueKey('plan-details-swap')), findsNothing);
  });

  testWidgets('end plan asks first, keeps it on Keep, drops it on End', (
    tester,
  ) async {
    final services = fakeServices(plan: planAt(testNow));
    await pumpApp(tester, services, home: PlanScreen(now: now));
    final end = find.byKey(const ValueKey('plan-end'));
    await tester.scrollUntilVisible(end, 300);
    await tester.tap(end);
    await pumpTimes(tester, 4);
    expect(find.text('Your runs stay. Only the plan goes.'), findsOneWidget);
    await tester.tap(find.text('Keep plan'));
    await pumpTimes(tester, 4);
    expect(services.plans.plan, isNotNull);
    await tester.tap(end);
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('plan-end-confirm')));
    await pumpTimes(tester, 4);
    expect(services.plans.plan, isNull);
    expect(find.text('BUILD YOUR 4 WEEKS'), findsOneWidget);
  });

  testWidgets('a finished block offers the next one', (tester) async {
    final services = fakeServices(plan: planAt(DateTime(2026, 7, 27)));
    await pumpApp(tester, services, home: PlanScreen(now: now));
    expect(find.textContaining('Done: 0 of 12'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('plan-build-next')));
    await pumpTimes(tester, 4);
    expect(find.text('BUILD YOUR 4 WEEKS'), findsOneWidget);
  });
}
