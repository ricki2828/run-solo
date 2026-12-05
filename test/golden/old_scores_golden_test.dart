import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_engine/run_engine.dart' as engine;
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/screens/progress_screen.dart';
import 'package:run_solo/state/history_store.dart';
import 'package:run_solo/state/live_context.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';

/// Old results on Home and Progress: a Cooper test fresh, ten weeks and six
/// months old.
void main() {
  LiveContextSource cooper(int daysAgo) => LiveContextSource.prepared([
    engine.LiveCandidate(
      engine.BoardInput(
        runId: 'cooper',
        date: testNow.subtract(Duration(days: daysAgo)),
        mode: engine.RunMode.cooper,
        comparisonKey: engine.ComparisonKey.cooper,
        cooperVo2: 45,
      ),
      engine.RunDerived(
        bestEfforts: engine.RunBestEfforts(
          efforts: const {},
          fromStartSplitsMs: const [],
          wholeRunM: 2800,
          wholeRunMs: 720000,
        ),
        live: const engine.LiveFigures(kmHr: []),
      ),
    ),
  ], now: now);

  RunSummary run(int daysAgo) => RunSummary(
    id: 'cooper',
    mode: RecordMode.cooper,
    start: testNow.subtract(Duration(days: daysAgo)),
    durationMs: 720000,
    distanceM: 2800,
    laps: 0,
  );

  const settings = AppSettings(
    onboardingDone: true,
    profileSex: ProfileSex.male,
    birthYear: 1982,
  );

  for (final (age, days) in [('fresh', 3), ('10w', 70), ('6mo', 185)]) {
    testWidgets('old scores: Home $age', (tester) async {
      await pumpApp(
        tester,
        fakeServices(runs: [run(days)], live: cooper(days), settings: settings),
        home: HomeScreen(now: now),
      );
      tester.view.physicalSize = const Size(1080, 800 * 3);
      await pumpTimes(tester, 8);
      await tester.ensureVisible(
        find.byKey(const ValueKey('home-score-aerobic')),
      );
      await pumpTimes(tester, 4);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/old_scores_home_$age.png'),
      );
    });

    testWidgets('old scores: VO2 and lane card $age', (tester) async {
      await pumpApp(
        tester,
        fakeServices(live: cooper(days), settings: settings),
        home: underLedger(
          ProgressScreen(snapshot: ProgressSnapshot.sample('week2')),
        ),
      );
      tester.view.physicalSize = const Size(1080, 800 * 3);
      await pumpTimes(tester, 8);
      final card = find.byKey(const ValueKey('race-estimates'));
      // Far down a lazy list: scroll until it is built.
      final list = find.byType(Scrollable).first;
      await tester.scrollUntilVisible(card, 300, scrollable: list);
      await tester.ensureVisible(card);
      await pumpTimes(tester, 4);
      expect(tester.takeException(), isNull);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/old_scores_vo2_$age.png'),
      );
      final compare = find.text('HOW YOU COMPARE');
      await tester.scrollUntilVisible(compare, 300, scrollable: list);
      await tester.ensureVisible(compare);
      await pumpTimes(tester, 4);
      await tester.drag(list, const Offset(0, -400));
      await pumpTimes(tester, 4);
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/old_scores_lanes_$age.png'),
      );
    });
  }
}
