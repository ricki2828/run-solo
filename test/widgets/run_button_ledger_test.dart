import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/lanes.dart';
import 'package:run_solo/theme/ledger_tokens.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/chrome.dart';

/// Secondary and tertiary buttons: filled with no outline on Ledger pages,
/// outlined everywhere else (the live run screens keep full colour).
void main() {
  Future<ButtonStyle> styleOf(
    WidgetTester tester,
    Widget button, {
    required bool ledger,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: runSoloTheme(),
        home: Builder(
          builder: (context) => Theme(
            data: ledger ? ledgerTheme(Theme.of(context)) : Theme.of(context),
            child: Scaffold(body: Center(child: button)),
          ),
        ),
      ),
    );
    return tester.widget<OutlinedButton>(find.byType(OutlinedButton)).style!;
  }

  for (final (name, button) in [
    ('secondary', RunButton.secondary(label: 'Details', onPressed: () {})),
    ('tertiary', RunButton.tertiary(label: 'Delete', onPressed: () {})),
  ]) {
    testWidgets('$name is filled on Ledger, outlined off it', (tester) async {
      final on = await styleOf(tester, button, ledger: true);
      expect(on.side!.resolve({}), BorderSide.none);
      expect(on.backgroundColor!.resolve({}), Ledger.card2);
      final off = await styleOf(tester, button, ledger: false);
      expect(off.side!.resolve({})!.width, 2);
    });
  }

  testWidgets('a disabled label on Ledger reads at 4.5:1 or better', (
    tester,
  ) async {
    final s = await styleOf(
      tester,
      const RunButton.secondary(label: 'Details', onPressed: null),
      ledger: true,
    );
    final ink = s.foregroundColor!.resolve({WidgetState.disabled})!;
    expect(ink, isNot(Ledger.text));
    for (final ground in [Ledger.card, Ledger.card2]) {
      expect(contrastRatio(ink, ground), greaterThanOrEqualTo(4.5));
    }
  });

  testWidgets('a disabled secondary on Ledger drops its fill', (tester) async {
    final s = await styleOf(
      tester,
      const RunButton.secondary(label: 'Details', onPressed: null),
      ledger: true,
    );
    expect(s.backgroundColor!.resolve({WidgetState.disabled}), Ledger.card);
  });

  test(
    'onLedger is false for plain light and dark, true under ledgerTheme',
    () {
      expect(onLedger(RunSoloTokens.light), isFalse);
      expect(onLedger(RunSoloTokens.dark), isFalse);
      final t = ledgerTheme(runSoloTheme()).extension<RunSoloTokens>()!;
      expect(onLedger(t), isTrue);
    },
  );
}
