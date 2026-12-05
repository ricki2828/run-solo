import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The Bronco result had no golden.
void main() {
  testWidgets('bronco result 360x800', (tester) async {
    final run = broncoRunFile(n: 1, start: DateTime.utc(2026, 9, 20, 6));
    await pumpApp(
      tester,
      fakeServices(files: [run]),
      pushRoute: Routes.verdict,
      pushArguments: run.id,
    );
    tester.view.physicalSize = const Size(1080, 800 * 3);
    await pumpTimes(tester, 8);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('result-hero')), findsOneWidget);
    expect(
      File('test/golden/goldens/bronco_result_360x800.png').existsSync() ||
          autoUpdateGoldenFiles,
      isTrue,
    );
    await expectLater(
      find.byType(MaterialApp),
      matchesGoldenFile('goldens/bronco_result_360x800.png'),
    );
  });
}
