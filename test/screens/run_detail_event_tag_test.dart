import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/event_names.dart';
import 'package:run_solo/screens/run_detail_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// Run detail: tag a finished run as the event, give its official time, and
/// take the tag off again. Labels come from the flavour's event name.
void main() {
  final name = kEventNames.parkrun;

  for (final scale in [1.0, 1.3]) {
    testWidgets('tag, official time and untag on run detail ($scale x)', (
      tester,
    ) async {
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearAllTestValues);
      final r = freeRunFile(
        n: 1,
        start: DateTime.utc(2026, 12, 18, 23, 37),
        seconds: 1485,
        secPerKm: 300,
      );
      await pumpApp(
        tester,
        fakeServices(files: [r]),
        home: RunDetailScreen(runId: r.id),
      );
      // Tall enough for the official time sheet's own save button.
      tester.view.physicalSize = const Size(360 * 3, 1000 * 3);
      tester.view.devicePixelRatio = 3;
      await pumpTimes(tester, 6);

      final tag = find.byKey(const ValueKey('event-tag'));
      await tester.scrollUntilVisible(tag, 300);
      expect(find.text('Tag as $name'), findsOneWidget);
      expect(find.byKey(const ValueKey('event-untag')), findsNothing);
      await tester.tap(tag);
      await pumpTimes(tester, 6);

      final official = find.byKey(const ValueKey('event-official'));
      await tester.scrollUntilVisible(official, 300);
      expect(find.text('Remove $name tag'), findsOneWidget);
      expect(find.byKey(const ValueKey('event-tag')), findsNothing);

      // The official time sheet checks against the run's own elapsed time.
      await tester.tap(official);
      await pumpTimes(tester, 6);
      await tester.enterText(
        find.byKey(const ValueKey('official-time')),
        '2:43',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpTimes(tester, 4);
      expect(find.textContaining('looks off'), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('official-time')),
        '24:55',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await pumpTimes(tester, 6);
      await tester.scrollUntilVisible(official, 300);
      expect(find.text('24:55'), findsOneWidget);

      final untag = find.byKey(const ValueKey('event-untag'));
      await tester.scrollUntilVisible(untag, 300);
      await tester.tap(untag);
      await pumpTimes(tester, 6);
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('event-tag')),
        300,
      );
      expect(find.byKey(const ValueKey('event-official')), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
