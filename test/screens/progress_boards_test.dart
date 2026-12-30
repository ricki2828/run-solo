import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/history_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The boards overview (Option A Progress redesign): lives on the BOARDS top
/// tab of Progress, sorted last done first. History keeps the run log only.
void main() {
  final base = DateTime.utc(2026, 9, 5, 6);

  testWidgets('empty: the boards explain themselves', (tester) async {
    await pumpApp(tester, fakeServices(), home: const ProgressScreen());
    await pumpTimes(tester, 6);
    expect(find.text('PROGRESS'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('progress-tab-boards')));
    await pumpTimes(tester, 6);
    expect(find.text('Nothing to rank yet'), findsOneWidget);
  });

  testWidgets(
    'two parkruns: distance and course cards, a latest-best strip, NEW tags',
    (tester) async {
      final files = [
        eventRunFile(n: 1, start: base, eventName: 'parkrun', mps: 3.2),
        eventRunFile(
          n: 2,
          start: base.add(const Duration(days: 7)),
          eventName: 'parkrun',
          mps: 3.6,
        ),
      ];
      await pumpApp(
        tester,
        fakeServices(files: files),
        home: const ProgressScreen(initialTab: ProgressTab.boards),
      );
      await pumpTimes(tester, 6);
      tester.view.physicalSize = const Size(1080, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      await tester.pump();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('boards-overview')),
          matching: find.text('DISTANCE'),
        ),
        findsWidgets,
      );
      // Its row is not repeated under the strip, so no PARKRUN pill here.
      expect(find.text('PARKRUN'), findsNothing);
      expect(find.text('5K'), findsOneWidget);
      expect(find.byKey(const ValueKey('boards-latest-best')), findsOneWidget);
      expect(find.text('2 runs · best'), findsWidgets);
      expect(find.text('NEW'), findsWidgets);
    },
  );

  testWidgets('a first 12-minute test carries a TEST pill and VO2 estimate', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(files: [cooperTestFile(n: 1, start: base)]),
      home: const ProgressScreen(initialTab: ProgressTab.boards),
    );
    await pumpTimes(tester, 6);
    tester.view.physicalSize = const Size(1080, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pump();
    expect(find.text('TEST'), findsOneWidget);
    expect(find.text('12-minute test'), findsOneWidget);
    expect(find.text('VO2 estimate'), findsOneWidget);
    expect(find.text('1 run · the next one races it'), findsWidgets);
  });

  testWidgets('interval boards carry an INTERVALS pill', (tester) async {
    final files = [
      for (var i = 0; i < 3; i++)
        fourByFourFile(
          n: i + 1,
          start: base.add(Duration(days: 4 * i)),
          // The last run is not the best, so its row is drawn.
          workSecPerKm: const [290, 274, 282][i],
        ),
    ];
    await pumpApp(
      tester,
      fakeServices(files: files),
      home: const ProgressScreen(initialTab: ProgressTab.boards),
    );
    await pumpTimes(tester, 6);
    await useTallPhoneView(tester);
    expect(find.text('INTERVALS'), findsOneWidget);
  });

  testWidgets('History keeps TRENDS and the run log, boards moved out', (
    tester,
  ) async {
    final files = [
      for (var i = 0; i < 3; i++)
        fourByFourFile(
          n: i + 1,
          start: base.add(Duration(days: 4 * i)),
          workSecPerKm: 290 - 8 * i,
        ),
    ];
    await pumpApp(
      tester,
      fakeServices(files: files),
      home: const HistoryScreen(),
    );
    await pumpTimes(tester, 6);
    expect(find.text('LEADERBOARD'), findsNothing);
    expect(find.byKey(const ValueKey('history-view-0')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('history-view-2')));
    await pumpTimes(tester, 6);
    expect(find.byKey(const ValueKey('load-bars')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('trends-intervals')));
    await pumpTimes(tester, 6);
    expect(find.textContaining('NORWEGIAN 4X4'), findsWidgets);
  });
}
