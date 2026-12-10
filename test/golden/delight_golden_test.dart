import 'dart:io';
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

Future<void> golden(WidgetTester tester, String name) async {
  expect(
    File('test/golden/goldens/$name.png').existsSync() || autoUpdateGoldenFiles,
    isTrue,
    reason: 'golden $name.png missing: commit it from the CI goldens artifact',
  );
  await expectLater(
    find.byType(MaterialApp),
    matchesGoldenFile('goldens/$name.png'),
  );
}

/// The shoe mid-stride, the streak stamp mid-bounce and the History mascot.
void main() {
  testWidgets('rep slider mid-drag', (tester) async {
    await tester.runAsync(DelightArt.load);
    await pumpApp(
      tester,
      fakeServices(),
      home: const CustomBuilderScreen(
        initial: CustomSession(
          id: 'b1',
          name: '',
          reps: 6,
          workTarget: engine.TargetKind.distance,
          workValue: 800,
          recoveryValue: 120,
        ),
      ),
    );
    await pumpTimes(tester, 4);
    final r = tester.getRect(find.byKey(const ValueKey('builder-rep-slider')));
    final g = await tester.startGesture(
      Offset(r.left + 30 + (r.width - 60) * math.sqrt(14 / 114), r.center.dy),
    );
    await g.moveBy(const Offset(30, 0));
    await g.moveBy(const Offset(90, 0));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await golden(tester, 'delight_rep_slider_drag');
    await g.up();
    await tester.pumpAndSettle();
  });

  testWidgets('empty History mascot', (tester) async {
    await tester.runAsync(DelightArt.load);
    await pumpApp(
      tester,
      fakeServices(),
      home: underLedger(HistoryScreen(onStart: () {})),
    );
    await pumpTimes(tester, 4);
    await tester.tap(find.byKey(const ValueKey('history-view-1')));
    await pumpTimes(tester, 4);
    await golden(tester, 'delight_history_empty');
  });

  testWidgets('streak stamp mid-bounce', (tester) async {
    WeeklyStreak streak(bool done) => WeeklyStreak(
      weeks: done ? 3 : 2,
      thisWeekDone: done,
      freezesReady: 1,
      recent: [
        for (var i = 0; i < 7; i++) engine.StreakWeek.ran,
        done ? engine.StreakWeek.ran : engine.StreakWeek.missed,
      ],
    );
    final state = ValueNotifier(streak(false));
    await pumpApp(
      tester,
      fakeServices(),
      home: underLedger(
        Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: ValueListenableBuilder(
              valueListenable: state,
              builder: (context, s, _) =>
                  StreakCard(streak: s, firstsDone: 0, firstsTotal: 15),
            ),
          ),
        ),
      ),
    );
    state.value = streak(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 130));
    await golden(tester, 'delight_streak_stamp');
    await tester.pumpAndSettle();
  });
}
