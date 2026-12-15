import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:run_solo/widgets/roll_text.dart';

/// A live number (the heart rate) rolls short and small, never stacks.
void main() {
  const style = TextStyle(fontSize: 40);
  late ValueNotifier<String> text;

  Future<void> show(WidgetTester t, {bool still = false}) async {
    text = ValueNotifier('150');
    await t.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: still),
          child: ValueListenableBuilder<String>(
            valueListenable: text,
            builder: (_, v, _) => Center(
              child: RollText(v, textKey: const Key('n'), style: style),
            ),
          ),
        ),
      ),
    );
  }

  double dy(WidgetTester t) =>
      t.getTopLeft(find.byKey(const Key('roll.new'))).dy;

  testWidgets('first show does not roll', (t) async {
    await show(t);
    expect(t.widget<Text>(find.byKey(const Key('n'))).data, '150');
    expect(
      find
          .byType(CustomPaint)
          .evaluate()
          .where(
            (e) =>
                e.widget is CustomPaint &&
                (e.widget as CustomPaint).painter != null,
          ),
      isEmpty,
    );
  });

  testWidgets('a change slides the new number in a third of a font, 200 ms', (
    t,
  ) async {
    await show(t);
    final rest = dy(t);
    text.value = '151';
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    final off = dy(t) - rest;
    expect(off, greaterThan(1), reason: 'more: enters from below');
    expect(off, lessThan(40 * RollText.shift + 0.01), reason: 'never a tumble');
    await t.pump(const Duration(milliseconds: 200));
    expect(dy(t), rest);
    expect(t.widget<Text>(find.byKey(const Key('n'))).data, '151');
  });

  testWidgets('rate guard: a change inside minGap just updates', (t) async {
    await show(t);
    text.value = '151';
    await t.pump();
    await t.pump(const Duration(milliseconds: 300)); // roll over
    final rest = dy(t);
    text.value = '152'; // 300 ms after the last roll began
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    expect(dy(t), rest, reason: 'no second roll');
    expect(t.widget<Text>(find.byKey(const Key('n'))).data, '152');
    await t.pump(const Duration(milliseconds: 1600));
    text.value = '151';
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    expect(dy(t) - rest, lessThan(-1), reason: 'less: enters from above');
    await t.pumpAndSettle();
  });

  testWidgets('reduced motion shows the final number at once', (t) async {
    await show(t, still: true);
    final rest = dy(t);
    text.value = '151';
    await t.pump();
    await t.pump(const Duration(milliseconds: 20));
    expect(dy(t), rest);
    expect(t.widget<Text>(find.byKey(const Key('n'))).data, '151');
  });

  test('direction', () {
    expect(RollText.directionOf('150', '151'), 1);
    expect(RollText.directionOf('151', '150'), -1);
    expect(RollText.directionOf('--', '150'), 1);
  });
}
