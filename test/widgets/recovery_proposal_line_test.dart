import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/platform/hs_brief.dart';
import 'package:run_solo/widgets/recovery_proposal_line.dart';

import '../helpers.dart';

HsBrief _brief(Map<Object?, Object?> extra) => parseHsBrief({
  'ok': true,
  'v': 1,
  'as_of': 1766096400,
  'derive_version': 142,
  ...extra,
})!;

void main() {
  test('text: only for low recovery or illness watch', () {
    expect(
      RecoveryProposalLine.textFor(_brief({'recovery_pct': 34})),
      'Recovery is 34%. An easy run suits today.',
    );
    expect(
      RecoveryProposalLine.textFor(_brief({'illness_watch': true})),
      'Illness watch is on. An easy run suits today.',
    );
    expect(RecoveryProposalLine.textFor(_brief({'recovery_pct': 40})), isNull);
    expect(RecoveryProposalLine.textFor(_brief({})), isNull);
    expect(RecoveryProposalLine.textFor(null), isNull);
  });

  Future<void> pump(
    WidgetTester tester,
    HsBrief? b,
    VoidCallback? onEasy, {
    DateTime? at,
  }) => pumpApp(
    tester,
    fakeServices(),
    home: Scaffold(
      body: RecoveryProposalLine(brief: b, onEasy: onEasy, now: at),
    ),
  );

  testWidgets('a proposal changes nothing until the runner taps', (
    tester,
  ) async {
    var taps = 0;
    await pump(tester, _brief({'recovery_pct': 34}), () => taps++);
    await pumpTimes(tester, 2);
    expect(find.byKey(const ValueKey('recovery-proposal')), findsOneWidget);
    expect(taps, 0);
    await tester.tap(find.byKey(const ValueKey('recovery-proposal-easy')));
    expect(taps, 1);
  });

  testWidgets('no button when the pick is already a plain free run', (
    tester,
  ) async {
    await pump(tester, _brief({'recovery_pct': 34}), null);
    await pumpTimes(tester, 2);
    expect(find.byKey(const ValueKey('recovery-proposal')), findsOneWidget);
    expect(find.byKey(const ValueKey('recovery-proposal-easy')), findsNothing);
  });

  testWidgets('nothing for a good recovery or no brief', (tester) async {
    await pump(tester, _brief({'recovery_pct': 80}), () {});
    await pumpTimes(tester, 2);
    expect(find.byKey(const ValueKey('recovery-proposal')), findsNothing);
    await pump(tester, null, () {});
    await pumpTimes(tester, 2);
    expect(find.byKey(const ValueKey('recovery-proposal')), findsNothing);
  });

  testWidgets("yesterday's morning, freshly sent, proposes nothing", (
    tester,
  ) async {
    final at = DateTime.fromMillisecondsSinceEpoch(1766096400 * 1000);
    String day(DateTime d) => d.toIso8601String().substring(0, 10);
    final line = find.byKey(const ValueKey('recovery-proposal'));
    await pump(
      tester,
      _brief({'recovery_pct': 34, 'readiness_day': day(at)}),
      () {},
      at: at,
    );
    await pumpTimes(tester, 2);
    expect(line, findsOneWidget);
    final before = DateTime(at.year, at.month, at.day - 1);
    await pump(
      tester,
      _brief({'recovery_pct': 34, 'readiness_day': day(before)}),
      () {},
      at: at,
    );
    await pumpTimes(tester, 2);
    expect(line, findsNothing);
  });

  testWidgets('a stale brief proposes nothing', (tester) async {
    // as_of 1766096400 is 2025-12-18; 20 h later it is stale.
    await pump(
      tester,
      _brief({'recovery_pct': 34}),
      () {},
      at: DateTime.fromMillisecondsSinceEpoch((1766096400 + 20 * 3600) * 1000),
    );
    await pumpTimes(tester, 2);
    expect(find.byKey(const ValueKey('recovery-proposal')), findsNothing);
  });
}
