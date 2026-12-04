import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/app/routes.dart';
import 'package:run_solo/state/settings.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/theme.dart';

import '../helpers.dart';

/// Sheets opened from Start take Start's Ledger theme: they must open from a
/// context inside its wrap, not the State's own.
void main() {
  testWidgets('the intervals sheet opened from Start is on Ledger', (
    tester,
  ) async {
    await pumpApp(
      tester,
      fakeServices(settings: const AppSettings(onboardingDone: true)),
      pushRoute: Routes.start,
    );
    await pumpTimes(tester, 4);
    await tapVisible(tester, find.text('INTERVALS'));
    await pumpTimes(tester, 4);
    await tester.pump(const Duration(milliseconds: 400));
    // Build your own is at the foot of a lazy list, so look at the header.
    final sheet = tester.element(find.text('POPULAR'));
    expect(onLedger(Theme.of(sheet).extension<RunSoloTokens>()!), isTrue);
  });
}
