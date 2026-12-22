import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:supreme_kit/src/best_moment.dart';
import 'package:supreme_kit/src/icon.dart';
import 'package:supreme_kit/src/zone_wipe.dart';
import 'package:supreme_kit/supreme_kit.dart';

import 'support/kit.dart';

/// The interactive pieces with a pumped clock: what shows at the start,
/// in the middle and at the end, with reduced motion, what buzzes, and what
/// a screen reader hears.
void main() {
  const ms = Duration(milliseconds: 1);

  /// The figure as a reader sees it: the pieces of the number, in order.
  String shown(WidgetTester tester) => tester
      .widgetList<Text>(
        find.descendant(
          of: find.byType(ClickNumber),
          matching: find.byType(Text),
        ),
      )
      .map((t) => t.data)
      .join();

  void idle(WidgetTester tester) =>
      expect(tester.hasRunningAnimations, isFalse, reason: 'still moving');

  group('ClickNumber', () {
    Widget number(String text, {bool still = false}) => host(
      Align(
        alignment: Alignment.topLeft,
        child: ClickNumber(text, style: runLook.displayAt(64)),
      ),
      still: still,
    );

    testWidgets('every frame reads the old value or the new one', (
      tester,
    ) async {
      for (final (from, to) in [('22', '24'), ('9', '10'), ('1:30', '0:03')]) {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(number(from));
        await tester.pumpWidget(number(to));
        expect(shown(tester), from);
        final seen = [from];
        for (var t = 0; t < 600; t += 8) {
          await tester.pump(ms * 8);
          final now = shown(tester);
          if (now != seen.last) seen.add(now);
        }
        expect(seen, [from, to]);
        expect(find.text(to), findsOneWidget);
        idle(tester);
      }
      expect(
        find.descendant(
          of: find.byType(ClickNumber),
          matching: find.byType(Opacity),
        ),
        findsNothing,
      );
    });

    testWidgets('changed again mid-move it still ends on the last value', (
      tester,
    ) async {
      await tester.pumpWidget(number('22'));
      await tester.pumpWidget(number('24'));
      await tester.pump(ms * 100);
      await tester.pumpWidget(number('26'));
      await tester.pumpAndSettle();
      expect(find.text('26'), findsOneWidget);
    });

    testWidgets('reduced motion: the new value at once', (tester) async {
      await tester.pumpWidget(number('22', still: true));
      await tester.pumpWidget(number('24', still: true));
      expect(find.text('24'), findsOneWidget);
      idle(tester);
    });

    testWidgets('read as the new value, whole, while it moves', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(number('22'));
      await tester.pumpWidget(number('24'));
      await tester.pump(ms * 40);
      expect(find.bySemanticsLabel('24'), findsOneWidget);
      await tester.pumpAndSettle();
      handle.dispose();
    });
  });

  group('LanePressable', () {
    Widget button(VoidCallback? onTap, {bool still = false}) => host(
      Column(
        children: [
          LanePressable(
            onTap: onTap,
            color: ink,
            lapColors: const [gymPink, gymAccent],
            child: Text('DONE', style: runLook.displayAt(30, Colors.white)),
          ),
        ],
      ),
      still: still,
    );

    double scale(WidgetTester tester) => tester
        .widgetList<Transform>(
          find.descendant(
            of: find.byType(LanePressable),
            matching: find.byType(Transform),
          ),
        )
        .first
        .transform
        .storage[0];

    bool lapping(WidgetTester tester) => tester
        .widgetList<CustomPaint>(
          find.descendant(
            of: find.byType(LanePressable),
            matching: find.byType(CustomPaint),
          ),
        )
        .any((p) => p.foregroundPainter != null);

    testWidgets('gives, laps once, buzzes once, and is still', (tester) async {
      final haptics = recordHaptics();
      var taps = 0;
      await tester.pumpWidget(button(() => taps++));
      expect(scale(tester), 1);
      expect(lapping(tester), isFalse);
      await tester.tap(find.byType(LanePressable));
      expect(taps, 1);
      expect(haptics, [SupremeHaptic.done]);
      await tester.pump();
      var least = 1.0;
      for (var t = 0; t < 240; t += 16) {
        await tester.pump(ms * 16);
        if (scale(tester) < least) least = scale(tester);
        expect(find.text('DONE'), findsOneWidget);
      }
      expect(least, inInclusiveRange(0.955, 0.985));
      expect(lapping(tester), isTrue);
      await tester.pumpAndSettle();
      expect(scale(tester), 1);
      expect(lapping(tester), isFalse);
      idle(tester);
    });

    testWidgets('reduced motion: it still works and does not move', (
      tester,
    ) async {
      final haptics = recordHaptics();
      var taps = 0;
      await tester.pumpWidget(button(() => taps++, still: true));
      await tester.tap(find.byType(LanePressable));
      await tester.pump();
      expect((taps, haptics.length), (1, 1));
      expect(scale(tester), 1);
      expect(lapping(tester), isFalse);
      idle(tester);
    });

    testWidgets('a button to a screen reader; no action when disabled', (
      tester,
    ) async {
      final handle = tester.ensureSemantics();
      final haptics = recordHaptics();
      await tester.pumpWidget(button(() {}));
      expect(
        tester.getSemantics(find.bySemanticsLabel('DONE')),
        isSemantics(isButton: true, isEnabled: true, hasTapAction: true),
      );
      await tester.pumpWidget(button(null));
      expect(
        tester.getSemantics(find.bySemanticsLabel('DONE')),
        isSemantics(isButton: true, isEnabled: false, hasTapAction: false),
      );
      await tester.tap(find.byType(LanePressable));
      expect(haptics, isEmpty);
      handle.dispose();
    });
  });

  testWidgets('LaneStepper: a tap ticks and the value clicks over', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    final haptics = recordHaptics();
    var kg = 22;
    await tester.pumpWidget(
      host(
        StatefulBuilder(
          builder: (context, set) => LaneStepper(
            value: '$kg',
            unit: 'KG',
            onMinus: kg > 22 ? () => set(() => kg -= 2) : null,
            onPlus: () => set(() => kg += 2),
            look: runLook,
          ),
        ),
      ),
    );
    for (final label in ['Less', 'More']) {
      final size = tester.getSize(find.bySemanticsLabel(label));
      expect(size.shortestSide, greaterThanOrEqualTo(48), reason: label);
    }
    await tester.tap(find.bySemanticsLabel('Less'));
    expect(kg, 22);
    expect(haptics, isEmpty);
    await tester.tap(find.bySemanticsLabel('More'));
    await tester.pump();
    expect(shown(tester), '22');
    await tester.pumpAndSettle();
    expect(find.text('24'), findsOneWidget);
    expect(haptics, [SupremeHaptic.tick]);
    handle.dispose();
  });

  group('SetPip', () {
    Widget pip(SetPipState state, {bool still = false}) => host(
      SetPip(number: 3, state: state, look: gymLook),
      still: still,
    );

    LaneIconPainter check(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<LaneIconPainter>()
        .single;

    Color? fill(WidgetTester tester) {
      final box = tester.widget<DecoratedBox>(
        find.descendant(
          of: find.byType(SetPip),
          matching: find.byType(DecoratedBox),
        ),
      );
      return (box.decoration as BoxDecoration).color;
    }

    testWidgets('number to check in one frame, then one lap', (tester) async {
      await tester.pumpWidget(pip(SetPipState.now));
      expect(find.text('3'), findsOneWidget);
      await tester.pumpWidget(pip(SetPipState.logged));
      expect(find.text('3'), findsNothing);
      expect((check(tester).progress, check(tester).lap), (1, 0));
      await tester.pump(ms * 310);
      expect(check(tester).lap, closeTo(0.5, 0.01));
      expect(check(tester).on, isTrue);
      expect(fill(tester), gymLook.accent);
      await tester.pumpAndSettle();
      // Settled, a logged set is a done one.
      expect((check(tester).on, check(tester).lap), (false, 1));
      expect(fill(tester), gymLook.quietFill);
      await tester.pumpWidget(pip(SetPipState.done));
      expect((check(tester).on, check(tester).lap), (false, 1));
      expect(fill(tester), gymLook.quietFill);
      idle(tester);
    });

    testWidgets('the current set is the only one in the accent', (
      tester,
    ) async {
      for (final state in SetPipState.values) {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(pip(state));
        final now = state == SetPipState.now;
        expect(fill(tester) == gymLook.accent, now, reason: state.name);
      }
      expect(gymLook.accent, isNot(gymLook.quietFill));
    });

    testWidgets('reduced motion, and found logged: settled', (tester) async {
      await tester.pumpWidget(pip(SetPipState.now, still: true));
      await tester.pumpWidget(pip(SetPipState.logged, still: true));
      expect(check(tester).lap, 1);
      idle(tester);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(pip(SetPipState.logged));
      expect(check(tester).lap, 1);
      idle(tester);
    });

    testWidgets('says which set and where it is', (tester) async {
      final handle = tester.ensureSemantics();
      await tester.pumpWidget(pip(SetPipState.now));
      expect(find.bySemanticsLabel('Set 3, current'), findsOneWidget);
      await tester.pumpWidget(pip(SetPipState.done));
      expect(find.bySemanticsLabel('Set 3, done'), findsOneWidget);
      handle.dispose();
    });
  });

  group('SetPip slim', () {
    Widget pip(SetPipState state, {bool still = false}) => host(
      Align(
        alignment: Alignment.topLeft,
        child: SetPip(number: 3, state: state, slim: true, look: gymLook),
      ),
      still: still,
    );
    SlimPipPainter bar(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<SlimPipPainter>()
        .single;
    double lap(WidgetTester tester) => bar(tester).lap;

    testWidgets('10 high in every state, one lap when logged', (tester) async {
      for (final state in SetPipState.values) {
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(pip(state));
        expect(tester.getSize(find.byType(SetPip)).height, SetPip.slimHeight);
        expect(lap(tester), 1);
        idle(tester);
      }
      await tester.pumpWidget(pip(SetPipState.now));
      await tester.pumpWidget(pip(SetPipState.logged));
      expect(lap(tester), 0);
      await tester.pump(ms * 310);
      expect(lap(tester), closeTo(0.5, 0.01));
      expect(bar(tester).settle, 0);
      await tester.pumpAndSettle();
      expect((lap(tester), bar(tester).settle), (1, 1));
    });

    testWidgets('reduced motion: settled', (tester) async {
      await tester.pumpWidget(pip(SetPipState.now, still: true));
      await tester.pumpWidget(pip(SetPipState.logged, still: true));
      expect(lap(tester), 1);
      idle(tester);
    });
  });

  group('RestClock', () {
    Widget clock(int seconds, {bool over = false, bool still = false}) => host(
      RestClock(
        remaining: Duration(seconds: seconds),
        total: const Duration(seconds: 90),
        text: '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}',
        over: over,
        look: gymLook,
      ),
      still: still,
    );

    double level(WidgetTester tester) =>
        tester.widgetList<LanePair>(find.byType(LanePair)).last.level;

    testWidgets('the lanes glide to each second, then hold', (tester) async {
      recordHaptics();
      await tester.pumpWidget(clock(90));
      expect(level(tester), 1);
      await tester.pumpAndSettle();
      await tester.pumpWidget(clock(89));
      await tester.pump(ms * 500);
      expect(level(tester), closeTo(89.5 / 90, 1e-3));
      await tester.pump(ms * 500);
      expect(level(tester), closeTo(89 / 90, 1e-6));
      expect(shown(tester), '1:29');
      await tester.pump(ms);
      idle(tester);
      // A skip lands with its number, inside a quarter of a second.
      await tester.pumpWidget(clock(30));
      await tester.pump(ms * 80);
      expect(level(tester), closeTo(89 / 90, 1e-3));
      await tester.pump(ms * 160);
      expect(level(tester), closeTo(30 / 90, 1e-6));
      await tester.pumpAndSettle();
    });

    testWidgets('three ticks, then one heavy buzz at over', (tester) async {
      final haptics = recordHaptics();
      await tester.pumpWidget(clock(5));
      for (final s in [4, 3, 3, 2, 1, 0]) {
        await tester.pumpWidget(clock(s));
        await tester.pump(ms * 1000);
      }
      expect(haptics, List.filled(3, SupremeHaptic.countdown));
      await tester.pumpWidget(clock(0, over: true));
      expect(find.text('NEXT SET'), findsOneWidget);
      expect(find.text('REST'), findsNothing);
      expect(level(tester), 0);
      await tester.pumpWidget(clock(0, over: true));
      await tester.pumpAndSettle();
      expect(level(tester), 1);
      expect(haptics.skip(3), [SupremeHaptic.boundary]);
      idle(tester);
    });

    testWidgets('its icon draws on at the start and is never blank again', (
      tester,
    ) async {
      recordHaptics();
      double drawn() => tester.widget<LaneIcon>(find.byType(LaneIcon)).progress;
      await tester.pumpWidget(clock(90));
      expect(drawn(), 0);
      await tester.pumpAndSettle();
      expect(drawn(), 1);
      await tester.pumpWidget(clock(89));
      expect(drawn(), 1);

      // Opened again part-way: whole at once, and through every tick.
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(clock(4));
      expect(drawn(), 1);
      idle(tester);
      for (final s in [3, 2, 1]) {
        await tester.pumpWidget(clock(s));
        for (var i = 0; i < 10; i++) {
          expect(drawn(), 1, reason: '$s');
          await tester.pump(ms * 100);
        }
      }
      await tester.pumpWidget(clock(0, over: true));
      expect(drawn(), 0);
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(clock(0, over: true));
      expect((drawn(), level(tester)), (1, 1));
      idle(tester);
    });

    testWidgets('time added back does not count down', (tester) async {
      final haptics = recordHaptics();
      await tester.pumpWidget(clock(1));
      await tester.pumpWidget(clock(3));
      await tester.pumpAndSettle();
      expect(haptics, isEmpty);
    });

    testWidgets('reduced motion steps with the clock', (tester) async {
      recordHaptics();
      await tester.pumpWidget(clock(90, still: true));
      await tester.pumpWidget(clock(89, still: true));
      expect(level(tester), closeTo(89 / 90, 1e-6));
      expect(find.text('1:29'), findsOneWidget);
      idle(tester);
      await tester.pumpWidget(clock(0, over: true, still: true));
      expect(level(tester), 1);
      idle(tester);
    });

    testWidgets('read as one line; over speaks up', (tester) async {
      final handle = tester.ensureSemantics();
      recordHaptics();
      await tester.pumpWidget(clock(90, still: true));
      expect(find.bySemanticsLabel('REST, 1:30'), findsOneWidget);
      await tester.pumpWidget(clock(0, over: true, still: true));
      expect(
        tester.getSemantics(find.bySemanticsLabel('GO, NEXT SET')),
        isSemantics(isLiveRegion: true),
      );
      handle.dispose();
    });
  });

  group('LaneTabBar', () {
    const tabs = [
      LaneTab(LaneIcons.home, 'Home'),
      LaneTab(LaneIcons.history, 'History'),
      LaneTab(LaneIcons.progress, 'Progress'),
      LaneTab(LaneIcons.settings, 'Settings'),
    ];
    Widget bar(ValueChanged<int> onSelect, {bool still = false}) {
      var index = 0;
      return host(
        StatefulBuilder(
          builder: (context, set) => LaneTabBar(
            tabs: tabs,
            index: index,
            onSelect: (i) {
              set(() => index = i);
              onSelect(i);
            },
            look: runLook,
          ),
        ),
        still: still,
      );
    }

    List<LaneIcon> icons(WidgetTester tester) =>
        tester.widgetList<LaneIcon>(find.byType(LaneIcon)).toList();

    testWidgets('a select laps the new tab only', (tester) async {
      final handle = tester.ensureSemantics();
      final haptics = recordHaptics();
      final picked = <int>[];
      await tester.pumpWidget(bar(picked.add));
      expect(
        [for (final i in icons(tester)) i.on],
        [true, false, false, false],
      );
      expect(icons(tester).first.lap, 1);
      await tester.tap(find.text('Progress'));
      await tester.pump();
      await tester.pump(ms * 310);
      expect(
        [for (final i in icons(tester)) i.on],
        [false, false, true, false],
      );
      expect(icons(tester)[2].lap, closeTo(0.5, 0.01));
      await tester.pumpAndSettle();
      expect(icons(tester)[2].lap, 1);
      expect(
        tester.getSemantics(find.bySemanticsLabel('Progress')),
        isSemantics(isButton: true, isSelected: true, hasTapAction: true),
      );
      // The selected tab again: the host hears it, the hand does not.
      await tester.tap(find.text('Progress'));
      await tester.pump();
      idle(tester);
      expect(picked, [2, 2]);
      expect(haptics, [SupremeHaptic.tick]);
      for (final t in tabs) {
        final size = tester.getSize(find.bySemanticsLabel(t.label));
        expect(size.shortestSide, greaterThanOrEqualTo(48), reason: t.label);
      }
      handle.dispose();
    });

    testWidgets('reduced motion: the colour only', (tester) async {
      recordHaptics();
      await tester.pumpWidget(bar((_) {}, still: true));
      await tester.tap(find.text('History'));
      await tester.pump();
      expect((icons(tester)[1].on, icons(tester)[1].lap), (true, 1));
      idle(tester);
    });
  });

  testWidgets('LaneToggle: the whole row flips it', (tester) async {
    final handle = tester.ensureSemantics();
    final haptics = recordHaptics();
    for (final still in [false, true]) {
      var on = false;
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(
        host(
          StatefulBuilder(
            builder: (context, set) => LaneToggle(
              label: 'Voice cues',
              value: on,
              onChanged: (v) => set(() => on = v),
              look: runLook,
            ),
          ),
          still: still,
        ),
      );
      final row = find.bySemanticsLabel('Voice cues');
      expect(tester.getSize(row).height, greaterThanOrEqualTo(48));
      expect(tester.getSemantics(row), isSemantics(isToggled: false));
      await tester.tap(find.text('Voice cues'));
      await tester.pumpAndSettle();
      expect(on, isTrue);
      expect(
        tester.getSemantics(row),
        isSemantics(isToggled: true, hasTapAction: true),
      );
      expect(
        tester.widget<AnimatedSlide>(find.byType(AnimatedSlide)).duration,
        still ? Duration.zero : SupremeMotion.base,
      );
    }
    expect(haptics, [SupremeHaptic.tick, SupremeHaptic.tick]);
    handle.dispose();
  });

  group('ZoneWipe', () {
    final green = runLook.zones[1];
    final orange = runLook.zones[3];
    Widget wipe(Color color, {bool still = false}) => host(
      SizedBox(
        height: 300,
        child: ZoneWipe(color: color, child: const Text('163')),
      ),
      still: still,
    );
    ZoneWipePainter painter(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<ZoneWipePainter>()
        .single;

    testWidgets('one edge in, then the flood; the words stay', (tester) async {
      await tester.pumpWidget(wipe(green));
      idle(tester);
      await tester.pumpWidget(wipe(orange));
      expect((painter(tester).from, painter(tester).to), (green, orange));
      expect(painter(tester).ms, 0);
      for (var t = 0; t < 400; t += 48) {
        await tester.pump(ms * 48);
        expect(find.text('163'), findsOneWidget);
      }
      expect(painter(tester).ms, 400);
      await tester.pump(ms);
      idle(tester);
    });

    testWidgets('no lane ever paints over the content', (tester) async {
      const shot = ValueKey('shot');
      const block = ValueKey('block');
      Widget scene(Color color) => host(
        RepaintBoundary(
          key: shot,
          child: SizedBox(
            height: 300,
            child: ZoneWipe(
              color: color,
              child: const Center(
                child: SizedBox(
                  key: block,
                  width: 100,
                  height: 260,
                  child: ColoredBox(color: ink),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpWidget(scene(green));
      await tester.pumpWidget(scene(orange));
      final area = tester
          .getRect(find.byKey(block))
          .shift(-tester.getTopLeft(find.byKey(shot)));
      for (var t = 0; t <= 400; t += 48) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(shot),
        );
        final wrong = await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData())!;
          var count = 0;
          for (var y = area.top.ceil() + 1; y < area.bottom - 1; y++) {
            for (var x = area.left.ceil() + 1; x < area.right - 1; x++) {
              final rgba = bytes.getUint32((y * image.width + x) * 4);
              if (rgba != 0x111317FF) count++;
            }
          }
          image.dispose();
          return count;
        });
        expect(wrong, 0, reason: 'at $t ms');
        await tester.pump(ms * 48);
      }
      await tester.pumpAndSettle();
    });

    testWidgets('leaving: the host shades the old colour', (tester) async {
      Widget shaded(Color color) => host(
        ZoneWipe(color: color, leaving: (old) => ink, child: const Text('163')),
      );
      await tester.pumpWidget(shaded(green));
      await tester.pumpWidget(shaded(orange));
      expect((painter(tester).from, painter(tester).to), (ink, orange));
      await tester.pumpAndSettle();
    });

    testWidgets('reduced motion: the flood', (tester) async {
      await tester.pumpWidget(wipe(green, still: true));
      await tester.pumpWidget(wipe(orange, still: true));
      expect((painter(tester).to, painter(tester).ms), (orange, 400));
      idle(tester);
    });

    testWidgets('never a stripe: one edge, solid new colour behind it', (
      tester,
    ) async {
      const shot = ValueKey('shot');
      Widget scene(Color color) => host(
        RepaintBoundary(
          key: shot,
          child: SizedBox(
            height: 300,
            child: ZoneWipe(color: color, child: const SizedBox.expand()),
          ),
        ),
      );
      await tester.pumpWidget(scene(green));
      await tester.pumpWidget(scene(orange));
      int rgba(Color c) => ((c.toARGB32() & 0xFFFFFF) << 8) | 0xFF;
      var partWay = 0;
      for (var t = 0; t <= 400; t += 40) {
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(shot),
        );
        await tester.runAsync(() async {
          final image = await boundary.toImage();
          final bytes = (await image.toByteData())!;
          int at(int x, int y) => bytes.getUint32((y * image.width + x) * 4);
          var edge = 0;
          while (edge < image.width && at(edge, 0) == rgba(orange)) {
            edge++;
          }
          if (edge > 0 && edge < image.width) partWay++;
          for (var y = 0; y < image.height; y++) {
            for (var x = 0; x < image.width; x++) {
              // The edge itself may be a blend of the two.
              if (x == edge) continue;
              final want = x < edge ? orange : green;
              if (at(x, y) != rgba(want)) {
                fail('at $t ms, ($x, $y): not one straight edge at $edge');
              }
            }
          }
          image.dispose();
        });
        await tester.pump(ms * 40);
      }
      expect(partWay, greaterThan(3), reason: 'it was seen on its way');
      await tester.pumpAndSettle();
    });

    test('the edge runs from nothing to the full width in 400 ms', () {
      expect(ZoneWipePainter.front(0), 0);
      var last = 0.0;
      for (var t = 20; t <= 400; t += 20) {
        final now = ZoneWipePainter.front(t * 1.0);
        expect(now, greaterThan(last));
        last = now;
      }
      expect(last, 1);
    });
  });

  group('BestMoment', () {
    Widget best({
      bool still = false,
      bool compact = false,
      String was = 'was 22 kg x 10 on 8 Dec',
    }) => host(
      BestMoment(
        title: 'NEW BEST',
        subject: 'DUMBBELL BENCH PRESS',
        previous: '22',
        value: '24',
        rest: const ['KG', 'x', '10'],
        was: was,
        compact: compact,
        look: gymLook,
      ),
      still: still,
    );
    double clock(WidgetTester tester) => tester
        .widgetList<CustomPaint>(find.byType(CustomPaint))
        .map((p) => p.painter)
        .whereType<BestTrackPainter>()
        .single
        .ms
        .value;

    testWidgets('once: old value, new value, one heavy buzz, settled', (
      tester,
    ) async {
      final haptics = recordHaptics();
      await tester.pumpWidget(best());
      expect(shown(tester), '22');
      await tester.pump(ms * 290);
      expect(shown(tester), '22');
      final seen = <String>{};
      for (var t = 290; t < 630; t += 10) {
        await tester.pump(ms * 10);
        seen.add(shown(tester));
      }
      expect(seen, {'22', '24'});
      expect(haptics, isEmpty);
      await tester.pump(ms * 20);
      expect(haptics, [SupremeHaptic.boundary]);
      await tester.pumpAndSettle();
      expect(clock(tester), 1600);
      expect(find.text('24'), findsOneWidget);
      expect(find.text('was 22 kg x 10 on 8 Dec'), findsOneWidget);
      final fades = find.descendant(
        of: find.byType(BestMoment),
        matching: find.byType(Opacity),
      );
      expect(fades, findsNWidgets(2));
      for (final o in tester.widgetList<Opacity>(fades)) {
        expect(o.opacity, 1);
      }
      // A rebuild is not another best.
      await tester.pumpWidget(best(was: 'was 22 kg x 10'));
      idle(tester);
      expect(clock(tester), 1600);
      expect(haptics, hasLength(1));
    });

    testWidgets('reduced motion: the settled card, and its buzz', (
      tester,
    ) async {
      final haptics = recordHaptics();
      await tester.pumpWidget(best(still: true));
      expect(clock(tester), 1600);
      expect(find.text('24'), findsOneWidget);
      expect(haptics, [SupremeHaptic.boundary]);
      idle(tester);
    });

    testWidgets('compact: every word, the same clock, under half as tall', (
      tester,
    ) async {
      final haptics = recordHaptics();
      await tester.pumpWidget(best());
      await tester.pumpAndSettle();
      final tall = tester.getSize(find.byType(BestMoment)).height;
      await tester.pumpWidget(const SizedBox());
      haptics.clear();
      await tester.pumpWidget(best(compact: true));
      expect(shown(tester), '22');
      await tester.pumpAndSettle();
      expect(clock(tester), 1600);
      expect(haptics, [SupremeHaptic.boundary]);
      for (final word in [
        'NEW BEST',
        'DUMBBELL BENCH PRESS',
        '24',
        'KG',
        'was 22 kg x 10 on 8 Dec',
      ]) {
        expect(find.text(word), findsOneWidget, reason: word);
      }
      // The words shrink to fit; the medal beside them does not.
      final medal = find.descendant(
        of: find.byType(BestMoment),
        matching: find.byType(LaneIcon),
      );
      expect(tester.getRect(medal).width, 26);
      final height = tester.getSize(find.byType(BestMoment)).height;
      expect(height, lessThan(tall / 2));
      expect(height, lessThan(185));
    });

    testWidgets('read as one sentence', (tester) async {
      final handle = tester.ensureSemantics();
      recordHaptics();
      await tester.pumpWidget(best(still: true));
      expect(
        find.bySemanticsLabel(
          'NEW BEST. DUMBBELL BENCH PRESS. 24 KG x 10. '
          'was 22 kg x 10 on 8 Dec',
        ),
        findsOneWidget,
      );
      handle.dispose();
    });
  });

  testWidgets('EmptyState: words from the first frame, one button', (
    tester,
  ) async {
    final handle = tester.ensureSemantics();
    recordHaptics();
    var starts = 0;
    Widget empty(bool still) => host(
      EmptyState(
        title: 'No runs yet',
        body: 'Your first run shows up here.',
        button: 'Start a run',
        buttonIcon: LaneIcons.run,
        onPressed: () => starts++,
        look: runLook,
      ),
      still: still,
    );
    double spot() =>
        tester.widgetList<LaneIcon>(find.byType(LaneIcon)).first.progress;
    await tester.pumpWidget(empty(false));
    expect(spot(), 0);
    expect(find.text('No runs yet'), findsOneWidget);
    await tester.pump(ms * 770);
    expect(spot(), closeTo(0.5, 0.01));
    await tester.pumpAndSettle();
    expect(spot(), 1);
    await tester.tap(find.bySemanticsLabel('Start a run'));
    await tester.pumpAndSettle();
    expect(starts, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(empty(true));
    expect(spot(), 1);
    idle(tester);
    handle.dispose();
  });
}
