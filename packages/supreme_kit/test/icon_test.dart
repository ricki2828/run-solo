import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/src/icon.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';

/// The icon widgets with a pumped clock: start, middle, end, and still.
void main() {
  SupremeIconPainter painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(SupremeIcon),
          matching: find.byType(CustomPaint),
        ),
      )
      .map((p) => p.painter)
      .whereType<SupremeIconPainter>()
      .single;

  const ms = Duration(milliseconds: 1);

  testWidgets('draw-on plays once and is then idle', (tester) async {
    Widget icon(Color color) =>
        host(SupremeIconDraw(SupremeIcons.check, color: color));
    await tester.pumpWidget(icon(ink));
    expect(painter(tester).progress, 0);
    await tester.pump(ms * 190);
    expect(painter(tester).progress, closeTo(0.5, 0.01));
    await tester.pump(ms * 190);
    expect(painter(tester).progress, 1);
    await tester.pump(ms);
    expect(tester.hasRunningAnimations, isFalse);
    // A rebuild is not a second entrance.
    await tester.pumpWidget(icon(runBlue));
    expect(painter(tester).progress, 1);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a delayed draw-on waits, then draws', (tester) async {
    await tester.pumpWidget(
      host(
        const SupremeIconDraw(
          SupremeIcons.check,
          delay: Duration(milliseconds: 200),
        ),
      ),
    );
    await tester.pump(ms * 200);
    expect(painter(tester).progress, 0);
    await tester.pump(ms * 100);
    expect(painter(tester).progress, greaterThan(0));
    await tester.pumpAndSettle();
    expect(painter(tester).progress, 1);
  });

  testWidgets('reduced motion shows the last frame first', (tester) async {
    await tester.pumpWidget(
      host(const SupremeIconDraw(SupremeIcons.check), still: true),
    );
    expect(painter(tester).progress, 1);
    expect(tester.hasRunningAnimations, isFalse);
  });

  Widget lap(bool on, {bool still = false}) => host(
    SupremeIconLap(SupremeIcons.home, on: on, color: ink, accent: runBlue),
    still: still,
  );

  testWidgets('a select runs one lap and stays on', (tester) async {
    await tester.pumpWidget(lap(false));
    expect(painter(tester).on, isFalse);
    await tester.pumpWidget(lap(true));
    expect(painter(tester).lap, 0);
    await tester.pump(ms * 310);
    expect(painter(tester).lap, closeTo(0.5, 0.01));
    await tester.pumpAndSettle();
    expect((painter(tester).on, painter(tester).lap), (true, 1));
    // Turning off is a cut, not a second lap.
    await tester.pumpWidget(lap(false));
    expect((painter(tester).on, painter(tester).lap), (false, 1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('a lap with reduced motion is only the colour', (tester) async {
    await tester.pumpWidget(lap(false, still: true));
    await tester.pumpWidget(lap(true, still: true));
    expect((painter(tester).on, painter(tester).lap), (true, 1));
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('found selected: no lap', (tester) async {
    await tester.pumpWidget(lap(true));
    expect(painter(tester).lap, 1);
    expect(tester.hasRunningAnimations, isFalse);
  });

  testWidgets('silent unless it is given words', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        const Column(
          children: [
            SupremeIcon(SupremeIcons.rest),
            SupremeIcon(SupremeIcons.pr, semanticLabel: 'Best'),
          ],
        ),
      ),
    );
    expect(find.bySemanticsLabel('Best'), findsOneWidget);
    expect(
      tester.getSemantics(find.bySemanticsLabel('Best')),
      isSemantics(label: 'Best', isImage: true),
    );
    handle.dispose();
  });

  testWidgets('sizes: square icons, and a spot as wide as its box', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        const Align(
          alignment: Alignment.topLeft,
          child: Column(
            children: [
              SupremeIcon(SupremeIcons.run, size: 32),
              SupremeIcon(SupremeIcons.spot, size: 104),
            ],
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byType(SupremeIcon).first),
      const Size.square(32),
    );
    expect(tester.getSize(find.byType(SupremeIcon).last), const Size(172, 104));
  });

  test('shouldRepaint: only when the drawing differs', () {
    SupremeIconPainter p({Color color = ink, double progress = 1}) =>
        SupremeIconPainter(
          icon: SupremeIcons.run,
          color: color,
          accent: runBlue,
          on: false,
          progress: progress,
          lap: 1,
          timing: const LaneDraw(),
          zoneColors: const [],
        );
    expect(p().shouldRepaint(p()), isFalse);
    expect(p(color: runBlue).shouldRepaint(p()), isTrue);
    expect(p(progress: 0.5).shouldRepaint(p()), isTrue);
  });

  test('the phone sink is the default and silent does nothing', () {
    expect(SupremeHaptics.sink, equals(SupremeHaptics.phone));
    final calls = recordHaptics();
    SupremeHaptics.tick();
    SupremeHaptics.done();
    SupremeHaptics.boundary();
    SupremeHaptics.countdown();
    SupremeHaptics.warning();
    expect(calls, SupremeHaptic.values);
    SupremeHaptics.sink = SupremeHaptics.silent;
    SupremeHaptics.warning();
    expect(calls, hasLength(5));
  });
}
