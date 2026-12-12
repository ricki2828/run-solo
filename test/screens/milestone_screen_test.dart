import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/screens/milestone_screen.dart';
import 'package:run_solo/share/share_card.dart';
import 'package:run_solo/widgets/home_motion/last_run_card.dart'
    show LastRunMilestone;
import 'package:supreme_visuals/supreme_visuals.dart' show kMotionKitPlays;

import '../helpers.dart';

const km1000 = LastRunMilestone(
  value: 1000,
  from: 994,
  unit: 'KM',
  line: 'A thousand kilometres.',
);

Finder wheels() => find.byWidgetPredicate((w) {
  final k = w.key;
  return k is ValueKey<String> && k.value.startsWith('odometer-wheel');
});

double opacityOf(WidgetTester tester, String key) => tester
    .widget<Opacity>(
      find
          .ancestor(
            of: find.byKey(ValueKey(key)),
            matching: find.byType(Opacity),
          )
          .first,
    )
    .opacity;

void main() {
  tearDown(() => kMotionKitPlays = false);

  Future<void> open(
    WidgetTester tester, {
    LastRunMilestone m = km1000,
    void Function(MomentCardData)? onShare,
  }) async {
    await pumpApp(
      tester,
      fakeServices(),
      home: MilestoneScreen(
        milestone: m,
        ranOn: DateTime(2026, 12, 5, 7),
        onShare: onShare,
      ),
    );
    await tester.pump();
  }

  test('thousands are grouped with commas', () {
    expect(groupThousands(0), '0');
    expect(groupThousands(100), '100');
    expect(groupThousands(1000), '1,000');
    expect(groupThousands(12345), '12,345');
    expect(groupThousands(1000000), '1,000,000');
  });

  test('the date reads like the history rows', () {
    expect(milestoneDate(DateTime(2026, 12, 5)), 'SAT 5 DEC');
  });

  testWidgets('the number, its unit, its line and the real date', (
    tester,
  ) async {
    await open(tester);
    expect(find.text('1,000'), findsOneWidget);
    expect(find.text('KM'), findsOneWidget);
    expect(find.text('A thousand kilometres.'), findsOneWidget);
    expect(find.text('LIFETIME · PASSED ON SAT 5 DEC'), findsOneWidget);
    expect(find.byKey(const ValueKey('milestone-new')), findsOneWidget);
  });

  testWidgets('a run count says reached, not passed', (tester) async {
    await open(
      tester,
      m: const LastRunMilestone(
        value: 10,
        from: 9,
        unit: 'RUNS',
        line: 'Double digits.',
      ),
    );
    expect(find.text('10'), findsOneWidget);
    expect(find.text('LIFETIME · REACHED ON SAT 5 DEC'), findsOneWidget);
  });

  testWidgets('share hands over the mark and its line', (tester) async {
    MomentCardData? card;
    await open(tester, onShare: (c) => card = c);
    await tester.tap(find.byKey(const ValueKey('milestone-share')));
    await tester.pump();
    expect(card!.big, '1,000 KM');
    expect(card!.detail, 'A thousand kilometres.');
  });

  testWidgets('the move plays: dark beat first, the rest lands last', (
    tester,
  ) async {
    kMotionKitPlays = true;
    await open(tester);
    // Early: the line and the NEW tag are not up yet.
    expect(opacityOf(tester, 'milestone-line'), 0);
    await tester.pump(const Duration(milliseconds: 600));
    expect(wheels(), findsWidgets);
    await tester.pump(const Duration(milliseconds: 1500));
    expect(opacityOf(tester, 'milestone-line'), 1);
    expect(wheels(), findsNothing);
    expect(find.text('1,000'), findsOneWidget);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('reduced motion: the resting frame on the first pump', (
    tester,
  ) async {
    kMotionKitPlays = true;
    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await open(tester);
    expect(wheels(), findsNothing);
    expect(find.text('1,000'), findsOneWidget);
    expect(opacityOf(tester, 'milestone-line'), 1);
    expect(tester.hasRunningAnimations, isFalse);
  });
}
