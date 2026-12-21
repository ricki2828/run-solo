import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/theme/theme.dart';
import 'package:run_solo/widgets/two_tone_line.dart';

void main() {
  const quiet = Color(0xFF6B7080);

  Future<List<(String, Color?)>> spans(WidgetTester tester, String line) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: runSoloTheme(brightness: Brightness.light),
        home: Scaffold(body: TwoToneLine(line)),
      ),
    );
    final root = tester.widget<Text>(find.byType(Text)).textSpan! as TextSpan;
    return [
      for (final s in root.children!.cast<TextSpan>())
        (s.text!, s.style?.color),
    ];
  }

  testWidgets('labels are quiet, the facts are not', (tester) async {
    final out = await spans(
      tester,
      'This week: 1 of 2 done · Next: Easy run today',
    );
    expect(out.map((s) => s.$1).join(), contains('1 of 2 done'));
    expect(
      [
        for (final s in out)
          if (s.$2 == quiet) s.$1,
      ],
      ['This week: ', ' · Next: '],
    );
  });

  testWidgets('a line with no labels is all one tone', (tester) async {
    final out = await spans(
      tester,
      'Your 4 weeks are done: 11 of 12 sessions.',
    );
    expect(out.where((s) => s.$2 == quiet), isEmpty);
  });
}
