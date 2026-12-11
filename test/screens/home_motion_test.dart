import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/home_last_run.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/theme/zones.dart';
import 'package:run_solo/widgets/home_motion/last_run_card.dart';
import 'package:run_solo/widgets/home_motion/motion_kit.dart';

import '../helpers.dart';
import 'home_hero_support.dart';
import 'home_motion_support.dart';

/// The last run card and the hero's moves: what they are drawn from, that
/// each plays once and rests, and that reduced motion shows the rest frame.
void main() {
  RunSummary run(
    String id,
    DateTime start, {
    double km = 5,
    RecordMode mode = RecordMode.free,
  }) => RunSummary(
    id: id,
    mode: mode,
    start: start,
    durationMs: 1800000,
    distanceM: km * 1000,
    laps: 0,
  );

  group('figures', () {
    test('last seven days: today last, a run on its day, each initial', () {
      // testNow is Thursday 24 Sep.
      final (km, letters) = lastSevenDays([
        run('a', DateTime(2026, 9, 24, 7), km: 5),
        run('b', DateTime(2026, 9, 24, 18), km: 3),
        run('c', DateTime(2026, 9, 18, 7), km: 8),
        run('old', DateTime(2026, 9, 17, 7), km: 20),
      ], testNow);
      expect(km, [8, 0, 0, 0, 0, 0, 8]);
      expect(letters, ['F', 'S', 'S', 'M', 'T', 'W', 'T']);
    });

    test('the tenth run is a milestone, the eleventh is not', () {
      final ten = [
        for (var i = 0; i < 10; i++)
          run('r$i', DateTime(2026, 9, 1 + i, 7), km: 1),
      ];
      final m = milestoneOf(ten, ten.last, units: Units.km)!;
      expect((m.value, m.unit, m.line), (10, 'RUNS', 'Double digits.'));
      final eleven = [...ten, run('r10', DateTime(2026, 9, 12, 7), km: 1)];
      expect(milestoneOf(eleven, eleven.last, units: Units.km), isNull);
    });

    test('crossing 100 km is a milestone, in km units only', () {
      final runs = [
        for (var i = 0; i < 11; i++)
          run('r$i', DateTime(2026, 8, 1 + i, 7), km: 9.5),
      ];
      // 95 km before the last, 104.5 after.
      final m = milestoneOf(runs, runs.last, units: Units.km)!;
      expect((m.value, m.unit), (100, 'KM'));
      expect(m.line, 'The first hundred.');
      expect(milestoneOf(runs, runs.last, units: Units.mi), isNull);
    });

    test('a best is the run topping a board it was not first on', () async {
      final files = tenthRunWithBest();
      final store = MemoryRunStore(files: files, now: now);
      final boards = await store.boards();
      final best = bestOf(boards, files.last.id, units: Units.km)!;
      expect(best.label, startsWith('NEW BEST · '));
      expect(best.newFraction, lessThan(best.oldFraction));
      expect(best.oldFraction, 1);
      expect(best.newText, startsWith('Today '));
      expect(best.oldText, startsWith('Old best '));
      // An older run is no best now.
      expect(bestOf(boards, files.first.id, units: Units.km), isNull);
    });

    test('the route keeps its zones, and is one colour without them', () {
      final file = zonedLoop();
      final zones = engine.HrZones.percentMax(176);
      Color zoneColor(int z) => HrZones.distribution(z, Brightness.light);
      const plain = Color(0xFF123456);
      final zoned = routeOf(
        file,
        zones: zones,
        zoneColor: zoneColor,
        plain: plain,
      )!;
      expect(zoned.byZone, isTrue);
      expect(zoned.route.points.length, lessThanOrEqualTo(maxRoutePoints + 1));
      final used = zoned.route.colors.toSet();
      expect(used.length, greaterThanOrEqualTo(2), reason: 'easy, hard, easy');
      expect(
        used,
        everyElement(isIn([for (var z = 1; z <= 5; z++) zoneColor(z)])),
      );
      final flat = routeOf(
        file,
        zones: null,
        zoneColor: zoneColor,
        plain: plain,
      )!;
      expect(flat.byZone, isFalse);
      expect(flat.route.colors.toSet(), {plain});
      // No fixes: no route.
      expect(
        routeOf(
          beltNoDistance(),
          zones: zones,
          zoneColor: zoneColor,
          plain: plain,
        ),
        isNull,
      );
    });
  });

  group('card', () {
    Future<void> pump(
      WidgetTester tester,
      List<engine.RunFile> files, {
      bool reducedMotion = false,
    }) async {
      await pumpHome(
        tester,
        motionServices(files, reducedMotion: reducedMotion),
      );
      tester.view.physicalSize = const Size(1080, 2400);
      await pumpTimes(tester, 4);
    }

    final card = find.byKey(const ValueKey('home-last-run'));
    final visual = find.byKey(const ValueKey('last-run-visual'));

    testWidgets('a GPS run draws its route; the hero has no last run page', (
      tester,
    ) async {
      await pump(tester, [zonedLoop()]);
      expect(card, findsOneWidget);
      expect(visual, findsOneWidget);
      final painter = find.descendant(
        of: visual,
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is RouteReplayPainter,
        ),
      );
      expect(painter, findsOneWidget);
      expect(find.byKey(const ValueKey('last-run-zones')), findsOneWidget);
      // Said once: not also a page of the hero.
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('home-hero')),
          matching: find.textContaining('LAST RUN', skipOffstage: false),
        ),
        findsNothing,
      );
      expect(find.textContaining('LAST RUN'), findsOneWidget);
    });

    testWidgets('it plays once, rests, and settles (nothing loops)', (
      tester,
    ) async {
      await pump(tester, [zonedLoop()]);
      RouteReplayPainter route() =>
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: visual,
                      matching: find.byWidgetPredicate(
                        (w) =>
                            w is CustomPaint && w.painter is RouteReplayPainter,
                      ),
                    ),
                  )
                  .painter!
              as RouteReplayPainter;
      expect(route().t, lessThan(0.2));
      await tester.pump(const Duration(milliseconds: 700));
      expect(route().t, inExclusiveRange(0.2, 1));
      await tester.pump(const Duration(seconds: 2));
      expect(route().t, 1);
      // Every animation has ended: settling returns (the hero's turn is a
      // timer, not a frame).
      await tester.pumpAndSettle();
      expect(route().t, 1);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('reduced motion: the rest frame at once', (tester) async {
      await pump(tester, [zonedLoop()], reducedMotion: true);
      final painter =
          tester
                  .widget<CustomPaint>(
                    find.descendant(
                      of: visual,
                      matching: find.byWidgetPredicate(
                        (w) =>
                            w is CustomPaint && w.painter is RouteReplayPainter,
                      ),
                    ),
                  )
                  .painter!
              as RouteReplayPainter;
      expect(painter.t, 1);
    });

    testWidgets('a treadmill run with no distance: time leads, no picture', (
      tester,
    ) async {
      await pump(tester, [beltNoDistance()]);
      await tester.pump(const Duration(seconds: 2));
      expect(card, findsOneWidget);
      expect(visual, findsNothing);
      expect(
        tester.widget<Text>(find.byKey(const ValueKey('last-run-figure'))).data,
        '30:00',
      );
      expect(find.byKey(const ValueKey('last-run-zones')), findsOneWidget);
    });

    testWidgets('no position but a distance: the splits, no map', (
      tester,
    ) async {
      await pump(tester, [noMapSplits()]);
      await tester.pump(const Duration(seconds: 2));
      final bars = find.descendant(
        of: visual,
        matching: find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is PaceBarsPainter,
        ),
      );
      expect(bars, findsOneWidget);
    });

    testWidgets('a best and the tenth run land on the card', (tester) async {
      await pump(tester, tenthRunWithBest());
      await tester.pump(const Duration(seconds: 2));
      expect(find.byKey(const ValueKey('last-run-best')), findsOneWidget);
      expect(find.byKey(const ValueKey('last-run-milestone')), findsOneWidget);
      expect(find.textContaining('Double digits.'), findsOneWidget);
    });

    testWidgets('a tap opens the run', (tester) async {
      await pump(tester, [zonedLoop()]);
      await tester.tap(card);
      await pumpTimes(tester, 3);
      await settleAnimations(tester);
      expect(find.byType(RunDetailScreen), findsOneWidget);
    });
  });

  group('kit', () {
    testWidgets('PlayOnce: once from the first play, held at the end', (
      tester,
    ) async {
      final seen = <double>[];
      Widget app(bool play) => MaterialApp(
        home: PlayOnce(
          play: play,
          duration: const Duration(milliseconds: 500),
          builder: (context, t) {
            seen.add(t);
            return const SizedBox();
          },
        ),
      );
      await tester.pumpWidget(app(false));
      await tester.pump(const Duration(seconds: 1));
      expect(seen.last, 0, reason: 'waits for its first play');
      await tester.pumpWidget(app(true));
      await tester.pump(const Duration(milliseconds: 250));
      expect(seen.last, inExclusiveRange(0, 1));
      await tester.pump(const Duration(seconds: 1));
      expect(seen.last, 1);
      // Hidden and shown again: no second run.
      await tester.pumpWidget(app(false));
      await tester.pumpWidget(app(true));
      await tester.pump(const Duration(milliseconds: 100));
      expect(seen.last, 1);
      expect(tester.hasRunningAnimations, isFalse);
    });

    test('seg, and the easings end where they start and stop', () {
      expect(seg(0.5, 0, 1), 0.5);
      expect(seg(-1, 0, 1), 0);
      expect(seg(2, 0, 1), 1);
      expect(seg(1, 1, 1), 1);
      for (final f in [outCubic, inOutCubic, outBack]) {
        expect(f(0), closeTo(0, 1e-9));
        expect(f(1), closeTo(1, 1e-9));
      }
    });
  });
}
