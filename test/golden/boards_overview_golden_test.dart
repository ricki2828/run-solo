import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/progress_screen.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The board cards under BOARDS & RECORDS, with data (the Progress goldens
/// only show the empty state).
void main() {
  testWidgets('boards overview cards 360 wide', (tester) async {
    final base = DateTime.utc(2026, 9, 5, 6);
    await pumpApp(
      tester,
      fakeServices(
        files: [
          eventRunFile(n: 1, start: base, eventName: 'parkrun', mps: 3.2),
          eventRunFile(
            n: 2,
            start: base.add(const Duration(days: 7)),
            eventName: 'parkrun',
            mps: 3.6,
          ),
        ],
      ),
      home: underLedger(const ProgressScreen(initialTab: ProgressTab.boards)),
    );
    await pumpTimes(tester, 6);
    tester.view.physicalSize = const Size(1080, 3200 * 3);
    await pumpTimes(tester, 6);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('boards-latest-best')), findsOneWidget);
    expect(
      File('test/golden/goldens/boards_overview_cards.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/boards_overview_cards.png'),
    );
  });
}
