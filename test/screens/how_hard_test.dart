import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/app/services.dart';
import 'package:run_solo/platform/gateway.dart';
import 'package:run_solo/platform/health_gateway.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/widgets/how_hard_card.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The "how hard" panel beside a test or a hard effort.
void main() {
  final d1 = DateTime.utc(2026, 9, 24, 6);
  final test4 = cooperTestFile(n: 1, start: d1);

  Future<void> open(
    WidgetTester tester,
    AppSettings settings, {
    FakeHealthGateway? health,
  }) async {
    await pumpApp(
      tester,
      fakeServices(files: [test4], settings: settings, health: health),
      pushRoute: Routes.runDetail,
      pushArguments: test4.id,
    );
    await pumpTimes(tester, 8);
  }

  testWidgets('a test shows it, as a share of max without a resting HR', (
    tester,
  ) async {
    await open(
      tester,
      const AppSettings(onboardingDone: true, typedMaxHr: 188),
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(find.textContaining('% of max HR'), findsOneWidget);
    expect(find.textContaining('Add resting HR'), findsOneWidget);
    // 172 of 188 is all Z5: the empty zone is left out.
    expect(find.textContaining('\nZ5 12 min'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(HowHardCard),
        matching: find.textContaining('Z4'),
      ),
      findsNothing,
      reason: 'no "0 s Z4"',
    );
  });

  testWidgets('with a typed resting HR it is a share of reserve', (
    tester,
  ) async {
    await open(
      tester,
      const AppSettings(onboardingDone: true, typedMaxHr: 188, restingHr: 50),
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(find.textContaining('% of heart rate reserve'), findsOneWidget);
  });

  FakeHealthGateway store([int days = 5]) => FakeHealthGateway()
    ..resting = [
      for (var back = 1; back <= days; back++)
        HealthRestingSample(
          epochMs: d1.subtract(Duration(days: back)).millisecondsSinceEpoch,
          bpm: 52,
        ),
    ];

  testWidgets('two days and nothing typed: said, and % of max is shown', (
    tester,
  ) async {
    await open(
      tester,
      const AppSettings(
        onboardingDone: true,
        typedMaxHr: 188,
        restingFromStore: true,
      ),
      health: store(2)..restingGranted = true,
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(find.textContaining('% of max HR'), findsOneWidget);
    expect(find.textContaining('heart rate reserve'), findsNothing);
    expect(
      find.textContaining(
        'Health Connect: only 2 days of resting HR. Add resting HR',
      ),
      findsOneWidget,
    );
  });

  testWidgets('two days in Health Connect: said, and the typed one is used', (
    tester,
  ) async {
    await open(
      tester,
      const AppSettings(
        onboardingDone: true,
        typedMaxHr: 188,
        restingHr: 60,
        restingFromStore: true,
      ),
      health: store(2)..restingGranted = true,
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(
      find.textContaining(
        'Health Connect: only 2 days of resting HR. Resting HR 60, typed',
      ),
      findsOneWidget,
    );
  });

  testWidgets('Health Connect is offered, then wins over the typed one', (
    tester,
  ) async {
    await open(
      tester,
      const AppSettings(onboardingDone: true, typedMaxHr: 188, restingHr: 60),
      health: store(),
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(find.textContaining('typed in Settings'), findsOneWidget);
    final button = find.byKey(const ValueKey('how-hard-health'));
    await tester.ensureVisible(button);
    await tester.pump();
    await tester.tap(button);
    await pumpTimes(tester, 8);
    expect(
      find.textContaining('Resting HR 52: Health Connect median, 5 days, '),
      findsOneWidget,
    );
    expect(button, findsNothing);
    final saved = AppServices.of(tester.element(find.byType(HowHardCard)))
        .settings
        .settings;
    expect(saved.restingFromStore, isTrue);
    expect(saved.restingHr, 60, reason: 'the typed one is not overwritten');
  });

  testWidgets('granted in Health Connect, never tapped here: no read', (
    tester,
  ) async {
    final health = store()..restingGranted = true;
    await open(
      tester,
      const AppSettings(onboardingDone: true, typedMaxHr: 188),
      health: health,
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(health.restingReads, 0);
    expect(find.textContaining('% of max HR'), findsOneWidget);
    expect(find.byKey(const ValueKey('how-hard-health')), findsOneWidget);
  });

  testWidgets('allowed but empty falls back to % of max, no button', (
    tester,
  ) async {
    await open(
      tester,
      const AppSettings(
        onboardingDone: true,
        typedMaxHr: 188,
        restingFromStore: true,
      ),
      health: FakeHealthGateway()..restingGranted = true,
    );
    await tester.scrollUntilVisible(find.byType(HowHardCard), 200);
    expect(find.textContaining('% of max HR'), findsOneWidget);
    expect(
      find.textContaining(
        'Health Connect: no resting HR in the 28 days. Add resting HR',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('how-hard-health')), findsNothing);
  });
}
