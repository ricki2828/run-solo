import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/home_screen.dart';
import 'package:run_solo/state/progress_snapshot.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../overlay/coach_week_test.dart' show coachWeek, movedDay;
import '../overlay/overlay_support.dart';

/// Home with the coach's week (design "Coach week B"). Made-up figures.
void main() {
  Future<void> shoot(
    WidgetTester tester,
    String name,
    Map<String, Object?> training, {
    bool moved = false,
    double scale = 1,
    double width = 360,
    bool details = false,
  }) async {
    late OverlayRig rig;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.runAsync(() async {
      rig = await overlayRig(
        server: FakeOverlayServer(
          reply: () => {
            ...overlayReply(
              yesterday: {'food': 'yes', 'sleep': 'no', 'alcohol': 'few'},
            ),
            if (moved) 'coach_week': coachWeek([movedDay]),
          },
        )..training = training,
        switchedOn: true,
        memoryStore: true,
      );
      await rig.host.onHome(force: true);
    });
    addTearDown(rig.dispose);
    await pumpApp(
      tester,
      fakeServices(
        companion: rig.companion,
        overlay: rig.host,
        settings: const AppSettings(
          onboardingDone: true,
          profileSex: ProfileSex.male,
          birthYear: 1982,
        ),
      ),
      home: HomeScreen(now: now, snapshot: ProgressSnapshot.sample('week2')),
    );
    tester.view.physicalSize = Size(width * 3, 800 * 3);
    await pumpTimes(tester, 10);
    await Scrollable.ensureVisible(
      tester.element(find.byKey(const ValueKey('coach-week'))),
    );
    await pumpTimes(tester, 4);
    if (details) {
      await tester.tap(find.byKey(const ValueKey('coach-week-details')));
      await settleAnimations(tester);
    }
    expect(tester.takeException(), isNull);
    expect(
      File('test/golden/goldens/$name.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
      reason: 'missing golden $name',
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/$name.png'),
    );
  }

  testWidgets('a run moved for hockey, with a usual week', (tester) async {
    await shoot(
      tester,
      'training_week_moved',
      trainingReply(usual: 36, usualWeeks: 4),
      moved: true,
    );
  });

  testWidgets('the same at large text', (tester) async {
    await shoot(
      tester,
      'training_week_moved_x13',
      trainingReply(usual: 36, usualWeeks: 4),
      moved: true,
      scale: 1.3,
    );
  });

  testWidgets('first weeks: no usual, nothing planned', (tester) async {
    await shoot(
      tester,
      'training_week_first',
      trainingReply(
        sessions: [
          sportDay('2026-09-22', 'run', strain: 1.4, minutes: 11),
          sportDay('2026-09-23', 'gym', strain: 3.5, minutes: 42),
        ],
      ),
    );
  });

  testWidgets('two sports on a day, a day of unknown strain, narrow', (
    tester,
  ) async {
    await shoot(
      tester,
      'training_week_mixed_320',
      trainingReply(
        sessions: [
          sportDay('2026-09-21', 'gym', strain: 3.8, minutes: 46),
          sportDay('2026-09-21', 'run', strain: 4, minutes: 30),
          sportDay('2026-09-26', 'hockey', done: false),
          sportDay('2026-09-27', 'swim', done: false),
        ],
      ),
      width: 320,
    );
  });

  testWidgets('an empty week', (tester) async {
    await shoot(tester, 'training_week_empty', trainingReply(sessions: []));
  });

  testWidgets('the details', (tester) async {
    await shoot(
      tester,
      'training_week_details',
      trainingReply(usual: 36, usualWeeks: 4),
      details: true,
    );
  });
}
