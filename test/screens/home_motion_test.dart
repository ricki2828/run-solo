import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/home_last_run.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/widgets/chrome.dart' show BottomNav;
import 'package:run_solo/widgets/home_motion/last_run_card.dart';
import 'package:run_solo/widgets/home_motion/motion_kit.dart';

import '../helpers.dart';
import '../run_fixtures.dart';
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
      expect(best.newText, startsWith('This run '));
      expect(best.oldText, startsWith('Old best '));
      // An older run is no best now.
      expect(bestOf(boards, files.first.id, units: Units.km), isNull);
    });

    testWidgets('on Actual the best says it is a True pace one', (
      tester,
    ) async {
      final hot = engine.WeatherRecord(
        status: engine.WeatherStatus.ok,
        fetchedAt: DateTime.utc(2026, 9, 1),
        latR: -33.9,
        lonR: 151.2,
        tempC: 30,
        rh: 65,
        dewPointC: 22,
        adj: engine.HeatModel.of(tempC: 30, dewPointC: 22).fraction,
      ).toJson();
      final files = [
        for (final (i, mps) in const [3.2, 3.35].indexed)
          eventRunFile(
            n: i + 1,
            start: DateTime.utc(2026, 8, 29, 6).add(Duration(days: 7 * i)),
            eventName: 'parkrun',
            mps: mps,
          ),
      ];
      final store = MemoryRunStore(
        files: files,
        sidecars: {
          files[1].id: engine.RunSidecar(runId: files[1].id, weather: hot),
        },
        now: now,
      );
      final boards = (await tester.runAsync(store.boards))!;
      final id = files[1].id;
      final onTrue = bestOf(boards, id, units: Units.km, actual: true)!;
      expect(onTrue.label, endsWith(' · TRUE PACE'));
      expect(
        bestOf(boards, id, units: Units.km)!.label,
        isNot(contains('TRUE PACE')),
      );
    });

    test('the route keeps its zones, and has none without them', () {
      final file = zonedLoop();
      final zones = engine.HrZones.percentMax(176);
      final zoned = routeOf(file, zones: zones)!;
      expect(zoned.byZone, isTrue);
      expect(zoned.points.length, lessThanOrEqualTo(maxRoutePoints + 1));
      expect(zoned.zones.length, zoned.points.length - 1);
      final used = zoned.zones.toSet();
      expect(used.length, greaterThanOrEqualTo(2), reason: 'easy, hard, easy');
      expect(used, everyElement(inInclusiveRange(1, 5)));
      final flat = routeOf(file, zones: null)!;
      expect(flat.byZone, isFalse);
      expect(flat.zones.toSet(), {0});
      // No fixes: no route.
      expect(routeOf(beltNoDistance(), zones: zones), isNull);
    });

    test('the picture comes back from the store as plain numbers', () async {
      final store = MemoryRunStore(files: [zonedLoop()], now: now);
      final zones = engine.HrZones.percentMax(176);
      final shape = await store.readRun(
        runId(900),
        (run, a) => shapeOf(run, a, intervals: false, zones: zones),
      );
      expect(shape, isA<RouteVisual>());
      expect(await store.readRun('gone', (run, a) => 1), isNull);
      // A throwing worker is a null, not a crash.
      expect(
        await store.readRun<int>(runId(900), (run, a) => throw StateError('x')),
        isNull,
      );
    });

    test('the picture place is decided from the index row', () {
      RunSummary row(RecordMode mode, double m) => RunSummary(
        id: 'r',
        mode: mode,
        start: testNow,
        durationMs: 1800000,
        distanceM: m,
        laps: 0,
      );
      expect(pictureSlotOf(row(RecordMode.free, 5000)), isTrue);
      expect(pictureSlotOf(row(RecordMode.treadmill, 0)), isFalse);
      expect(pictureSlotOf(row(RecordMode.treadmill, 1500)), isFalse);
      expect(pictureSlotOf(row(RecordMode.treadmill, 5000)), isTrue);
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

    testWidgets('tapping the milestone line opens the milestone screen', (
      tester,
    ) async {
      await pump(tester, tenthRunWithBest());
      await tester.pump(const Duration(seconds: 2));
      final open = find.byKey(const ValueKey('last-run-milestone-open'));
      await tester.ensureVisible(open);
      await tester.pump();
      await tester.tap(open);
      await pumpTimes(tester, 3);
      await settleAnimations(tester);
      expect(find.byKey(const ValueKey('milestone')), findsOneWidget);
      expect(find.byKey(const ValueKey('milestone-line')), findsOneWidget);
      expect(find.text('Double digits.'), findsOneWidget);
      // Not the run: the tap on the line must not fall through to the card.
      expect(find.byType(RunDetailScreen), findsNothing);
    });

    testWidgets('the card keeps an Open milestone action for TalkBack', (
      tester,
    ) async {
      await pump(tester, tenthRunWithBest());
      await tester.pump(const Duration(seconds: 2));
      // The card excludes its children's semantics, so the action lives on
      // the card's own node, which survives the exclusion.
      final withActions = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.excludeSemantics &&
            (w.properties.customSemanticsActions?.keys.any(
                  (a) => a.label == 'Open milestone',
                ) ??
                false),
      );
      expect(withActions, findsOneWidget);
    });

    testWidgets('a tap opens the run', (tester) async {
      await pump(tester, [zonedLoop()]);
      await tester.tap(card);
      await pumpTimes(tester, 3);
      await settleAnimations(tester);
      expect(find.byType(RunDetailScreen), findsOneWidget);
    });

    testWidgets('no runs, or only missing ones: no card', (tester) async {
      await pump(tester, []);
      expect(card, findsNothing);
      await pumpHome(
        tester,
        fakeServices(
          runs: [
            RunSummary(
              id: 'gone',
              mode: RecordMode.free,
              start: testNow,
              durationMs: 1800000,
              distanceM: 5000,
              laps: 0,
              missing: true,
            ),
          ],
        ),
      );
      await pumpTimes(tester, 4);
      expect(card, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a file that cannot be read: figures, no picture', (
      tester,
    ) async {
      // An index row with no file behind it.
      await pumpHome(
        tester,
        fakeServices(
          runs: [
            RunSummary(
              id: 'lost',
              mode: RecordMode.free,
              start: testNow,
              durationMs: 1800000,
              distanceM: 5000,
              laps: 0,
            ),
          ],
        ),
      );
      tester.view.physicalSize = const Size(1080, 2400);
      await pumpTimes(tester, 4);
      await tester.pump(const Duration(seconds: 2));
      expect(card, findsOneWidget);
      expect(find.text('5.00 km'), findsOneWidget);
      // Kept while the file was read; closed once it gave nothing.
      expect(visual, findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('a failed read is tried again; a good one is not re-read', (
      tester,
    ) async {
      final store = _FlakyStore(files: [zonedLoop()], failFirst: true);
      final services = heroServices(history: store, intervalSummary: false);
      await pumpHome(tester, services);
      await pumpTimes(tester, 4);
      expect(store.reads, greaterThanOrEqualTo(1));
      expect(tester.takeException(), isNull);
      // Anything that refreshes the card (here a settings change).
      Future<void> nudge() async {
        await services.settings.update(
          (s) => s.copyWith(units: s.units == Units.km ? Units.mi : Units.km),
        );
        await pumpTimes(tester, 4);
      }

      await nudge();
      expect(
        store.reads,
        greaterThanOrEqualTo(2),
        reason: 'the failure was not kept',
      );
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.descendant(
          of: visual,
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is RouteReplayPainter,
          ),
        ),
        findsOneWidget,
      );
      final read = store.reads;
      await nudge();
      expect(store.reads, read, reason: 'same file, same zones: no new read');
    });

    testWidgets('a refresh while the file is out still gets its picture', (
      tester,
    ) async {
      final store = _FlakyStore(files: [zonedLoop()])..gate = Completer();
      final services = heroServices(history: store, intervalSummary: false);
      await pumpHome(tester, services);
      await pumpTimes(tester, 4);
      expect(store.reads, 1, reason: 'the read is held');
      // A refresh with the same file and zones: no second read.
      await services.settings.update(
        (s) => s.copyWith(units: s.units == Units.km ? Units.mi : Units.km),
      );
      await pumpTimes(tester, 4);
      store.gate!.complete();
      await pumpTimes(tester, 4);
      await tester.pump(const Duration(seconds: 2));
      expect(
        find.descendant(
          of: visual,
          matching: find.byWidgetPredicate(
            (w) => w is CustomPaint && w.painter is RouteReplayPainter,
          ),
        ),
        findsOneWidget,
        reason: 'the landed picture is not dropped',
      );
    });

    testWidgets('at 360x640 the distance clears the tabs with a long hero', (
      tester,
    ) async {
      await pumpHome(tester, motionServices([zonedLoop()]));
      tester.view.physicalSize = const Size(1080, 640 * 3.0);
      await pumpTimes(tester, 4);
      await tester.pump(const Duration(seconds: 2));
      // The default next session: a two-line title.
      expect(find.text('NORWEGIAN 4x4'), findsOneWidget);
      final figure = find.byKey(const ValueKey('last-run-figure'));
      final tabs = tester.getRect(find.byType(BottomNav)).top;
      expect(tester.getRect(figure).bottom, lessThanOrEqualTo(tabs));
    });

    testWidgets('a taller phone keeps the next session\'s why', (tester) async {
      await pumpHome(tester, motionServices([zonedLoop()]));
      tester.view.physicalSize = const Size(1080, 800 * 3.0);
      await pumpTimes(tester, 4);
      final long = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('home-hero')),
              matching: find.byType(Text),
            ),
          )
          .length;
      tester.view.physicalSize = const Size(1080, 640 * 3.0);
      await pumpTimes(tester, 4);
      final short = tester
          .widgetList<Text>(
            find.descendant(
              of: find.byKey(const ValueKey('home-hero')),
              matching: find.byType(Text),
            ),
          )
          .length;
      expect(short, lessThan(long));
    });
  });

  group('kit', () {
    testWidgets('PlayOnce waits while hidden (muted tickers still tick)', (
      tester,
    ) async {
      final seen = <double>[];
      Widget app(bool shown) => MaterialApp(
        home: TickerMode(
          enabled: shown,
          child: PlayOnce(
            play: true,
            duration: const Duration(milliseconds: 500),
            builder: (context, t) {
              seen.add(t);
              return const SizedBox();
            },
          ),
        ),
      );
      await tester.pumpWidget(app(false));
      await tester.pump(const Duration(seconds: 1));
      expect(seen.last, 0, reason: 'nothing played unseen');
      await tester.pumpWidget(app(true));
      await tester.pump(const Duration(milliseconds: 250));
      expect(seen.last, inExclusiveRange(0, 1));
      await tester.pump(const Duration(seconds: 1));
      expect(seen.last, 1);
    });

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

/// Counts [readRun]; the first read can fail (gives nothing).
class _FlakyStore extends MemoryRunStore {
  _FlakyStore({super.files, this.failFirst = false}) : super(now: now);
  final bool failFirst;
  int reads = 0;

  /// Held reads: the file is out until this completes.
  Completer<void>? gate;

  @override
  Future<T?> readRun<T>(
    String id,
    T? Function(engine.RunFile run, engine.RunAnalysis analysis) work,
  ) async {
    reads++;
    if (gate != null) await gate!.future;
    if (failFirst && reads == 1) return null;
    return super.readRun(id, work);
  }
}
