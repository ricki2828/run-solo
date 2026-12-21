import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/supreme.dart';
import 'package:run_solo/theme/theme.dart';

import '../helpers.dart';

void main() {
  testWidgets('the app theme is Supreme, so pushed screens inherit it', (
    tester,
  ) async {
    await pumpApp(tester, fakeServices());
    final theme = tester.widget<MaterialApp>(find.byType(MaterialApp)).theme!;

    expect(theme.extension<SupremeTheme>(), isNotNull);
    expect(theme.scaffoldBackgroundColor, const Color(0xFFF6F6F2));
    expect(theme.appBarTheme.backgroundColor, const Color(0xFFF6F6F2));
    final card = theme.cardTheme.shape! as RoundedRectangleBorder;
    expect(card.side.color, const Color(0xFFE2DFD6));
    expect(card.borderRadius, BorderRadius.circular(20));
    expect(
      theme.filledButtonTheme.style!.backgroundColor!.resolve({}),
      const Color(0xFF2E6BE6),
    );
    final sheet = theme.bottomSheetTheme.shape! as RoundedRectangleBorder;
    expect(
      sheet.borderRadius,
      const BorderRadius.vertical(top: Radius.circular(28)),
    );
  });

  test('the live record theme stays outside the system', () {
    final dark = runSoloTheme(brightness: Brightness.dark);
    expect(dark.extension<SupremeTheme>(), isNull);
    expect(
      dark.filledButtonTheme.style!.backgroundColor!.resolve({}),
      isNot(const Color(0xFF2E6BE6)),
    );
  });
}
