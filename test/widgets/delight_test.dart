import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/screens/custom_builder_screen.dart';
import 'package:run_solo/screens/history_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/sessions.dart';
import 'package:run_solo/widgets/delight_art.dart';
import 'package:run_solo/widgets/home_b/home_b.dart';

import '../helpers.dart';

/// Running-shoe rep slider, streak stamp and the empty-History mascot.
void main() {
  // 800 m is the 15th of the slider's 45 distances (index 14).
  Future<Offset Function(double)> openBuilder(
    WidgetTester tester, {
    int metres = 800,
  }) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: CustomBuilderScreen(
        initial: CustomSession(
          id: 'b1',
          name: '',
          reps: 6,
          workTarget: engine.TargetKind.distance,
          workValue: metres,
          recoveryValue: 120,
        ),
      ),
    );
    await pumpTimes(tester, 4);
    final slider = find.byKey(const ValueKey('builder-rep-slider'));
    expect(slider, findsOneWidget);
    await tester.ensureVisible(slider);
    await tester.pump();
    // Read afresh each time: the list can settle and move after a gesture.
    return (frac) {
      final r = tester.getRect(slider);
      return Offset(r.left + 42 + frac * (r.width - 84), r.center.dy);
    };
  }

  // The thumb's place is the square root of the stop's share of the ladder.
  int index(WidgetTester tester) {
    final v = tester.widget<Slider>(find.byType(Slider)).value;
    return (v * v * 44).round();
  }

  testWidgets('rep slider: a tap or a scroll never changes the value', (
    tester,
  ) async {
    final at = await openBuilder(tester);
    expect(index(tester), 14);
    await tester.tapAt(at(0.8));
    await tester.pump(const Duration(milliseconds: 300));
    expect(index(tester), 14);
    for (final frac in [0.8, math.sqrt(14 / 44)]) {
      final g = await tester.startGesture(at(frac));
      await tester.pump(const Duration(milliseconds: 200));
      await g.moveBy(const Offset(0, -40));
      await g.moveBy(const Offset(0, -80));
      await g.up();
      await tester.pump(const Duration(milliseconds: 300));
      expect(index(tester), 14, reason: 'scroll from $frac');
      await tester.ensureVisible(
        find.byKey(const ValueKey('builder-rep-slider')),
      );
      await tester.pump();
    }
  });

  testWidgets('rep slider: dragging the shoe sets a stepper distance', (
    tester,
  ) async {
    final at = await openBuilder(tester);
    final g = await tester.startGesture(at(math.sqrt(14 / 44)));
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(60, 0));
    await g.up();
    await tester.pump(const Duration(milliseconds: 300));
    expect(index(tester), greaterThan(14));
    final i = index(tester);
    final metres = i <= 30 ? 100 + i * 50 : 1600 + (i - 30) * 100;
    expect(metres, lessThanOrEqualTo(3000));
    expect(find.text(SessionText.metres(metres)), findsWidgets);
  });

  testWidgets('rep slider: a value past its end is shown, not changed', (
    tester,
  ) async {
    final at = await openBuilder(tester, metres: 5000);
    expect(index(tester), 44);
    await tester.tapAt(at(0.2));
    await tester.pumpAndSettle();
    expect(find.text(SessionText.metres(5000)), findsWidgets);
  });

  // The thumb shape holds the stride sprite only while the shoe is moving.
  Object? striding(WidgetTester tester) {
    final data = tester
        .widget<SliderTheme>(
          find
              .ancestor(
                of: find.byType(Slider),
                matching: find.byType(SliderTheme),
              )
              .first,
        )
        .data;
    return (data.thumbShape as dynamic).stride as Object?;
  }

  testWidgets('rep slider: the shoe strides only while it is dragged', (
    tester,
  ) async {
    await tester.runAsync(DelightArt.load);
    final at = await openBuilder(tester);
    final hold = await tester.startGesture(at(0.8));
    await tester.pump(const Duration(milliseconds: 200));
    expect(striding(tester), isNull, reason: 'a finger resting is no stride');
    await hold.up();
    await tester.pumpAndSettle();
    expect(striding(tester), isNull, reason: 'after a long tap');
    await tester.tapAt(at(0.8));
    await tester.pumpAndSettle();
    expect(striding(tester), isNull, reason: 'after a tap');
    final drag = await tester.startGesture(at(0.5));
    await drag.moveBy(const Offset(30, 0));
    await tester.pump();
    await drag.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(index(tester), greaterThan(14), reason: 'a drag after taps moves');
    expect(striding(tester), isNotNull);
    await drag.up();
    await tester.pumpAndSettle();
    expect(striding(tester), isNull, reason: 'after the drag');
  });

  double pullOf(WidgetTester tester) =>
      (tester
                      .widget<SliderTheme>(
                        find
                            .ancestor(
                              of: find.byType(Slider),
                              matching: find.byType(SliderTheme),
                            )
                            .first,
                      )
                      .data
                      .thumbShape!
                  as dynamic)
              .pull
          as double;

  testWidgets('rep slider magnet: a new stop leaves the shoe behind, then '
      'pulls it on in 220 ms', (tester) async {
    final at = await openBuilder(tester);
    expect(pullOf(tester), 0);
    final g = await tester.startGesture(at(math.sqrt(14 / 44)));
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(40, 0));
    await tester.pump();
    // Moved right: the art trails to the left of its stop.
    expect(pullOf(tester), lessThan(-1));
    await tester.pump(const Duration(milliseconds: 110));
    final mid = pullOf(tester);
    expect(mid.abs(), lessThan(24));
    await tester.pump(const Duration(milliseconds: 130));
    expect(pullOf(tester), 0, reason: 'settles on the stop');
    await g.up();
    await tester.pumpAndSettle();
    expect(pullOf(tester), 0);
  });

  testWidgets('rep slider magnet: reduced motion jumps straight to the stop', (
    tester,
  ) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final at = await openBuilder(tester);
    final g = await tester.startGesture(at(math.sqrt(14 / 44)));
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(index(tester), greaterThan(14));
    expect(pullOf(tester), 0);
    await g.up();
  });

  WeeklyStreak streak({required bool done}) => WeeklyStreak(
    weeks: done ? 3 : 2,
    thisWeekDone: done,
    freezesReady: 0,
    recent: [
      for (var i = 0; i < 7; i++) engine.StreakWeek.ran,
      done ? engine.StreakWeek.ran : engine.StreakWeek.missed,
    ],
  );

  double stamp(WidgetTester tester) => tester
      .widget<Transform>(find.byKey(const ValueKey('streak-stamp')))
      .transform
      .storage[0];

  for (final (name, from, stamps) in [
    ('the week is first run', streak(done: false), true),
    ('Home only finished loading', ProgressSnapshot.empty.streak, false),
  ]) {
    testWidgets('streak stamp when $name: $stamps', (tester) async {
      final state = ValueNotifier(from);
      await pumpApp(
        tester,
        fakeServices(),
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: state,
            builder: (context, s, _) =>
                StreakCard(streak: s, firstsDone: 0, firstsTotal: 15),
          ),
        ),
      );
      state.value = streak(done: true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 100));
      expect(stamp(tester), stamps ? greaterThan(1.1) : 1.0);
      await tester.pump(const Duration(milliseconds: 600));
      expect(stamp(tester), closeTo(1.0, 0.001));
    });
  }

  Future<ValueNotifier<WeeklyStreak>> openCard(
    WidgetTester tester, {
    double above = 0,
  }) async {
    final state = ValueNotifier(streak(done: false));
    await pumpApp(
      tester,
      fakeServices(),
      home: Scaffold(
        body: SingleChildScrollView(
          child: Column(
            children: [
              SizedBox(height: above),
              ValueListenableBuilder(
                valueListenable: state,
                builder: (context, s, _) =>
                    StreakCard(streak: s, firstsDone: 0, firstsTotal: 15),
              ),
              SizedBox(height: above),
            ],
          ),
        ),
      ),
    );
    return state;
  }

  Future<void> intoBounce(WidgetTester tester) async {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('streak stamp waits for a covering screen to leave', (
    tester,
  ) async {
    final state = await openCard(tester);
    final navigator = Navigator.of(tester.element(find.byType(StreakCard)));
    navigator.push<void>(
      MaterialPageRoute(builder: (_) => const Scaffold(body: Text('over'))),
    );
    await tester.pumpAndSettle();
    state.value = streak(done: true);
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(stamp(tester), 1.0, reason: 'still covered');
    await tester.pump(const Duration(seconds: 1));
    await intoBounce(tester);
    expect(stamp(tester), greaterThan(1.1));
    await tester.pumpAndSettle();
  });

  testWidgets('streak stamp waits until the card is scrolled to', (
    tester,
  ) async {
    final state = await openCard(tester, above: 2000);
    state.value = streak(done: true);
    await intoBounce(tester);
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -1800),
    );
    await intoBounce(tester);
    expect(stamp(tester), greaterThan(1.1));
    await tester.pumpAndSettle();
  });

  testWidgets('reduced motion: no stamp and no mascot hop', (tester) async {
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final state = await openCard(tester);
    state.value = streak(done: true);
    await intoBounce(tester);
    expect(stamp(tester), 1.0);
    await pumpApp(tester, fakeServices(), home: const HistoryScreen());
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('history-view-1')));
    await pumpTimes(tester, 4);
    final mascot = find.byKey(const ValueKey('run-mascot'));
    final shoe = find.descendant(of: mascot, matching: find.byType(RawImage));
    final before = tester.getCenter(shoe);
    await tester.tap(mascot);
    await intoBounce(tester);
    expect(tester.getCenter(shoe), before);
  });

  testWidgets('History with no runs shows the shoe mascot', (tester) async {
    await pumpApp(tester, fakeServices(), home: const HistoryScreen());
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('history-view-1')));
    await pumpTimes(tester, 4);
    expect(find.byKey(const ValueKey('run-mascot')), findsOneWidget);
  });
}
