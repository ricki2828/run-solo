import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/run_detail_screen.dart';
import 'package:run_solo/state/settings.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

void main() {
  testWidgets('Easy run card follows max HR changes on the same screen', (
    tester,
  ) async {
    // The fixture's ~142 bpm: zone 2 under a typed max of 220 (steady easy),
    // a hard effort under 160 (How hard takes over).
    final run = freeRunFile(n: 71, start: DateTime.utc(2026, 9, 10, 6));
    final services = fakeServices(
      files: [run],
      settings: const AppSettings(onboardingDone: true, typedMaxHr: 220),
    );
    final rebuild = ValueNotifier<int>(0);
    await pumpApp(
      tester,
      services,
      home: ValueListenableBuilder<int>(
        valueListenable: rebuild,
        builder: (_, _, _) => RunDetailScreen(runId: run.id),
      ),
    );
    // The card is under the splits: a view tall enough to build it.
    tester.view.physicalSize = const Size(1080, 9000);
    await pumpTimes(tester, 8);
    expect(
      find.byKey(const ValueKey('easy-drift'), skipOffstage: false),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('how-hard'), skipOffstage: false),
      findsNothing,
    );

    await services.settings.update((s) => s.copyWith(typedMaxHr: 160));
    // The same RunDetail, rebuilt (as when the runner returns from Settings).
    rebuild.value++;
    await pumpTimes(tester, 8);
    expect(
      find.byKey(const ValueKey('how-hard'), skipOffstage: false),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('easy-drift'), skipOffstage: false),
      findsNothing,
    );
  });
}
