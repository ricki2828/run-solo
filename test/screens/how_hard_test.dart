import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/widgets/how_hard_card.dart';

import '../helpers.dart';
import '../run_fixtures.dart';

/// The "how hard" panel beside a test or a hard effort.
void main() {
  final d1 = DateTime.utc(2026, 9, 24, 6);
  final test4 = cooperTestFile(n: 1, start: d1);

  Future<void> open(WidgetTester tester, AppSettings settings) async {
    await pumpApp(
      tester,
      fakeServices(files: [test4], settings: settings),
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
}
