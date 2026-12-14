import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/weekly_recap_screen.dart';
import 'package:run_solo/share/share_card.dart';
import 'package:run_solo/state/history_store.dart' show RunStore;
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/week_recap.dart';
import 'package:run_solo/widgets/home_motion/last_run_card.dart'
    show RouteVisual;
import 'package:run_solo/widgets/home_motion/motion_kit.dart'
    show RouteReplayPainter;
import 'package:supreme_visuals/supreme_visuals.dart' show kMotionKitPlays;

import '../helpers.dart';

/// Monday 26 Oct 2026, four runs (6.2, 11.8, 5.4, 5.8 km). The figures are a
/// test fixture; the app only ever shows what the runner's own runs give.
WeekRecap fixtureRecap({
  double km = 29.2,
  double usualKm = 26.0,
  bool usual = true,
  bool longest = true,
  List<double> paces = const [302, 281, 295, 286],
}) => WeekRecap(
  weekStart: DateTime(2026, 10, 26),
  km: km,
  runs: 4,
  dailyKm: const [6.2, 0, 11.8, 0, 5.4, 5.8, 0],
  longest: longest
      ? RecapRun(
          id: 'r2',
          start: DateTime(2026, 10, 28, 7),
          km: 11.8,
          movingMs: (11.8 * 281 * 1000).round(),
          mode: RecordMode.free,
          missing: false,
        )
      : null,
  paces: paces,
  avgPace: 291,
  usualKm: usual ? usualKm : null,
  usualPace: usual ? 301 : null,
);

RouteVisual fixtureRoute() {
  final points = [
    for (var i = 0; i < 60; i++) Offset(i * 1.0, 12 * math.sin(i / 6.0)),
  ];
  return RouteVisual(
    points: points,
    zones: List.filled(points.length - 1, 0),
    byZone: false,
  );
}

Finder wheels() => find.byWidgetPredicate((w) {
  final k = w.key;
  return k is ValueKey<String> && k.value.startsWith('odometer-wheel');
});

/// How much of slide [i] the curtain shows, 0 to 1.
double reveal(WidgetTester tester, int i) {
  final clip = tester.renderObject<RenderClipRect>(
    find
        .descendant(
          of: find.byKey(ValueKey('recap-slide-$i')),
          matching: find.byType(ClipRect),
        )
        .first,
  );
  return clip.clipper!.getClip(clip.size).width / clip.size.width;
}

/// A store whose every call throws: a read that fails.
class _BrokenStore implements RunStore {
  @override
  dynamic noSuchMethod(Invocation invocation) => throw StateError('broken');
}

/// Slide [i] is the one showing: fully across, and no later slide has been
/// reached (a double advance builds slide i + 1, which fails this).
void expectTop(WidgetTester tester, int i) {
  expect(
    find.byKey(ValueKey('recap-slide-${i + 1}')),
    findsNothing,
    reason: 'advanced past slide $i',
  );
  if (i > 0) expect(reveal(tester, i), 1);
  expect(
    tester
        .widget<ExcludeSemantics>(find.byKey(ValueKey('recap-sem-$i')))
        .excluding,
    isFalse,
  );
}

void main() {
  tearDown(() => kMotionKitPlays = false);

  Future<void> open(
    WidgetTester tester, {
    WeekRecap? recap,
    bool route = true,
    List<engine.WeekLoad>? weeks,
    void Function(MomentCardData)? onShare,
  }) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: WeeklyRecapScreen(
        recap: recap ?? fixtureRecap(),
        route: route ? fixtureRoute() : null,
        loadWeeks: weeks,
        units: Units.km,
        onShare: onShare,
      ),
    );
    await tester.pump();
  }

  Future<void> next(WidgetTester tester, int from) async {
    await tester.tap(find.byKey(ValueKey('recap-next-$from')));
    await tester.pump();
  }

  group('which slides', () {
    test('all five with a usual week, a route-able longest run, 2+ paces', () {
      expect(recapSlides(fixtureRecap()), [
        RecapSlide.week,
        RecapSlide.longest,
        RecapSlide.usual,
        RecapSlide.pace,
        RecapSlide.done,
      ]);
    });

    test('no usual week yet: no dark beat, never a +0.0', () {
      expect(
        recapSlides(fixtureRecap(usual: false)),
        isNot(contains(RecapSlide.usual)),
      );
    });

    test('one pace is not a trace', () {
      expect(
        recapSlides(fixtureRecap(paces: const [300])),
        isNot(contains(RecapSlide.pace)),
      );
    });
  });

  group('slides', () {
    testWidgets('each slide shows its figure and the Next walks through', (
      tester,
    ) async {
      await open(tester);
      expectTop(tester, 0);
      expect(find.text('29.2'), findsOneWidget);
      expect(find.text('4 RUNS'), findsOneWidget);
      expect(find.text('+12% VS USUAL'), findsOneWidget);
      await next(tester, 0);
      expectTop(tester, 1);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('recap-longest')),
          matching: find.text('11.8'),
        ),
        findsOneWidget,
      );
      expect(find.text('LONGEST RUN · WED'), findsOneWidget);
      expect(find.byKey(const ValueKey('recap-route')), findsOneWidget);
      await next(tester, 1);
      expectTop(tester, 2);
      expect(find.text('+3.2'), findsOneWidget);
      expect(find.text('MORE THAN YOUR USUAL 26.0'), findsOneWidget);
      await next(tester, 2);
      expectTop(tester, 3);
      expect(find.text('4:51'), findsOneWidget);
      expect(find.text('10 S/KM FASTER THAN USUAL'), findsOneWidget);
      await next(tester, 3);
      expectTop(tester, 4);
      expect(find.byKey(const ValueKey('recap-share')), findsOneWidget);
      expect(find.text('29.2'), findsWidgets);
    });

    testWidgets('a run with no route says so and draws none', (tester) async {
      await open(tester, route: false);
      await next(tester, 0);
      expect(find.byKey(const ValueKey('recap-no-route')), findsOneWidget);
      expect(find.byKey(const ValueKey('recap-route')), findsNothing);
    });

    testWidgets('share hands over the week, not the runs', (tester) async {
      MomentCardData? card;
      await open(tester, onShare: (c) => card = c);
      for (var i = 0; i < 4; i++) {
        await next(tester, i);
      }
      await tester.tap(find.byKey(const ValueKey('recap-share')));
      await tester.pump();
      expect(card!.big, '29.2 km');
      expect(card!.detail, '4 runs, longest 11.8 km');
    });

    testWidgets('no runs on the phone: an honest empty state', (tester) async {
      await pumpApp(
        tester,
        fakeServices(),
        home: WeeklyRecapScreen(story: ProgressSnapshot.sample('month3').story),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('recap-empty')), findsOneWidget);
      expect(find.byKey(const ValueKey('recap-next-0')), findsNothing);
    });

    testWidgets('only the showing slide is read out', (tester) async {
      await open(tester);
      await next(tester, 0);
      expect(
        tester
            .widget<ExcludeSemantics>(find.byKey(const ValueKey('recap-sem-0')))
            .excluding,
        isTrue,
      );
      expectTop(tester, 1);
    });

    testWidgets('30.1 km against a usual 30.0 reads the same on both slides', (
      tester,
    ) async {
      await open(tester, recap: fixtureRecap(km: 30.1, usualKm: 30.0));
      expect(find.text('JUST ABOVE USUAL'), findsOneWidget);
      expect(find.text('SAME AS USUAL'), findsNothing);
      await next(tester, 0);
      await next(tester, 1);
      expect(find.text('+0.1'), findsOneWidget);
      expect(find.text('MORE THAN YOUR USUAL 30.0'), findsOneWidget);
    });

    testWidgets('level with the usual says so on both slides', (tester) async {
      await open(tester, recap: fixtureRecap(km: 30.02, usualKm: 30.0));
      expect(find.text('SAME AS USUAL'), findsOneWidget);
      await next(tester, 0);
      await next(tester, 1);
      expect(find.text('ABOUT YOUR USUAL 30.0'), findsOneWidget);
    });

    testWidgets('a failed read is not told as "no week yet"', (tester) async {
      await pumpApp(
        tester,
        fakeServices(history: _BrokenStore()),
        home: WeeklyRecapScreen(story: ProgressSnapshot.sample('month3').story),
      );
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pump(const Duration(milliseconds: 200));
      expect(find.byKey(const ValueKey('recap-error')), findsOneWidget);
      expect(find.byKey(const ValueKey('recap-empty')), findsNothing);
    });

    for (final scale in [1.3, 2.0]) {
      testWidgets('short phone 360x560 at text $scale: no overflow', (
        tester,
      ) async {
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        // Every framework error, in full: the overflowing RenderFlex, its
        // creator chain and constraints.
        final captured = <String>[];
        final previous = FlutterError.onError;
        FlutterError.onError = (d) =>
            captured.add(d.toString(minLevel: DiagnosticLevel.fine));
        try {
          await open(tester);
          tester.view.physicalSize = const Size(1080, 560 * 3.0);
          tester.view.devicePixelRatio = 3;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          await tester.pump();
          for (var i = 0; i < 4; i++) {
            await next(tester, i);
          }
        } finally {
          FlutterError.onError = previous;
        }
        expect(captured, isEmpty, reason: captured.join('\n-----\n'));
      });
    }

    testWidgets('the big figure keeps its size at text 1.3', (tester) async {
      tester.platformDispatcher.textScaleFactorTestValue = 1.3;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await open(tester);
      final box = tester.renderObject<RenderFittedBox>(
        find.descendant(
          of: find.byKey(const ValueKey('recap-km')),
          matching: find.byType(FittedBox),
        ),
      );
      final child = box.child!.size;
      final scale = box.size.width >= child.width
          ? 1.0
          : box.size.width / child.width;
      // Shrunk to the width at most; never down to a small number.
      expect(child.height * scale, greaterThan(90));
    });
  });

  group('motion', () {
    testWidgets('the wipe takes 250 ms, then the slide is whole', (
      tester,
    ) async {
      kMotionKitPlays = true;
      await open(tester);
      await next(tester, 0);
      await tester.pump(const Duration(milliseconds: 100));
      final mid = reveal(tester, 1);
      expect(mid, greaterThan(0));
      expect(mid, lessThan(1));
      await tester.pump(const Duration(milliseconds: 300));
      expect(reveal(tester, 1), 1);
    });

    testWidgets('a figure rolls once, then locks: back and forward never '
        'roll it again', (tester) async {
      kMotionKitPlays = true;
      await open(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(wheels(), findsWidgets);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(wheels(), findsNothing);
      expect(find.text('29.2'), findsOneWidget);
      await next(tester, 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(wheels(), findsWidgets);
      await tester.pump(const Duration(milliseconds: 1000));
      expect(wheels(), findsNothing);
      // Back to the first slide (left edge), then forward again.
      await tester.tapAt(const Offset(10, 300));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(wheels(), findsNothing);
      await next(tester, 0);
      await tester.pump(const Duration(milliseconds: 100));
      expect(wheels(), findsNothing);
    });

    testWidgets('reduced motion: every slide shows its last frame at once', (
      tester,
    ) async {
      kMotionKitPlays = true;
      tester.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      addTearDown(
        tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
      );
      await open(tester);
      // The first pump after opening: no wheels, the figure is final.
      expect(wheels(), findsNothing);
      expect(find.text('29.2'), findsOneWidget);
      await next(tester, 0);
      // One pump: the curtain is fully across, the route fully drawn.
      expect(reveal(tester, 1), 1);
      expect(wheels(), findsNothing);
      final paint = tester.widget<CustomPaint>(
        find.byKey(const ValueKey('recap-route')),
      );
      expect((paint.painter! as RouteReplayPainter).t, 1);
      await next(tester, 1);
      await next(tester, 2);
      final trace = tester.widget<CustomPaint>(
        find.byKey(const ValueKey('recap-pace-trace')),
      );
      expect((trace.painter! as PaceTracePainter).t, 1);
      expect(tester.hasRunningAnimations, isFalse);
    });
  });
}
