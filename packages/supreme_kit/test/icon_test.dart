import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/src/icon.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';

/// The icon widgets with a pumped clock: start, middle, end, and still.
void main() {
  LaneIconPainter painter(WidgetTester tester) => tester
      .widgetList<CustomPaint>(
        find.descendant(
          of: find.byType(LaneIcon),
          matching: find.byType(CustomPaint),
        ),
      )
      .map((p) => p.painter)
      .whereType<LaneIconPainter>()
      .single;

  const ms = Duration(milliseconds: 1);

  testWidgets('draw-on plays once and is then idle', (tester) async {
    Widget icon(Color color) =>
        host(LaneIconDraw(LaneIcons.check, color: color));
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
        const LaneIconDraw(LaneIcons.check, delay: Duration(milliseconds: 200)),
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
      host(const LaneIconDraw(LaneIcons.check), still: true),
    );
    expect(painter(tester).progress, 1);
    expect(tester.hasRunningAnimations, isFalse);
  });

  Widget lap(bool on, {bool still = false}) => host(
    LaneIconLap(LaneIcons.home, on: on, color: ink, accent: runBlue),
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
            LaneIcon(LaneIcons.rest),
            LaneIcon(LaneIcons.pr, semanticLabel: 'Best'),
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
              LaneIcon(LaneIcons.run, size: 32),
              LaneIcon(LaneIcons.spot, size: 104),
            ],
          ),
        ),
      ),
    );
    expect(tester.getSize(find.byType(LaneIcon).first), const Size.square(32));
    expect(tester.getSize(find.byType(LaneIcon).last), const Size(172, 104));
  });

  testWidgets('a drop-in for Icon: the icon theme sizes and colours it', (
    tester,
  ) async {
    Widget themed(Widget icon) => host(
      IconTheme(
        data: const IconThemeData(size: 20, color: runBlue, opacity: 0.5),
        child: Center(child: icon),
      ),
    );
    await tester.pumpWidget(themed(const LaneIcon(LaneIcons.rest)));
    expect(tester.getSize(find.byType(LaneIcon)), const Size.square(20));
    expect(painter(tester).color.a, closeTo(0.5, 0.01));
    expect(painter(tester).color.withValues(alpha: 1), runBlue);
    // Forced larger, the drawing keeps its size, as Icon's does.
    await tester.pumpWidget(
      themed(
        const SizedBox.square(dimension: 48, child: LaneIcon(LaneIcons.rest)),
      ),
    );
    final art = find.descendant(
      of: find.byType(LaneIcon),
      matching: find.byType(CustomPaint),
    );
    expect(tester.getSize(art), const Size.square(20));
  });

  testWidgets('a sign takes its large form at 48, unless told', (tester) async {
    Future<LaneIconData> drawn(double size, LaneIconForm form) async {
      await tester.pumpWidget(
        host(LaneIcon(LaneIcons.close, size: size, form: form)),
      );
      return painter(tester).icon;
    }

    const close = LaneIcons.close;
    expect(close.large, isNotNull);
    expect(await drawn(47, LaneIconForm.auto), same(close));
    expect(await drawn(48, LaneIconForm.auto), same(close.large));
    expect(await drawn(48, LaneIconForm.plain), same(close));
    expect(await drawn(16, LaneIconForm.large), same(close.large));
    expect(LaneIcons.run.at(96), same(LaneIcons.run));
    expect(LaneIcons.pause.at(96), same(LaneIcons.pause));
  });

  testWidgets('solid signs: filled, in the theme colour, faded in', (
    tester,
  ) async {
    const solids = [
      LaneIcons.pauseSolid,
      LaneIcons.stopSolid,
      LaneIcons.playSolid,
      LaneIcons.heartSolid,
      LaneIcons.muteSolid,
      LaneIcons.skipSolid,
    ];
    final art = find.descendant(
      of: find.byType(LaneIcon),
      matching: find.byType(CustomPaint),
    );
    for (final icon in solids) {
      await tester.pumpWidget(
        host(
          IconTheme(
            data: const IconThemeData(size: 24, color: runBlue),
            child: Center(child: LaneIcon(icon)),
          ),
        ),
      );
      expect(
        tester.renderObject(art),
        paints..path(color: runBlue, style: PaintingStyle.fill),
        reason: icon.name,
      );
      await tester.pumpWidget(
        host(Center(child: LaneIcon(icon, color: ink, progress: 0.5))),
      );
      expect(painter(tester).progress, 0.5);
      expect(tester.renderObject(art), isNot(paints..path(color: ink)));
    }
  });

  testWidgets('stroke: a control\'s sign is heavier, the rest their own', (
    tester,
  ) async {
    final art = find.descendant(
      of: find.byType(LaneIcon),
      matching: find.byType(CustomPaint),
    );
    await tester.pumpWidget(
      host(const LaneIcon(LaneIcons.plus, stroke: LaneIcon.bold)),
    );
    expect(tester.renderObject(art), paints..path(strokeWidth: LaneIcon.bold));
    await tester.pumpWidget(host(const LaneIcon(LaneIcons.plus)));
    expect(painter(tester).stroke, isNull);
    expect(
      tester.renderObject(art),
      isNot(paints..path(strokeWidth: LaneIcon.bold)),
    );
  });

  test('on: the inner lane, or all of a one-lane sign', () {
    List<bool> live(LaneIconData icon) => [
      for (final part in icon.parts) icon.isLive(part),
    ];
    expect(live(LaneIcons.check), [false, true]);
    expect(live(LaneIcons.minus), everyElement(isTrue));
    expect(live(LaneIcons.close), everyElement(isTrue));
    expect(live(LaneIcons.close.large!), containsAll([true, false]));
  });

  test('shouldRepaint: only when the drawing differs', () {
    LaneIconPainter p({
      Color color = ink,
      double progress = 1,
      double? stroke,
    }) => LaneIconPainter(
      icon: LaneIcons.run,
      color: color,
      accent: runBlue,
      on: false,
      progress: progress,
      lap: 1,
      timing: const LaneDraw(),
      zoneColors: const [],
      stroke: stroke,
    );
    expect(p().shouldRepaint(p()), isFalse);
    expect(p(color: runBlue).shouldRepaint(p()), isTrue);
    expect(p(progress: 0.5).shouldRepaint(p()), isTrue);
    expect(p(stroke: 2.5).shouldRepaint(p()), isTrue);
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
