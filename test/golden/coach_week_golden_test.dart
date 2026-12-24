import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/state/coach_week.dart';
import 'package:run_solo/state/companion.dart';
import 'package:run_solo/widgets/home_b/coach_next_card.dart';

import '../helpers.dart';
import '../overlay/coach_week_test.dart' show coachDay, coachWeek;

/// The coach card when a run was moved for another sport.
void main() {
  for (final scale in [1.0, 1.3]) {
    testWidgets('moved for hockey, x$scale', (tester) async {
      tester.view.physicalSize = const Size(1080, 640 * 3);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.reset);
      await pumpApp(
        tester,
        fakeServices(),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(scale)),
            child: Scaffold(
              body: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: CoachNextCard(
                  now: DateTime(2026, 9, 24, 12),
                  next: CoachNext.parse({
                    'v': 1,
                    'generated_at': '2026-09-24T09:00:00Z',
                    'next_session': {
                      'date': '2026-09-26',
                      'type': 'quality',
                      'minutes': null,
                      'distance_m': 6000,
                      'week': 3,
                      'weeks': 4,
                      'moved': false,
                      'original_date': null,
                      'label': 'Quality session, 6 km',
                    },
                    'coach_line': null,
                  })!,
                  changes: coachChanges({
                    'coach_week': coachWeek([
                      coachDay(
                        '2026-09-26',
                        from: '2026-09-25',
                        why: 'Friday is the day after hockey.',
                        undo: ['quality'],
                      ),
                      coachDay(
                        '2026-09-27',
                        type: 'easy',
                        title: 'Easy run',
                        why:
                            'No other day of this week had room for the long '
                            'run.',
                        undo: ['long'],
                      ),
                    ]),
                  }),
                  onUndo: (_, _) async => CoachUndo.done,
                ),
              ),
            ),
          ),
        ),
      );
      tester.view.physicalSize = const Size(1080, 640 * 3);
      await pumpTimes(tester, 6);
      expect(tester.takeException(), isNull);
      final name = 'coach_week_moved${scale == 1 ? '' : '_x13'}';
      expect(
        File('test/golden/goldens/$name.png').existsSync() ||
            autoUpdateGoldenFiles,
        isTrue,
      );
      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/$name.png'),
      );
    });
  }
}
